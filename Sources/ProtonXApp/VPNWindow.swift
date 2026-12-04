// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import ProtonXCore

enum VPNTheme {
    static let accent = Color(red: 0.12, green: 0.66, blue: 0.52)
    static let warning = Color.orange
    static let danger = Color.red
}

struct VPNWindow: View {
    @ObservedObject var store: VPNStore
    let isActive: Bool
    let accounts: [SuiteWorkspace.CalendarAccountOption]
    let connectAccount: (ProductRoute) -> Void
    let lockVPN: () -> Void

    @State private var username = ""
    @State private var password = ""
    @State private var totpCode = ""
    @State private var expandedCountries: Set<String> = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        Group {
            switch store.phase {
            case .welcome, .signingIn, .totp:
                signInView
            case .locked:
                lockedView
            case .connected, .preview:
                workspaceView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PassTheme.canvas)
        .tint(VPNTheme.accent)
        .onReceive(NotificationCenter.default.publisher(for: .protonXFocusVPNSearch)) { _ in
            guard isActive, store.isWorkspaceOpen else { return }
            searchFocused = true
        }
    }

    // MARK: - Sign In / Welcome

    private var signInView: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Image(systemName: "network.badge.shield.half.filled")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(VPNTheme.accent)
                        .frame(width: 84, height: 84)
                        .background(VPNTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 24))
                    Text("ProtonX VPN").font(.system(size: 28, weight: .semibold))
                    Text("Native server directory, live loads, and WireGuard-ready architecture.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }

                if store.phase == .totp {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Two-factor authentication").font(.headline)
                        TextField("6-digit code", text: $totpCode)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { store.submitTOTP(totpCode) }
                        HStack {
                            Button("Cancel") { totpCode = ""; store.cancelSignIn() }
                            Spacer()
                            Button("Verify") { store.submitTOTP(totpCode) }
                                .buttonStyle(.borderedProminent)
                                .disabled(store.busy || totpCode.filter(\.isNumber).count < 6)
                        }
                    }
                    .padding(20)
                    .background(PassTheme.sidebar, in: RoundedRectangle(cornerRadius: 16))
                    .frame(maxWidth: 420)
                } else {
                    if !accounts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Connect with an existing ProtonX account").font(.headline)
                            Text("Uses a one-use Proton session fork to create an isolated VPN session in Keychain.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(accounts) { option in
                                Button {
                                    connectAccount(option.product)
                                } label: {
                                    HStack {
                                        Image(systemName: option.product == .mail ? "envelope" : "key")
                                        Text(option.needsUnlock ? "Unlock \(option.title) to connect" : "Continue with \(option.title)")
                                        Spacer()
                                        Image(systemName: "arrow.right")
                                    }
                                    .padding(.vertical, 6)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(store.busy)
                            }
                        }
                        .padding(20)
                        .background(PassTheme.sidebar, in: RoundedRectangle(cornerRadius: 16))
                        .frame(maxWidth: 420)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Sign in directly").font(.headline)
                        TextField("Proton username or email", text: $username)
                            .textFieldStyle(.roundedBorder)
                            .disabled(store.busy)
                        SecureField("Password", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .disabled(store.busy)
                            .onSubmit { submitDirectSignIn() }
                        HStack {
                            Button("Try Synthetic Preview") { store.enterPreview() }
                                .disabled(store.busy)
                            Spacer()
                            if store.busy {
                                ProgressView().controlSize(.small)
                            }
                            Button("Sign In") { submitDirectSignIn() }
                                .buttonStyle(.borderedProminent)
                                .disabled(store.busy || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                        }
                    }
                    .padding(20)
                    .background(PassTheme.sidebar, in: RoundedRectangle(cornerRadius: 16))
                    .frame(maxWidth: 420)
                }

                if let error = store.error {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
            }
            .padding(36)
            .frame(maxWidth: .infinity)
        }
    }

    private func submitDirectSignIn() {
        let u = username
        let p = password
        password = ""
        store.signIn(username: u, password: p)
    }

    // MARK: - Locked

    private var lockedView: some View {
        VStack(spacing: 18) {
            LocalUnlockCard(
                product: "VPN",
                authentication: store.localAuthentication,
                isActive: isActive,
                busy: store.busy,
                unlock: { store.unlock(mode: $0) },
                cancel: { store.lock() }
            )
            Button("Sign Out", role: .destructive) { store.signOut() }
                .buttonStyle(.bordered)
                .disabled(store.busy)
            if let error = store.error {
                Text(error).font(.callout).foregroundStyle(.orange).frame(maxWidth: 420).multilineTextAlignment(.center)
            }
        }
        .padding(32)
    }

    // MARK: - Main Workspace

    private var workspaceView: some View {
        HSplitView {
            sidebarPane
                .frame(minWidth: 320, idealWidth: 360, maxWidth: 440)
            detailPane
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebarPane: some View {
        VStack(spacing: 0) {
            statusHeaderCard
                .padding(16)
            Divider()
            filterBar
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            Divider()
            serverList
        }
        .background(PassTheme.sidebar)
    }

    private var statusHeaderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: store.connectionState.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.system(size: 26))
                    .foregroundStyle(store.connectionState.isConnected ? VPNTheme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle).font(.headline)
                    Text(statusSubtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if store.phase == .preview {
                    Text("Preview")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(VPNTheme.accent.opacity(0.18), in: Capsule())
                        .foregroundStyle(VPNTheme.accent)
                }
            }

            HStack(spacing: 8) {
                if store.connectionState.isConnected || store.connectionState.isBusy {
                    Button {
                        store.disconnect()
                    } label: {
                        Label("Disconnect", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                } else {
                    Button {
                        store.quickConnect()
                    } label: {
                        Label("Quick Connect", systemImage: "bolt.shield.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.fastestServer == nil)
                }
            }
        }
        .padding(14)
        .background(PassTheme.canvas, in: RoundedRectangle(cornerRadius: 14))
    }

    private var statusTitle: String {
        switch store.connectionState {
        case .disconnected: "Not connected"
        case .connecting(let s): "Connecting to \(s.name)…"
        case .connected(let s, _): "Connected · \(s.name)"
        case .disconnecting(let s): "Disconnecting from \(s.name)…"
        case .failed: "Connection failed"
        }
    }

    private var statusSubtitle: String {
        switch store.connectionState {
        case .disconnected:
            if let fast = store.fastestServer {
                return "Fastest: \(fast.exitCountryName) (\(fast.name), \(fast.clampedLoad)% load)"
            }
            return "\(store.servers.count) servers loaded"
        case .connecting(let s), .disconnecting(let s):
            return "\(s.exitCountryName)\(s.city.map { " · \($0)" } ?? "")"
        case .connected(let s, let stats):
            return "\(s.exitCountryName) · \(stats.protocolUsed.rawValue)"
        case .failed(let msg):
            return msg
        }
    }

    private var filterBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search country, city, or server", text: $store.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !store.query.isEmpty {
                    Button { store.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(PassTheme.canvas, in: RoundedRectangle(cornerRadius: 8))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(VPNServerFilter.allCases) { filter in
                        let active = store.featureFilter == filter
                        Button(filter.rawValue) { store.featureFilter = filter }
                            .buttonStyle(.plain)
                            .font(.caption.weight(active ? .semibold : .regular))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(active ? VPNTheme.accent.opacity(0.2) : PassTheme.canvas, in: Capsule())
                            .foregroundStyle(active ? VPNTheme.accent : .primary)
                    }
                }
            }

            HStack {
                Picker("Sort", selection: $store.sort) {
                    ForEach(VPNServerSort.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)

                Spacer()

                Toggle("My plan", isOn: $store.onlyAccessible)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.caption)
            }
        }
    }

    private var serverList: some View {
        let groups = store.countryGroups
        return Group {
            if groups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "globe").font(.title).foregroundStyle(.secondary)
                    Text(store.busy ? "Loading server directory…" : "No matching servers")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(groups) { group in
                        let isExpanded = expandedCountries.contains(group.countryCode) || !store.query.isEmpty
                        Section {
                            Button {
                                if expandedCountries.contains(group.countryCode) {
                                    expandedCountries.remove(group.countryCode)
                                } else {
                                    expandedCountries.insert(group.countryCode)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Text(VPNCountryNames.flag(for: group.countryCode)).font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.countryName).font(.subheadline.weight(.medium))
                                        Text("\(group.onlineCount) servers · lowest \(group.lowestLoad)%")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    loadDot(group.lowestLoad)
                                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isExpanded {
                                ForEach(group.servers) { server in
                                    serverRow(server)
                                }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    private func serverRow(_ server: VPNLogicalServer) -> some View {
        let selected = store.selectedServer?.id == server.id
        let accessible = server.isAccessible(forMaxTier: store.effectiveMaxTier)
        return Button {
            store.selectedServerID = server.id
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(server.name).font(.callout.weight(selected ? .semibold : .regular))
                        if !accessible {
                            Text(server.serverTier.displayName)
                                .font(.caption2)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.18), in: Capsule())
                        }
                    }
                    if let city = server.city, !city.isEmpty {
                        Text(city).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("\(server.clampedLoad)%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                loadDot(server.clampedLoad)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .background(selected ? VPNTheme.accent.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(server.isOnline ? 1 : 0.45)
    }

    private func loadDot(_ load: Int) -> some View {
        Circle()
            .fill(load < 50 ? VPNTheme.accent : (load < 80 ? VPNTheme.warning : VPNTheme.danger))
            .frame(width: 8, height: 8)
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                accountBar

                if let error = store.error {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error).font(.callout)
                        Spacer()
                        Button("Dismiss") { store.error = nil }.buttonStyle(.plain).font(.caption)
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }

                if case .unconfigured(let reason) = store.tunnelBackendKind {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle.fill").foregroundStyle(VPNTheme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tunnel backend status (VPN-1 & VPN-2)").font(.subheadline.weight(.semibold))
                            Text(reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(VPNTheme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }

                if case .connected(let active, let stats) = store.connectionState {
                    activeSessionCard(server: active, stats: stats)
                }

                if let server = store.selectedServer {
                    selectedServerCard(server)
                } else {
                    Text("Select a server from the list to inspect its details and WireGuard endpoint.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(24)
        }
    }

    private var accountBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(store.account?.displayPlan ?? "Proton VPN")
                    .font(.title3.weight(.semibold))
                HStack(spacing: 10) {
                    if let acc = store.account {
                        Text("Tier \(acc.maxTier) · Up to \(acc.maxConnect) devices")
                    }
                    Text("\(store.servers.count) logical servers")
                    if let synced = store.lastSyncedAt {
                        Text("Updated \(SyncTimeFormatter.label(for: synced))")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if store.phase == .connected {
                Button("Refresh Loads") { store.refreshLoads() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.busy || store.servers.isEmpty)
                Button("Lock") { lockVPN() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Sign Out", role: .destructive) { store.signOut() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else if store.phase == .preview && !store.previewOnly {
                Button("Exit Preview") { store.exitPreview() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .background(PassTheme.sidebar, in: RoundedRectangle(cornerRadius: 14))
    }

    private func activeSessionCard(server: VPNLogicalServer, stats: VPNConnectionStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Active Session", systemImage: "lock.shield.fill")
                    .font(.headline)
                    .foregroundStyle(VPNTheme.accent)
                Spacer()
                Text(stats.protocolUsed.rawValue)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(VPNTheme.accent.opacity(0.16), in: Capsule())
            }
            HStack(spacing: 24) {
                statBlock("Server", value: server.name)
                statBlock("Location", value: [server.city, server.exitCountryName].compactMap { $0 }.joined(separator: ", "))
                statBlock("Downloaded", value: ByteCountFormatter.string(fromByteCount: Int64(stats.bytesIn), countStyle: .binary))
                statBlock("Uploaded", value: ByteCountFormatter.string(fromByteCount: Int64(stats.bytesOut), countStyle: .binary))
            }
        }
        .padding(16)
        .background(VPNTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(VPNTheme.accent.opacity(0.35), lineWidth: 1))
    }

    private func selectedServerCard(_ server: VPNLogicalServer) -> some View {
        let accessible = server.isAccessible(forMaxTier: store.effectiveMaxTier)
        let isThisConnected = store.connectionState.activeServer?.id == server.id && store.connectionState.isConnected
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Text(VPNCountryNames.flag(for: server.exitCountry)).font(.system(size: 36))
                VStack(alignment: .leading, spacing: 4) {
                    Text(server.name).font(.title2.weight(.semibold))
                    Text([server.city, server.exitCountryName].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                    if server.featureSet.contains(.secureCore) {
                        Text("Secure Core route: \(server.entryCountryName) → \(server.exitCountryName)")
                            .font(.caption).foregroundStyle(VPNTheme.accent)
                    }
                }
                Spacer()
                if isThisConnected {
                    Button("Disconnect") { store.disconnect() }
                        .buttonStyle(.bordered)
                        .tint(.red)
                } else {
                    Button("Connect") { store.connect(to: server) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!accessible || !server.isOnline)
                }
            }

            HStack(spacing: 8) {
                badge(server.isOnline ? "Online" : "Maintenance", tint: server.isOnline ? VPNTheme.accent : .orange)
                badge(server.serverTier.displayName, tint: accessible ? .secondary : .orange)
                ForEach(server.featureSet.badgeLabels, id: \.self) { label in
                    badge(label, tint: VPNTheme.accent)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("Server Load & Transport").font(.subheadline.weight(.semibold))
                HStack(spacing: 24) {
                    statBlock("Load", value: "\(server.clampedLoad)%")
                    statBlock("Score", value: String(format: "%.2f", server.score))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Protocol").font(.caption2).foregroundStyle(.secondary)
                        Picker("Protocol", selection: $store.selectedProtocol) {
                            ForEach(VPNTransportProtocol.allCases, id: \.self) { p in
                                Text(p.rawValue).tag(p)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                    }
                }
            }

            if let phys = server.primaryPhysicalServer {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("WireGuard Endpoint Metadata").font(.subheadline.weight(.semibold))
                    LabeledContent("Domain", value: phys.domain)
                    LabeledContent("Entry IP", value: phys.entryIP)
                    LabeledContent("Exit IP", value: phys.exitIP)
                    LabeledContent("X25519 Key", value: phys.supportsWireGuard ? "Available (ready for VPN-3)" : "Unavailable")
                }
                .font(.callout)
            }
        }
        .padding(20)
        .background(PassTheme.sidebar, in: RoundedRectangle(cornerRadius: 16))
    }

    private func statBlock(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium))
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}
