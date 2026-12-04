// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Foundation

@MainActor protocol DefaultMailBackend: AnyObject {
    func currentHandlerURL() -> URL?
    func setDefaultHandler(to appURL: URL) async throws
}

@MainActor private final class WorkspaceDefaultMailBackend: DefaultMailBackend {
    private static let mailtoProbe = URL(string: "mailto:")!
    func currentHandlerURL() -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: Self.mailtoProbe)
    }
    func setDefaultHandler(to appURL: URL) async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "mailto")
    }
}

/// Checks and registers ProtonX as the macOS default `mailto:` handler.
/// Refuses to register preview or test bundles as the system mail app.
@MainActor final class DefaultMailHandler: ObservableObject {
    static let shared = DefaultMailHandler()
    enum State: Equatable {
        case unavailable
        case isDefault
        case other(String)
    }

    @Published private(set) var state: State = .unavailable
    @Published private(set) var working = false
    @Published private(set) var error: String?

    private let backend: any DefaultMailBackend
    private let bundleIdentifier: String?
    private let bundleURL: URL

    init(
        backend: (any DefaultMailBackend)? = nil,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        bundleURL: URL = Bundle.main.bundleURL
    ) {
        self.backend = backend ?? WorkspaceDefaultMailBackend()
        self.bundleIdentifier = bundleIdentifier
        self.bundleURL = bundleURL
        refresh()
    }

    var isEligibleProductionBundle: Bool {
        bundleIdentifier == "org.kevb.ProtonX"
    }

    func refresh() {
        guard isEligibleProductionBundle else {
            state = .unavailable
            return
        }
        guard let handlerURL = backend.currentHandlerURL() else {
            state = .other("another app")
            return
        }
        let resolvedHandler = handlerURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedSelf = bundleURL.resolvingSymlinksInPath().standardizedFileURL
        if resolvedHandler == resolvedSelf || Bundle(url: resolvedHandler)?.bundleIdentifier == "org.kevb.ProtonX" {
            state = .isDefault
        } else {
            let name = resolvedHandler.deletingPathExtension().lastPathComponent
            state = .other(name.isEmpty ? "another app" : name)
        }
    }

    func registerAsDefault() async {
        guard isEligibleProductionBundle, !working else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await backend.setDefaultHandler(to: bundleURL)
            refresh()
        } catch {
            self.error = "macOS could not set ProtonX as the default Mail app. You can also set it in Apple Mail → Settings → General."
            refresh()
        }
    }
}
