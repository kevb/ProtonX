# Security

ProtonX 0.1 is an unaudited developer alpha. Report suspected vulnerabilities
privately through the repository's GitHub security advisory mechanism; do not
include passwords, tokens, real message bodies or vault exports in public issues.

## Boundaries

- Proton's existing Rust library handles Pass authentication, encryption, encrypted
  session storage, encrypted local database and server sync. ProtonX adds UI and
  IPC; this entire app has not inherited any upstream audit certification.
- The helper uses a dedicated profile under
  `~/Library/Application Support/ProtonX/Pass/.session` and a Keychain service
  `org.kevb.ProtonX.Pass`. It cannot silently reuse the official CLI's legacy key.
- Mail's Bridge configuration is in the local Keychain service
  `org.kevb.ProtonX.Mail`, account `bridge`. It is not iCloud-synchronized. The
  preference `mailConnected` is a Boolean only.
- Native Mail uses Proton's pinned Rust Mail SDK in a separate helper, profile
  `~/Library/Application Support/ProtonX/Mail`, and Keychain service
  `org.kevb.ProtonX.Mail.Native`. Packaged Mail helper builds now enable
  `secure-storage` by default (`scripts/build-mail-helper.sh`), keying every SDK
  SQLite connection with SQLCipher using a separate 256-bit key in local Keychain
  service `org.kevb.ProtonX.Mail.Storage` (`database-v1`) and storing cached
  attachments/embedded MIME payloads in atomic SQLCipher blob containers
  (`content.pxb`, generic filenames, decrypted in memory). Fresh encrypted
  profiles stamp `.storage-format` (`protonx-mail-sqlcipher-v1`) so legacy
  unencrypted helpers fail closed. Startup preflight holds `.storage.lock`,
  refuses symlinks and legacy plaintext profiles (`storage_upgrade_required`)
  before Keychain/SDK access, and verifies each database header with the SQLCipher
  key in O(1); attachment containers are verified on read. Existing plaintext
  profiles are never silently rewritten: Mail offers an explicit, confirmed
  **Reset Cache & Upgrade…** action that removes only Mail's local cache entries
  (refusing symlinks) so a fresh sign-in re-syncs from Proton into encrypted
  storage. Note that removing local files on APFS/SSD or existing backups does not
  guarantee forensic erasure of historical blocks. See docs/LOCAL_STORAGE.md.
  It never reuses Pass or Bridge credentials. `nativeMailConnected`
  is an untrusted Boolean hint; reopening requires local unlock and SDK restore.
  Native credentials/challenges travel on private stdin. Human verification and
  FIDO-only challenges fail explicitly; no product limit or challenge is bypassed.
  Lock clears all visible Mail contents, cancels queued UI requests, and invalidates
  UI/selection/contact/attachment epochs. When background sync while locked is enabled
  (default), the Mail helper may stay running behind the Touch ID/password UI gate
  using only `restore`, `notifications_start` and `notifications_poll` so Proton's SDK
  event loop keeps the local mailbox synced and delivers anonymous alerts while Mail
  remains locked; polling pauses during system sleep and screen lock and resumes on wake.
  In this mode, Mail also retains its loaded folder/message list metadata privately in
  process memory (unmounted from SwiftUI) so unlocking displays the inbox immediately
  before refreshing in the background, while still clearing decrypted message bodies,
  ephemeral `WKWebView` instances, attachment previews, contact details and active
  composers on lock. Viewing any Mail content still requires macOS local authentication.
  Disabling locked background sync, signing out, session expiry, or quitting ProtonX
  clears all retained state, terminates the helper, and clears alerts and the Dock badge.
  Lock is not remote logout; sign-out uses the SDK's account logout.
- Main Proton passwords travel through a private pipe and are not stored in UI
  preferences, argument lists, credential environment variables or logs. Decrypted
  Pass item data lives in app memory while open; Mail's core also persists decoded
  message bodies as described above. Swift strings/copies
  cannot offer reliable zeroization; clearing UI references is not a memory scrub.
- Primary sign-in displays Proton's account page in macOS authentication services
  with an ephemeral browser session. The fork URL contains a one-use code/key;
  it travels only through private IPC, remains in memory and is never logged or
  passed in argv. Only the production Proton account destination is allowed.
  The existing SDK polls and decrypts the handoff. The system authentication UI
  has its own browser process; ProtonX does not embed a persistent web product UI.
- Desktop mode exposes only native UI commands; it rejects CLI automation,
  agents, PATs, bulk secret export, process injection and permanent deletion.
- Local unlock embeds Apple’s `LAAuthenticationView` with a per-product
  `LAContext.deviceOwnerAuthenticationWithBiometrics` for Touch ID. One automatic
  attempt requires a visible locked product, its attached native view and an active
  key window. Hidden products retain only an empty native host. Each window has
  at most one attached `LAAuthenticationView`; changing products or contexts
  synchronously detaches the previous control before attaching its replacement.
  Native view ownership is weak and separate from per-product authentication and
  restore epochs. Queued focus callbacks use only the currently attached context.
  No biometric data is available to ProtonX. Password fallback uses a
  separate context and the standard `deviceOwnerAuthentication` dialog. User
  cancellation or explicit lock disarms automatic retries. Automatic locks (inactivity,
  sleep and screen/session lock) clear product contents and cancel operations as
  usual, then prepare a fresh Touch ID
  context for a previously open product. Evaluation still waits for its selected,
  attached foreground view. Repeated automatic lock notifications leave locked
  products alone,
  preserving both that pending attempt and explicit user cancellation. Sleep, display
  sleep, screen lock and inactive-session notifications block evaluation until all
  observed conditions have cleared; evaluation still requires the selected active
  key window. Password fallback is not automatically retried after interruption.
  Manual lock, window close and Quit retain their disarmed lock behavior.
  A Touch ID attempt
  interrupted by loss of window/app focus is cancelled, including its restore epoch,
  then rearmed with a fresh context on foreground return. A system-cancelled biometric
  attempt can also rearm on that transition; repeated foreground notifications do
  not retry. Password fallback is never retried automatically. Choosing a product
  again or reopening the window may arm a new attempt. Switching products cancels pending authentication;
  epochs reject late success before helper access. When linked Mail, Contacts and Calendar unlock is
  enabled (default), completing macOS local authentication for Mail/Contacts or Calendar lets switching
  to the other product in that group restore its own independent saved session without a second Touch ID
  prompt, and locking either locks both; no credentials or sessions are shared across helpers, and
  preview/demo workspaces never satisfy linked unlock. Pass always retains an independent local
  authentication gate. Preview/demo workspaces never evaluate real authentication.
  A UI lock doesn't revoke the remote session or defend against malware
  running as the same macOS user and accessing that user's login Keychain.
- A shared app process is a shared address-space boundary, not independent product
  isolation. This build is not App Sandbox confined. Do not describe it as sandboxed.
- Helpers have a minimal environment; debug/proxy/key-provider/password overrides
  aren't inherited. No shell processes interpret user input. Create/update secrets
  are on stdin; list results contain no bulk secret fields. Only credential prompt
  records and a closed set of failure categories with numeric HTTP/API codes are
  parsed from stderr; raw server errors and all other stderr are discarded.
- Native item drafts are bounded to 256 KiB and use private stdin. One metadata
  snapshot includes active/trashed item summaries, permissions and plan limits,
  without usernames, notes, passwords or TOTP setup secrets. Secrets are fetched
  only for a selected item. Unsupported content remains in Proton's edit path.
- Native edits require the selected item's revision. The SDK checks it before
  encryption/write and sends the matching server revision; stale changes are
  refused. Shared-vault create/update checks run again in the native SDK path.
  Unconfirmed writes are not automatically retried or queued. Verification-code
  copy rechecks the current plan and active-item ranking in the helper; it does
  not rely solely on a previously loaded UI capability record.
- Pass saved-first/offline browsing persists original encrypted revisions and item
  keys/metadata only inside the existing Keychain-backed SQLCipher database. Local
  reads bind to account/session, schema, generation and a maximum 24-hour lease,
  shortened by known subscription/trial expiry. Only personal paid Plus accounts
  are enabled; managed/unknown policies stay online-only. Saved mode is read-only,
  decrypts one selected record and omits attachments/TOTP generation. Writes
  invalidate the generation before network access. No replay queue exists. Local
  unlock cannot detect server revocation while disconnected. Authentication/TLS/
  invalid-data errors fail closed; missing keys/corruption never reset credentials.
  Expiry/lock clears the visible workspace and owned clipboard. An opt-in Pass
  background cache refresh setting (`passBackgroundCacheSync`, off by default) can
  periodically invoke `native-snapshot` while Pass is locked and the Mac is awake to
  refresh the encrypted SQLCipher saved vault on disk; returned Swift metadata is
  discarded immediately and never populates locked UI state. See
  docs/OFFLINE_DESIGN.md for exact scope and remaining account acceptance.
- Pass session invalidation clears the visible workspace and returns to sign-in
  across snapshot, detail and write paths, including post-write refresh.
  The UI adds no saved-file deletion; Proton's existing invalidation/cleanup path
  remains responsible for SDK session files. The in-memory invalidation flag does
  not prove a session valid after restart. Saved-session opening requires macOS
  local unlock
  before helper access; refresh does not restore a locked workspace. Unconfirmed
  Trash/restore blocks further writes until authoritative refresh, as edits do.
- Responses are bounded (16 MiB); process deadlines and cancellation bound hangs.
  Selected-item and session generation checks reject stale results after lock.
- Clipboard writes use concealed/transient/autogenerated markers and expire after
  30 seconds only if ProtonX still owns that pasteboard generation. Those markers
  are requests; other apps can ignore them or capture a copy before it expires.
- Bridge Mail endpoints are literal loopback IPs; proxies/redirects are disabled. TLS and
  hostname/certificate checks are mandatory, using an explicitly imported public
  certificate. Private-key imports are refused. Mail credentials go only to Bridge.
- Native Mail has a closed command schema, 64 KiB requests, 8 MiB replies, a
  1,000-message window limit and 2 MiB rendered-body limit. Selected conversation
  metadata is bounded to 200 messages and 4 MiB, with unique IDs and matching
  SDK conversation identity. No raw SDK errors,
  helper stderr or credentials are logged. Its opt-in SDK feature disables the
  logger and telemetry; automatic issue reports are discarded. Production API
  transport, authentication, account limits and decryption remain in Proton's core.
- Native Mail composer operations use the core's draft constructors, sender
  validation, Reply-To handling, encrypted save and send queue. The native feature
  disables immediate per-field auto-save in the SDK wrapper; an explicit complete
  batch is validated before save/send. Signatures and new reply quotes remain
  core-managed. Only core-offered From addresses are permitted, with a visible
  warning when the receiving identity is unavailable. Delivery success comes
  from the core's stored send result, not its initial queue acknowledgement.
  Unknown delivery never triggers another app-level send; the underlying core's
  queue can continue on restore. Lock/close does not cancel remote delivery.
  New text is limited to 32 KiB, recipients to 100 distinct addresses and subjects
  to 998 bytes without control characters. Editor text belongs to a Mail-session
  model and stays in memory across product switches; it is never persisted in preferences.
  On Mail UI lock (with background sync active), window close (when locking Mail), or Quit,
  a non-empty editing draft is best-effort auto-saved through the validated `save_draft` and
  `close_draft` helper commands (bounded to 3 seconds on Quit; stripping only half-typed
  invalid recipient tokens so subject and body still save) before releasing editor state.
  Sign-out and draft discard release unsaved editor state without auto-saving.
- Native Mail preserves HTML structure using Proton's pinned whitelist/CSS
  sanitizer in the helper, with depth/node/output bounds and a text fallback.
  The selected sanitized body is displayed in an ephemeral local WKWebView, with
  content JavaScript disabled, a deny-by-default CSP and compiled resource rules
  installed before loading. No file base URL, account session or helper API is
  provided. Remote images start blocked. A per-message Load images action enables
  only inert, credential-free HTTP(S) image addresses preserved by the helper.
  WebKit still has no general HTTP access: a dedicated image scheme uses an
  ephemeral native downloader with no cookies, credential storage, referrer or
  disk cache. It accepts only supported raster image MIME types, limits each image
  to 4 MiB, conservatively caps a message at 16 MiB/64 requests, keeps TLS validation
  and refuses HTTPS-to-HTTP redirects. Blocking images, changing selection or locking
  cancels those downloads. Consent is not saved across messages/reopen. Requests go
  directly to the image host (not Proton's proxy) and can reveal IP/open activity;
  the control explains this in its tooltip. Frames/forms/media, CSS images/imports
  and embedded images remain disabled. Navigation is refused except for the app's in-memory
  document; allowed HTTP(S)/mailto links require a user-confirmed external open.
  The reader uses fixed light paper; it does not attempt automatic dark recolouring.
  Trusted constant layout/image activation code runs only in WebKit's isolated
  client content world. Its only script-message handler accepts bounded numeric
  layout heights; it cannot access accounts or invoke helper commands.
  Lock/selection change destroys the selected view and rejects late body results;
  this is not a WebKit process-memory zeroization guarantee. The SDK owns MIME
  and decryption. Bridge retains its limited bounded-recursion plain-text MIME
  reader. Native attachment save/preview and draft upload/removal use the SDK through bounded private transfers; see docs/MAIL_ATTACHMENTS.md. Inline/CID rendering remains disabled. See docs/MAIL_RENDERING.md.
- No telemetry is added. Upstream Pass telemetry is disabled. Upstream automatic
  update checks are skipped by the patched helper in native mode. No auto-updater
  silently replaces this patched executable.
- Native VPN uses a dedicated Go helper (`protonx-vpn`) backed by Proton's pinned
  `go-proton-api` for SRP authentication, 2FA, and token refresh, with isolated
  local Keychain storage (`org.kevb.ProtonX.VPN.Native`, `kSecAttrSynchronizable = false`,
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Network transport is origin-locked
  to `https://vpn-api.proton.me` and `https://mail-api.proton.me` with TLS 1.2+ and
  redirects refused. Requests are bounded to 64 KiB, replies to 8 MiB, and server
  directories to 20,000 entries. Credentials and one-use session-fork handoffs travel
  only over private stdin and are never logged or passed in argv/environment. Server
  subscription tiers (`MaxTier`) remain authoritative. Live WireGuard key/certificate
  provisioning (VPN-3) and the macOS `NEPacketTunnelProvider` tunnel backend (VPN-4)
  are behind an explicit `VPNTunnelBackend` protocol; until configured, live sessions
  honestly report `tunnel_unavailable` rather than simulating tunnel encryption.

## Mail translation

On macOS 15+, the opened message is classified locally with Natural Language.
For formatted messages a pinned pure Swift parser extracts prose from the helper's
already-sanitized HTML, excluding style/script/template content, explicitly hidden
content and quoted history from detection. Plaintext detection skips decorative
lines before applying its sample budget. No inbox scan, account API or new helper
command is involved. Low-confidence/short samples still offer manual selection.

Apple's Translation framework translates on-device. Required models can be
downloaded through Apple's permission UI after an explicit Translate action.
Remembered automatic translation applies only to selected messages and already
installed models; it cannot request downloads automatically. There is no cloud
translation provider or fallback. Apple may collect framework usage/performance
metrics such as bundle identity and language pair, excluding the message and
translation content, as described in its framework documentation.

The original SDK message is never modified. HTML parsing is bounded to 2 MiB,
20,000 nodes and depth 256, off the main actor. Translation input is limited to
64 KiB of prose, 128 unique blocks and 2,000 characters per block; model output is
bounded to 256 KiB. URLs/email addresses, numeric-only nodes and currency amounts
remain literal; duplicate prose is translated once. Responses must match request
identifiers and the language pair. Formatted results replace only verified text
nodes in a freshly parsed copy of the original sanitized document. Serialization
escapes generated markup; tags, CSS and link/image attributes are not translated.
Serialized HTML is bounded to 2 MiB and passes through the unchanged ephemeral
WebKit/CSP/resource/navigation defenses. Remote-image consent remains per-message
and off by default. Plaintext results retain native-text rendering. Attachments
and the composer are not translated.

Where supported, availability and execution explicitly select Apple's low-latency
on-device models; no Apple Intelligence high-fidelity default is inherited. Older
SDK/OS builds retain their traditional-model API. Streaming batches report bounded
progress and are cancelled by the UI after 30 seconds of translation execution.
That deadline starts after model preparation/download permission, not while a
person is deciding whether to download a model. Cancellation rejects late results;
it is not a guarantee that the OS immediately stops model work.

Source text, translated text and pending work remain in memory. Message replacement,
reader dismissal and lock invalidate result tickets and release those references;
product switches cancel pending translation. A late result cannot populate a new
message or locked view. Task cancellation is not a promise of immediate OS model
memory zeroization. Only language tags and explicit language preferences persist
in defaults; no translation cache, message text, sender rule or account data is
saved or logged. Preview translation uses synthetic messages and the same on-device
engine; it cannot access account helpers.

## Synthetic preview and experiments

The preview has a separate bundle identity, forces synthetic Pass, Mail and Calendar data,
refuses sign-in/restore and does not register a menu-bar item or global hotkey.
Its UI cannot start either account helper or open Bridge configuration.
The credential-provider experiment is typechecked only; it is not embedded,
registered or enabled, publishes no identities, and cancels every request. Its
candidate-origin filter is not a production disclosure authorization policy.
See docs/CREDENTIAL_PROVIDER.md and docs/OFFLINE_DESIGN.md for unresolved gates.

## Release requirements

A production release needs independent review, disposable-account interoperability
and recovery tests, session expiry/revocation tests, signed/notarized bundles,
corresponding-source dependency notices, and measured performance against the
same workloads in official clients. Native autofill, passkeys/security-key login,
multiple accounts, and offline locking are separate security-sensitive features.
Local signing is configurable without relaxing Keychain ACLs. Stable local
signatures from a self-signed certificate failed prompt-free rebuild continuity
on this host. An Apple Development identity passed the isolated synthetic probe;
existing product-key authorization and certificate renewal remain separate
validation steps. See docs/LOCAL_SIGNING.md. Never delete session keys to avoid
authorization.

## Developer account validation

`ProtonXValidation` is a separate opt-in developer tool, not part of the app bundle.
Its native form stores only a designated test-account username/password in local,
non-synchronizing Keychain service `org.kevb.ProtonX.Testing`. It never prints them.
Validation reads that item in-process, uses the private challenge pipe, and removes
the temporary Keychain item after the attempt, including failure. The encrypted
ProtonX session can remain for UI testing. Synthetic records may remain in Trash;
the tool never purges them, sends mail, or changes account subscriptions/passwords.
Do not run it against a primary vault. Passwords are not accepted through argv,
environment variables, repository files or a chat message.

## Mail inbox actions and launchers

Reader actions target one selected, previously disclosed local message ID. The helper
accepts conversation requests only from an anchor in the current folder snapshot,
derives the conversation ID itself and preserves the SDK's Trash visibility rules.
A disclosed child from that selected conversation can be read, replied to, forwarded or
changed only while its matching anchor remains in the current folder snapshot.
Changing folder or signing out clears this scope; a failed conversation switch
cannot retain the previous scope. The UI decrypts one body at a time and clears
its remote-image consent on message changes. Embedded `cid:` inline images are
decrypted on demand in memory for the currently selected message through the
`protonx-image://inline` scheme handler (raster MIME allowlist only, no SVG,
4 MB per-image / 16 MB total budget) without enabling external network access. The helper
rechecks Proton's action capabilities and local destination IDs before queueing
read/unread, star/unstar or a move to Archive, Trash, Spam or Inbox. List context actions target
one disclosed conversation through the SDK's conversation operations; Messages
view targets one message. Menu choices follow the SDK's stable folder kind and
the official client's folder policy, but the helper independently checks current
capabilities and destinations. Delete/Backspace in the list requires an explicit
whole-conversation Trash confirmation. The helper derives the identity from the
current folder row and checks the caller's expected identity. Custom folder moves
and label toggles (`move_to_folder`, `toggle_label`) recheck Proton's SDK-provided
available custom destinations and label lists on every dispatch so arbitrary IDs
cannot be targeted, and retain the SDK's 30-second one-use undo token. No arbitrary
conversation IDs, arrays of targets, destinations or permanent-delete flags are
accepted. Intent tickets bind to session, folder, selection and view mode; stale
confirmations cannot dispatch. Reader-card actions remain single-message scoped.
Spam uses the pinned SDK's default move policy. No separate block-sender,
unsubscribe or Google operation is issued; this does not override Proton's
server-side filtering behavior. Linked Gmail messages use the same Proton action
queue as other mail.
Permanent deletion and multi-selection changes are absent. Queue acknowledgement
is not proof of completed server sync. Ambiguous
results block another app action until refresh; no app-level retry or replay is
added. Proton's durable action queue may still finish after lock/restore. Move undo
uses the SDK's original one-use undo object, with a 30-second native lifetime. Lock
clears capabilities and undo state; generation checks reject late replies.

Product URLs accept only `protonx://mail`, `protonx://pass` `protonx://calendar` and `protonx://contacts` without credentials,
paths, query data or fragments. Standard `mailto:` URLs are parsed with a strict
allowlist (`to`, `cc`, `bcc`, `subject`, `body`) that strips control characters,
rejects invalid recipients and header injection, ignores unknown fields such as
attachments or sender overrides, and only pre-fills a new draft (never sending
automatically). Default `mailto:` registration is opt-in from Settings and
limited to the production bundle (`org.kevb.ProtonX`). Launchers have no helper, account store or Keychain
access. They open the adjacent installed ProtonX bundle and refuse to route to an
older development copy that is still running. The local installer verifies bundle
identities/signatures, refuses running installed binaries, swaps directories
atomically and retains previous bundles. It does not change Keychain ACLs, session
keys or account profiles; stable local signing does not guarantee prompt-free
Keychain access or notarization.

## Hide-my-email alias creation

Mail and Pass present one native alias sheet, backed exclusively by the Pass
session. Opening it never transfers Mail credentials or changes the active
product, Mail draft or Pass selection. A locked Pass account requires its own
normal local authentication; no Mail-session fallback creates aliases. The
forwarding mailbox is explicitly displayed from Pass's server-provided options.

The desktop-only helper exposes bounded alias options and one alias creation.
Titles, notes, prefixes, mailbox IDs and server-signed suffixes travel over private
stdin/stdout, never command arguments, environment, preferences or logs. The
preview uses the exact signed suffix supplied by Proton; a fresh options read
must not silently substitute a different random address. Proton's SDK rechecks
vault permissions, organization restrictions and alias quota, verifies the selected
mailbox is still offered, encrypts the alias item's title/note and submits the
existing single-alias endpoint. Proton validates the signed suffix and server
limits. No SimpleLogin token store or direct Swift API client is added.

Creation invalidates the saved-vault generation before network access. An
unconfirmed result blocks writes until an authoritative refresh and is never
automatically repeated. An acknowledged creation with a failed refresh stays a
successful creation and is not offered again. Lock/dismissal cancels work; session
epochs and cancellation checks reject late results before display or clipboard
copy. Only a confirmed address is copied, using the existing 30-second owned
clipboard lease. Preview/demo creation stays in memory and never writes to the
system clipboard or contacts a service. Alias management, disabling, mailbox/domain
administration and sending as an alias are outside this operation.

## Suite workspace navigation

One native window hosts lazy Pass, Mail and Calendar workspaces. A product switch keeps
selection, search, scroll and unsaved Mail editor state in the existing product
objects. Calendar may request a one-use account handoff from an already unlocked
Mail or online Pass session, as described below; switching never bypasses a saved
product's local unlock or merges product stores. Shared defaults contain
only navigation and lock/sync policy preferences. Preview ignores real startup and
background-sync preferences. The product rail
excludes hidden content from input/accessibility and uses selected-product
capabilities for commands. Mail authentication-field values clear on switching
away. Pass uses a strict lock policy (short in-app inactivity, screen lock, sleep,
display sleep, user switch and window close). Mail and Calendar use configurable
per-product lock settings (Mac-wide idle time, default 24 hours; optional lock on
Mac screen lock/sleep, excluding brief display dimming; optional keep-open on window
close). Explicit Lock (`⌘L`) locks every product; Quit (`⌘Q`) terminates all products,
background sync helpers and alerts. Late helper replies remain subject to existing epochs.
Public product links still accept only the four closed routes defined above and
select the product before activating the same suite window. No account data is
accepted in routes, and no global account/session cache is introduced.

## Production application copies

Only the earliest observed running production copy continues startup. A later
copy activates it and exits before installing notification handlers; preview
identities are excluded. This startup check is a UX guard, not an authorization
boundary or replacement for helper profile locks. Installation verifies source
bundles before atomic replacement, unregisters discarded/source copies, and
removes superseded app binaries rather than retaining rollback builds. It does
not delete account profiles, Keychain items or user documents.

## Desktop notifications

Mail notification monitoring is opt-in. A bounded, nonpersistent queue observes
committed SDK CREATE events; no new push service, device token, secret store, account
sharing or transport is added. The Swift adapter reads this queue over the existing
private helper pipe. It never derives incoming alerts from list diffs, paging,
read/unread changes or message bodies.

Private previews are the default. Enabling sender/subject previews explicitly
shares that metadata with macOS Notification Center only while Mail is unlocked;
OS display, Focus and preview settings also apply. Locking Mail immediately clears
any previously delivered preview notifications and invalidates message-level click
tickets. When background sync while locked is enabled, Mail continues monitoring
while locked and awake, but forces strictly anonymous alerts ("New mail received.
Unlock ProtonX Mail to view.") with no sender, subject, or message-routing target;
clicking opens the Mail unlock screen without bypassing local authentication.
Disabling locked background sync, logout, session expiry and quitting ProtonX stop
the helper and clear pending/delivered app alerts and the unread Dock count.
Clearing alerts is not a promise to erase OS logs, screenshots or notification
history after a crash. No message body, recipient, account identity or session token
enters notification content or routing metadata. OS click routing uses bounded,
random in-memory tickets, invalidated on lock and policy changes. Stale tickets only
open the Mail interface, with its usual local authentication requirements. Valid
unlocked clicks navigate only to messages disclosed by the current bounded SDK list
and preserve an open composer. Test alerts contain synthetic text only; preview builds
cannot request OS permission, deliver alerts or set a Dock badge.

## Native Mail attachment files

The helper never accepts app-supplied file paths. One transfer is scoped to a
disclosed message or editing draft, with a 25 MB cap, bounded chunks, sequential
offsets, one-use completion and expiry. SDK download/decryption/upload and server
limits remain unchanged. Unknown attachment IDs cannot export another message's
data. Source files are chosen explicitly and opened as regular files without
following symlinks. A mode-0600, random SDK staging file is used only during import;
crash leftovers fall under the existing SDK staging cleaner.

Save/Quick Look/Open explicitly export plaintext outside the cache protection.
Saved/preview files use mode 0600 and macOS quarantine; preview directories are
mode 0700 and removed on normal dismissal/selection change/lock. Crash leftovers
and external-app copies can remain. No forensic-erasure claim is made. Only PDF,
raster images and TXT/CSV are offered in-app preview/open; other types use explicit
Save. Unsaved composer text is preserved during file operations, and uncertain
upload/removal requires metadata reconciliation before repeating a change/send.
See docs/MAIL_ATTACHMENTS.md for complete behavior and acceptance limits.

## Calendar account handoff

An already unlocked native Mail or online Pass account can create a child
`web-calendar` session using Proton's fixed session-fork endpoint. Only the
one-use selector, canonical user ID and SDK-derived key-unlock passphrase travel
between helpers on private pipes. Parent access/refresh tokens and login passwords
are never exported. The envelope is bounded, locally expires in 120 seconds and
is never published in observable state, preferences, URLs, arguments, environment,
logs or clipboard. String/data copies do not provide reliable zeroization.

Calendar redeems the selector anonymously at the fixed production origin, with
no cookies, proxies, redirects or automatic retry. Both the returned user ID and
the unlocked user/key identity must match before the child is usable. A staging
step retains child tokens/keys in memory; commit requires another source-session
and target-epoch check in the app. Existing Calendar Keychain data is never
replaced. Source lock, suite lock and switching away cancel in-flight connection;
late results cannot reopen a workspace. Parent/child revocation semantics remain
Proton's policy; cancelled consumption may leave an unused remote child session.

Saved source accounts require their normal local authentication before helper
access. Demo, preview, offline Pass, PAT and agent sessions cannot produce a
handoff. Original CLI eligibility and command policy are unchanged. If more than
one account is unlocked, the source is an explicit choice. This is account SSO,
not a global credential store; separate sessions, data stores and product lock
boundaries remain. Synthetic tests cover transport, identity mismatch, staging,
expiry, cancellation and navigation; real server interoperability is a separate
acceptance step.

## Calendar native adapter

Calendar has an independent, experimental helper. `upstream.lock.json`
pins the unofficial Unlicense protocol adapter; pinned official Proton Go
libraries own SRP, key unlocking and OpenPGP. The browsing path currently **does not
verify detached signatures on Calendar passphrases/cards**. The event write path
adds strict owned-calendar passphrase and event-card signature verification using
Proton OpenPGP; this does not establish complete reader verification. Signature verification,
independent review and real account/key-history interoperability remain release
gates; passing synthetic decryption tests is not evidence of those properties.

The helper has a closed JSON-line command set. Its reader retains a read-only
API fence. A separate single-event capability permits one create or update in an
owned personal calendar, bound to the exact calendar/member/event identities.
It refuses deletion, batch sync, overwrite/import, other routes and repeat writes.
It exposes no invitation actions, host overrides, exports or file paths.

Writes re-fetch ownership and bootstrap membership; decrypt and verify exactly
this member's signed passphrase; require one active primary calendar key; and
unlock that same bootstrap's key material. No fallback member, alternate address
or cached lenient keychain can authorize a write. Temporary write keys are cleared.
An update verifies signed/encrypted cards before patching/resealing them with
Proton libraries. Recurrence, guests, organizers and conference data are rejected
so unsupported orchestration cannot remove exceptions or invitations. The pinned
patcher preserves untouched iCal properties, reminders and colour.

The loaded row digest is compared against a fresh exact-event read before an
update. The sync endpoint has no conditional revision in the referenced official
interface: this preflight cannot prevent an edit racing between GET and PUT.
The write transport dispatches once, including for 401/429 failures. Ambiguous
responses block additional writes until a successful snapshot. Drafts remain in
memory, and a retained create's random stable UID is reconciled on manual retry;
lock/quit discards that identity and does not provide durable reconciliation.
No writes or invitations are queued/replayed automatically.
 Authentication/session refresh/scope verification and sign-out can still
change the Proton session through authentication endpoints. Production uses one
fixed HTTPS origin, normal TLS verification, no inherited proxy and no redirects.
Raw errors, server diagnostics, prompt text and helper stderr never reach the UI
or logs. Response bytes, page counts, recurrence work and date windows are bounded.
Malformed recurrence fails the range; undecryptable occurrences produce an omission
warning rather than partial decrypted event details.

The injected native session store disables community plaintext config/session/cache
files. Tokens and the salted key-unlock passphrase use only the nonsynchronizing
`org.kevb.ProtonX.Calendar.Native` Keychain item with device-local, unlocked
accessibility. Its helper uses the stable `org.kevb.ProtonX.CalendarHelper` signing
identity. Failed login keeps the prior stored session; token rotation preserves
its unlock key and refuses persistence failures. The login password is not saved.
Restore follows native local authentication; Mail/Pass credentials are never reused.

Only a private, locked process-coordination file is created in the Calendar profile.
Events and decrypted keys stay in memory; there is no persistent event cache.
Locks clear visible and hidden event/filter/editor state, cancel operations and
terminate the helper. Epoch checks reject late authentication and event results.
Shared navigation defaults contain only preferences and a saved-session hint.
Preview edits stay in memory and have no account backend. All automated fixtures
use synthetic data and injected memory session stores, never the real Keychain.

## Contacts address book

Contacts is a Mail feature with its own native view, not a separate account store.
It reuses only the already-open Mail SDK session; no Pass/Calendar session material
or system address-book access is used. The read-only helper commands disclose a
bounded local SDK contact/group list and decrypt one previously disclosed contact
ID through the pinned SDK. Failed refresh clears the helper disclosure scope.
Remote IDs, raw cards, arbitrary accounts, contact writes and export paths are
not exposed. Card photos/logos/URIs cannot cause network requests.

Mail lock/expiry/close clears contact metadata/details/search and cancels pending
reads; separate list/detail epochs reject late replies. The Mail database storage
limitations above still apply to its existing contact data. No extra plaintext
persistent cache is introduced. Recipient pickers bind to the current draft and
current disclosed address list, preserve unfinished input on failure and deduplicate
across To/Cc/Bcc without changing an existing address's visibility. Preview and
contract fixtures are synthetic. See docs/CONTACTS.md for bounds and acceptance.

## Mail metadata search

Account-wide search uses the pinned SDK's existing search scroller. A query is
bounded to 256 UTF-8 bytes without controls; metadata results stay within the
existing 1,000-message/8 MiB private-pipe bounds. No body index is enabled, and no
new persistent plaintext cache is added. The SDK can save retrieved metadata in
its existing Mail database, with the storage limitations already described.
Query strings are not logged or placed in arguments/environment/preferences.

The selected result uses the current disclosed helper list and All Mail mailbox.
Search follows Proton's normal Spam/Trash inclusion policy. Explicit folder/read/
unread/undo actions are refused in search mode, with prior undo capabilities
cleared. Selection, reply and attachment commands retain their existing fences.
Native session cancellation rejects late search replies; query/results clear on
lock. See docs/MAIL_SEARCH.md for UI coverage and remaining acceptance.
