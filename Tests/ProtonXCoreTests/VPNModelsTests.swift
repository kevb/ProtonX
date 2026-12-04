// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import ProtonXCore

struct VPNModelsTests {
    @Test func productRouteParsesVPNLink() throws {
        let url = try #require(URL(string: "protonx://vpn"))
        #expect(ProductRoute(url: url) == .vpn)
        #expect(ProductRoute.vpn.displayName == "VPN")
    }

    @Test func featuresBitmaskMatchesProtonSpec() {
        let combined = VPNFeatures(rawValue: 1 | 4 | 8 | 16)
        #expect(combined.contains(.secureCore))
        #expect(!combined.contains(.tor))
        #expect(combined.contains(.p2p))
        #expect(combined.contains(.streaming))
        #expect(combined.contains(.ipv6))
        #expect(combined.badgeLabels == ["Secure Core", "P2P", "Streaming", "IPv6"])
    }

    @Test func fastestServerRespectsTierAndFilter() {
        let servers = VPNSyntheticFixtures.servers
        let freeFastest = VPNDirectory.fastestServer(in: servers, maxTier: 0)
        #expect(freeFastest?.id == "syn-nl-free")

        let plusFastest = VPNDirectory.fastestServer(in: servers, maxTier: 2)
        #expect(plusFastest?.id == "syn-ch-1")

        let torFastest = VPNDirectory.fastestServer(in: servers, maxTier: 2, featureFilter: .tor)
        #expect(torFastest?.id == "syn-se-tor")

        let freeSecureCore = VPNDirectory.fastestServer(in: servers, maxTier: 0, featureFilter: .secureCore)
        #expect(freeSecureCore == nil)
    }

    @Test func filterAndGroupByCountryWorkTogether() {
        let servers = VPNSyntheticFixtures.servers
        let zurich = VPNDirectory.filter(servers, query: "zurich", featureFilter: .all, onlyAccessibleForMaxTier: 2)
        #expect(zurich.count == 2)
        let groups = VPNDirectory.groupByCountry(zurich, sort: .lowestLoad)
        #expect(groups.count == 1)
        #expect(groups[0].countryCode == "CH")
        #expect(groups[0].servers.first?.id == "syn-ch-1")
    }

    @Test func applyingLoadsUpdatesLoadAndScoreWithoutDroppingPhysicalServers() {
        let original = VPNSyntheticFixtures.servers
        let updated = VPNDirectory.applyingLoads(
            [VPNServerLoadUpdate(id: "syn-ch-1", load: 88, score: 4.2, status: 1)],
            to: original
        )
        let target = updated.first(where: { $0.id == "syn-ch-1" })
        #expect(target?.load == 88)
        #expect(target?.score == 4.2)
        #expect(target?.primaryPhysicalServer?.supportsWireGuard == true)
    }

    @Test func commandValidationRejectsInvalidInputs() {
        #expect(throws: NativeVPNFailure.self) {
            _ = try NativeVPNCommand("unknown")
        }
        #expect(throws: NativeVPNFailure.self) {
            _ = try NativeVPNCommand("login", username: "", password: "pw")
        }
        #expect(throws: NativeVPNFailure.self) {
            _ = try NativeVPNCommand("totp", code: "12345")
        }
        #expect(throws: NativeVPNFailure.self) {
            _ = try NativeVPNCommand("snapshot", username: "unexpected")
        }
        #expect(throws: Never.self) {
            _ = try NativeVPNCommand("snapshot")
            _ = try NativeVPNCommand("loads")
            _ = try NativeVPNCommand("totp", code: "123456")
        }
    }
}
