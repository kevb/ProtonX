import SwiftUI
import ProtonXCore

struct MailWindow: View {
    @ObservedObject private var store: NativeMailStore
    @Environment(\.openWindow) private var openWindow
    var isActive: Bool
    var newAlias: () -> Void
    var lockMail: (() -> Void)?
    @State private var moreExpanded = false
    @State private var foldersExpanded = false
    @State private var labelsExpanded = false
    @State private var username = ""
    @State private var password = ""
    @State private var code = ""
    @State private var bridge = false
    @State private var confirmSignOut = false
    @State private var confirmStorageReset = false
    @State private var readerExpanded = false
    @State private var pendingTrash: NativeMailStore.ListActionIntent?
    @FocusState private var focus: String?
    init(store: NativeMailStore, isActive: Bool = true, newAlias: @escaping () -> Void = {}, lockMail: (() -> Void)? = nil) { self.store = store; self.isActive = isActive; self.newAlias = newAlias; self.lockMail = lockMail }
    var body: some View {
        Group {
            if store.phase == .open {
                let inlineCompose = store.draft != nil && !store.composerDetached
                ZStack {
                    workspace.opacity(inlineCompose ? 0 : 1).allowsHitTesting(!inlineCompose)
                        .disabled(inlineCompose).accessibilityElement(children: inlineCompose ? .ignore : .contain)
                        .accessibilityHidden(inlineCompose)
                    if let draft = store.draft, let editor = store.editorState, !store.composerDetached {
                        MailComposer(store: store, draft: draft, editor: editor)
                            .id(draft.token).frame(maxWidth: .infinity, maxHeight: .infinity).background(MailTheme.canvas)
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let editor = store.editorState, store.draft != nil && store.composerDetached {
                        HStack(spacing: 12) {
                            Image(systemName: "square.and.pencil").foregroundStyle(MailTheme.accent)
                            Text("Editing draft: \(editor.subject.isEmpty ? "New message" : editor.subject)")
                                .font(.callout).lineLimit(1)
                            Spacer()
                            Button("Show Composer") { openWindow(id: "mail-composer") }
                            Button("Dock") { store.composerDetached = false }.buttonStyle(.plain).foregroundStyle(MailTheme.accent)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(MailTheme.accent.opacity(0.1))
                        .accessibilityIdentifier("mailDetachedDraftBanner")
                    }
                }
            }
            else { authentication }
        }
        .background(MailTheme.collection)
        .preferredColorScheme(designAppearance)
        .disabled(!isActive)
        .frame(minWidth: 860, minHeight: 580)
        .safeAreaInset(edge: .bottom) {
            if let error = store.error {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.circle")
                    Text(error).font(.callout).textSelection(.enabled)
                    Spacer()
                    if store.storageUpgradeRequired {
                        Button("Reset Cache & Upgrade…") { confirmStorageReset = true }
                            .disabled(store.busy)
                            .accessibilityIdentifier("mailUpgradeEncryptedStorage")
                    }
                    if store.mustRefreshBeforeActions { Button("Refresh Mail") { store.refresh() }.disabled(store.busy) }
                    Button("Dismiss") { store.error = nil }
                }.padding(12).background(.orange.opacity(0.12))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if store.undoToken != nil {
                HStack {
                    Text(store.notice ?? "Mail change queued").font(.callout)
                    Spacer()
                    Button("Undo move") { store.undoMessageAction() }.disabled(!store.canUndoAction).accessibilityIdentifier("undoMailMove")
                }.padding(12).background(MailTheme.accent.opacity(0.12))
            }
        }
        .sheet(item: $store.attachmentPreview, onDismiss: { store.clearAttachmentPreview() }) { preview in
            MailAttachmentPreviewSheet(preview: preview) { store.clearAttachmentPreview() }
        }
        .sheet(isPresented: $bridge) { BridgeMailWindow().frame(width: 1050, height: 740) }
        .alert(pendingTrash?.title ?? "Move to Trash?", isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }), presenting: pendingTrash) { intent in
            Button("Cancel", role: .cancel) { pendingTrash = nil }
            Button(intent.actionTitle, role: .destructive) { store.actFromList(intent); pendingTrash = nil }
        } message: { intent in
            Text(intent.conversation == nil ? "“\(intent.subject)” will be moved to Trash. You can undo this move."
                 : "All messages in “\(intent.subject)”, including messages in other folders, will be moved to Trash. You can undo this move.")
        }
        .confirmationDialog("Sign out of ProtonX Mail?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { clearCredentials(); store.signOut() }
        } message: { Text("End this app’s Mail session and remove its local account data. Your messages remain with Proton.") }
        .alert("Reset local Mail cache and switch to encrypted storage?", isPresented: $confirmStorageReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Cache & Continue", role: .destructive) {
                clearCredentials()
                store.resetLocalStorageForEncryptedUpgrade()
            }
        } message: {
            Text("Your mail, folders, and synced drafts on Proton’s servers are not affected. Make sure you don’t have unsent offline drafts, then sign in once to re-sync Mail into SQLCipher-encrypted local storage.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .protonXNewMessage)) { _ in if isActive { store.compose() } }
        .onReceive(NotificationCenter.default.publisher(for: .protonXRefreshMail)) { _ in if isActive { store.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .protonXFocusMailSearch)) { _ in if isActive { focus = "search" } }
        .onReceive(NotificationCenter.default.publisher(for: .protonXLock)) { _ in clearCredentials(); bridge = false }
        .onAppear { focus = "username" }
        .onDisappear { clearCredentials() }
        .onChange(of: isActive) { _, active in
            if !active { clearCredentials(); focus = nil; pendingTrash = nil }
        }
        .onChange(of: store.phase) { _, phase in
            if phase != .welcome { password = "" }
            if phase != .open { readerExpanded = false; pendingTrash = nil }
            code = ""
            focus = phase == .totp || phase == .mailboxPassword ? "challenge" : "username"
        }
    }
    private var designAppearance: ColorScheme? {
        #if PROTONX_DESIGN_LIGHT
        if store.previewOnly { return .light }
        #endif
        return nil
    }
    private var authentication: some View {
        Group {
            if store.phase == .locked && !store.demo && !store.previewOnly {
                VStack(spacing: 0) {
                    LocalUnlockCard(product: "Mail", authentication: store.localAuthentication, isActive: isActive, busy: store.busy,
                                    unlock: { store.unlock(mode: $0) }, cancel: { store.lock(preserveBackgroundSync: store.lockedSyncEnabled) })
                    HStack(spacing: 20) {
                        Button("Explore demo inbox") { store.enterDemo() }
                        Button("Connect using Bridge…") { bridge = true }
                    }.font(.caption).buttonStyle(.plain).foregroundStyle(.secondary).disabled(store.busy)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { signInForm }
        }.background { RadialGradient(colors: [PassTheme.accent.opacity(0.06), .clear], center: .center, startRadius: 0, endRadius: 520) }
    }
    private var signInForm: some View {
        VStack(spacing: 22) {
            Image(systemName: store.phase == .locked ? "lock.shield" : "envelope.badge.shield.half.filled")
                .font(.system(size: 42, weight: .light)).foregroundStyle(PassTheme.accent).accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(title).font(.system(size: 28, weight: .semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let notice = store.notice {
                    Text(notice).font(.caption).foregroundStyle(MailTheme.accent).multilineTextAlignment(.center)
                }
            }
            if store.phase == .welcome || store.phase == .signingIn {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Proton email or username", text: $username).textContentType(.username).focused($focus, equals: "username")
                    Divider()
                    SecureField("Password", text: $password).textContentType(.password).focused($focus, equals: "password")
                        .onSubmit(signIn)
                }.padding(20).passSurface().textFieldStyle(.plain).disabled(store.busy || store.previewOnly)
                Button(action: signIn) { HStack { if store.busy { ProgressView().controlSize(.small) }; Text(store.busy ? "Signing in…" : "Sign In") }.frame(maxWidth: .infinity) }
                    .buttonStyle(PassPillStyle(primary: true)).disabled(store.busy || username.isEmpty || password.isEmpty || store.previewOnly)
                if !store.previewOnly { Button("Use a saved Mail session") { clearCredentials(); store.unlock() }.buttonStyle(.plain).foregroundStyle(PassTheme.accent) }
            } else if store.phase == .locked {
                Button { store.unlock() } label: { HStack { if store.busy { ProgressView().controlSize(.small) }; Text("Unlock Mail") }.frame(maxWidth: .infinity) }
                    .buttonStyle(PassPillStyle(primary: true)).disabled(store.busy)
            } else if store.phase == .totp || store.phase == .mailboxPassword {
                Group {
                    if store.phase == .mailboxPassword { SecureField("Mailbox password", text: $code) }
                    else { TextField("Verification code", text: $code).textContentType(.oneTimeCode) }
                }.textFieldStyle(.plain).padding(20).passSurface().focused($focus, equals: "challenge").onSubmit(submitChallenge)
                Button { submitChallenge() } label: { HStack { if store.busy { ProgressView().controlSize(.small) }; Text("Continue") }.frame(maxWidth: .infinity) }
                    .buttonStyle(PassPillStyle(primary: true)).disabled(store.busy || code.isEmpty)
            } else if store.phase == .securityKey {
                Text("This account requires a security key. Native security-key sign-in is not supported in this build yet.").font(.callout).foregroundStyle(.secondary)
            }
            if store.busy || store.phase == .totp || store.phase == .mailboxPassword || store.phase == .securityKey {
                Button("Cancel") { clearCredentials(); store.cancelSignIn() }
            }
            Divider()
            Button("Explore demo inbox") { clearCredentials(); store.enterDemo() }.buttonStyle(.plain).foregroundStyle(PassTheme.accent)
            if !store.previewOnly { Button("Connect using Bridge…") { clearCredentials(); bridge = true }.font(.caption).buttonStyle(.plain).foregroundStyle(.secondary) }
        }.frame(maxWidth: 380).padding(36).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var title: String {
        switch store.phase {
        case .locked: "Mail is locked"
        case .totp: "Verify your sign-in"
        case .mailboxPassword: "Unlock your mailbox"
        case .securityKey: "Security key required"
        default: "Your Mail, at home on Mac"
        }
    }
    private var subtitle: String {
        switch store.phase {
        case .locked: "Use Touch ID or your Mac password to reopen your saved Mail session."
        case .totp: "Enter the code from your authenticator."
        case .mailboxPassword: "Your account uses a second password to unlock its encryption keys."
        default: "Sign in with your Proton account, in a native Mac window."
        }
    }
    private var folderTitle: String { store.folders.first { $0.id == store.selectedFolder }?.name ?? "Mail" }
    private var workspace: some View {
        Group {
            if readerExpanded { messageReader }
            else { mailboxLayout }
        }
        .onChange(of: store.selectedItem) { _, selected in if selected == nil { readerExpanded = false } }
        .onChange(of: store.conversationView) { _, _ in store.reconcileSelection(); store.select() }

    }
    private var sidebarSections: MailSidebarSections { MailSidebarSections(store.folders) }
    private func revealSidebarSelection(_ selected: UInt64?) {
        if sidebarSections.folders.contains(where: { $0.id == selected }) { foldersExpanded = true }
        if sidebarSections.more.contains(where: { $0.id == selected }) { moreExpanded = true }
        if sidebarSections.labels.contains(where: { $0.id == selected }) { labelsExpanded = true }
    }
    private func sidebarRow(_ folder: NativeMailFolder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: folder.isLabel == true ? "tag" : folder.isCustom == true ? "folder" : MailTheme.symbol(for: folder.name)).font(.system(size: 17)).frame(width: 22)
            Text(folder.name).font(.system(size: 14, weight: store.selectedFolder == folder.id ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: 4)
            if folder.count > 0 {
                Text(folder.count.formatted()).font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(MailTheme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
            }
        }.padding(.vertical, 8).tag(folder.id)
    }
    private var mailboxLayout: some View {
        NavigationSplitView {
            List(selection: $store.selectedFolder) {
                ForEach(sidebarSections.primary) { folder in sidebarRow(folder) }
                if !sidebarSections.more.isEmpty {
                    DisclosureGroup(isExpanded: $moreExpanded) {
                        ForEach(sidebarSections.more) { folder in sidebarRow(folder) }
                    } label: { Text("More").foregroundStyle(.secondary).padding(.vertical, 7) }
                    .accessibilityIdentifier("mailMore")
                }
                DisclosureGroup(isExpanded: $foldersExpanded) {
                    if sidebarSections.folders.isEmpty { Text("No folders yet").font(.caption).foregroundStyle(.secondary).padding(.vertical, 8) }
                    ForEach(sidebarSections.folders) { folder in sidebarRow(folder) }
                } label: { Text("Folders").foregroundStyle(.secondary).padding(.vertical, 7) }
                .padding(.top, 16).accessibilityIdentifier("mailFolders")
                DisclosureGroup(isExpanded: $labelsExpanded) {
                    if sidebarSections.labels.isEmpty { Text("No labels yet").font(.caption).foregroundStyle(.secondary).padding(.vertical, 8) }
                    ForEach(sidebarSections.labels) { label in sidebarRow(label) }
                } label: { Text("Labels").foregroundStyle(.secondary).padding(.vertical, 7) }
                .accessibilityIdentifier("mailLabels")
            }.disabled(store.busy).listStyle(.sidebar).scrollContentBackground(.hidden).background(MailTheme.sidebar)
                .navigationSplitViewColumnWidth(min: 190, ideal: 225, max: 290)
                .onChange(of: store.selectedFolder) { _, selected in revealSidebarSelection(selected); store.changeFolder() }
                .onAppear { revealSidebarSelection(store.selectedFolder) }
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 10) {
                            Image(systemName: "envelope.fill").foregroundStyle(MailTheme.accent).font(.title3)
                            Text("ProtonX Mail").font(.system(size: 16, weight: .semibold))
                        }
                        Button { store.compose() } label: { Text("New message").frame(maxWidth: .infinity) }
                            .buttonStyle(MailActionStyle(primary: true)).disabled(store.busy || store.draft != nil)
                        Button(action: newAlias) { Label("New alias…", systemImage: "at.badge.plus").frame(maxWidth: .infinity, alignment: .leading) }
                            .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(MailTheme.accent)
                            .padding(.horizontal, 10).accessibilityIdentifier("mailNewAlias")
                    }.padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 16).background(MailTheme.sidebar)
                }
                .safeAreaInset(edge: .bottom) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let notice = store.notice { Text(notice).font(.caption).foregroundStyle(MailTheme.accent) }
                        Divider()
                        HStack(spacing: 10) {
                            MailSenderAvatar(name: store.email)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(store.demo ? "Demo account" : "Mail account").font(.system(size: 12, weight: .medium))
                                Text(store.email).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        if store.demo { Label("Synthetic preview", systemImage: "testtube.2").font(.caption).foregroundStyle(.secondary) }
                        HStack {
                            Button("Lock", systemImage: "lock") {
                                if let lockMail { lockMail() } else { store.lock(preserveBackgroundSync: store.lockedSyncEnabled) }
                            }
                            Spacer()
                            if !store.demo { Button("Sign Out…") { confirmSignOut = true }.disabled(store.busy) }
                        }.font(.callout)
                    }.buttonStyle(.plain).padding(18).frame(maxWidth: .infinity, alignment: .leading).background(MailTheme.sidebar)
                }
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search mail", text: $store.query).textFieldStyle(.plain).font(.system(size: 14))
                        .focused($focus, equals: "search").accessibilityIdentifier("mailSearch").onSubmit { store.searchAllMail() }.disabled(store.busy && store.searchQuery != nil)
                    if !store.query.isEmpty {
                        Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).accessibilityLabel("Clear mail search").disabled(store.busy && store.searchQuery != nil)
                    }
                }.padding(12).background(MailTheme.canvas, in: RoundedRectangle(cornerRadius: 10)).padding(16)
                if !store.query.isEmpty {
                    HStack {
                        Text(store.searchQuery == nil ? "Filtering this page" : "All-mail search · subjects and participants").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(store.searchQuery == nil ? "Search all mail" : "Search again") { store.searchAllMail() }
                            .disabled(store.busy || !MailSearchPolicy.valid(store.query.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }.padding(.horizontal, 18).padding(.bottom, 12)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(store.searchQuery == nil ? folderTitle : "Search results").font(.system(size: 20, weight: .semibold))
                        Spacer()
                        Text("\(store.visibleConversations.count) loaded").font(.caption).foregroundStyle(.secondary)
                    }
                    if !store.demo && store.searchQuery == nil {
                        HStack(spacing: 8) {
                            SyncStatusIndicator(
                                isSyncing: store.isSyncing,
                                syncingLabel: store.syncingStatusLabel,
                                lastSynced: store.lastSynced,
                                warning: store.syncWarning ?? (store.cacheRefreshFailed ? "Offline · showing saved mail" : nil),
                                savedOnly: store.showingSavedContent
                            )
                            if !store.isSyncing && (store.syncWarning != nil || store.cacheRefreshFailed) {
                                Button("Retry") { store.refresh() }
                                    .buttonStyle(.plain).font(.caption).foregroundStyle(MailTheme.accent)
                            }
                            Spacer()
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 12)
                Divider()
                List(selection: $store.selectedItem) {
                    ForEach(store.visibleConversations) { conversation in
                        let message = conversation.representative
                        HStack(alignment: .top, spacing: 11) {
                            MailSenderAvatar(name: message.senderName.isEmpty ? message.sender : message.senderName)
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(message.senderName.isEmpty ? message.sender : message.senderName)
                                        .font(.system(size: 13, weight: conversation.unread ? .semibold : .regular)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if message.date > 0 {
                                        Text(Date(timeIntervalSince1970: Double(message.date)), format: .dateTime.month(.abbreviated).day())
                                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                                    }
                                }
                                Text(message.subject.isEmpty ? "(No subject)" : message.subject)
                                    .font(.system(size: 13, weight: conversation.unread ? .medium : .regular)).lineLimit(2)
                                HStack(spacing: 6) {
                                    if conversation.unread { Circle().fill(MailTheme.accent).frame(width: 6, height: 6); Text("Unread") }
                                    if conversation.starred { Image(systemName: "star.fill").foregroundStyle(.orange) }
                                    if message.attachments > 0 { Image(systemName: "paperclip"); Text("\(message.attachments)") }
                                    if conversation.messages.count > 1 { Text("\(conversation.messages.count) messages").help("Messages loaded in this folder; open the conversation for other messages") }
                                }.font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 11).tag(conversation.selectionID(store.selectedItem))
                            .contextMenu {
                                let item = conversation.selectionID(store.selectedItem)
                                let actions = store.listActions(for: item)
                                ForEach(actions.filter { ![.read, .unread, .star, .unstar].contains($0) }, id: \.self) { action in
                                    contextAction(action, item: item)
                                }
                                Divider()
                                ForEach(actions.filter { [.read, .unread, .star, .unstar].contains($0) }, id: \.self) { action in
                                    contextAction(action, item: item)
                                }
                                if !store.customFolders.isEmpty {
                                    Divider()
                                    Menu("Move to Folder", systemImage: "folder") {
                                        ForEach(store.customFolders) { folder in
                                            Button(folder.name, systemImage: "folder") {
                                                store.moveListItem(item, toFolder: folder)
                                            }.disabled(!store.canOrganizeListItems)
                                        }
                                    }
                                }
                                if !store.customLabels.isEmpty {
                                    Menu("Labels", systemImage: "tag") {
                                        ForEach(store.customLabels) { label in
                                            Button("Apply \(label.name)", systemImage: "plus.circle") {
                                                store.toggleListItemLabel(item, label: label, apply: true)
                                            }.disabled(!store.canOrganizeListItems)
                                        }
                                        Divider()
                                        ForEach(store.customLabels) { label in
                                            Button("Remove \(label.name)", systemImage: "minus.circle") {
                                                store.toggleListItemLabel(item, label: label, apply: false)
                                            }.disabled(!store.canOrganizeListItems)
                                        }
                                    }
                                }
                            }
                    }
                }.listStyle(.plain).scrollContentBackground(.hidden)
                    .onDeleteCommand { if isActive { pendingTrash = store.trashIntent(for: store.selectedItem) } }
                    .overlay {
                        if store.visibleConversations.isEmpty {
                            if store.isLoadingList {
                                ProgressView("Loading your mailbox…").frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if store.initialListFailed {
                                ContentUnavailableView {
                                    Label("Could not load this folder", systemImage: "exclamationmark.circle")
                                } description: { Text("Try refreshing when your connection is available.") }
                                actions: { Button("Retry") { store.refresh() } }
                            } else {
                                ContentUnavailableView(store.query.isEmpty ? "No messages here" : "No matching messages", systemImage: "tray", description: Text(store.searchQuery != nil ? "Try different subject or sender terms. Body and attachment contents are not searched." : "Choose another folder, or use Search all mail to find older messages."))
                            }
                        }
                    }
                Divider()
                HStack {
                    if store.isSyncing { ProgressView().controlSize(.small); Text(store.syncingStatusLabel) }
                    else if store.showingSavedContent { Label(store.cacheRefreshFailed ? "Saved content · refresh unavailable" : "Saved on this Mac", systemImage: "internaldrive") }
                    else { Text("\(store.messages.count) messages loaded") }
                    Spacer()
                    if !store.demo && !store.messages.isEmpty && (store.searchQuery == nil || store.searchHasMore) { Button("Load more") { store.refresh(more: true) }.disabled(store.busy || store.messages.count >= 1000) }
                }.font(.caption).foregroundStyle(.secondary).padding(12)
            }.frame(minWidth: 300).background(MailTheme.collection)
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 460)
                .onChange(of: store.query) { _, _ in store.searchTextChanged() }
                .onChange(of: store.selectedItem) { _, _ in store.select() }
        } detail: { messageReader }
    }
    private func mailAction(_ action: NativeMailAction) -> some View {
        Button { store.actOnMessage(action) } label: { Image(systemName: action.symbol) }
            .buttonStyle(MailActionStyle())
            .help(action.title).accessibilityLabel(action.title)
            .accessibilityIdentifier("mailAction." + action.rawValue)
            .disabled(!store.canPerform(action))
    }
    private func organizationActions(_ message: NativeMailMessage) -> some View {
        HStack(spacing: 8) {
            mailAction(store.messageActions.contains(.read) ? .read : .unread).keyboardShortcut("u", modifiers: [.command, .shift])
            if store.messageActions.contains(.unstar) || store.messageActions.contains(.star) {
                mailAction(store.messageActions.contains(.unstar) ? .unstar : .star)
                    .foregroundStyle(store.messageActions.contains(.unstar) ? .orange : .primary)
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
            mailAction(.archive).keyboardShortcut("e", modifiers: [.command])
            if store.messageActions.contains(.inbox) { mailAction(.inbox) }
            mailAction(.trash)
            if store.messageActions.contains(.spam) { mailAction(.spam) }
            if !store.customFolders.isEmpty {
                Menu {
                    ForEach(store.customFolders) { folder in
                        Button(folder.name, systemImage: "folder") {
                            store.moveSelectedMessage(toFolder: folder)
                        }
                    }
                } label: {
                    Image(systemName: "folder")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 28, height: 24)
                .help("Move to custom folder")
                .accessibilityLabel("Move to folder")
                .accessibilityIdentifier("mailMoveToFolder")
                .disabled(!store.canOrganizeSelectedMessage)
            }
            if !store.messageLabels.isEmpty {
                Menu {
                    ForEach(store.messageLabels) { label in
                        Button {
                            store.toggleSelectedMessageLabel(label)
                        } label: {
                            HStack {
                                Text(label.name)
                                if label.state == .selected { Image(systemName: "checkmark") }
                                else if label.state == .partial { Image(systemName: "minus") }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "tag")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 28, height: 24)
                .help("Apply or remove labels")
                .accessibilityLabel("Labels")
                .accessibilityIdentifier("mailMessageLabels")
                .disabled(!store.canOrganizeSelectedMessage)
            }
        }.fixedSize()
    }
    private func contextAction(_ action: NativeMailAction, item: UInt64) -> some View {
        let intent = store.listActionIntent(for: item, action: action)
        let fromSpam = store.folders.first(where: { $0.id == store.selectedFolder })?.kind == .spam
        return Button((intent?.actionTitle ?? action.title) + (action == .inbox && fromSpam ? " (not spam)" : ""), systemImage: action.symbol) {
            if let current = store.listActionIntent(for: item, action: action) { store.actFromList(current) }
        }.disabled(intent == nil)
    }
    private func replyActions(_ message: NativeMailMessage) -> some View {
        HStack(spacing: 8) {
            if message.isDraft == true && message.isScheduled != true {
                Button("Edit draft", systemImage: "pencil") { store.compose("open") }.buttonStyle(MailActionStyle())
            } else {
                if message.canReply != false {
                    Button("Reply", systemImage: "arrowshape.turn.up.left") { store.compose("reply") }.buttonStyle(MailActionStyle())
                    Button("Reply all", systemImage: "arrowshape.turn.up.left.2") { store.compose("reply_all") }.buttonStyle(MailActionStyle())
                }
                if message.isDraft != true {
                    Button("Forward", systemImage: "arrowshape.turn.up.right") { store.compose("forward") }
                        .buttonStyle(MailActionStyle())
                        .accessibilityIdentifier("mailForward")
                }
            }
        }.fixedSize().disabled(store.busy || store.threadLoading || store.body == nil || store.draft != nil)
    }
    @ViewBuilder private var messageReader: some View {
        if let message = store.selectedAnchor {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .top) {
                        Text(message.subject.isEmpty ? "(No subject)" : message.subject).font(.system(size: 25, weight: .semibold))
                        Spacer(minLength: 12)
                        MailReaderControl(symbol: readerExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                          title: readerExpanded ? "Show mailbox" : "Expand message",
                                          identifier: "mailReaderWidth") { readerExpanded.toggle() }
                    }
                    if store.threadLoading { ProgressView("Loading conversation…").controlSize(.small) }
                    if let issue = store.threadError {
                        HStack(alignment: .top) {
                            Image(systemName: "exclamationmark.circle")
                            Text(issue).font(.callout)
                            Spacer()
                            Button("Retry") { store.select(preferred: store.expandedThreadItem, preservingContent: true) }
                            Button("Messages view") { store.conversationView = false }
                        }.padding(14).background(MailTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let thread = store.thread {
                        Text(thread.messages.count == 1 ? "Conversation · 1 message" : "Conversation · \(thread.messages.count) messages").font(.callout).foregroundStyle(.secondary)
                        ForEach(thread.messages) { member in
                            if store.expandedThreadItem == member.id { messageCard(member, collapsible: true) }
                            else { collapsedMessage(member) }
                        }
                    } else { messageCard(message, collapsible: false) }
                }.padding(26).frame(maxWidth: 940, alignment: .leading).frame(maxWidth: .infinity)
            }.background(MailTheme.canvas)
        } else {
            ContentUnavailableView("Choose a message", systemImage: "envelope", description: Text("Read your mail in its own Mac window."))
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(MailTheme.canvas)
        }
    }
    private func messageCard(_ message: NativeMailMessage, collapsible: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("From").foregroundStyle(.secondary).frame(width: 38, alignment: .leading)
                        Text(message.senderName.isEmpty ? message.sender : message.senderName).fontWeight(.medium).textSelection(.enabled)
                        Spacer(minLength: 0)
                        if collapsible {
                            MailReaderControl(symbol: "chevron.up", title: "Collapse message", identifier: "mailThreadCollapse.\(message.id)") {
                                store.expandThreadMessage(message.id)
                            }
                        }
                    }
                    if !message.senderName.isEmpty { Text(message.sender).font(.caption).foregroundStyle(MailTheme.accent).padding(.leading, 50).textSelection(.enabled) }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("To").foregroundStyle(.secondary).frame(width: 38, alignment: .leading)
                        Text(message.recipient).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if message.date > 0 { Text(Date(timeIntervalSince1970: Double(message.date)), format: .dateTime).font(.caption).foregroundStyle(.secondary).padding(.leading, 50) }
                }.font(.system(size: 13))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { organizationActions(message); Spacer(minLength: 8); replyActions(message) }
                    VStack(alignment: .leading, spacing: 12) { organizationActions(message); replyActions(message) }
                }
            }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            if let body = store.body {
                MailMessageContent(
                    text: body,
                    sanitizedHTML: store.sanitizedHTML,
                    isActive: isActive && store.draft == nil,
                    loadInlineImage: inlineImageLoader(for: message.id)
                ).id(message.id)
            }
            else if store.error != nil { Button("Retry loading message") { store.select(preferred: message.id) }.padding(28).frame(maxWidth: .infinity) }
            else { ProgressView("Decrypting message…").padding(28).frame(maxWidth: .infinity) }
            if message.attachments > 0 {
                Divider()
                MailAttachmentsView(store: store)

            }
        }.background(MailTheme.canvas).clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(MailTheme.border, lineWidth: 1).allowsHitTesting(false) }
    }
    private func collapsedMessage(_ message: NativeMailMessage) -> some View {
        Button { store.expandThreadMessage(message.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                MailSenderAvatar(name: message.senderName.isEmpty ? message.sender : message.senderName)
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(message.senderName.isEmpty ? message.sender : message.senderName).fontWeight(message.unread ? .semibold : .medium)
                        Spacer()
                        if message.unread { Circle().fill(MailTheme.accent).frame(width: 6, height: 6) }
                        if message.attachments > 0 { Image(systemName: "paperclip"); Text("\(message.attachments)") }
                    }
                    Text(message.subject.isEmpty ? "(No subject)" : message.subject).foregroundStyle(.secondary).lineLimit(1)
                    HStack {
                        Text("To \(message.recipient)").lineLimit(1)
                        Spacer()
                        if message.date > 0 { Text(Date(timeIntervalSince1970: Double(message.date)), format: .dateTime.month(.abbreviated).day().hour().minute()) }
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down").foregroundStyle(.secondary)
            }.font(.callout).padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .background(MailTheme.collection, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(MailTheme.border, lineWidth: 1).allowsHitTesting(false) }
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).disabled(store.threadLoading)
            .accessibilityLabel("Open message from " + (message.senderName.isEmpty ? message.sender : message.senderName))
            .accessibilityIdentifier("mailThreadMessage.\(message.id)")
    }
    private func inlineImageLoader(for item: UInt64) -> MailRemoteImages.InlineLoader? {
        guard store.phase == .open, !store.demo else { return nil }
        let store = self.store
        return { @MainActor @Sendable cid in
            try await store.loadInlineImage(item: item, cid: cid)
        }
    }
    private func signIn() { let supplied = password; password = ""; store.signIn(username: username, password: supplied) }
    private func submitChallenge() { let supplied = code; code = ""; store.submitChallenge(supplied) }
    private func clearCredentials() { password = ""; code = "" }
}
