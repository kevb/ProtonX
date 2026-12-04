// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
import ProtonXCore

@Suite("MailtoLinkTests")
struct MailtoLinkTests {
    @Test func parsesStandardRecipientsSubjectAndBody() throws {
        let url = try #require(URL(string: "mailto:alice@example.invalid,bob@example.invalid?cc=carol@example.invalid&bcc=dave@example.invalid&subject=Hello%20World&body=Line%201%0ALine%202"))
        let link = try #require(MailtoLink(url: url))
        #expect(link.to == ["alice@example.invalid", "bob@example.invalid"])
        #expect(link.cc == ["carol@example.invalid"])
        #expect(link.bcc == ["dave@example.invalid"])
        #expect(link.subject == "Hello World")
        #expect(link.body == "Line 1\nLine 2")
    }

    @Test func deduplicatesAddressesStripsControlCharsAndIgnoresDangerousHeaders() throws {
        let url = try #require(URL(string: "mailto:Alice@example.invalid?to=alice@example.invalid,eve@example.invalid&attach=/etc/passwd&from=spoof@example.invalid&X-Custom=1&subject=Hi%0D%0ABcc:%20evil&body=Safe%00Text"))
        let link = try #require(MailtoLink(url: url))
        #expect(link.to == ["Alice@example.invalid", "eve@example.invalid"])
        #expect(link.cc.isEmpty)
        #expect(link.bcc.isEmpty)
        #expect(!link.subject.contains("\r") && !link.subject.contains("\n"))
        #expect(link.body == "SafeText")
    }

    @Test func bareMailtoIsValidAndNonMailtoOrOversizedIsRejected() throws {
        let bareURL = try #require(URL(string: "mailto:"))
        let bare = try #require(MailtoLink(url: bareURL))
        #expect(bare.to.isEmpty && bare.subject.isEmpty && bare.body.isEmpty)

        let httpURL = try #require(URL(string: "https://example.invalid"))
        let protonxURL = try #require(URL(string: "protonx://mail"))
        #expect(MailtoLink(url: httpURL) == nil)
        #expect(MailtoLink(url: protonxURL) == nil)

        let hugeURL = try #require(URL(string: "mailto:alice@example.invalid?body=" + String(repeating: "a", count: MailtoLink.maxURLLength + 10)))
        #expect(MailtoLink(url: hugeURL) == nil)
    }
}
