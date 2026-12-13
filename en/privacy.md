# Privacy statement

2026-12-12 · Hank ZHONG

## Scope and contact

Effective and updated: 2026-12-12. Operator: Hank ZHONG. Privacy, access and deletion requests: zhong.hx@outlook.com.

This statement covers the Voxora iPhone app, Android and Linux gateways, and the accompanying service operated by the provider. Separate deployments, legacy products and external platforms have their own operators and policies.

## Accounts and devices

We process usernames, salted one-way password verifiers, sessions and revocation records for sign-in, member permissions and security actions. This release signs in with a username and password without an email code. Clients do not retain login passwords long term.

Tenant, member, logical-device, gateway and SIM-line identifiers; device names; OS/app versions; availability; carriers; line numbers and operational diagnostics support pairing, line selection, status and troubleshooting. Join challenges last five minutes; renewing a join code invalidates the previous code.

Optional passkeys keep private keys in your system credential manager; Voxora stores verification public keys and opaque identifiers, not Face ID, fingerprints or device passcodes. Optional Sign in with Apple authenticates through Apple. The server verifies the signature, application audience, random challenge and expiry, storing a keyed hash of the Apple subject without requesting Apple email or name. Initial binding requires your current account identity; matching email never merges accounts or tenants. Your credential manager may synchronize passkeys across personal devices under your settings. Native sign-in challenges expire after three minutes and are single-use.

## Communication and encryption boundaries

Calls and SMS require counterpart numbers, selected lines, timestamps, states, delivery identifiers, call generations and control commands. The service processes this metadata. Encryption at rest does not make metadata inaccessible to its operator.

With the accompanying service and correctly configured trusted endpoint public keys, SMS bodies, live-media key material and voicemail transfers receive endpoint encryption. Missing trusted keys cause communication to fail closed rather than falling back to plaintext. Join-code entry or administrator approval does not disclose endpoint private keys or establish key trust.

The protected application leg is between iPhone and authorized gateway. It does not extend that protection to a compromised endpoint, its operating system, the carrier, the remote caller, or the cellular/PSTN leg. Numbers, timing, traffic sizes and routing metadata are distinct from encrypted content. Protect device passcodes and the source of trusted public keys.

## Contacts, photos and camera

Contacts support the on-device list, caller-name matching, number selection, and contact changes you confirm. Voxora does not upload the entire address book as a cloud directory. Numbers you select for calls or SMS enter that communication flow.

Contact photos are chosen or captured through system contact-editing flows; there is no cloud photo album. Camera and photo access are not needed to sign in, view messages or answer an audio call. System contact synchronization follows your OS/account settings.

## Prefix lookup and server cache

Phone attribution first uses prefix facts already saved by the server. For an uncached mainland-China mobile prefix, iPhone submits only the first seven digits. The server currently queries Juhe Data with that prefix, without forwarding the full number, contacts, messages, tenant/member identifiers, device identifiers or the client IP. The provider can see the server IP, prefix and request time.

Successful results persist only the prefix, province/city, carrier, source identifier and cache time. They contain no querying-person identity or complete number and are reused as public prefix facts without another external API call. Public facts are not owned by an individual account and remain after account closure. Account data, messages, calls and endpoint keys retain their tenant/device authorization boundaries.

Disable attribution display and new lookups in My → Phone attribution. These are allocation-prefix facts rather than real-time location or a guarantee of the current carrier after number portability. Cached facts do not expire automatically. Provider failures or exhausted allowances only suppress uncached attribution; calls, SMS and contact names continue normally.

The public cache also contains operator-curated seven-digit mobile prefix, province/city and carrier facts collected from public platforms. The source CSV is not distributed in clients or public repositories, and other columns are not imported.

## Audio, recordings and transcription

Microphone access supports calls you place or answer. Live media is relayed; the service business storage does not record live media frames as call recordings.

Call recording is started manually and saved on iPhone in an account/device-specific directory, without automatic cloud upload. An authorized gateway records voicemail for secure transfer and storage on iPhone; gateway copies, transfer receipts and deletion retries have separate lifecycles.

Speech and interpretation start when you enable them using system Speech/Translation capabilities. Current recognition requests require on-device recognition; unsupported devices/languages report unavailable instead of switching to a project-operated third-party cloud recognizer. Apple controls system language-resource downloads. Transcriptions and translations may be inaccurate.

## Notifications, widgets and sharing

Apple APNs/PushKit deliver message alerts and call wakeups, processing tokens, timing and necessary routing information. Supported encrypted previews are decrypted in the local notification extension, subject to system preview settings. Lock-screen display, screen sharing and screenshots may disclose displayed content to others.

Widgets share scoped gateway/online counts, synchronized-message and locally stored voicemail counts and update times with extensions in the same App Group. They receive no contact names, phone numbers, message bodies, recordings or raw keys. iPhone Live Activities use only generic local task state such as recording/timing/saving or voicemail-transfer progress on the Lock Screen and Dynamic Island, without communication content or account identifiers. System settings and availability may limit or disable these surfaces. Signing out or switching accounts clears shared state and ends Live Activities.

When you choose to share or export recordings, contacts or diagnostics, recipients and selected apps process their copies under their rules. Diagnostic exports contain permission/switch/status/count summaries rather than automatically including private numbers, content or keys.

## Providers and processing locations

The accompanying service currently operates in Huawei Cloud Shanghai, China. Use from other regions transfers account data, metadata and endpoint ciphertext across borders. Apple push, email delivery and download hosting may also process necessary information outside your region.

Apple provides system permissions, notifications, speech and app distribution; this release sends no sign-in verification email; GitHub hosts public downloads and support pages. Cellular carriers handle SIM calls and SMS. Providers may process IP addresses, timestamps, delivery records and data they receive under their own policies.

The apps contain no advertising or cross-app advertising-tracking or third-party behavioral analytics SDKs. We do not sell personal data. This support site uses no ads, analytics scripts, tracking pixels or sign-in forms, although hosting necessarily processes web requests. Feedback emails or platform reports and attachments you submit reach the selected platform and operator.

Juhe Data provides prefix-attribution queries and processes the seven-digit prefix and server request information under its own service policy.

## Retention, deletion and sign-out

On iPhone, open My Account → Account & Security → Delete My Account, verify your current password and confirm permanent deletion. The server also requires sign-in verification within the past five minutes. Your login details, email binding and server sessions are deleted. A shared tenant’s last administrator must transfer ownership first; deleting your membership does not erase other members’ records. For a sole-member tenant, business data and gateway keys are erased while a non-reusable tenant marker and non-content security audit remain. The app also attempts to erase this account’s local recordings, voicemail and endpoint keys and reports cleanup failures.

Local caches, recordings, transcripts and voicemail remain in their respective storage locations until deleted or cleared by the OS. Switching iPhone accounts isolates previous local records, but signing out does not destroy all local recording files. Android sign-out clears its gateway credentials and scoped queues, not system SMS or carrier records.

Deleting calls or SMS in the app marks history deleted and hides it from app listings and notification read paths. This is logical deletion, not immediate physical erasure from databases, audit records or backups. Active calls cannot simply be deleted as history.

Delivery events are unavailable after their default seven-day validity, and codes after five minutes; consumed challenges cannot be reused. Expiry is not immediate physical deletion. There is no uniform verified automatic deletion deadline for audit records, diagnostics, terminal commands and operational backups; we do not promise erasure of every copy within a fixed number of days.

Contact the email above for access, correction, export, account closure or server-data deletion. Identify your username or relevant record without sending passwords, codes or private keys. After verifying identity and tenant authority, we explain the scope, backup limitations and applicable legal requirements. A deletion request never authorizes access to another tenant.

## Permissions, choices and safety

Revoke microphone, contacts, speech or notification permission in system settings. Android also allows revocation of phone/SMS access, installer permission, default-phone role, full-screen calls and Shizuku authorization. See Permissions for purpose and refusal effects. Optional permissions are not a condition of login.

You may stop the gateway service, sign out, or have an authorized administrator revoke members, sessions and gateways. Inactivity and screen lock do not trigger sign-out; disabled accounts, revocation and key/session expiry still restrict access.

Transport validation, endpoint keys, secure OS storage and server tenant checks reduce risk without guaranteeing absolute security. Obtain permissions required where you and other call participants are located before recording or sharing.

## Rights, minors and changes

Where applicable, you may request access, correction, deletion, restriction or objection, a data copy, withdrawal of optional consent, or complain to a local regulator. Necessary processing supports service delivery, security and applicable law; optional device access remains your choice. Withdrawal does not undo prior lawful processing.

This service is not designed for children. Minors must meet local minimum-age and guardian requirements. Material changes update this date and are communicated through available in-app entries or release notes. Silence is not consent to a new optional purpose.

[Voxora Connect](../README.md) · [zhong.hx@outlook.com](mailto:zhong.hx@outlook.com)

## Public prefix-cache sources

The server cache includes operator-curated public seven-digit mobile prefix facts and Juhe lookup results. Only public prefixes, province/city and carrier facts are retained; other source-table columns and the identity of the person querying are excluded. Existing cache entries take priority and are reused permanently. External services receive only cache misses. Attribution is not a live location and carrier details may differ after number portability.
