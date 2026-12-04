// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI
import ProtonXCore

enum VPNPhase: Equatable {
    case welcome, signingIn, totp, locked, connected, preview
}

@MainActor final class VPNStore: ObservableObject {
    @Published private(set) var phase: VPNPhase
    @Published private(set) var account: VPNAccountInfo?
    @Published private(set) var servers: [VPNLogicalServer] = []
    @Published private(set) var connectionState: VPNConnectionState = .disconnected
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var busy = false
    @Published var error: String?
    @Published var notice: String?

    @Published var query = ""
    @Published var featureFilter: VPNServerFilter = .all
    @Published var sort: VPNServerSort = .recommended
    @Published var onlyAccessible = true
    @Published var selectedProtocol: VPNTransportProtocol = .wireGuardUDP
    @Published var selectedServerID: String?

    let previewOnly: Bool
    let localAuthentication: LocalUnlockAuthentication
    private let runner: any NativeVPNRunning
    private let defaults: UserDefaults
    private var tunnelBackend: any VPNTunnelBackend
    private var hasSession: Bool
    private var epoch = SessionEpoch()
    private var operation: Task<Void, Never>?
    private var tunnelTask: Task<Void, Never>?

    private static let connectedHintKey = "nativeVPNConnected"

    init(
        previewOnly: Bool = false,
        runner: any NativeVPNRunning = NativeVPNService(),
        tunnelBackend: any VPNTunnelBackend = UnconfiguredVPNTunnelBackend(),
        defaults: UserDefaults = .standard,
        localAuthentication: LocalUnlockAuthentication = LocalUnlockAuthentication()
    ) {
        self.previewOnly = previewOnly
        self.runner = runner
        self.tunnelBackend = previewOnly ? SyntheticVPNTunnelBackend() : tunnelBackend
        self.defaults = defaults
        self.localAuthentication = localAuthentication
        let saved = !previewOnly && defaults.bool(forKey: Self.connectedHintKey)
        self.hasSession = saved
        self.phase = previewOnly ? .preview : (saved ? .signingIn : .welcome)
        if previewOnly {
            loadSyntheticPreviewData()
        } else if saved {
            restoreSavedSession()
        }
    }

    var isWorkspaceOpen: Bool { phase == .connected || phase == .preview }
    var isSyncing: Bool { busy && isWorkspaceOpen }
    var effectiveMaxTier: Int { account?.maxTier ?? 0 }
    var tunnelBackendKind: VPNTunnelBackendKind { tunnelBackend.kind }

    var filteredServers: [VPNLogicalServer] {
        VPNDirectory.filter(
            servers,
            query: query,
            featureFilter: featureFilter,
            onlyAccessibleForMaxTier: onlyAccessible ? effectiveMaxTier : nil
        )
    }

    var countryGroups: [VPNCountryGroup] {
        VPNDirectory.groupByCountry(filteredServers, sort: sort)
    }

    var fastestServer: VPNLogicalServer? {
        VPNDirectory.fastestServer(in: servers, maxTier: effectiveMaxTier, featureFilter: featureFilter)
    }

    var selectedServer: VPNLogicalServer? {
        if let id = selectedServerID, let match = servers.first(where: { $0.id == id }) { return match }
        return connectionState.activeServer ?? fastestServer ?? filteredServers.first
    }

    func setSystemSuspended(_ suspended: Bool) {
        localAuthentication.systemSuspended = suspended
    }

    func handleForegroundReturn() {}

    func cancelLocalUnlock() {
        localAuthentication.cancel()
    }

    func restoreSavedSession() {
        guard !previewOnly, hasSession, !busy else { return }
        error = nil; notice = nil
        phase = .signingIn
        let ticket = epoch.value
        perform(ticket: ticket) { [self] in
            let res = try await runner.request(try NativeVPNCommand("restore"))
            guard res.phase == "connected", epoch.accepts(ticket), !Task.isCancelled else {
                throw ProtonXError.invalidResponse
            }
            return { [self] in finishConnected(ticket: ticket) }
        } onFailure: { [self] message in
            if message == NativeVPNFailure.sessionExpired.localizedDescription {
                hasSession = false
                defaults.set(false, forKey: Self.connectedHintKey)
                phase = .welcome
                error = nil
            } else {
                phase = .welcome
                error = message
            }
        }
    }

    // MARK: - Synthetic Preview

    func enterPreview() {
        epoch.invalidate()
        operation?.cancel(); operation = nil
        tunnelTask?.cancel(); tunnelTask = nil
        tunnelBackend = SyntheticVPNTunnelBackend()
        phase = .preview
        error = nil
        notice = nil
        loadSyntheticPreviewData()
    }

    func exitPreview() {
        guard !previewOnly else { return }
        epoch.invalidate()
        tunnelTask?.cancel(); tunnelTask = nil
        let backend = tunnelBackend
        Task { await backend.disconnect() }
        tunnelBackend = UnconfiguredVPNTunnelBackend()
        connectionState = .disconnected
        account = nil
        servers = []
        selectedServerID = nil
        lastSyncedAt = nil
        error = nil
        notice = nil
        phase = hasSession ? .locked : .welcome
    }

    private func loadSyntheticPreviewData() {
        account = VPNSyntheticFixtures.account
        servers = VPNSyntheticFixtures.servers
        selectedServerID = fastestServer?.id ?? servers.first?.id
        lastSyncedAt = Date()
        connectionState = .disconnected
    }

    // MARK: - Authentication & Account Handoff

    func signIn(username: String, password: String) {
        guard !previewOnly, !busy else { return }
        error = nil; notice = nil
        let ticket = epoch.value
        phase = .signingIn
        perform(ticket: ticket) { [self] in
            let cmd = try NativeVPNCommand("login", username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            let res = try await runner.request(cmd)
            guard epoch.accepts(ticket), !Task.isCancelled else { throw CancellationError() }
            if res.phase == "totp" {
                return { [self] in phase = .totp }
            }
            guard res.phase == "connected" else { throw ProtonXError.invalidResponse }
            return { [self] in finishConnected(ticket: ticket) }
        } onFailure: { [self] message in
            phase = .welcome
            error = message
        }
    }

    func submitTOTP(_ code: String) {
        guard !previewOnly, phase == .totp, !busy else { return }
        error = nil; notice = nil
        let ticket = epoch.value
        perform(ticket: ticket) { [self] in
            let digits = code.filter(\.isNumber)
            let cmd = try NativeVPNCommand("totp", code: digits)
            let res = try await runner.request(cmd)
            guard epoch.accepts(ticket), !Task.isCancelled, res.phase == "connected" else { throw ProtonXError.invalidResponse }
            return { [self] in finishConnected(ticket: ticket) }
        } onFailure: { [self] message in
            error = message
        }
    }

    func cancelSignIn() {
        epoch.invalidate()
        operation?.cancel(); operation = nil
        runner.cancelAll()
        busy = false
        error = nil
        phase = hasSession ? .locked : .welcome
    }

    func connectAccount(
        produce: @escaping @Sendable () async throws -> AccountHandoff,
        sourceIsValid: @escaping @MainActor @Sendable () -> Bool
    ) {
        guard !previewOnly, phase == .welcome, !busy else { return }
        error = nil; notice = nil
        let ticket = epoch.value
        phase = .signingIn
        perform(ticket: ticket) { [self] in
            let handoff = try await produce()
            guard epoch.accepts(ticket), !Task.isCancelled, sourceIsValid() else { throw CancellationError() }
            let stage = try await runner.request(try NativeVPNCommand("account_handoff", handoff: handoff))
            guard epoch.accepts(ticket), !Task.isCancelled, sourceIsValid() else { throw CancellationError() }
            if stage.phase == "locked" {
                return { [self] in
                    hasSession = true
                    defaults.set(true, forKey: Self.connectedHintKey)
                    phase = .locked
                    localAuthentication.arm()
                }
            }
            guard stage.phase == "handoff_ready" else { throw NativeVPNFailure.handoffUnavailable }
            let commit = try await runner.request(try NativeVPNCommand("commit_handoff"))
            guard epoch.accepts(ticket), !Task.isCancelled, commit.phase == "connected" else {
                throw NativeVPNFailure.handoffUnavailable
            }
            return { [self] in finishConnected(ticket: ticket) }
        } onFailure: { [self] message in
            phase = .welcome
            error = message
        }
    }

    func unlock(mode: LocalUnlockAuthentication.Mode = .system) {
        guard !previewOnly, phase == .locked, !busy, !localAuthentication.systemSuspended else { return }
        error = nil; notice = nil
        let ticket = epoch.value
        perform(ticket: ticket) { [self] in
            let allowed = try await localAuthentication.authenticate(mode, reason: "Unlock ProtonX VPN on this Mac")
            guard allowed, epoch.accepts(ticket), !Task.isCancelled else { throw CancellationError() }
            let res = try await runner.request(try NativeVPNCommand("restore"))
            guard res.phase == "connected", epoch.accepts(ticket), !Task.isCancelled else {
                throw ProtonXError.invalidResponse
            }
            return { [self] in finishConnected(ticket: ticket) }
        } onFailure: { [self] message in
            if message == NativeVPNFailure.sessionExpired.localizedDescription {
                hasSession = false
                defaults.set(false, forKey: Self.connectedHintKey)
                phase = .welcome
            }
            error = message
        }
    }

    private func finishConnected(ticket: UInt64) {
        guard epoch.accepts(ticket) else { return }
        hasSession = true
        defaults.set(true, forKey: Self.connectedHintKey)
        phase = .connected
        error = nil
        refresh()
    }

    // MARK: - Directory & Live Loads

    func refresh() {
        if phase == .preview {
            lastSyncedAt = Date()
            notice = "Synthetic preview refreshed."
            return
        }
        guard phase == .connected, !busy else { return }
        error = nil
        let ticket = epoch.value
        perform(ticket: ticket) { [self] in
            let res = try await runner.request(try NativeVPNCommand("snapshot"))
            guard epoch.accepts(ticket), !Task.isCancelled else { throw CancellationError() }
            return { [self] in
                if let acc = res.account { account = acc }
                if let list = res.servers {
                    servers = list
                    if selectedServerID == nil || !list.contains(where: { $0.id == selectedServerID }) {
                        selectedServerID = fastestServer?.id ?? list.first?.id
                    }
                }
                lastSyncedAt = Date()
            }
        } onFailure: { [self] message in
            if message == NativeVPNFailure.sessionExpired.localizedDescription {
                handleSessionExpired()
            } else {
                error = message
            }
        }
    }

    func refreshLoads() {
        guard phase == .connected, !busy, !servers.isEmpty else { return }
        let ticket = epoch.value
        perform(ticket: ticket) { [self] in
            let res = try await runner.request(try NativeVPNCommand("loads"))
            guard epoch.accepts(ticket), !Task.isCancelled else { throw CancellationError() }
            return { [self] in
                if let updates = res.loads {
                    servers = VPNDirectory.applyingLoads(updates, to: servers)
                    lastSyncedAt = Date()
                }
            }
        } onFailure: { [self] message in
            error = message
        }
    }

    // MARK: - Tunnel Lifecycle (VPNTunnelBackend)

    func quickConnect() {
        guard isWorkspaceOpen else { return }
        guard let target = fastestServer else {
            error = "No online servers match your current plan and filter."
            return
        }
        connect(to: target)
    }

    func connect(to server: VPNLogicalServer) {
        guard isWorkspaceOpen else { return }
        error = nil; notice = nil
        guard server.isAccessible(forMaxTier: effectiveMaxTier) else {
            error = "\(server.name) requires a \(server.serverTier.displayName) plan."
            return
        }
        guard server.isOnline else {
            error = "\(server.name) is currently offline for maintenance."
            return
        }
        selectedServerID = server.id
        tunnelTask?.cancel()
        let ticket = epoch.value
        let backend = tunnelBackend
        let transport = selectedProtocol
        connectionState = .connecting(server)

        tunnelTask = Task { [weak self] in
            do {
                let stats = try await backend.connect(to: server, transport: transport)
                guard let self, self.epoch.accepts(ticket), !Task.isCancelled else { return }
                self.connectionState = .connected(server, stats)
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.epoch.accepts(ticket) else { return }
                self.connectionState = .disconnected
                self.error = error.localizedDescription
            }
        }
    }

    func disconnect() {
        guard let current = connectionState.activeServer else {
            connectionState = .disconnected
            return
        }
        tunnelTask?.cancel()
        let ticket = epoch.value
        let backend = tunnelBackend
        connectionState = .disconnecting(current)
        tunnelTask = Task { [weak self] in
            await backend.disconnect()
            guard let self, self.epoch.accepts(ticket) else { return }
            self.connectionState = .disconnected
        }
    }

    // MARK: - Lock & Sign Out

    func lock() {
        if previewOnly { return }
        epoch.invalidate()
        operation?.cancel(); operation = nil
        tunnelTask?.cancel(); tunnelTask = nil
        let backend = tunnelBackend
        Task { await backend.disconnect() }
        runner.cancelAll()
        localAuthentication.cancel()
        connectionState = .disconnected
        account = nil
        servers = []
        selectedServerID = nil
        lastSyncedAt = nil
        query = ""
        error = nil
        notice = nil
        busy = false
        phase = hasSession ? .locked : .welcome
    }

    func signOut() {
        guard !previewOnly else { return }
        epoch.invalidate()
        operation?.cancel(); operation = nil
        tunnelTask?.cancel(); tunnelTask = nil
        let backend = tunnelBackend
        Task { await backend.disconnect() }
        busy = true
        let r = runner
        Task { [weak self] in
            _ = try? await r.request(try NativeVPNCommand("sign_out"))
            r.cancelAll()
            guard let self else { return }
            self.hasSession = false
            self.defaults.set(false, forKey: Self.connectedHintKey)
            self.connectionState = .disconnected
            self.account = nil
            self.servers = []
            self.selectedServerID = nil
            self.lastSyncedAt = nil
            self.query = ""
            self.error = nil
            self.notice = nil
            self.busy = false
            self.phase = .welcome
        }
    }

    private func handleSessionExpired() {
        hasSession = false
        defaults.set(false, forKey: Self.connectedHintKey)
        lock()
        error = NativeVPNFailure.sessionExpired.localizedDescription
    }

    private func perform(
        ticket: UInt64,
        work: @escaping @MainActor () async throws -> (@MainActor () -> Void),
        onFailure: @escaping @MainActor (String) -> Void
    ) {
        operation?.cancel()
        busy = true
        operation = Task { [weak self] in
            do {
                let apply = try await work()
                guard let self, self.epoch.accepts(ticket), !Task.isCancelled else { return }
                self.busy = false
                apply()
            } catch is CancellationError {
                guard let self else { return }
                if self.epoch.accepts(ticket) { self.busy = false }
            } catch {
                guard let self, self.epoch.accepts(ticket) else { return }
                self.busy = false
                onFailure(error.localizedDescription)
            }
        }
    }
}
