import Foundation
import Darwin

public enum NativeMailPhase: String, Codable, Sendable {
    case welcome, locked, connected, totp, mailboxPassword = "mailbox_password", securityKey = "security_key"
}
public enum NativeMailFolderKind: String, Codable, Sendable { case inbox, sent, drafts, starred, pending, archive, spam, trash, other }
public struct NativeMailFolder: Codable, Identifiable, Equatable, Sendable {
    public let id: UInt64
    public let name: String
    public let count: UInt64
    public let kind: NativeMailFolderKind?
    public let isCustom: Bool?
    public let isLabel: Bool?
    public init(id: UInt64, name: String, count: UInt64 = 0, kind: NativeMailFolderKind? = nil, isCustom: Bool? = nil, isLabel: Bool? = nil) { self.id = id; self.name = name; self.count = count; self.kind = kind; self.isCustom = isCustom; self.isLabel = isLabel }
}
public struct NativeMailMessage: Codable, Identifiable, Equatable, Sendable {
    public let id: UInt64
    public let subject: String
    public let sender: String
    public let senderName: String
    public let recipient: String
    public let date: UInt64
    public let unread: Bool
    public let starred: Bool?
    public let attachments: Int
    public let isDraft: Bool?
    public let canReply: Bool?
    public let isScheduled: Bool?
    public let conversationID: UInt64?
    public init(id: UInt64, subject: String, sender: String, senderName: String = "", recipient: String = "", date: UInt64 = 0, unread: Bool = false, starred: Bool? = false, attachments: Int = 0, isDraft: Bool? = false, canReply: Bool? = true, isScheduled: Bool? = false, conversationID: UInt64? = nil) {
        self.id = id; self.subject = subject; self.sender = sender; self.senderName = senderName
        self.recipient = recipient; self.date = date; self.unread = unread; self.starred = starred; self.attachments = attachments; self.isDraft = isDraft; self.canReply = canReply; self.isScheduled = isScheduled; self.conversationID = conversationID
    }
}
public enum NativeMailAction: String, Codable, CaseIterable, Sendable {
    case read, unread, star, unstar, archive, trash, inbox, spam
    public var title: String {
        switch self { case .read: "Mark as Read"; case .unread: "Mark as Unread"; case .star: "Star"; case .unstar: "Remove Star"; case .archive: "Archive"; case .trash: "Move to Trash"; case .inbox: "Move to Inbox"; case .spam: "Move to Spam" }
    }
    public var symbol: String {
        switch self { case .read: "envelope.open"; case .unread: "envelope.badge"; case .star: "star"; case .unstar: "star.fill"; case .archive: "archivebox"; case .trash: "trash"; case .inbox: "tray.and.arrow.down"; case .spam: "flame" }
    }
}
public struct NativeMailNotification: Codable, Equatable, Sendable {
    public let id: UInt64
    public let folder: UInt64
    public let sender: String
    public let subject: String
    public init(id: UInt64, folder: UInt64, sender: String, subject: String) { self.id = id; self.folder = folder; self.sender = sender; self.subject = subject }
    public func validate() throws {
        guard id > 0, folder > 0, sender.count <= 320, subject.count <= 998,
              !sender.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
              !subject.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { throw ProtonXError.invalidResponse }
    }
}
public struct NativeMailInlineImage: Codable, Equatable, Sendable {
    public static let maxBytes = 4 * 1024 * 1024
    public static let allowedMIMETypes: Set<String> = ["image/png", "image/jpeg", "image/gif", "image/webp", "image/avif", "image/heic"]
    public let mime: String
    public let data: String
    public init(mime: String, data: String) { self.mime = mime; self.data = data }
    public static func validCID(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 256 else { return false }
        let forbidden: Set<UInt8> = [0x3c, 0x3e, 0x22, 0x27, 0x5c, 0x3f, 0x23, 0x2f] // < > " ' \ ? # /
        guard value.utf8.allSatisfy({ $0 >= 0x21 && $0 <= 0x7e && !forbidden.contains($0) }) else { return false }
        guard let url = URL(string: "cid:" + value), url.scheme?.lowercased() == "cid" else { return false }
        return true
    }
    public func decoded() throws -> (Data, String) {
        let normalizedMIME = mime.lowercased()
        guard Self.allowedMIMETypes.contains(normalizedMIME), data.utf8.count <= ((Self.maxBytes + 2) / 3) * 4,
              let bytes = Data(base64Encoded: data), !bytes.isEmpty, bytes.count <= Self.maxBytes else {
            throw ProtonXError.invalidResponse
        }
        return (bytes, normalizedMIME)
    }
}
public struct NativeMailLabelOption: Codable, Identifiable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case selected, unselected, partial }
    public let id: UInt64
    public let name: String
    public let state: State
    public init(id: UInt64, name: String, state: State) { self.id = id; self.name = name; self.state = state }
}
public struct NativeMailResult: Codable, Sendable {
    public var inlineImage: NativeMailInlineImage?
    public var labels: [NativeMailLabelOption]?
    public var searchQuery: String?
    public var hasMore: Bool?
    public var contacts: [ContactEntry]?
    public var contactDetail: ContactDetail?
    public var handoff: AccountHandoff?
    public var phase: NativeMailPhase?
    public var folders: [NativeMailFolder]?
    public var folder: UInt64?
    public var messages: [NativeMailMessage]?
    public var loading: Bool?
    public var email: String?
    public var id: UInt64?
    public var body: String?
    public var sanitizedHTML: String?
    public var attachmentList: [NativeMailAttachment]?
    public var transfer: NativeMailTransfer?
    public var attachments: Int?
    public var draft: NativeMailDraft?
    public var token: UInt64?
    public var sendState: NativeMailSendState?
    public var closed: Bool?
    public var cacheFirst: Bool?
    public var fresh: Bool?
    public var refreshFailed: Bool?
    public var actions: [NativeMailAction]?
    public var queued: Bool?
    public var undoToken: UInt64?
    public var thread: NativeMailThread?
    public var conversationID: UInt64?
    public var notifications: [NativeMailNotification]?
    public var unreadCount: UInt64?
    public init(phase: NativeMailPhase? = nil, folders: [NativeMailFolder]? = nil, folder: UInt64? = nil, messages: [NativeMailMessage]? = nil, loading: Bool? = nil, email: String? = nil, id: UInt64? = nil, body: String? = nil, sanitizedHTML: String? = nil, attachments: Int? = nil, draft: NativeMailDraft? = nil, token: UInt64? = nil, sendState: NativeMailSendState? = nil, closed: Bool? = nil, cacheFirst: Bool? = nil, fresh: Bool? = nil, refreshFailed: Bool? = nil, actions: [NativeMailAction]? = nil, queued: Bool? = nil, undoToken: UInt64? = nil, thread: NativeMailThread? = nil, conversationID: UInt64? = nil, notifications: [NativeMailNotification]? = nil, unreadCount: UInt64? = nil, attachmentList: [NativeMailAttachment]? = nil, transfer: NativeMailTransfer? = nil, handoff: AccountHandoff? = nil, contacts: [ContactEntry]? = nil, contactDetail: ContactDetail? = nil, searchQuery: String? = nil, hasMore: Bool? = nil, inlineImage: NativeMailInlineImage? = nil, labels: [NativeMailLabelOption]? = nil) {
        self.inlineImage = inlineImage
        self.labels = labels
        self.searchQuery = searchQuery; self.hasMore = hasMore
        self.contacts = contacts; self.contactDetail = contactDetail
        self.handoff = handoff; self.phase = phase; self.folders = folders; self.folder = folder; self.messages = messages
        self.loading = loading; self.email = email; self.id = id; self.body = body; self.sanitizedHTML = sanitizedHTML; self.attachments = attachments
        self.draft = draft; self.token = token; self.sendState = sendState; self.closed = closed
        self.cacheFirst = cacheFirst; self.fresh = fresh; self.refreshFailed = refreshFailed
        self.actions = actions; self.queued = queued; self.undoToken = undoToken
        self.thread = thread; self.conversationID = conversationID
        self.notifications = notifications; self.unreadCount = unreadCount; self.attachmentList = attachmentList; self.transfer = transfer
    }
}
public enum NativeMailFailure: String, Codable, Error, LocalizedError, Sendable {
    case searchFailed = "search_failed"
    case contactsFailed = "contacts_failed", contactDetailFailed = "contact_detail_failed", contactsTooLarge = "contacts_too_large"
    case handoffUnavailable = "handoff_unavailable"
    case actionUnavailable = "action_unavailable", actionUncertain = "action_uncertain"
    case initializationFailed = "initialization_failed", invalidState = "invalid_state", invalidInput = "invalid_input"
    case incorrectCode = "incorrect_code", mailboxPasswordRejected = "mailbox_password_rejected"
    case signInRejected = "sign_in_rejected", signInFailed = "sign_in_failed", accountUnavailable = "account_unavailable"
    case verificationRequired = "verification_required", passwordChangeRequired = "password_change_required"
    case sessionFailed = "session_failed", sessionExpired = "session_expired", signOutFailed = "sign_out_failed"
    case invalidSelection = "invalid_selection", messageFailed = "message_failed", decryptionFailed = "decryption_failed"
    case messageTooLarge = "message_too_large", snapshotFailed = "snapshot_failed", pageLimit = "page_limit"
    case threadFailed = "thread_failed", threadTooLarge = "thread_too_large"
    case attachmentFailed = "attachment_failed", attachmentTooLarge = "attachment_too_large", attachmentTransferInvalid = "attachment_transfer_invalid", attachmentPending = "attachment_pending"
    case draftFailed = "draft_failed", draftUnsupported = "draft_unsupported", senderUnavailable = "sender_unavailable"
    case sendUncertain = "send_uncertain", sendRejected = "send_rejected"
    case storageUnavailable = "storage_unavailable", storageKeyMissing = "storage_key_missing", storageUpgradeRequired = "storage_upgrade_required"
    case storageMigrationPending = "storage_migration_pending", storageVersionUnsupported = "storage_version_unsupported"
    public var errorDescription: String? {
        switch self {
        case .searchFailed: "Mail search could not complete. Check your connection and try again."
        case .contactsFailed: "Contacts could not load from Mail’s address book. Retry after Mail has synced."
        case .contactDetailFailed: "This contact’s details could not be opened. Try again when connected."
        case .contactsTooLarge: "This address book exceeds the current Contacts window limit."
        case .handoffUnavailable: "Proton could not connect Calendar from this Mail session. Unlock your account again or retry from Mail."
        case .attachmentFailed: "The attachment operation could not be confirmed. Check the attachment list before trying again; your message text is retained."
        case .attachmentTooLarge: "ProtonX currently supports files up to 25 MB. Proton’s total-message and account limits also apply."
        case .attachmentTransferInvalid: "The attachment transfer expired or changed. Select the file again to restart."
        case .attachmentPending: "Wait for attachments to upload, or remove offline/failed attachments, before sending."
        case .threadFailed: "Could not load the conversation. You can still read this message or retry."
        case .threadTooLarge: "This conversation exceeds the current thread limit. Use Messages view to read individual messages."
        case .actionUnavailable: "That Mail action is no longer available. Refresh and try again."
        case .actionUncertain: "The Mail change could not be confirmed. It may still sync through Proton’s queue. Refresh before making another change; ProtonX will not repeat it automatically."
        case .storageMigrationPending: "Mail’s storage upgrade needs recovery before this profile can open. Your original files and staged upgrade have been retained."
        case .storageVersionUnsupported: "This Mail profile uses encrypted storage that this build cannot open. Use a compatible build; your saved files have been retained."
        case .storageUnavailable: "Mail’s local storage could not open safely. Your saved files have been retained. Close other ProtonX copies and check Keychain access."
        case .storageKeyMissing: "Mail’s storage key is missing from this Mac’s Keychain. Your saved files have been retained; a replacement key will not be created."
        case .storageUpgradeRequired: "This experimental build requires an encrypted Mail database. Existing storage has been retained. Continue using your current build until the storage upgrade is ready."
        case .draftFailed: "Your draft could not complete this operation. Your text is still in the composer."
        case .draftUnsupported: "This draft contains content this composer cannot safely edit. Use the official client."
        case .senderUnavailable: "That sending address is unavailable. Check your Gmail connection or select an enabled address."
        case .sendRejected: "Proton could not queue this message. Check your sender and recipients before trying again."
        case .sendUncertain: "Sending could not be confirmed. Check Sent and Drafts before sending again; ProtonX will not retry automatically."
        case .initializationFailed: "Mail could not open its secure local session. Check Keychain access and try again."
        case .incorrectCode: "That verification code was rejected. Try a fresh code."
        case .mailboxPasswordRejected: "Mail could not unlock your account keys with that mailbox password."
        case .signInRejected: "Proton could not complete sign-in. Check your credentials and try again."
        case .signInFailed: "Mail sign-in could not finish. Check your connection and try again."
        case .accountUnavailable: "This account cannot open Mail. Proton’s account and product limits still apply."
        case .verificationRequired: "Proton requires human verification. This native build cannot complete that challenge yet. Cancel and use the official client for now."
        case .passwordChangeRequired: "This account requires a password change. Complete it with Proton before signing in here."
        case .sessionExpired: "Your Mail session needs sign-in again."
        case .sessionFailed: "Mail could not restore its session. Try again or sign in again."
        case .signOutFailed: "Sign-out could not be confirmed. Your saved session has been retained; retry when connected."
        case .decryptionFailed: "Proton’s Mail core could not decrypt this message."
        case .messageTooLarge: "This message exceeds the reader’s current size limit."
        case .messageFailed: "The message could not load. Try selecting it again."
        case .snapshotFailed: "Your inbox could not refresh. Retry when connected."
        case .pageLimit: "This window has loaded 1,000 messages. Further paging will be available in a later update."
        case .invalidInput: "Check the information you entered and try again."
        case .invalidSelection, .invalidState: "Mail’s state changed. Unlock or refresh and try again."
        }
    }
}

public struct NativeMailCommand: Encodable, Sendable {
    public let method: String
    public var keywords: String?
    public var username: String?
    public var password: String?
    public var code: String?
    public var folder: UInt64?
    public var item: UInt64?
    public var more: Bool?
    public var mode: String?
    public var token: UInt64?
    public var content: NativeMailComposeContent?
    public var action: NativeMailAction?
    public var attachment: UInt64?
    public var transfer: UInt64?
    public var offset: Int?
    public var data: String?
    public var name: String?
    public var size: Int?
    public var conversation: UInt64?
    public var cid: String?
    public var target: UInt64?
    public var label: UInt64?
    public var apply: Bool?
    public init(_ method: String, username: String? = nil, password: String? = nil, code: String? = nil, folder: UInt64? = nil, item: UInt64? = nil, more: Bool? = nil, mode: String? = nil, token: UInt64? = nil, content: NativeMailComposeContent? = nil, action: NativeMailAction? = nil, conversation: UInt64? = nil, attachment: UInt64? = nil, transfer: UInt64? = nil, offset: Int? = nil, data: String? = nil, name: String? = nil, size: Int? = nil, keywords: String? = nil, cid: String? = nil, target: UInt64? = nil, label: UInt64? = nil, apply: Bool? = nil) {
        self.cid = cid
        self.target = target; self.label = label; self.apply = apply
        self.keywords = keywords
        self.method = method; self.username = username; self.password = password; self.code = code
        self.folder = folder; self.item = item; self.more = more
        self.mode = mode; self.token = token; self.content = content; self.action = action; self.conversation = conversation; self.attachment = attachment; self.transfer = transfer; self.offset = offset; self.data = data; self.name = name; self.size = size
    }
}
public protocol NativeMailRunning: Sendable {
    func request(_ command: NativeMailCommand) async throws -> NativeMailResult
    func cancelAll()
}

/// One private, serial helper connection per unlocked Mail window. No secret-bearing argv or logs.
public final class NativeMailProcess: NativeMailRunning, @unchecked Sendable {
    private struct Connection: Sendable { let process: Process; let input: FileHandle; let output: FileHandle }
    private let executable: URL
    private let directory: URL
    private let deadline: Duration
    private let lock = NSLock()
    private let gate = CommandGate()
    private var connection: Connection?
    private var generation: UInt64 = 0
    private var nextID: UInt64 = 0
    public init(executable: URL, directory: URL, deadline: Duration = .seconds(120)) { self.executable = executable; self.directory = directory; self.deadline = deadline }
    public func cancelAll() {
        let previous = lock.withLock { generation &+= 1; let old = connection; connection = nil; return old }
        if let previous { Self.stop(previous) }
    }
    private func cancelGeneration(_ captured: UInt64) {
        let previous = lock.withLock { () -> Connection? in
            guard generation == captured else { return nil }
            generation &+= 1; let old = connection; connection = nil; return old
        }
        if let previous { Self.stop(previous) }
    }
    deinit { cancelAll() }
    private static func stop(_ connection: Connection) {
        try? connection.input.close()
        if connection.process.isRunning {
            connection.process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                if connection.process.isRunning { kill(connection.process.processIdentifier, SIGKILL) }
            }
        }
    }
    private func connect(captured: UInt64) throws -> Connection {
        try lock.withLock {
            guard generation == captured else { throw CancellationError() }
            if let connection, connection.process.isRunning { return connection }
            guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw ProtonXError.helperMissing }
            let process = Process(), input = Pipe(), output = Pipe()
            try PrivatePipe.prepareWriting(input.fileHandleForWriting)
            process.executableURL = executable; process.arguments = []
            process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PROTONX_MAIL_DIR": directory.path]
            process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
            try process.run()
            let created = Connection(process: process, input: input.fileHandleForWriting, output: output.fileHandleForReading)
            connection = created
            return created
        }
    }
    public func request(_ command: NativeMailCommand) async throws -> NativeMailResult {
        let captured = lock.withLock { generation }
        await gate.acquire()
        do {
            try Task.checkCancellation()
            let channel = try connect(captured: captured)
            let id = lock.withLock { nextID &+= 1; return nextID }
            struct Packet: Encodable { let schema = 1; let id: UInt64; let command: NativeMailCommand }
            var data = try JSONEncoder().encode(Packet(id: id, command: command)); data.append(10)
            let packetData = data
            guard packetData.count <= 64 * 1024 else { throw ProtonXError.outputTooLarge }
            let watchdog = Task.detached { [deadline] in
                try? await Task.sleep(for: deadline)
                if !Task.isCancelled { Self.stop(channel) }
            }
            defer { watchdog.cancel() }
            let output: Data = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do { try channel.input.write(contentsOf: packetData); continuation.resume(returning: try Self.readLine(channel.output)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
            try Task.checkCancellation()
            guard lock.withLock({ generation == captured }) else { throw CancellationError() }
            let result = try Self.decode(output, expectedID: id)
            await gate.release()
            return result
        } catch {
            // A typed request failure leaves the SDK flow alive (e.g. retrying a TOTP).
            // A consumed response from a deselected item leaves framing intact.
            // An older failed request must not cancel a newly unlocked generation.
            if !(error is NativeMailFailure) && !(error is CancellationError) { cancelGeneration(captured) }
            await gate.release()
            throw error
        }
    }
    private static func readLine(_ handle: FileHandle) throws -> Data {
        var result = Data()
        while true {
            var bytes = [UInt8](repeating: 0, count: 32768)
            var count: Int
            repeat { count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count) } while count < 0 && errno == EINTR
            guard count > 0 else { throw ProtonXError.invalidResponse }
            result.append(contentsOf: bytes.prefix(count))
            guard result.count <= 8 * 1024 * 1024 else { throw ProtonXError.outputTooLarge }
            if let newline = result.firstIndex(of: 10) {
                guard newline == result.index(before: result.endIndex) else { throw ProtonXError.invalidResponse }
                return Data(result.prefix(upTo: newline))
            }
        }
    }
    public static func decode(_ data: Data, expectedID: UInt64) throws -> NativeMailResult {
        struct Reply: Decodable { let schema: Int; let id: UInt64; let result: NativeMailResult?; let failure: NativeMailFailure? }
        guard data.count <= 8 * 1024 * 1024 else { throw ProtonXError.outputTooLarge }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard reply.schema == 1, reply.id == expectedID, (reply.result == nil) != (reply.failure == nil) else { throw ProtonXError.invalidResponse }
        if let failure = reply.failure { throw failure }
        guard let result = reply.result, (result.messages?.count ?? 0) <= 1000, (result.folders?.count ?? 0) <= 1024, (result.body?.utf8.count ?? 0) <= 2 * 1024 * 1024, (result.sanitizedHTML?.utf8.count ?? 0) <= 2 * 1024 * 1024, result.sanitizedHTML == nil || result.body != nil else { throw ProtonXError.invalidResponse }
        guard result.fresh != true || (result.loading != true && result.refreshFailed != true) else { throw ProtonXError.invalidResponse }
        guard (result.actions?.count ?? 0) <= NativeMailAction.allCases.count, result.undoToken == nil || (result.queued == true && result.undoToken! > 0) else { throw ProtonXError.invalidResponse }
        if let query = result.searchQuery { guard MailSearchPolicy.valid(query), result.hasMore != nil, result.folder != nil else { throw ProtonXError.invalidResponse } }
        if let contacts = result.contacts { try ContactEntry.validate(contacts) }
        if let detail = result.contactDetail { guard detail.localID > 0 else { throw ProtonXError.invalidResponse }; try detail.validate(for: detail.localID) }
        if let handoff = result.handoff { try handoff.validate() }
        if let messages = result.messages { guard Set(messages.map(\.id)).count == messages.count else { throw ProtonXError.invalidResponse } }
        if let notifications = result.notifications {
            guard notifications.count <= 64, Set(notifications.map(\.id)).count == notifications.count, result.unreadCount != nil else { throw ProtonXError.invalidResponse }
            try notifications.forEach { try $0.validate() }
        }
        guard result.unreadCount == nil || result.unreadCount! <= UInt64(Int.max) else { throw ProtonXError.invalidResponse }
        if let thread = result.thread { try thread.validate() }
        if let conversation = result.conversationID {
            guard conversation > 0, result.id != nil, result.queued == true else { throw ProtonXError.invalidResponse }
        }
        if let attachments = result.attachmentList { try MailAttachmentPolicy.validateList(attachments) }
        if let transfer = result.transfer { try transfer.validate() }
        if let inlineImage = result.inlineImage { _ = try inlineImage.decoded() }
        if let labels = result.labels {
            guard labels.count <= 512, labels.allSatisfy({ $0.id > 0 && !$0.name.isEmpty }),
                  Set(labels.map(\.id)).count == labels.count else { throw ProtonXError.invalidResponse }
        }
        if let draft = result.draft {
            if let attachments = draft.attachmentList { try MailAttachmentPolicy.validateList(attachments) }
            guard draft.token > 0, draft.senders.count <= 256, Set(draft.senders).count == draft.senders.count,
                  draft.senders.contains(draft.sender), draft.quote.utf8.count <= 2 * 1024 * 1024,
                  draft.attachments >= 0 else { throw ProtonXError.invalidResponse }
            try draft.content.validate(senders: draft.senders, sending: false)
        }
        return result
    }
}
