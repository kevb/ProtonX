// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import ProtonXApp
@testable import ProtonXCore

private actor MockVPNRunner: NativeVPNRunning {
    var commands: [String] = []
    var handler: @Sendable (NativeVPNCommand) async throws -> NativeVPNResult

    init(handler: @escaping @Sendable (NativeVPNCommand) async throws -> NativeVPNResult) {
        self.handler = handler
    }

    func request(_ command: NativeVPNCommand) async throws -> NativeVPNResult {
        commands.append(command.method)
        return try await handler(command)
    }

    nonisolated func cancelAll() {}
}

@MainActor
struct VPNStoreTests {
    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "org.kevb.ProtonX.VPNTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func syntheticPreviewConnectsAndDisconnectsCleanly() async throws {
        let defaults = makeIsolatedDefaults()
        let store = VPNStore(
            previewOnly: true,
            tunnelBackend: SyntheticVPNTunnelBackend(delayNanoseconds: 0),
            defaults: defaults
        )
        #expect(store.phase == .preview)
        #expect(!store.servers.isEmpty)
        #expect(store.fastestServer?.id == "syn-ch-1")

        store.quickConnect()
        for _ in 0..<40 where !store.connectionState.isConnected {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(store.connectionState.isConnected)
        #expect(store.connectionState.activeServer?.id == "syn-ch-1")

        store.disconnect()
        for _ in 0..<40 where store.connectionState != .disconnected {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(store.connectionState == .disconnected)
    }

    @Test func liveAuthSnapshotLoadsAndSignOutFlow() async throws {
        let defaults = makeIsolatedDefaults()
        let runner = MockVPNRunner { cmd in
            switch cmd.method {
            case "login":
                return NativeVPNResult(phase: "totp")
            case "totp":
                return NativeVPNResult(phase: "connected")
            case "snapshot":
                return NativeVPNResult(
                    phase: "connected",
                    account: VPNSyntheticFixtures.account,
                    servers: Array(VPNSyntheticFixtures.servers.prefix(3))
                )
            case "loads":
                return NativeVPNResult(
                    phase: "connected",
                    loads: [VPNServerLoadUpdate(id: "syn-ch-1", load: 77, score: 3.1, status: 1)]
                )
            case "sign_out":
                return NativeVPNResult(phase: "signed_out")
            default:
                throw NativeVPNFailure.invalidInput
            }
        }
        let store = VPNStore(previewOnly: false, runner: runner, defaults: defaults)
        #expect(store.phase == .welcome)

        store.signIn(username: "demo@example.invalid", password: "synthetic-password")
        for _ in 0..<40 where store.phase != .totp {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(store.phase == .totp)

        store.submitTOTP("123456")
        for _ in 0..<40 where store.servers.isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(store.phase == .connected)
        #expect(store.servers.count == 3)

        store.refreshLoads()
        for _ in 0..<40 where store.servers.first(where: { $0.id == "syn-ch-1" })?.load != 77 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(store.servers.first(where: { $0.id == "syn-ch-1" })?.load == 77)

        // Unconfigured tunnel backend honestly reports tunnelUnavailable without faking a connection.
        store.quickConnect()
        for _ in 0..<40 where store.error == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(store.connectionState == .disconnected)
        #expect(store.error == NativeVPNFailure.tunnelUnavailable.localizedDescription)

        // Sign out clears session hint and returns to welcome.
        store.signOut()
        for _ in 0..<40 where store.phase != .welcome {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(store.phase == .welcome)
        #expect(defaults.bool(forKey: "nativeVPNConnected") == false)
    }

    @Test func savedSessionAutoRestoresWithoutLockPrompt() async throws {
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: "nativeVPNConnected")
        let runner = MockVPNRunner { cmd in
            switch cmd.method {
            case "restore":
                return NativeVPNResult(phase: "connected")
            case "snapshot":
                return NativeVPNResult(
                    phase: "connected",
                    account: VPNSyntheticFixtures.account,
                    servers: Array(VPNSyntheticFixtures.servers.prefix(2))
                )
            default:
                throw NativeVPNFailure.invalidInput
            }
        }
        let store = VPNStore(previewOnly: false, runner: runner, defaults: defaults)
        for _ in 0..<40 where store.servers.isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(store.phase == .connected)
        #expect(store.servers.count == 2)
    }

    @Test func suiteWorkspaceSelectsAndKeepsVPNUnlockedOnSuiteLock() {
        let defaults = makeIsolatedDefaults()
        let workspace = SuiteWorkspace(defaults: defaults, previewOnly: true, initialProduct: .vpn)
        #expect(workspace.selected == .vpn)
        #expect(workspace.vpn?.phase == .preview)
        #expect(workspace.canRefresh == true)
        #expect(workspace.canCreate == false)
        workspace.lock()
        #expect(workspace.vpn?.phase == .preview)
    }
}
