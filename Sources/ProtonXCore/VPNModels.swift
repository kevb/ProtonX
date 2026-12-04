// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Proton VPN server capability bitmask matching Proton's `/vpn/v1/logicals` `Features` field.
public struct VPNFeatures: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let secureCore = VPNFeatures(rawValue: 1 << 0) // 1
    public static let tor        = VPNFeatures(rawValue: 1 << 1) // 2
    public static let p2p        = VPNFeatures(rawValue: 1 << 2) // 4
    public static let streaming  = VPNFeatures(rawValue: 1 << 3) // 8
    public static let ipv6       = VPNFeatures(rawValue: 1 << 4) // 16

    public var badgeLabels: [String] {
        var labels: [String] = []
        if contains(.secureCore) { labels.append("Secure Core") }
        if contains(.p2p) { labels.append("P2P") }
        if contains(.streaming) { labels.append("Streaming") }
        if contains(.tor) { labels.append("Tor") }
        if contains(.ipv6) { labels.append("IPv6") }
        return labels
    }
}

/// Subscription tier required for a logical server (authoritative from Proton's API).
public enum VPNTier: Int, Codable, Comparable, Hashable, Sendable {
    case free = 0
    case basic = 1
    case plus = 2
    case internalTier = 3

    public static func < (lhs: VPNTier, rhs: VPNTier) -> Bool { lhs.rawValue < rhs.rawValue }

    public var displayName: String {
        switch self {
        case .free: "Free"
        case .basic: "Basic"
        case .plus: "Plus"
        case .internalTier: "Internal"
        }
    }
}

public struct VPNPhysicalServer: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let entryIP: String
    public let exitIP: String
    public let domain: String
    public let status: Int
    public let x25519PublicKey: String?

    public init(id: String, entryIP: String, exitIP: String, domain: String, status: Int, x25519PublicKey: String? = nil) {
        self.id = id
        self.entryIP = entryIP
        self.exitIP = exitIP
        self.domain = domain
        self.status = status
        self.x25519PublicKey = x25519PublicKey
    }

    public var isOnline: Bool { status > 0 }
    public var supportsWireGuard: Bool {
        guard let key = x25519PublicKey else { return false }
        return !key.isEmpty && key.utf8.count <= 64
    }
}

public struct VPNLogicalServer: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let entryCountry: String
    public let exitCountry: String
    public let city: String?
    public let domain: String
    public let tier: Int
    public let features: Int
    public let status: Int
    public let load: Int
    public let score: Double
    public let servers: [VPNPhysicalServer]

    public init(
        id: String, name: String, entryCountry: String, exitCountry: String,
        city: String? = nil, domain: String, tier: Int, features: Int,
        status: Int, load: Int, score: Double, servers: [VPNPhysicalServer] = []
    ) {
        self.id = id
        self.name = name
        self.entryCountry = entryCountry
        self.exitCountry = exitCountry
        self.city = city
        self.domain = domain
        self.tier = tier
        self.features = features
        self.status = status
        self.load = load
        self.score = score
        self.servers = servers
    }

    public var featureSet: VPNFeatures { VPNFeatures(rawValue: features) }
    public var serverTier: VPNTier { VPNTier(rawValue: tier) ?? .plus }
    public var isOnline: Bool { status > 0 && (servers.isEmpty || servers.contains(where: \.isOnline)) }
    public var clampedLoad: Int { min(max(load, 0), 100) }
    public var primaryPhysicalServer: VPNPhysicalServer? {
        servers.first(where: { $0.isOnline && $0.supportsWireGuard }) ?? servers.first(where: \.isOnline) ?? servers.first
    }
    public var exitCountryName: String { VPNCountryNames.name(for: exitCountry) }
    public var entryCountryName: String { VPNCountryNames.name(for: entryCountry) }

    public func isAccessible(forMaxTier maxTier: Int) -> Bool {
        tier <= maxTier
    }

    public func validate() throws {
        guard !id.isEmpty, id.utf8.count <= 128,
              !name.isEmpty, name.utf8.count <= 128,
              exitCountry.count == 2, entryCountry.count == 2,
              tier >= 0, tier <= 10, load >= 0, load <= 100,
              score.isFinite, score >= 0,
              servers.count <= 64 else {
            throw ProtonXError.invalidResponse
        }
    }
}

public struct VPNServerLoadUpdate: Codable, Equatable, Sendable {
    public let id: String
    public let load: Int
    public let score: Double
    public let status: Int

    public init(id: String, load: Int, score: Double, status: Int) {
        self.id = id; self.load = load; self.score = score; self.status = status
    }
}

public struct VPNAccountInfo: Codable, Equatable, Sendable {
    public let planName: String
    public let planTitle: String
    public let maxTier: Int
    public let maxConnect: Int
    public let status: Int

    public init(planName: String, planTitle: String, maxTier: Int, maxConnect: Int, status: Int) {
        self.planName = planName
        self.planTitle = planTitle
        self.maxTier = maxTier
        self.maxConnect = maxConnect
        self.status = status
    }

    public var effectiveTier: VPNTier { VPNTier(rawValue: maxTier) ?? .free }
    public var displayPlan: String { planTitle.isEmpty ? (planName.isEmpty ? effectiveTier.displayName : planName) : planTitle }
}

public struct VPNCountryGroup: Identifiable, Equatable, Sendable {
    public var id: String { countryCode }
    public let countryCode: String
    public let countryName: String
    public let servers: [VPNLogicalServer]

    public var lowestLoad: Int { servers.map(\.clampedLoad).min() ?? 100 }
    public var bestScore: Double { servers.map(\.score).min() ?? .greatestFiniteMagnitude }
    public var onlineCount: Int { servers.filter(\.isOnline).count }
    public var hasAccessibleServer: Bool { !servers.isEmpty }
    public var combinedFeatures: VPNFeatures {
        servers.reduce(into: VPNFeatures()) { $0.formUnion($1.featureSet) }
    }
}

public enum VPNServerFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case p2p = "P2P"
    case streaming = "Streaming"
    case secureCore = "Secure Core"
    case tor = "Tor"

    public var id: String { rawValue }

    public func matches(_ server: VPNLogicalServer) -> Bool {
        switch self {
        case .all: true
        case .p2p: server.featureSet.contains(.p2p)
        case .streaming: server.featureSet.contains(.streaming)
        case .secureCore: server.featureSet.contains(.secureCore)
        case .tor: server.featureSet.contains(.tor)
        }
    }
}

public enum VPNServerSort: String, CaseIterable, Identifiable, Sendable {
    case recommended = "Recommended"
    case countryName = "Country A–Z"
    case lowestLoad = "Lowest Load"

    public var id: String { rawValue }
}

public enum VPNDirectory {
    /// Filters servers by search query, capability filter, and optional plan-tier access.
    public static func filter(
        _ servers: [VPNLogicalServer],
        query: String,
        featureFilter: VPNServerFilter,
        onlyAccessibleForMaxTier maxTier: Int? = nil
    ) -> [VPNLogicalServer] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return servers.filter { server in
            if let maxTier, !server.isAccessible(forMaxTier: maxTier) { return false }
            if !featureFilter.matches(server) { return false }
            guard !trimmed.isEmpty else { return true }
            if server.name.lowercased().contains(trimmed) { return true }
            if server.exitCountry.lowercased().contains(trimmed) { return true }
            if server.exitCountryName.lowercased().contains(trimmed) { return true }
            if let city = server.city?.lowercased(), city.contains(trimmed) { return true }
            return false
        }
    }

    /// Selects the fastest online, accessible logical server (lowest Proton score, then lowest load).
    public static func fastestServer(
        in servers: [VPNLogicalServer],
        maxTier: Int,
        featureFilter: VPNServerFilter = .all
    ) -> VPNLogicalServer? {
        servers
            .filter { $0.isOnline && $0.isAccessible(forMaxTier: maxTier) && featureFilter.matches($0) }
            .min { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score < rhs.score }
                if lhs.clampedLoad != rhs.clampedLoad { return lhs.clampedLoad < rhs.clampedLoad }
                return lhs.name < rhs.name
            }
    }

    /// Groups servers by exit country and sorts both groups and servers inside each group.
    public static func groupByCountry(
        _ servers: [VPNLogicalServer],
        sort: VPNServerSort
    ) -> [VPNCountryGroup] {
        let grouped = Dictionary(grouping: servers, by: { $0.exitCountry.uppercased() })
        let groups = grouped.map { code, list in
            let sortedServers = list.sorted { lhs, rhs in
                if lhs.isOnline != rhs.isOnline { return lhs.isOnline }
                switch sort {
                case .recommended:
                    if lhs.score != rhs.score { return lhs.score < rhs.score }
                    return lhs.name < rhs.name
                case .lowestLoad:
                    if lhs.clampedLoad != rhs.clampedLoad { return lhs.clampedLoad < rhs.clampedLoad }
                    return lhs.score < rhs.score
                case .countryName:
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            }
            return VPNCountryGroup(
                countryCode: code,
                countryName: VPNCountryNames.name(for: code),
                servers: sortedServers
            )
        }
        return groups.sorted { lhs, rhs in
            switch sort {
            case .recommended:
                if lhs.bestScore != rhs.bestScore { return lhs.bestScore < rhs.bestScore }
                return lhs.countryName.localizedStandardCompare(rhs.countryName) == .orderedAscending
            case .lowestLoad:
                if lhs.lowestLoad != rhs.lowestLoad { return lhs.lowestLoad < rhs.lowestLoad }
                return lhs.countryName.localizedStandardCompare(rhs.countryName) == .orderedAscending
            case .countryName:
                return lhs.countryName.localizedStandardCompare(rhs.countryName) == .orderedAscending
            }
        }
    }

    /// Merges lightweight `/vpn/v1/loads` updates into the existing server directory.
    public static func applyingLoads(_ updates: [VPNServerLoadUpdate], to servers: [VPNLogicalServer]) -> [VPNLogicalServer] {
        guard !updates.isEmpty else { return servers }
        let byID = Dictionary(updates.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return servers.map { server in
            guard let u = byID[server.id] else { return server }
            return VPNLogicalServer(
                id: server.id, name: server.name, entryCountry: server.entryCountry, exitCountry: server.exitCountry,
                city: server.city, domain: server.domain, tier: server.tier, features: server.features,
                status: u.status, load: u.load, score: u.score, servers: server.servers
            )
        }
    }
}

public enum VPNCountryNames {
    public static func name(for isoCode: String) -> String {
        let code = isoCode.uppercased()
        if code == "UK" { return "United Kingdom" }
        return Locale.current.localizedString(forRegionCode: code) ?? code
    }

    public static func flag(for isoCode: String) -> String {
        let code = isoCode.uppercased() == "UK" ? "GB" : isoCode.uppercased()
        guard code.count == 2 else { return "🌐" }
        var scalars = String.UnicodeScalarView()
        for scalar in code.unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90,
                  let regional = UnicodeScalar(127397 + scalar.value) else { return "🌐" }
            scalars.append(regional)
        }
        return String(scalars)
    }
}

// MARK: - Modern macOS Tunnel Backend Boundary (NetworkExtension-ready for VPN-3 / VPN-4)

public enum VPNTransportProtocol: String, Codable, CaseIterable, Sendable {
    case wireGuardUDP = "WireGuard (UDP)"
    case wireGuardTCP = "WireGuard (TCP)"
    case stealth = "Stealth"
}

public struct VPNConnectionStats: Equatable, Sendable {
    public let connectedAt: Date
    public let bytesIn: UInt64
    public let bytesOut: UInt64
    public let protocolUsed: VPNTransportProtocol

    public init(connectedAt: Date, bytesIn: UInt64 = 0, bytesOut: UInt64 = 0, protocolUsed: VPNTransportProtocol = .wireGuardUDP) {
        self.connectedAt = connectedAt
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.protocolUsed = protocolUsed
    }
}

public enum VPNConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(VPNLogicalServer)
    case connected(VPNLogicalServer, VPNConnectionStats)
    case disconnecting(VPNLogicalServer)
    case failed(String)

    public var activeServer: VPNLogicalServer? {
        switch self {
        case .connecting(let s), .connected(let s, _), .disconnecting(let s): s
        case .disconnected, .failed: nil
        }
    }
    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
    public var isBusy: Bool {
        switch self {
        case .connecting, .disconnecting: true
        default: false
        }
    }
}

/// Capabilities reported by the active macOS tunnel backend (e.g. signed `NEPacketTunnelProvider`
/// vs local WireGuard vs unconfigured preview/directory-only mode).
public enum VPNTunnelBackendKind: Equatable, Sendable {
    case syntheticPreview
    case networkExtensionReady
    case localWireGuard
    case unconfigured(reason: String)

    public var canEstablishLiveTunnel: Bool {
        switch self {
        case .syntheticPreview, .networkExtensionReady, .localWireGuard: true
        case .unconfigured: false
        }
    }
}

/// Pluggable macOS VPN tunnel boundary designed for `NEPacketTunnelProvider` (VPN-4) and
/// WireGuard certificate provisioning (VPN-3). Keeps `VPNStore` decoupled from signing entitlements.
public protocol VPNTunnelBackend: Sendable {
    var kind: VPNTunnelBackendKind { get }
    func connect(to server: VPNLogicalServer, transport: VPNTransportProtocol) async throws -> VPNConnectionStats
    func disconnect() async
}

/// Honest default backend for VPN-1/VPN-2 live sessions before VPN-3/VPN-4 tunnel provisioning lands.
public struct UnconfiguredVPNTunnelBackend: VPNTunnelBackend {
    public let kind: VPNTunnelBackendKind = .unconfigured(
        reason: "WireGuard certificate provisioning (VPN-3) and the macOS NetworkExtension tunnel (VPN-4) are next. Server directory, live loads, and plan entitlements are live."
    )
    public init() {}
    public func connect(to server: VPNLogicalServer, transport: VPNTransportProtocol) async throws -> VPNConnectionStats {
        throw NativeVPNFailure.tunnelUnavailable
    }
    public func disconnect() async {}
}

/// In-memory synthetic backend used exclusively in Synthetic Preview and unit tests.
public actor SyntheticVPNTunnelBackend: VPNTunnelBackend {
    public nonisolated let kind: VPNTunnelBackendKind = .syntheticPreview
    private let delayNanoseconds: UInt64
    private var connectedServerID: String?

    public init(delayNanoseconds: UInt64 = 150_000_000) {
        self.delayNanoseconds = delayNanoseconds
    }

    public func connect(to server: VPNLogicalServer, transport: VPNTransportProtocol) async throws -> VPNConnectionStats {
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        guard server.isOnline else { throw NativeVPNFailure.operationFailed }
        connectedServerID = server.id
        return VPNConnectionStats(connectedAt: Date(), bytesIn: 48_320, bytesOut: 12_480, protocolUsed: transport)
    }

    public func disconnect() async {
        connectedServerID = nil
    }
}

// MARK: - Synthetic Fixtures (publicly safe, RFC 5737 TEST-NET IPs, dummy keys)

public enum VPNSyntheticFixtures {
    public static let account = VPNAccountInfo(
        planName: "vpn2024",
        planTitle: "Proton VPN Plus (Preview)",
        maxTier: 2,
        maxConnect: 10,
        status: 2
    )

    public static let servers: [VPNLogicalServer] = [
        VPNLogicalServer(
            id: "syn-ch-1", name: "CH#101", entryCountry: "CH", exitCountry: "CH", city: "Zurich",
            domain: "node-ch-01.example.invalid", tier: 2,
            features: VPNFeatures([.p2p, .streaming, .ipv6]).rawValue,
            status: 1, load: 18, score: 1.12,
            servers: [VPNPhysicalServer(id: "p-ch-1", entryIP: "198.51.100.11", exitIP: "198.51.100.12", domain: "node-ch-01.example.invalid", status: 1, x25519PublicKey: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")]
        ),
        VPNLogicalServer(
            id: "syn-ch-sc", name: "IS-CH#1", entryCountry: "IS", exitCountry: "CH", city: "Zurich",
            domain: "sc-ch-01.example.invalid", tier: 2,
            features: VPNFeatures([.secureCore, .ipv6]).rawValue,
            status: 1, load: 24, score: 1.45,
            servers: [VPNPhysicalServer(id: "p-ch-sc", entryIP: "198.51.100.15", exitIP: "198.51.100.16", domain: "sc-ch-01.example.invalid", status: 1, x25519PublicKey: "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=")]
        ),
        VPNLogicalServer(
            id: "syn-nl-free", name: "NL-FREE#12", entryCountry: "NL", exitCountry: "NL", city: "Amsterdam",
            domain: "free-nl-12.example.invalid", tier: 0,
            features: VPNFeatures([.ipv6]).rawValue,
            status: 1, load: 62, score: 2.84,
            servers: [VPNPhysicalServer(id: "p-nl-free", entryIP: "203.0.113.21", exitIP: "203.0.113.22", domain: "free-nl-12.example.invalid", status: 1, x25519PublicKey: "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC=")]
        ),
        VPNLogicalServer(
            id: "syn-nl-plus", name: "NL#42", entryCountry: "NL", exitCountry: "NL", city: "Amsterdam",
            domain: "node-nl-42.example.invalid", tier: 2,
            features: VPNFeatures([.p2p, .streaming, .ipv6]).rawValue,
            status: 1, load: 31, score: 1.38,
            servers: [VPNPhysicalServer(id: "p-nl-42", entryIP: "203.0.113.42", exitIP: "203.0.113.43", domain: "node-nl-42.example.invalid", status: 1, x25519PublicKey: "DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD=")]
        ),
        VPNLogicalServer(
            id: "syn-uk-1", name: "UK#204", entryCountry: "UK", exitCountry: "UK", city: "London",
            domain: "node-uk-204.example.invalid", tier: 2,
            features: VPNFeatures([.p2p, .streaming, .ipv6]).rawValue,
            status: 1, load: 27, score: 1.29,
            servers: [VPNPhysicalServer(id: "p-uk-204", entryIP: "192.0.2.40", exitIP: "192.0.2.41", domain: "node-uk-204.example.invalid", status: 1, x25519PublicKey: "EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE=")]
        ),
        VPNLogicalServer(
            id: "syn-us-1", name: "US-NY#88", entryCountry: "US", exitCountry: "US", city: "New York",
            domain: "node-us-ny-88.example.invalid", tier: 2,
            features: VPNFeatures([.streaming, .p2p]).rawValue,
            status: 1, load: 41, score: 1.67,
            servers: [VPNPhysicalServer(id: "p-us-88", entryIP: "192.0.2.88", exitIP: "192.0.2.89", domain: "node-us-ny-88.example.invalid", status: 1, x25519PublicKey: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF=")]
        ),
        VPNLogicalServer(
            id: "syn-se-tor", name: "SE#7-TOR", entryCountry: "SE", exitCountry: "SE", city: "Stockholm",
            domain: "node-se-07.example.invalid", tier: 2,
            features: VPNFeatures([.tor]).rawValue,
            status: 1, load: 19, score: 1.95,
            servers: [VPNPhysicalServer(id: "p-se-7", entryIP: "198.51.100.70", exitIP: "198.51.100.71", domain: "node-se-07.example.invalid", status: 1, x25519PublicKey: "GGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG=")]
        ),
        VPNLogicalServer(
            id: "syn-jp-1", name: "JP#19", entryCountry: "JP", exitCountry: "JP", city: "Tokyo",
            domain: "node-jp-19.example.invalid", tier: 2,
            features: VPNFeatures([.streaming, .ipv6]).rawValue,
            status: 1, load: 53, score: 2.15,
            servers: [VPNPhysicalServer(id: "p-jp-19", entryIP: "203.0.113.19", exitIP: "203.0.113.20", domain: "node-jp-19.example.invalid", status: 1, x25519PublicKey: "HHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHH=")]
        ),
    ]
}
