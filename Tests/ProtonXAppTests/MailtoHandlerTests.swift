// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
import ProtonXCore
@testable import ProtonXApp

@MainActor private final class FakeDefaultMailBackend: DefaultMailBackend {
    var currentURL: URL?
    var setCalls: [URL] = []
    var shouldFail = false
    init(currentURL: URL? = nil) { self.currentURL = currentURL }
    func currentHandlerURL() -> URL? { currentURL }
    func setDefaultHandler(to appURL: URL) async throws {
        setCalls.append(appURL)
        if shouldFail { throw NSError(domain: "Test", code: 1) }
        currentURL = appURL
    }
}

@MainActor private final class FakeProductTarget: ProductWindowTarget {
    var isAvailable = true
    var broughtForward = 0
    func bringForward() { broughtForward += 1 }
}

@Suite("MailtoHandlerTests")
@MainActor
struct MailtoHandlerTests {
    @Test func defaultMailHandlerGuardsPreviewBundleAndRegistersProductionBundle() async {
        let appURL = URL(fileURLWithPath: "/Applications/ProtonX.app")
        let appleMail = URL(fileURLWithPath: "/System/Applications/Mail.app")

        let previewBackend = FakeDefaultMailBackend(currentURL: appleMail)
        let preview = DefaultMailHandler(backend: previewBackend, bundleIdentifier: "org.kevb.ProtonX.Preview", bundleURL: appURL)
        #expect(preview.state == .unavailable)
        await preview.registerAsDefault()
        #expect(previewBackend.setCalls.isEmpty)

        let backend = FakeDefaultMailBackend(currentURL: appleMail)
        let handler = DefaultMailHandler(backend: backend, bundleIdentifier: "org.kevb.ProtonX", bundleURL: appURL)
        #expect(handler.state == .other("Mail"))
        await handler.registerAsDefault()
        #expect(backend.setCalls == [appURL])
        #expect(handler.state == .isDefault)
    }

    @Test func productWindowsQueuesColdLaunchMailtoAndDeliversToMail() throws {
        let windows = ProductWindows(enqueue: { $0() })
        let target = FakeProductTarget()
        var openedProducts: [ProductRoute] = []
        var receivedMailto: MailtoLink?

        let url = try #require(URL(string: "mailto:sam@example.invalid?subject=Hi&body=Hello"))
        windows.open(urls: [url])
        #expect(windows.pending == .mail)
        #expect(windows.pendingMailto?.to == ["sam@example.invalid"])

        windows.register(target, for: .mail)
        windows.installSelector { openedProducts.append($0) }
        windows.installMailtoHandler { receivedMailto = $0 }
        windows.installOpener { _ in }
        windows.didFinishLaunching()

        #expect(openedProducts == [.mail])
        #expect(receivedMailto?.to == ["sam@example.invalid"])
        #expect(receivedMailto?.subject == "Hi")
        #expect(receivedMailto?.body == "Hello")
        #expect(windows.pendingMailto == nil)
    }

    @Test func storePrefillsDemoDraftAndProtectsExistingDraft() {
        let store = NativeMailStore(defaults: UserDefaults(suiteName: "ProtonX.Mailto.\(UUID().uuidString)")!, previewOnly: true)
        store.enterDemo()
        let first = MailtoLink(to: ["alice@example.invalid"], cc: ["bob@example.invalid"], subject: "Hello", body: "Message body")
        store.openMailto(first)
        #expect(store.draft != nil)
        #expect(store.editorState?.to == "alice@example.invalid")
        #expect(store.editorState?.cc == "bob@example.invalid")
        #expect(store.editorState?.subject == "Hello")
        #expect(store.editorState?.text == "Message body")

        // Second mailto never overwrites an active draft.
        let second = MailtoLink(to: ["other@example.invalid"], subject: "Overwrite")
        store.openMailto(second)
        #expect(store.editorState?.subject == "Hello")
        #expect(store.notice?.contains("current draft") == true)
    }
}
