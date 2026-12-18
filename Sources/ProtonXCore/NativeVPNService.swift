// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Darwin

public enum NativeVPNFailure: String, Codable, Error, LocalizedError, Sendable {
    case handoffUnavailable = "handoff_unavailable"
    case invalidInput = "invalid_input"
    case invalidState = "invalid_state"
    case operationFailed = "operation_failed"
    case sessionExpired = "session_expired"
    case storageUnavailable = "storage_unavailable"
    case verificationRequired = "verification_required"
    case tooLarge = "too_large"
    case tunnelUnavailable = "tunnel_unavailable"

    public var errorDescription: String? {
        switch self {
        case .handoffUnavailable: "Proton could not connect VPN from this account session. Try an unlocked Mail or Pass account, or sign in separately."
        case .sessionExpired: "Your VPN session ended. Sign in again."
        case .storageUnavailable: "VPN could not access its saved Keychain session. Your existing credentials have been retained."
        case .verificationRequired: "This sign-in requires verification that VPN does not support yet. CAPTCHA and security-key-only sign-in are not available."
        case .tooLarge: "The VPN server directory exceeded safety limits."
        case .invalidInput: "Check your VPN sign-in details and try again."
        case .invalidState: "Unlock VPN before continuing."
        case .operationFailed: "VPN could not complete this operation. Check your connection and try again."
        case .tunnelUnavailable: "Live WireGuard tunnel setup is coming in VPN-3 and VPN-4. Browse live servers, loads, and plan access here, or test connection states in Synthetic Preview."
        }
    }
}

public struct NativeVPNCommand: Encodable, Sendable {
    public let method: String
    public let username: String?
    public let password: String?
    public let code: String?
    public let handoff: AccountHandoff?

    public init(_ method: String, username: String? = nil, password: String? = nil, code: String? = nil, handoff: AccountHandoff? = nil) throws {
        self.method = method
        self.username = username
        self.password = password
        self.code = code
        self.handoff = handoff
        try validate()
    }

    public func validate() throws {
        guard method == "account_handoff" || handoff == nil else { throw NativeVPNFailure.invalidInput }
        switch method {
        case "login":
            guard let username, !username.isEmpty, username.utf8.count <= 320, !username.contains(where: { $0.isNewline }),
                  let password, !password.isEmpty, password.utf8.count <= 4096, code == nil else {
                throw NativeVPNFailure.invalidInput
            }
        case "totp":
            guard let code, (6...8).contains(code.utf8.count), code.utf8.allSatisfy({ (48...57).contains($0) }),
                  username == nil, password == nil else {
                throw NativeVPNFailure.invalidInput
            }
        case "account_handoff":
            guard let handoff, username == nil, password == nil, code == nil else {
                throw NativeVPNFailure.invalidInput
            }
            try handoff.validate()
        case "restore", "snapshot", "loads", "sign_out", "commit_handoff":
            guard username == nil, password == nil, code == nil else {
                throw NativeVPNFailure.invalidInput
            }
        default:
            throw NativeVPNFailure.invalidInput
        }
    }
}

public struct NativeVPNResult: Decodable, Sendable {
    public let phase: String?
    public let account: VPNAccountInfo?
    public let servers: [VPNLogicalServer]?
    public let loads: [VPNServerLoadUpdate]?

    public init(phase: String? = nil, account: VPNAccountInfo? = nil, servers: [VPNLogicalServer]? = nil, loads: [VPNServerLoadUpdate]? = nil) {
        self.phase = phase
        self.account = account
        self.servers = servers
        self.loads = loads
    }
}

public protocol NativeVPNRunning: Sendable {
    func request(_ command: NativeVPNCommand) async throws -> NativeVPNResult
    func cancelAll()
}

public struct NativeVPNDiagnosticError: Error, LocalizedError, Sendable {
    public let failure: NativeVPNFailure
    public let diagnostic: String
    public var errorDescription: String? {
        guard !diagnostic.isEmpty else { return failure.localizedDescription }
        return "\(failure.localizedDescription) (\(diagnostic))"
    }
}

/// Persistent private-pipe client for `protonx-vpn`. Credentials travel only over
/// private stdin; raw helper stderr is never logged.
public final class NativeVPNService: NativeVPNRunning, @unchecked Sendable {
    private static let maxReplyBytes = 24 * 1024 * 1024
    private static let timeoutSeconds: TimeInterval = 95

    private struct WirePacket: Encodable {
        let schema = 1
        let id: UInt64
        let command: NativeVPNCommand
    }
    private struct WireReply: Decodable {
        let schema: Int
        let id: UInt64
        let result: NativeVPNResult?
        let failure: NativeVPNFailure?
        let diagnostic: String?
    }

    private let helperURL: @Sendable () -> URL?
    private let lock = NSLock()
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var buffer = Data()
    private var nextID: UInt64 = 1

    public init(helperURL: @escaping @Sendable () -> URL? = NativeVPNService.defaultHelperURL) {
        self.helperURL = helperURL
    }

    public static func defaultHelperURL() -> URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/protonx-vpn")
        if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".tools/vpn-helper/protonx-vpn")
        if FileManager.default.isExecutableFile(atPath: dev.path) { return dev }
        return nil
    }

    public func cancelAll() {
        lock.lock()
        let current = process
        resetLocked()
        lock.unlock()
        if let current, current.isRunning { current.terminate() }
    }

    public func request(_ command: NativeVPNCommand) async throws -> NativeVPNResult {
        try command.validate()
        let encoded = try JSONEncoder().encode(WirePacket(id: allocateID(), command: command))
        guard encoded.count < 65536 else { throw NativeVPNFailure.invalidInput }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                do {
                    let result = try sendSynchronously(command: command)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func allocateID() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let id = nextID
        nextID &+= 1
        if nextID == 0 { nextID = 1 }
        return id
    }

    private func resetLocked() {
        try? stdinHandle?.close()
        try? stdoutHandle?.close()
        stdinHandle = nil
        stdoutHandle = nil
        process = nil
        buffer.removeAll(keepingCapacity: false)
    }

    private func ensureProcessLocked() throws -> (FileHandle, FileHandle) {
        if let proc = process, proc.isRunning, let inH = stdinHandle, let outH = stdoutHandle {
            return (inH, outH)
        }
        resetLocked()
        guard let url = helperURL(), FileManager.default.isExecutableFile(atPath: url.path) else {
            throw NativeVPNFailure.operationFailed
        }
        let proc = Process()
        proc.executableURL = url
        proc.arguments = []
        // Minimal environment: never inherit proxies, debug overrides, or credentials.
        var env: [String: String] = ["PATH": "/usr/bin:/bin"]
        if let home = ProcessInfo.processInfo.environment["HOME"] { env["HOME"] = home }
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        // Discard stderr without logging to avoid leaking any upstream library noise.
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
        try proc.run()
        process = proc
        stdinHandle = inPipe.fileHandleForWriting
        stdoutHandle = outPipe.fileHandleForReading
        return (inPipe.fileHandleForWriting, outPipe.fileHandleForReading)
    }

    private func sendSynchronously(command: NativeVPNCommand) throws -> NativeVPNResult {
        lock.lock()
        defer { lock.unlock() }
        let (inHandle, outHandle) = try ensureProcessLocked()
        let reqID = nextID
        nextID &+= 1
        if nextID == 0 { nextID = 1 }

        var payload = try JSONEncoder().encode(WirePacket(id: reqID, command: command))
        payload.append(0x0A)
        try inHandle.write(contentsOf: payload)

        let line = try readLineLocked(from: outHandle, timeout: Self.timeoutSeconds)
        let reply = try JSONDecoder().decode(WireReply.self, from: line)
        guard reply.schema == 1, reply.id == reqID else {
            resetLocked()
            throw ProtonXError.invalidResponse
        }
        if let failure = reply.failure {
            if let diag = reply.diagnostic, !diag.isEmpty, diag.count <= 96,
               diag.unicodeScalars.allSatisfy({ ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x7a) || $0 == "_" || $0 == "=" || $0 == " " || $0 == "/" || $0 == "-" }) {
                throw NativeVPNDiagnosticError(failure: failure, diagnostic: diag)
            }
            throw failure
        }
        guard let result = reply.result else { throw ProtonXError.invalidResponse }
        if let servers = result.servers {
            guard servers.count <= 25_000 else { throw NativeVPNFailure.tooLarge }
            try servers.forEach { try $0.validate() }
        }
        return result
    }

    private func readLineLocked(from handle: FileHandle, timeout: TimeInterval) throws -> Data {
        let fd = handle.fileDescriptor
        let deadline = Date().addingTimeInterval(timeout)
        var chunk = [UInt8](repeating: 0, count: 262_144)
        if let nl = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<nl])
            buffer.removeSubrange(...nl)
            return line
        }
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else {
                process?.terminate()
                resetLocked()
                throw NativeVPNDiagnosticError(failure: .operationFailed, diagnostic: "stage=ipc_timeout")
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let waitMs = Int32(min(max(remaining * 1000, 1), 1000))
            let ready = poll(&pfd, 1, waitMs)
            if ready == 0 { continue }
            if ready < 0 {
                if errno == EINTR { continue }
                resetLocked()
                throw NativeVPNDiagnosticError(failure: .operationFailed, diagnostic: "stage=ipc_poll")
            }
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 {
                resetLocked()
                throw NativeVPNDiagnosticError(failure: .operationFailed, diagnostic: "stage=ipc_eof")
            }
            if buffer.count + n > Self.maxReplyBytes {
                process?.terminate()
                resetLocked()
                throw NativeVPNFailure.tooLarge
            }
            let startOffset = buffer.count
            buffer.append(contentsOf: chunk[..<n])
            if let relNL = chunk[..<n].firstIndex(of: 0x0A) {
                let absNL = startOffset + relNL
                let line = Data(buffer[..<absNL])
                buffer.removeSubrange(...absNL)
                return line
            }
        }
    }
}
