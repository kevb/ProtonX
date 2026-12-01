// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Safe, bounded RFC 6068 `mailto:` link payload.
/// Only pre-fills a new Mail composer draft; never auto-sends, never accepts
/// attachment/file paths, sender overrides, or arbitrary MIME headers.
public struct MailtoLink: Equatable, Sendable {
    public static let maxURLLength = 16_384
    public static let maxRecipientsPerField = 50
    public static let maxTotalRecipients = 100
    public static let maxSubjectLength = 998
    public static let maxBodyLength = 32_768

    public let to: [String]
    public let cc: [String]
    public let bcc: [String]
    public let subject: String
    public let body: String

    public init(to: [String] = [], cc: [String] = [], bcc: [String] = [], subject: String = "", body: String = "") {
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
    }

    public init?(url: URL) {
        let raw = url.absoluteString
        guard raw.utf8.count <= Self.maxURLLength,
              url.scheme?.lowercased() == "mailto" else { return nil }

        // Split after "mailto:" before any query string or fragment.
        let afterScheme = String(raw.dropFirst("mailto:".count))
        let withoutFragment = afterScheme.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let parts = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let pathPart = String(parts[0])
        let queryPart = parts.count > 1 ? String(parts[1]) : ""

        var seen = Set<String>()
        var total = 0
        func parseAddresses(_ rawField: String) -> [String] {
            var result: [String] = []
            for piece in rawField.split(separator: ",") {
                guard result.count < Self.maxRecipientsPerField, total < Self.maxTotalRecipients else { break }
                guard let decoded = String(piece).removingPercentEncoding else { continue }
                let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
                guard ContactRecipients.valid(trimmed) else { continue }
                let key = trimmed.lowercased()
                if seen.insert(key).inserted {
                    result.append(trimmed)
                    total += 1
                }
            }
            return result
        }

        var toList = parseAddresses(pathPart)
        var ccList: [String] = []
        var bccList: [String] = []
        var subjectValue = ""
        var bodyValue = ""

        if !queryPart.isEmpty {
            for pair in queryPart.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let rawKey = String(kv[0]).removingPercentEncoding else { continue }
                let key = rawKey.lowercased()
                let rawValue = kv.count > 1 ? String(kv[1]).replacingOccurrences(of: "+", with: " ") : ""
                guard let value = rawValue.removingPercentEncoding else { continue }

                // Strict allowlist: ignore unknown/dangerous fields like attach, from, reply-to, X-*.
                switch key {
                case "to":
                    for address in parseAddresses(value) {
                        if toList.count < Self.maxRecipientsPerField { toList.append(address) }
                    }
                case "cc":
                    for address in parseAddresses(value) {
                        if ccList.count < Self.maxRecipientsPerField { ccList.append(address) }
                    }
                case "bcc":
                    for address in parseAddresses(value) {
                        if bccList.count < Self.maxRecipientsPerField { bccList.append(address) }
                    }
                case "subject":
                    if subjectValue.isEmpty {
                        subjectValue = Self.sanitizeSubject(value)
                    }
                case "body":
                    if bodyValue.isEmpty {
                        bodyValue = Self.sanitizeBody(value)
                    }
                default:
                    continue
                }
            }
        }

        self.to = toList
        self.cc = ccList
        self.bcc = bccList
        self.subject = subjectValue
        self.body = bodyValue
    }

    private static func sanitizeSubject(_ value: String) -> String {
        let scalars = value.unicodeScalars.map { scalar -> UnicodeScalar in
            if scalar == "\r" || scalar == "\n" || scalar == "\t" { return " " }
            return scalar
        }.filter { $0.properties.generalCategory != .control }
        let cleaned = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxSubjectLength else { return cleaned }
        return String(cleaned.prefix(maxSubjectLength))
    }

    private static func sanitizeBody(_ value: String) -> String {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let scalars = normalized.unicodeScalars.filter { scalar in
            scalar == "\n" || scalar == "\t" || scalar.properties.generalCategory != .control
        }
        let cleaned = String(String.UnicodeScalarView(scalars))
        guard cleaned.count > maxBodyLength else { return cleaned }
        return String(cleaned.prefix(maxBodyLength))
    }
}
