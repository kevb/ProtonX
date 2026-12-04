import SwiftUI
import ProtonXCore

/// A native text editor; Proton's core owns the quote, signatures and envelope.
struct MailComposer: View {
    @ObservedObject var store: NativeMailStore
    let initial: NativeMailDraft
    @ObservedObject var editor: MailEditorState
    var isDetached: Bool = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var contactPickerField: String?
    @State private var confirmDiscard = false
    @State private var confirmSend = false
    @State private var confirmClosePending = false
    @FocusState private var focus: String?
    init(store: NativeMailStore, draft: NativeMailDraft, editor: MailEditorState, isDetached: Bool = false) {
        self.store = store; initial = draft; self.editor = editor; self.isDetached = isDetached
    }
    private var current: NativeMailDraft { store.draft ?? initial }
    private var content: NativeMailComposeContent { editor.content }
    private var editable: Bool { current.state == .editing && !store.busy && !store.attachmentBusy && !store.attachmentNeedsRefresh }
    private var valid: Bool { (current.attachmentList ?? []).allSatisfy { $0.state == .uploaded } && (try? content.validate(senders: current.senders, sending: true)) != nil }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "square.and.pencil").foregroundStyle(MailTheme.accent)
                Text(editor.subject.isEmpty ? "New message" : editor.subject).font(.headline).lineLimit(1)
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
                Button {
                    if isDetached {
                        store.composerDetached = false
                        dismissWindow(id: "mail-composer")
                    } else {
                        store.composerDetached = true
                        openWindow(id: "mail-composer")
                    }
                } label: {
                    Image(systemName: isDetached ? "arrow.down.right.and.arrow.up.left" : "uiwindow.split.2x1")
                }
                .buttonStyle(.plain)
                .help(isDetached ? "Dock composer back into Mail" : "Pop out composer into a separate window")
                .accessibilityLabel(isDetached ? "Dock composer" : "Pop out composer")
                .accessibilityIdentifier("mailComposerDetach")
                if current.state == .editing {
                    Button("Save & Close") { store.saveDraft(content, close: true) }.disabled(!editable)
                } else {
                    Button("Close") { confirmClosePending = true }.disabled(store.busy)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(MailTheme.sidebar, ignoresSafeAreaEdges: [])
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("From").foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
                        Picker("Sending address", selection: $editor.sender) {
                            ForEach(current.senders, id: \.self) { address in Text(address).tag(address) }
                        }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                        if editor.sender.lowercased().hasSuffix("@gmail.com") { Text("Connected Gmail").font(.caption).foregroundStyle(.secondary) }
                    }.padding(.vertical, 12).disabled(!editable)
                    Divider()
                    HStack(alignment: .top) {
                        recipientField("To", text: $editor.to, otherFields: [editor.cc, editor.bcc], focus: "to")
                        Button(editor.expandedRecipients ? "Hide Cc/Bcc" : "Cc/Bcc") { editor.expandedRecipients.toggle() }
                            .buttonStyle(.plain).foregroundStyle(MailTheme.accent).padding(.top, 15)
                    }
                    Divider()
                    if editor.expandedRecipients {
                        recipientField("Cc", text: $editor.cc, otherFields: [editor.to, editor.bcc], focus: "cc"); Divider()
                        recipientField("Bcc", text: $editor.bcc, otherFields: [editor.to, editor.cc], focus: "bcc"); Divider()
                    }
                    HStack {
                        Text("Subject").foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
                        TextField("Subject", text: $editor.subject).textFieldStyle(.plain).focused($focus, equals: "subject")
                    }.padding(.vertical, 15).disabled(!editable)
                    Divider()
                    if current.warning != nil {
                        Label("The original receiving address is unavailable. This reply will use the From address shown above.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange).padding(.vertical, 14)
                    }
                    TextEditor(text: $editor.text).font(.body).scrollContentBackground(.hidden)
                        .background(MailComposerScrollHandoff().allowsHitTesting(false))
                        .foregroundStyle(MailTheme.ink).padding(12).background(MailTheme.paper, in: RoundedRectangle(cornerRadius: 8))
                        .environment(\.colorScheme, .light)
                        .frame(minHeight: 230).focused($focus, equals: "body").padding(.top, 16)
                        .accessibilityLabel("Message body").disabled(!editable)
                    if !current.quote.isEmpty {
                        DisclosureGroup("Signature & quoted message") {
                            Text(current.quote).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
                        }.padding(.vertical, 14)
                    }
                    MailAttachmentsView(store: store, composing: true).padding(.vertical, 12)

                }
                .padding(.horizontal, 24)
                .frame(maxWidth: isDetached ? .infinity : 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }.accessibilityIdentifier("mailComposerScroll").background(MailTheme.canvas, ignoresSafeAreaEdges: [])
            if let error = store.error {
                Text(error).font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 10)
            }
            Divider()
            HStack(spacing: 14) {
                Button { confirmDiscard = true } label: { Image(systemName: "trash").accessibilityLabel("Discard draft") }.buttonStyle(.plain).disabled(!editable)
                Button("Save Draft") { store.saveDraft(content) }.buttonStyle(.plain).disabled(!editable)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.composeStatus ?? "Unsaved edits · plain text editor").font(.caption).foregroundStyle(.secondary)
                    if current.state == .unknown || current.state == .failed { Button("Check send status") { store.checkSendStatus() }.font(.caption).disabled(store.busy) }
                }
                Spacer()
                Button { confirmSend = true } label: { Label("Send", systemImage: "paperplane.fill") }
                    .buttonStyle(MailActionStyle(primary: true)).disabled(!editable || !valid).keyboardShortcut(.return, modifiers: [.command])
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(MailTheme.collection, ignoresSafeAreaEdges: [])
        }.frame(minWidth: 580, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
        .onAppear {
            focus = editor.to.isEmpty ? "to" : "body"
            if !store.contactsLoaded && !store.contactsBusy && store.phase == .open {
                store.loadContacts(refreshDetails: false)
            }
        }
        .onChange(of: content) { _, _ in store.markDraftEdited() }
        .confirmationDialog("Close this composer?", isPresented: $confirmClosePending) {
            Button("Close & Check Sent") { store.closePendingDraft() }
        } message: { Text("Closing does not cancel delivery. Check Sent and Drafts before trying to send this message again.") }
        .confirmationDialog("Discard this draft?", isPresented: $confirmDiscard) {
            Button("Discard Draft", role: .destructive) { store.discardDraft() }
        } message: { Text("Remove this draft from Proton. Your unsaved text will be lost.") }
        .confirmationDialog("Send from \(editor.sender)?", isPresented: $confirmSend) {
            Button("Send Message") { store.sendDraft(content) }
        } message: {
            Text("To: \(editor.to)\(editor.cc.isEmpty ? "" : "\nCc: " + editor.cc)\(editor.bcc.isEmpty ? "" : "\nBcc: " + editor.bcc)\(editor.subject.isEmpty ? "\nThis message has no subject." : "")")
        }
    }
    private func recipientField(_ title: String, text: Binding<String>, otherFields: [String], focus key: String) -> some View {
        MailRecipientField(
            title: title,
            fieldKey: key,
            store: store,
            draftToken: initial.token,
            text: text,
            otherFields: otherFields,
            editable: editable,
            focus: $focus,
            pickerField: $contactPickerField
        )
    }
}
