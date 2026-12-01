# Step 24: Family onboarding

No section 2 decision changes. The operator is away, so every open question
took the recommended option; they are listed under "Orchestrator decisions
(dark mode, 2026-12-01)" at the end. No new entitlement. One existing test
assertion changes (Deviations, D-2): the Mac `Info.plist` gains a URL type,
which `MacBundleTypeTests` (step 22) pinned as absent.

## 1. Outcome

When this step is done:

- `apps/FAMILY-SETUP.md` is the operator's runbook for adding a family
  member (WireGuard peer limited to earmark, the CA profile, the TestFlight
  invitation, the token, the setup link and its QR code, what to tell the
  person) and for rotating and revoking their token. It holds no real
  hostname, address, token, key or name, and an EarshotCore test checks it.
- Both apps open `earshot://setup?url=<percent-encoded https URL>`. On the
  first-run setup screen the link fills the address field (and only that);
  everywhere else it is refused with a message. The link never carries a
  token, and EarshotCore's `SetupLink` refuses one that tries.
- The settings screen shows whose token is stored, from `whoami`'s label,
  asked each time the screen loads.
- What was already true is pinned by tests named for the family scenario: a
  401 sends the app to the token screen and changes no local file or job
  state; entering a rotated token resumes the same jobs; a 404 for a job the
  token may not read ends as lost after at most three resubmissions and is
  never retried again without the user's Retry.
- Two small gaps found while checking are closed: on the Mac a summary that
  was waiting on a rejected token now resumes when the new token is saved
  (it used to wait for the app to be reactivated), and on the iPhone a
  recording that is running when the token is refused can still be stopped
  from the token screen.

## 2. Findings

### 2.1 What is already true (checked in the code, not assumed)

- **401 routes to the token screen, everywhere.** Every earmark client after
  setup is built on `TokenRejectionWatch` (`AppModel.earmarkTransport`;
  `iOS/App/Transcription/TranscriptionModel.swift` line ~127;
  `iOS/App/Library/LibraryModel.swift`; `macOS/App/Transcription/MacTranscriptionModel.swift`
  `live`; `macOS/App/Library/MacLibraryModel.swift`). The iPhone's
  background upload answers do not pass a transport; `PhoneTranscriber`
  handles their 401 itself (`.notAccepted` with `isTokenRejection` holds
  `.waitingForEarmark(.tokenRejected)` and calls `env.tokenRejected`, line
  ~212). `AppRouting.afterTokenRejected` turns any non-setup route into
  `.setup(.replaceToken, notice: .tokenRejected)`, whose message is "earmark
  no longer accepts the stored token. Enter a new one from the operator."
  (pinned by `AppModelTests.rejectedTokenRoutesToTokenScreen` and the
  checklists). That text is plain already and is not changed.
- **A 401 changes no local data.** `JobRunner.run` rethrows a 401 from any
  request without saving (only `fail(...)`, `resubmit()` and phase moves
  save), so a `waiting` job keeps its phase and job id; `recordUpload`
  returns `.notAccepted` and saves nothing for a 401. No code deletes a
  meeting, its audio or `.earmark.json` on a 401. The iPhone recorder lives
  in `EarshotiOSApp` and the Mac recorder in `MacAppDelegate`, so a route
  change does not end a recording.
- **A rotated token resumes on the iPhone.** `PhoneEarmarkAccess.makeClient`
  reads the Keychain for each pass, `TranscriptionPlan` and `SummaryPlan`
  block only on a held `.failed` (a held `.waitingForEarmark(.tokenRejected)`
  goes on to `.poll`/`.run`), and `PhoneRootView` runs both passes on every
  route change, so Save on the token screen (route back to `.ready`)
  restarts the work with the new token. Rotation keeps the jobs (contract
  section 17), so polling continues on the same job ids.
- **A rotated token resumes the Mac's transcriptions.** `SetupViewModel.save`
  calls `AppModel.launch()`, which calls `onMeetingsFolderAvailable`, which
  runs the recorder's delivery pass, whose `onDeliveryPassFinished` runs the
  transcription pass. The Mac's `makeClient` reads the Keychain per pass.
- **Gap: the Mac's summaries did not resume.** The Mac summary pass runs at
  library start, on `didBecomeActive`, on wake and on the 300 s unreachable
  timer only (`MacLibraryModel.installObservers`). The user is typing in the
  app when they save the token, so no activation follows, and
  `PhoneSummarizer.wantsRetryPass`-style timers cover only `.unreachable`. A
  summary held on `.waitingForEarmark(.tokenRejected)` therefore waited for
  the next activation or wake. Fixed in this step (section 5.6).
- **"Lost" is bounded everywhere.** 404 and 410 on `GET /v1/jobs/{id}` and on
  the result fetch call `resubmit()`, which fails the job as `.lost` once
  `state.resubmits >= policy.maxResubmits` (3). The count is saved in
  `JobState.resubmits` before each resubmission, and `prepareUpload` keeps a
  saved `.submitting` state (and its count) on the iPhone, so a relaunch
  does not reset it (`JobRunnerResubmitTests.resubmitCountSurvivesReload`).
  A saved `.failed` with a failure is only shown: `TranscriptionPlan` and
  `SummaryPlan` restart it only on the user's Retry or Summarize, and
  `MacTranscriber` uses `TranscriptionPlan`. `MacTranscriber.wantsRetryPass`
  counts only `.unreachable`. The deletion queue drops an entry on 404/410
  (`EarmarkDeletionQueue` line ~90). `requireCalls` turns a `whoami` 404 into
  `CallsUnsupportedError`, a held failure. Nothing retries a 404 forever.
  The counter resets only on a new request key (the glossary or language
  changed) or the user's Retry, both of which start a new job on purpose.
- **What a revocation does to the apps.** Contract section 17: a revoked
  token's jobs are deleted (queued ones failed), and no token can reach them
  again. After the operator issues a new token, each saved job answers 404,
  is resubmitted (the audio or transcript is sent again under the new
  token) and normally finishes; only a job that keeps answering 404 ends as
  lost. A deletion-queue entry made under the old token answers 404 and is
  dropped; if the operator kept that job, it stays on earmark, which the
  runbook says.
- **Gap: an iPhone recording could not be stopped from the token screen.**
  `RootView` shows only `SetupHost` on a setup route, and the recording
  controls live in `PhoneHomeView` (ready route only). A 401 during a
  recording (any pass can run while recording, for example on activation)
  hid the Stop button until a token was entered. Nothing was lost (a kill is
  recovered at the next launch), but a family member whose token was revoked
  could not stop. Fixed in this step (section 5.7). The Mac's recorder is in
  the menu bar and is unaffected.

### 2.2 earmark (contract 1.3, `apps/contract/api-v1.md` sections 1, 5, 9, 10, 16, 17)

- 401 `missing or invalid API token` for a missing, wrong or revoked token.
  403 `this token may use only the /v1 API` for a person's token outside
  `/v1` except `/healthz`; the apps call only `/healthz` and `/v1`, so no
  change.
- 404 `job not found` for another holder's job, exactly as for an unknown id.
- Rotation: "A rotated token stops working at once. The new token sees the
  same jobs." Revocation deletes the token's jobs unless the operator kept
  them.
- `whoami`: `{"label", "api_version"}`; label `operator` for the server's
  token, otherwise 1 to 32 of `a-z`, `0-9`, `-`; "A client must not assume
  either." The plan shows any label that is safe to show (section 5.4)
  rather than enforcing that pattern.
- earmark's own token commands are not in this repo. `earmark token add
  <label>` and `earmark token revoke <label>` are what the step 17 and 23
  checklists and the G2 checks already use. The rotate command's name is not
  documented anywhere reachable from the sandbox; the runbook writes
  `earmark token rotate <label>` and tells the operator to confirm it with
  `earmark token --help` (D-10). I did not fetch earmark's repository, to
  keep the operator's account name out of outside requests.

### 2.3 Apple (fetched from developer.apple.com's documentation JSON, 2026-12-01)

- **"Defining a custom URL scheme for your app"** (Xcode documentation):
  register the scheme in `CFBundleURLTypes` with URL Schemes, a role
  ("an editor role for URL schemes you define") and a reverse-DNS
  identifier. Quoted guidance the plan follows: "URL schemes offer a
  potential attack vector into your app, so make sure to validate all URL
  parameters and discard any malformed URLs. In addition, limit the
  available actions to those that don't risk the user's data." Also: "If
  multiple apps register the same scheme, the app the system targets is
  undefined." The link therefore carries nothing secret, and it can do only
  one harmless thing: fill a field on the first-run screen.
- **`CFBundleURLTypes`** is available on iOS 2.0+ and macOS 10.0+.
- **`onOpenURL(perform:)`**: iOS 14.0+, macOS 11.0+; "Registers a handler to
  invoke in response to a URL that your app receives." The scene that gets
  the URL follows `handlesExternalEvents(matching:)`.
- **`handlesExternalEvents(matching:)`**: for a URL, SwiftUI compares the
  URL's `absoluteString` with the conditions; "the string that contains only
  an asterisk (`*`) matches anything". The Mac's library `Window` already has
  `.handlesExternalEvents(matching: ["*"])` and its content already has
  `handlesExternalEvents(preferring: ["*"], allowing: ["*"])` and an
  `onOpenURL` (step 22), so an `earshot://` URL already reaches that
  `onOpenURL`, opening the window when it is closed. The iPhone has one
  `WindowGroup`; its URL goes to the open scene. `PhoneAppDelegate` does not
  implement `application(_:open:options:)`, so nothing intercepts it before
  SwiftUI.
- Registering a URL scheme needs no entitlement on either platform; it is an
  `Info.plist` key. The camera is not used (D-1).
- **TestFlight.** "Add internal testers": up to 100 internal testers, who are
  "App Store Connect users with access to your content"; "If a user you want
  to add isn't listed, change their user role." Builds uploaded as
  TestFlight Internal Only "can only" go to internal groups. "Invite external
  testers": external testers are not App Store Connect users, and builds for
  them need TestFlight App Review ("The first build you submit requires a
  full review"). `RELEASE.md` uploads with "TestFlight internal testing
  only", so family members are added as App Store Connect users and internal
  testers (D-6). Apple's role table has no TestFlight row; which least-access
  role lists a user as an internal tester is left to the operator to
  confirm (device check V-11).

### 2.4 Swift probes (Swift 6.0.3 on Linux, `swiftc -swift-version 6`)

`URLComponents(url:resolvingAgainstBaseURL: false)` on candidate links:

| Link | scheme / host / path / items |
|---|---|
| `earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%3A8443%2Fearmark` | `earshot` / `setup` / `""` / `[url=https://earmark.example.invalid:8443/earmark]` (decoded) |
| `earshot://setup?url=https://earmark.example.invalid/earmark` (not encoded) | same shape; value decoded the same |
| `EARSHOT://SETUP?url=...` | `EARSHOT` / `SETUP`: case is kept, so compare lowercased |
| `earshot:setup?url=...` | host `nil`, path `setup`: refused (host check) |
| `earshot://setup/?url=...` | path `/`: refused (path must be empty) |
| `...&token=abc` | two items: refused |
| `earshot://setup?url=` / `?url` | value `""` / `nil`: refused |
| `?URL=...` | name `URL`: refused (names are exact) |
| `?&url=...` | items `["", url=...]`: refused (two items) |
| `url=...%0A` | value ends in a newline: refused by the ASCII rule (ServerAddress would trim it, so the link rule must catch it) |
| `url=%E2%80%AEhttps://x` | value starts with U+202E: refused by the ASCII rule |
| `url=https%3A%2F%2Fa%40host` | decodes to `https://a@host`: refused by `ServerAddress` (`hasCredentials`) |
| `url=https://host%3Fx%3D1`, `...%23` | decode to a `?`/`#`: refused by `ServerAddress` (`hasQueryOrFragment`) |
| `earshot://u:p@setup:99?url=...` | user and port present: refused |
| `...#frag` | fragment present: refused |

`Unicode.Scalar.Properties.generalCategory` works on Linux: U+202E (bidi
override), U+200B, U+0007 and U+2028 report `.format`, `.format`,
`.control`, `.lineSeparator`; `Ünï` and `a b` report none of the refused
categories.

Dead ends for the implementer:

- Do not rely on `ServerAddress.parse` alone for the link's value: it trims
  whitespace and newlines first, so `%0A` would pass. The link's own
  printable-ASCII rule comes first.
- Do not add a second `onOpenURL` in the shared `RootView`: on the Mac the
  library window already has one; two handlers in one hierarchy is
  unverified behaviour. The Mac dispatches in its existing handler, the
  iPhone adds one in `PhoneRootView`.
- Do not put the token in the link, in the QR code, or in any file. Do not
  store the `whoami` label in preferences (it goes stale on a token change;
  it is asked live).
- Do not write the iCloud service words (the `apple_config.py` word scan:
  `icloud`, `ubiquit`, `cloudkit`, any case) in any `.plist` or Swift file;
  the runbook refers to `APPLE-SETUP.md` section 7 instead of naming them.

## 3. Files

EarshotCore (sandbox-tested):

| File | Change |
|---|---|
| `EarshotCore/Sources/EarshotCore/SetupLink.swift` | New. `SetupLink` (parse, make, disposition), `SetupLinkProblem`, `SetupLinkProblemKind`, `SetupLinkDisposition`. |
| `EarshotCore/Sources/EarshotCore/TokenHolder.swift` | New. `TokenHolderStatus` and `TokenHolder` (label sanitizing, error mapping, the `whoami` lookup). |
| `EarshotCore/Sources/EarshotCore/SetupForm.swift` | Add `linkedAddressText`, `fillAddressFromLink(_:)`, `linkNoticeText`, `linkNotice`. Nothing else changes. |
| `EarshotCore/Tests/EarshotCoreTests/SetupLinkTests.swift` | New. Parse branches, make, round trip. |
| `EarshotCore/Tests/EarshotCoreTests/SetupLinkDispositionTests.swift` | New. Route branches. |
| `EarshotCore/Tests/EarshotCoreTests/SetupFormLinkTests.swift` | New. The form's link fill. |
| `EarshotCore/Tests/EarshotCoreTests/SetupLinkSchemeTests.swift` | New. Both `Info.plist` URL types. |
| `EarshotCore/Tests/EarshotCoreTests/TokenHolderTests.swift` | New. |
| `EarshotCore/Tests/EarshotCoreTests/FamilyTokenTranscriptionTests.swift` | New. 401 / rotate scenarios for `PhoneTranscriber` and `MacTranscriber`. |
| `EarshotCore/Tests/EarshotCoreTests/FamilyTokenSummaryTests.swift` | New. 401 / rotate for `PhoneSummarizer`. |
| `EarshotCore/Tests/EarshotCoreTests/FamilyTokenLostTests.swift` | New. 404 ends lost and stays lost (iPhone, Mac, summaries). |
| `EarshotCore/Tests/EarshotCoreTests/FamilySetupDocTests.swift` | New. Checks `apps/FAMILY-SETUP.md`. |
| `EarshotCore/Tests/EarshotCoreTests/MacBundleTypeTests.swift` | Change one test (D-2): `noDocumentClassOrURLTypes` becomes `noDocumentClassOrImportedTypes` and drops only the `CFBundleURLTypes == nil` line. |
| `EarshotCore/Tests/EarshotCoreTests/Support/TestHelpers.swift` | Add `TestEnv.rotatedTokenText = "test-token-not-real-0002"` and `TestEnv.rotatedToken`. |
| `EarshotCore/Tests/EarshotCoreTests/Support/PhoneHarness.swift`, `MacTranscriberHarness.swift`, `SummaryHarness.swift` | Add a lock-protected `var token: EarmarkToken` (default `TestEnv.token`) that `makeClient` uses instead of `TestEnv.token`. Existing tests are unaffected (the default is the same token). |

App layer (compiled by CI's macOS job):

| File | Change |
|---|---|
| `iOS/Support/Info.plist`, `macOS/Support/Info.plist` | Add the `CFBundleURLTypes` entry (section 4.4). |
| `Shared/Sources/AppModel.swift` | Setup-link handling (`takeSetupLink`, `linkedAddress`, `linkMessage`, pending link); `makeSetupModel` passes the linked address; `makeSettingsModel` passes `earmarkTransport`. |
| `Shared/Sources/SetupViewModel.swift` | `linkedAddress` init parameter, `useLinkedAddress(_:)`, `linkNoticeText`. |
| `Shared/Sources/SetupView.swift` | Shows `linkNoticeText` under the address field. |
| `Shared/Sources/RootView.swift` | `SetupHost` applies a new linked address; the link alert; on iOS the recording banner above the setup screen. |
| `Shared/Sources/SettingsViewModel.swift` | `holderText`, the `whoami` lookup in `load()`, an `earmarkTransport` init parameter. |
| `Shared/Sources/SettingsView.swift` | Shows `holderText` under the token line, `Text(verbatim:)`. |
| `iOS/App/Transcription/PhoneRootView.swift` | `.onOpenURL { _ = model.takeSetupLink($0) }`. |
| `iOS/App/Recording/RecordingBanner.swift` | New. The token screen's "A recording is running" row with Stop (section 5.7). |
| `macOS/App/EarshotMacApp.swift` | The existing `onOpenURL` sends a setup link to `AppModel`, everything else to the importer as before. |
| `macOS/App/Library/MacLibraryModel.swift` | `connect(recorder:)`'s chained hook also runs `runSummaryPass()` (section 5.6). |
| `Shared/Tests/AppModelTests.swift` | New tests (section 6). Existing tests unchanged. |
| `Shared/Tests/SettingsViewModelTests.swift` | New tests (section 6). Existing tests unchanged. |

Documents:

| File | Change |
|---|---|
| `apps/FAMILY-SETUP.md` | New. The runbook (section 4.6). |
| `apps/README.md` | One sentence pointing at `FAMILY-SETUP.md` next to the existing pointers to `APPLE-SETUP.md` and `RELEASE.md` (line 13). |
| `apps/DESIGN.md` | Already edited by this plan (Deviations, D-3). |

Nothing under `bin/`, `python/`, `tests/`, `etc/`, `install.sh`,
`.github/workflows/`, `apps/ci/`, the entitlements files, `project.yml` or
`apps/LIVE-CHECKLIST.md` changes. (The orchestrator moves the device checks
of section 7 into the checklist, as usual.)

## 4. Interfaces

### 4.1 `SetupLink.swift`

```swift
/// Why a setup link is refused. No link text in any message.
public enum SetupLinkProblem: Error, Sendable, Equatable {
    case tooLong            // absoluteString over 2048 UTF-8 bytes
    case notSetupLink       // components nil; scheme not earshot; host not setup;
                            // user, password, port, non-empty path or fragment present
    case missingAddress     // no query items, or the url item's value is nil or ""
    case extraFields        // more than one item, or an item not named exactly "url"
    case unsafeCharacters   // the value holds a scalar outside 0x21...0x7E
    case address(ServerAddressProblem)   // ServerAddress.parse refused the value
    case alreadySetUp       // a valid link outside the first-run setup screen

    public var message: String
    public var kind: SetupLinkProblemKind
}

/// For log lines (AppLogger accepts String-backed CaseIterable enums).
public enum SetupLinkProblemKind: String, Sendable, CaseIterable {
    case tooLong, notSetupLink, missingAddress, extraFields, unsafeCharacters, address, alreadySetUp
}

public enum SetupLinkDisposition: Sendable, Equatable {
    case fill(EarmarkEndpoint)       // put endpoint.description in the address field
    case wait                        // route is .loading: hold the URL, decide after launch
    case refuse(SetupLinkProblem)
}

public enum SetupLink {
    public static let scheme = "earshot"
    public static let host = "setup"
    public static let addressField = "url"
    public static let maxLength = 2048

    /// The scheme only, case-insensitively. Says where a URL goes, not whether it is valid.
    public static func isSetupLink(_ url: URL) -> Bool

    /// The checks of section 5.1, in that order.
    public static func parse(_ url: URL) -> Result<EarmarkEndpoint, SetupLinkProblem>

    /// "earshot://setup?url=" + endpoint.description percent-encoded with only
    /// ASCII letters, digits and "-._~" left as they are (what Python's
    /// urllib.parse.quote(s, safe="") produces).
    public static func link(for endpoint: EarmarkEndpoint) -> URL

    /// parse first; a refusal is .refuse. Then: .loading -> .wait;
    /// .setup(.firstRun, _) -> .fill; any other route -> .refuse(.alreadySetUp).
    public static func disposition(for url: URL, route: AppRoute) -> SetupLinkDisposition
}
```

Messages (exact):

- `tooLong`, `notSetupLink`, `missingAddress`, `extraFields`,
  `unsafeCharacters`: "This setup link is not valid. Ask the operator for a
  new one, or type the address."
- `address(p)`: "This setup link is not valid. " followed by `p.message`
  (for example "This setup link is not valid. The address must start with
  https://.").
- `alreadySetUp`: "earshot is already set up. To use another earmark
  address, open Settings and change it there."

### 4.2 `TokenHolder.swift`

```swift
public enum TokenHolderStatus: Sendable, Equatable {
    case checking
    case named(String)   // a label that passed TokenHolder.displayLabel
    case unnamed         // 200 with no showable label, an unreadable body, or another 4xx
    case notReported     // whoami answered 404: a server older than 1.2
    case unreachable     // no response, a 5xx, or a non-earmark error
    case rejected        // 401

    public var text: String
}

public enum TokenHolder {
    public static let maxLabelScalars = 64

    /// Trimmed of whitespace and newlines; nil when nil, empty, longer than
    /// maxLabelScalars Unicode scalars, or holding any scalar whose general
    /// category is control, format, line separator, paragraph separator,
    /// surrogate, private use or unassigned. Otherwise the trimmed text.
    public static func displayLabel(_ raw: String?) -> String?

    /// .named(label) when displayLabel(identity.label) is non-nil, else .unnamed.
    public static func status(for identity: EarmarkIdentity) -> TokenHolderStatus

    /// nil for CancellationError. EarmarkError: .unauthorized -> .rejected;
    /// .notFound -> .notReported; .noResponse, .unavailable, and any status
    /// 500...599 -> .unreachable; anything else -> .unnamed. Any other error
    /// -> .unreachable.
    public static func status(for error: any Error) -> TokenHolderStatus?

    /// One GET /v1/whoami through `transport` with the token. Throws only
    /// CancellationError (checked before sending, and when the task was
    /// cancelled while it ran).
    public static func lookUp(endpoint: EarmarkEndpoint, token: EarmarkToken,
                              transport: any HTTPTransport) async throws -> TokenHolderStatus
}
```

Texts (exact):

| Status | `text` |
|---|---|
| `checking` | `Asking earmark whose token this is…` (U+2026) |
| `named(l)` | `The stored token belongs to ` + l + `.` |
| `unnamed` | `earmark did not say whose token this is.` |
| `notReported` | `This earmark does not say whose token this is. It needs version 1.2 or later.` |
| `unreachable` | `Could not reach earmark to ask whose token this is.` |
| `rejected` | `earmark no longer accepts the stored token.` |

### 4.3 `SetupForm` additions

```swift
public static let linkNotice =
    "This address came from a setup link. Check that it is the address the operator gave you, then enter your token."
/// The normalized address a link put in the field; nil when none.
public private(set) var linkedAddressText: String?
/// Only in .firstRun: sets addressText to endpoint.description (an edit like
/// any other: a different value bumps generation and undoes a check) and
/// remembers it. Returns false and changes nothing in any other mode.
public mutating func fillAddressFromLink(_ endpoint: EarmarkEndpoint) -> Bool
/// linkNotice while addressText equals linkedAddressText, else nil.
public var linkNoticeText: String? { get }
```

The token field, the meetings folder and the status other than through the
address edit are untouched. `description`/`customMirror` do not change.

### 4.4 `Info.plist` (both apps, identical value)

```xml
<key>CFBundleURLTypes</key>
<array>
	<dict>
		<key>CFBundleURLName</key>
		<string>$(EARSHOT_BUNDLE_ID_PREFIX).earshot.setup-link</string>
		<key>CFBundleTypeRole</key>
		<string>Editor</string>
		<key>CFBundleURLSchemes</key>
		<array>
			<string>earshot</string>
		</array>
	</dict>
</array>
```

No other `Info.plist` key changes. No `LSApplicationQueriesSchemes`.

### 4.5 App layer (Foundation-typed where tests reach it)

`AppModel` (Shared):

```swift
struct LinkedAddress: Equatable { let serial: Int; let endpoint: EarmarkEndpoint }
private(set) var linkedAddress: LinkedAddress?
private(set) var linkMessage: String?
@ObservationIgnored private var pendingLinkURL: URL?
@ObservationIgnored private var linkSerial = 0
private let linkLogger = AppLogger.app("setup-link")

/// false when the URL is not an earshot:// link (the caller passes it on).
/// Otherwise applies SetupLink.disposition and returns true.
func takeSetupLink(_ url: URL) -> Bool
func dismissLinkMessage()
/// For tests: the linked address text, or nil.
var linkedAddressText: String? { linkedAddress?.endpoint.description }
```

`SetupViewModel`: `init(mode:services:notice:hasStoredToken:linkedAddress: EarmarkEndpoint? = nil, onSaved:)`
(calls `form.fillAddressFromLink` when given), `func useLinkedAddress(_ endpoint: EarmarkEndpoint)`,
`var linkNoticeText: String? { form.linkNoticeText }`.

`SettingsViewModel`: `init(services: AppServices, earmarkTransport: (any HTTPTransport)? = nil)`
(nil means `services.transport`), `private(set) var holderText: String?`.

No new preference key, no new Keychain item, no new file.

### 4.6 `apps/FAMILY-SETUP.md`

Plain operator prose (no em-dashes), placeholders only: `Alex` for the
person, `alex-phone` / `alex-mac` for labels, `earmark.example.invalid` or
`<earmark-host>` for the host, `192.0.2.x` for every address, `<...>` for
keys and tokens. These second-level headings, exactly and in this order (the
doc test checks them):

1. `## 1. Before you start` — what the person needs (an iPhone on iOS 26 or
   a Mac on macOS 26, an Apple Account, the WireGuard app from the App Store,
   TestFlight), and that each device gets its own token and WireGuard peer,
   so one lost phone is cut off alone (D-7).
2. `## 2. A WireGuard peer that reaches only earmark` — a new key pair per
   device (made in the device's WireGuard app, or with `wg genkey` on the
   server and the `.conf` AirDropped to the device and then deleted); the
   server's `[Peer]` with the device's public key and `AllowedIPs =
   192.0.2.21/32`; the device's `[Peer]` with `AllowedIPs` set to earmark's
   address only (`192.0.2.10/32`, plus the DNS server's `/32` if the name is
   resolved through the tunnel); a server firewall rule that lets the peer's
   address reach only earmark's address on TCP 443 (and DNS, port 53, if
   used) and drops the rest (an `nftables` example with placeholders), with
   the sentence that the device's `AllowedIPs` is not a control because the
   person can edit it, and the server rule is what limits them; On-Demand
   for Cellular and Wi-Fi as in `APPLE-SETUP.md` section 6; the check that
   `https://<earmark-host>/healthz` loads and that another address on the
   network does not (`curl -m 5 http://192.0.2.1/` times out).
3. `## 3. The certificate profile` — AirDrop the CA's `.cer` (never its
   private key); iPhone: install under VPN & Device Management, then turn on
   full trust under Certificate Trust Settings; Mac: Keychain Access, Always
   Trust, as `APPLE-SETUP.md` section 8; why it matters (the CA can vouch
   for any site on that device, so keep its key off the network; a CA with a
   name constraint limited to the earmark host is safer if you can make
   one).
4. `## 4. The TestFlight invitation` — builds are uploaded as internal only
   (`RELEASE.md` section 4), so the person becomes an App Store Connect user:
   Users and Access, add their Apple Account email, the role with the least
   access that still lists them as a tester, and access to the earshot apps
   only; once they accept, add them to an internal group (for example
   `Family`) of each app they use; they install TestFlight and accept; a
   build stops opening 90 days after upload. Say plainly that being a user
   lets them see what that role allows in your account, and that
   external testing would need Apple's review of a build that cannot work
   without your server.
5. `## 5. Issuing a token` — `earmark token add alex-phone` on the Spark
   (labels: 1 to 32 of `a-z`, `0-9`, `-`); how the token reaches the person:
   AirDrop it as a text file or show it in person, they paste it into
   earshot, then the file is deleted; never by email or SMS, never in the
   setup link or the QR code; check it with the `curl ... /v1/whoami` line
   (as the checklists do), which answers the label.
6. `## 6. The setup link and QR code` — the link format with one full
   example, `earshot://setup?url=https%3A%2F%2Fearmark.example.invalid`; the
   one-line Python command that builds it
   (`python3 -c 'import sys, urllib.parse; print("earshot://setup?url=" + urllib.parse.quote(sys.argv[1], safe=""))' https://earmark.example.invalid`);
   making a QR code on the Mac with the Shortcuts app (a Text action holding
   the link, then Generate QR Code, then Quick Look), shown on your screen
   only; the person scans it with the iPhone's Camera app and taps the
   banner; on a Mac the person pastes the link into Safari's address bar and
   allows it to open earshot; the link only fills the address on the first
   setup screen, never sets anything else, and is refused once earshot is
   set up; if it does not open, they type the address.
7. `## 7. What to tell the person` — what earshot does; that audio and
   transcripts go only to your earmark over WireGuard and stay on their
   device otherwise; that while a job runs their audio and transcript are on
   your Spark and you could read them, and earshot deletes each job once
   the result is on their device (DESIGN section 7); the setup steps (open
   the link or scan the code, paste the token, Check, Save; allow the
   microphone and notifications); that Settings shows whose token is stored;
   that the token screen means "ask me for a new token" and that nothing on
   the device is lost meanwhile; to share by AirDrop or Save to Files only
   (`APPLE-SETUP.md` section 7); TestFlight updates.
8. `## 8. Replacing a token (rotate)` — `earmark token rotate alex-phone`
   (confirm the exact command with `earmark token --help`); the old token
   stops at once; earshot shows the token screen the next time it talks to
   earmark; they enter the new token and Save; work that was waiting
   continues with the same jobs, nothing is sent again.
9. `## 9. Cutting someone off (revoke)` — in order: `earmark token revoke
   alex-phone` (immediate 401; earmark deletes that token's jobs unless you
   keep them), remove their WireGuard `[Peer]` and reload, remove them from
   the TestFlight group and, if they should not keep it, from Users and
   Access; what they see (the token screen; recordings, transcripts and
   notes stay on their device and can still be read; nothing is sent);
   if you later give them a new token, recordings that were waiting are sent
   again and transcribed; a deletion they had queued may stay on earmark if
   you kept the old jobs, so remove those yourself.

The doc may also hold a short intro paragraph before section 1.

## 5. Behaviour and edge cases

### 5.1 `SetupLink.parse` order

1. `url.absoluteString.utf8.count > 2048` → `.tooLong`.
2. `URLComponents(url: url, resolvingAgainstBaseURL: false)` is nil →
   `.notSetupLink`.
3. `scheme?.lowercased() != "earshot"` → `.notSetupLink`.
4. `host?.lowercased() != "setup"` → `.notSetupLink` (covers `earshot:setup`).
5. `user != nil || password != nil || port != nil` → `.notSetupLink`.
6. `percentEncodedPath != ""` → `.notSetupLink` (so `setup/` is refused).
7. `percentEncodedFragment != nil` → `.notSetupLink`.
8. `queryItems` nil or empty → `.missingAddress`.
9. `queryItems.count != 1` or the one item's `name != "url"` (exact) →
   `.extraFields`. (A `token` item, a repeated `url`, an empty item from
   `?&url=`, and `URL=` all land here.)
10. The value is nil or `""` → `.missingAddress`.
11. Any Unicode scalar of the value outside `0x21...0x7E` → `.unsafeCharacters`.
12. `ServerAddress.parse(value)` fails with `p` → `.address(p)`.
13. Success: the endpoint (its `description` is the normalized form, for
    example trailing slashes dropped).

### 5.2 Where a link applies

- `AppModel.takeSetupLink(url)`: if `!SetupLink.isSetupLink(url)` return
  false. Else switch `SetupLink.disposition(for: url, route: route)`:
  `.fill(e)`: `linkSerial += 1`, `linkedAddress = LinkedAddress(serial:
  linkSerial, endpoint: e)`, `linkMessage = nil`, log `setup link accepted`;
  `.wait`: `pendingLinkURL = url` (a later link replaces an earlier one);
  `.refuse(p)`: `linkMessage = p.message`, log `setup link refused` with
  `p.kind`. Return true. Never log the URL or the address.
- `launch()`: after the route is set (and after the Mac's folder hook), if
  the route is not `.setup(.firstRun, _)` set `linkedAddress = nil`; then if
  `pendingLinkURL` is set, clear it and call `takeSetupLink` with it.
- `makeSetupModel(mode:)`: passes `linkedAddress?.endpoint` only when the
  resolved mode is `.firstRun`.
- `SetupHost` (RootView): `.onChange(of: app.linkedAddress)` calls
  `setup.useLinkedAddress(new.endpoint)` when the new value is non-nil, so a
  link that arrives while the first-run screen is up fills the field without
  rebuilding the model (what the user typed in the token field stays).
- The link never starts a check and never saves. A check in progress is
  undone by the address change (the form's generation rule).
- `changeServer` and `replaceToken` sheets never take a link: the route is
  `.ready` (or a non-first-run setup route) when they show, so the link is
  refused with `alreadySetUp`. This is the rule that keeps a crafted link
  from sending the stored token (a blank token field checks the stored token
  in `changeServer` mode) to another host.
- The alert: `RootView` shows `.alert("Setup link", isPresented:)` bound to
  `linkMessage != nil`, one OK button that calls `dismissLinkMessage()`,
  message `Text(verbatim: linkMessage)`. On the Mac the library window shows
  it (that is where `RootView` lives).
- Mac: `EarshotMacApp`'s existing `onOpenURL` becomes
  `if !delegate.app.takeSetupLink(url) { delegate.importer.receive([url]) }`.
  Scene modifiers are unchanged. iPhone: `PhoneRootView` adds
  `.onOpenURL { url in _ = model.takeSetupLink(url) }`.

### 5.3 The setup screen with a linked address

`SetupView` shows `model.linkNoticeText` (when non-nil) as a footnote under
the address field, in the address section. Editing the address so it no
longer equals the linked text hides the notice.

### 5.4 Whose token (settings)

`SettingsViewModel.load()`, after `applyTokenState(state)`:

- If the state is not `.present`, or `StoredConfiguration.endpoint` is nil:
  `holderText = nil`, no request.
- Else `holderText = TokenHolderStatus.checking.text`; read the token off
  the main actor (`Task.detached { try? store.read() }`); nil → `holderText
  = nil`; else `holderText = (try? await TokenHolder.lookUp(endpoint:token:
  transport:))?.text` (nil when cancelled).
- The transport is `earmarkTransport` (from `AppModel.makeSettingsModel`,
  which passes `self.earmarkTransport`), so a 401 here also sends the app to
  the token screen, as every other later request does.
- `SettingsView` shows `holderText` with `Text(verbatim:)` right under
  `tokenStatusText`. The existing `tokenStatusText` strings do not change.
- The label is untrusted text: it is shown verbatim only after
  `displayLabel` (no control, format or separator characters, at most 64
  scalars), never as a link, never logged.

### 5.5 401 and the rotated token (pinned, unchanged behaviour)

See 2.1. The tests in section 6 pin: the state file before and after a 401
pass is byte-identical, the meeting folder's file list and the audio bytes
are unchanged, the status is `.waitingForEarmark(.tokenRejected)`, the
iPhone transcriber's `tokenRejected` closure ran once; and a later pass with
a different token polls the same job id with `Authorization: Bearer
<rotated token>`, sends no `POST`, writes the transcript (or notes), then
sends the DELETE.

### 5.6 Mac summaries after a new token

`MacLibraryModel.connect(recorder:)`:

```swift
recorder.onDeliveryPassFinished = { [weak self] in
    previous?()
    self?.refresh()
    self?.runSummaryPass()
}
```

A summary pass resumes only a saved summary state an app wrote and never
submits a summary the user did not ask for (4.12), so running it after every
delivery pass (each stop, launch, folder choice and now token Save) has no
other effect. `runSummaryPass` already does nothing until the route is
ready: it already starts with `guard isReady() else { return }` (line ~520).

### 5.7 iPhone recording banner on the token screen

`RootView`'s `.setup` case on iOS:

```swift
case .setup:
    #if os(iOS)
    VStack(spacing: 0) {
        RecordingBanner()
        SetupHost(app: model)
    }
    #else
    SetupHost(app: model)
    #endif
```

`RecordingBanner` (iOS/App/Recording) reads `@Environment(RecorderModel.self)`
and shows, only while `recorder.canStop`, one row: "A recording is running
(" + `recorder.elapsedText` + "). It keeps recording until you stop it." and a
"Stop Recording" button that runs `await recorder.stopTapped()`. It shows
nothing otherwise. `PhoneRootView` already injects the recorder into the
environment above `RootView` (EarshotiOSApp).

### 5.8 Logging

Only through `AppLogger`, fixed text plus `SetupLinkProblemKind`. No URL,
address, label or token in any log line.

### 5.9 Traps (from the brief)

- No `try` inside `#require(...)`/`#expect(...)`: assign first, then
  `#require` the value.
- No string interpolation in `@Test("...")` display names or other trait
  arguments.
- Raw strings (`#"..."#`) for regexes and for links with `%` and `\` in tests.
- No captured `var` in `@Sendable` closures (handlers in FakeTransport): use
  a lock-protected box or a `let`.
- No `@MainActor` static `let`, and no default-argument closure, that
  awaits a nonisolated async function.
- No API unavailable on macOS in Shared code (`RecordingBanner` is iOS-only
  and referenced under `#if os(iOS)`).
- Logging only through `AppLogger`.
- Never the iCloud service words in any app-layer config or Swift file.

## 6. Tests

All EarshotCore tests use `FakeTransport` and `FakeClock`; no socket, no
sleep. Shared fakes stay in `Tests/EarshotCoreTests/Fakes` and `Support`.
Each test below observes one branch.

### A1. `apps/FAMILY-SETUP.md` is the runbook (brief criterion 1)

`FamilySetupDocTests` (reads the file through `RepoFiles.packageRoot`):

- `hasEverySectionInOrder`: the nine headings of 4.6 appear exactly, in
  order.
- `namesTheTokenCommands`: contains `earmark token add`, `earmark token
  revoke`, `earmark token rotate`, and `/v1/whoami`.
- `coversTheBriefsTopics`: contains `AllowedIPs`, `Certificate Trust
  Settings`, `TestFlight`, `Internal`, `earshot://setup?url=`.
- `urlsUsePlaceholderHosts`: every `https://` or `http://` URL's host is a
  `<...>` placeholder, ends in `.invalid`, is `192.0.2.N`, or ends in
  `apple.com` or `wireguard.com`.
- `addressesAreDocumentationAddresses`: every dotted IPv4 quad in the file
  is in `192.0.2.0/24`.
- `noKeyOrTokenLikeStrings`: no run of 32 or more characters from
  `[A-Za-z0-9+/=_-]`.
- `setupLinkExamplesParseWithoutToken`: every `earshot://` link in the file
  parses with `SetupLink.parse` to success, and none contains `token`.

Verifier also reads it against section 4.6 (by reading: no real name, the
honesty paragraph of section 7, revoke order).

### A2. 401: token screen, plain message, no data lost; a rotated token resumes (criterion 2)

Existing, unchanged (cited): `AppRoutingTests` (afterTokenRejected),
`TokenRejectionWatchTests`, Shared `AppModelTests.rejectedTokenRoutesToTokenScreen`
(the exact message), `MacTranscriberStatusTests.tokenRejectedShowsWaiting`.

New, `FamilyTokenTranscriptionTests`:

- `phoneRevokedTokenKeepsJobAndFiles`: saved `.waiting` job; 401 to the
  poll; afterwards `.earmark.json` bytes, the folder's file list and the
  audio bytes equal the before values; last status
  `.waitingForEarmark(.tokenRejected)`; `tokenRejections == 1`; no POST.
- `phoneRevokedUploadKeepsAudio`: a pass starts a background upload;
  `uploadFinished` with a 401 response; saved state still `.submitting`;
  audio bytes unchanged; `tokenRejections == 1`.
- `phoneRotatedTokenResumesSameJob`: after the 401 pass, `h.token =
  TestEnv.rotatedToken`, `h.scriptDone()`, `runPass()`: the next request is
  `GET /v1/jobs/<same id>` with `Bearer test-token-not-real-0002`; no POST;
  `transcript.json` exists; a DELETE was sent; status `.done`.
- `macRevokedTokenKeepsJobAndFiles` and `macRotatedTokenResumesSameJob`: the
  same two for `MacTranscriber` with an in-person meeting and a state the
  app wrote (`started_at` set).

New, `FamilyTokenSummaryTests` (`SummaryHarness`, iPhone locator):

- `revokedTokenKeepsSummaryJob`: saved `.waiting` summary; 401; state bytes
  unchanged; no `notes.md`; status `.waitingForEarmark(.tokenRejected)`.
- `rotatedTokenResumesSummary`: then the rotated token; the pass polls the
  same job id with the new bearer, writes `notes.md`, deletes the job, and
  sends no `POST /v1/summaries`.

App layer (CI): Shared `AppModelTests.settingsLookup401RoutesToTokenScreen`
(ready app; stub answers `/v1/whoami` 401; `makeSettingsModel().load()`;
`model.screen == .setup` and `noticeText` is the token-rejected message).
Mac summary resume after Save (5.6) and the iPhone banner (5.7): by reading
plus device checks V-7 and V-8.

### A3. 404 for a job the token may not read is lost, never retried forever (criterion 3)

Existing (cited): `JobRunnerResubmitTests.atMostThreeResubmits`,
`resubmitCountSurvivesReload`, `MacTranscriberStatusTests.lostShowsLost`,
`EarmarkDeletionQueueTests` (404 and 410 drop the entry).

New, `FamilyTokenLostTests` (every GET for any job answers
`JobScript.error(404, "job not found")`, every POST is accepted):

- `phoneOtherHoldersJobEndsLost`: a saved `.waiting` job; one pass;
  exactly 3 POSTs; last status `.failed(.lost)`; saved phase `.failed`,
  `resubmits == 3`.
- `phoneLostJobStaysLostAcrossPasses`: then a second `runPass()` on the same
  transcriber and a pass on a new transcriber built on the same folder
  (a relaunch): zero new requests; status still `.failed(.lost)`.
- `macOtherHoldersJobEndsLostAndStays`: the same two steps for
  `MacTranscriber` (3 POSTs, then zero).
- `summaryOtherHoldersJobEndsLostAndStays`: the same for `PhoneSummarizer`
  (a saved `.waiting` summary the user started; 3 summary POSTs; failed;
  then a pass and a new summarizer send nothing).
- `retryStartsALostJobOver` (one test, iPhone): after lost, `retry(folderName:)`
  sends a new upload. Proves the only way out is the user's.

### A4. Settings shows whose token is stored (criterion 4)

`TokenHolderTests`:

- `namedLabelIsShownVerbatim` (`alex-phone` → "The stored token belongs to alex-phone.")
- `operatorLabelIsShownAsIs`
- `labelIsTrimmed`
- `blankLabelIsUnnamed`
- `missingLabelIsUnnamed` (body `{"api_version":"1.3"}`)
- `nonStringLabelIsUnnamed` (`{"label": 7}`)
- `controlCharacterLabelIsNotShown`
- `bidiOverrideLabelIsNotShown` (U+202E)
- `lineSeparatorLabelIsNotShown` (U+2028)
- `overlongLabelIsNotShown` (65 scalars; 64 is shown, `longestLabelIsShown`)
- `whoami404IsNotReported`
- `whoami401IsRejected`
- `noResponseIsUnreachable`
- `status503IsUnreachable`
- `status500IsUnreachable`
- `unreadableBodyIsUnnamed` (200 with `[]`)
- `otherStatusIsUnnamed` (403)
- `lookUpSendsOneGetWithBearer` (one request, `GET /v1/whoami`, the bearer)
- `lookUpRethrowsCancellation` (cancelled task: throws `CancellationError`,
  no request)
- `textsNeverHoldTheToken` (every status's text lacks `TestEnv.tokenText`)

Shared `SettingsViewModelTests` (CI, stub URLProtocol):

- `showsWhoseTokenFromWhoami` (healthy stub: "The stored token belongs to alex."; one `GET /v1/whoami` with the bearer)
- `noTokenAsksNothing` (no stored token: `holderText == nil`, no request)
- `rejectedTokenShowsRejectedText` (401 stub)

### A5. The setup screen takes the URL from a link; the token is never in it (criterion 5)

`SetupLinkTests`, one per branch of 5.1:

- `acceptsEncodedLink`, `acceptsUnencodedLink`, `acceptsUppercaseSchemeAndHost`,
  `keepsPortAndPathPrefix` (`...%3A8443%2Fearmark` → `https://earmark.example.invalid:8443/earmark`),
  `normalizesTrailingSlash`
- `refusesOverlongLink`
- `refusesOtherScheme` (`https://setup?url=...`)
- `refusesOtherHost` (`earshot://config?url=...`)
- `refusesOpaqueForm` (`earshot:setup?url=...`)
- `refusesUserAndPassword`, `refusesPort`, `refusesPath` (`setup/`),
  `refusesFragment`
- `refusesNoQuery`, `refusesNamelessValue` (`?url`), `refusesEmptyValue` (`?url=`)
- `refusesTokenField` (`&token=...` → `.extraFields`)
- `refusesRepeatedURL`, `refusesEmptyExtraItem` (`?&url=`), `refusesUppercaseFieldName`
- `refusesTrailingNewline` (`%0A` → `.unsafeCharacters`),
  `refusesBidiOverride`, `refusesSpace` (`%20`)
- `refusesHTTP` (`.address(.notHTTPS)`), `refusesCredentialsInAddress`
  (`.address(.hasCredentials)`), `refusesQueryInAddress`
  (`.address(.hasQueryOrFragment)`), `refusesEmptyHashInAddress` (`%23`)
- `makeEncodesEverythingButUnreserved` (exact text for
  `https://earmark.example.invalid:8443/earmark`), `makeRoundTrips`
- `messagesNeverHoldTheLink` (no message contains `earmark.example.invalid`)
- `isSetupLinkChecksSchemeOnly` (true for an invalid `earshot://x`, false
  for a `file:` URL)

`SetupLinkDispositionTests`: `fillsOnFirstRun` (also with a notice),
`waitsWhileLoading`, `refusesOnReady`, `refusesOnReplaceToken`,
`refusesOnChangeServer`, `refusesOnFolderChooser`, `invalidLinkIsRefusedEvenOnFirstRun`.

`SetupFormLinkTests`: `fillSetsNormalizedAddress`, `fillUndoesACheck`
(accepted → editing, generation bumped), `fillKeepsTokenText`,
`fillRefusedOutsideFirstRun` (returns false, address unchanged, for
`replaceToken` and `changeServer`), `noticeShowsUntilAddressIsEdited`,
`fillNeverStartsACheck` (status `.editing`, `readyToSave == nil`).

`SetupLinkSchemeTests`: `bothAppsDeclareTheSetupScheme` (exactly one URL
type on each, the 4.4 dictionary, scheme equal to `SetupLink.scheme`),
`urlTypesMatchBetweenApps`.

Shared `AppModelTests` (CI): `setupLinkFillsFirstRunAddress`,
`setupLinkBeforeLaunchIsHeld` (take before `launch()`; after it the first
run model's `addressText` is the link's), `setupLinkWhenReadyIsRefused`
(`linkMessage` is the already-set-up text; stored server unchanged),
`setupLinkWithTokenIsRefused` (`linkMessage` is the invalid text, setup
model's address empty), `nonSetupURLIsNotTaken` (`takeSetupLink` of a
`file:` URL is false).

### Criteria of my own

- **O1. The Mac Info.plist change does not weaken step 22's checks.**
  `MacBundleTypeTests` keeps every other assertion (document type, no
  `NSDocumentClass`, no `UTImportedTypeDeclarations`); `SetupLinkSchemeTests`
  pins the URL type exactly. `apple_config.py --check` still passes (no new
  entitlement).
- **O2. An iPhone recording can be stopped from the token screen.** Device
  check V-8 (view-only code, right by reading).
- **O3. Mac summaries resume when a token is saved.** Device check V-7.

## 7. Verification

In the sandbox:

```
make check
cd apps/EarshotCore && swift test --filter 'SetupLink|SetupFormLink|TokenHolder|FamilyToken|FamilySetupDoc|MacBundleType'
python3 -I apps/ci/apple_config.py --check
git diff --stat apps...HEAD
git diff apps...HEAD -- apps/iOS/Support/EarshotiOS.entitlements apps/macOS/Support/EarshotMac.entitlements apps/project.yml apps/ci .github bin python tests etc install.sh   # empty
grep -rniE 'icloud|ubiquit|cloudkit' apps/iOS apps/macOS apps/Shared   # no new hit
grep -rn 'print(\|NSLog\|os_log' apps/Shared/Sources apps/iOS/App apps/macOS/App | grep -v OSLogSink   # none
```

The verifier also checks by reading: no URL, address, label or token is
logged; `holderText` and `linkMessage` are shown with `Text(verbatim:)`;
the link is refused outside first run; `FAMILY-SETUP.md` against 4.6.

CI's macOS job (`make check-apple`) proves both apps compile with the new
`Info.plist` keys, the Shared tests of section 6 pass in the simulator and
on the Mac, and the built Mac app still has no Debug menu.

On a device (UNVERIFIED in the sandbox; action, then expected result):

- **V-1** Fresh iPhone install, setup screen showing. Scan a QR code of
  `earshot://setup?url=https%3A%2F%2F<earmark-host>` with the Camera app and
  tap the banner. → earshot opens on setup with the address filled, the
  notice "This address came from a setup link…", an empty token field, and
  no check run.
- **V-2** Same, but with earshot not running (swiped away). → it launches
  and the address is filled once setup shows.
- **V-3** On a set-up iPhone, scan the same code. → alert "earshot is
  already set up. To use another earmark address, open Settings and change
  it there."; Settings shows the old address.
- **V-4** Scan a code of a link that adds `&token=x`. → alert "This setup
  link is not valid. Ask the operator for a new one, or type the address.";
  nothing filled.
- **V-5** Mac, fresh container: paste the link into Safari's address bar,
  allow it to open earshot. → the library window opens on setup with the
  address filled. With earshot set up: → the alert of V-3 in the library
  window. Double-clicking a `.earshotmeeting` still opens the import sheet.
- **V-6** Settings on the iPhone and on the Mac. → "The stored token belongs
  to alex-phone." (or `alex-mac`); with Wi-Fi off and WireGuard down on the
  iPhone → "Could not reach earmark to ask whose token this is."
- **V-7** Mac: Summarize a meeting; while it shows Summarizing, run
  `earmark token rotate alex-mac` on the Spark. → the token screen appears;
  enter the new token, Check, Save, without switching apps. → the summary
  finishes (Summarized) without another Summarize; the earmark log shows no
  second `POST /v1/summaries`.
- **V-8** iPhone: start recording; on the Spark revoke the phone's token;
  bring a pass about (lock and unlock the phone). → the token screen shows
  "A recording is running (…)" with Stop Recording; Stop. → after a new
  token is saved the recording appears in the list and uploads.
- **V-9** iPhone: a meeting waiting for its transcript; `earmark token
  rotate alex-phone`; enter the new token. → the row goes to Transcribing
  and Done without "Uploading".
- **V-10** A family device on its WireGuard peer: `https://<earmark-host>/healthz`
  loads; another host on the network (for example the router's web page)
  does not.
- **V-11** App Store Connect: the family member's role lists them under
  Invite Testers; they install from TestFlight. Shortcuts' Generate QR Code
  makes a code the iPhone Camera reads.

## 8. Deviations

- **D-1 (from the brief's wording).** "A link or QR code" is met with a
  custom-scheme link the operator renders as a QR code for the iPhone's own
  Camera app. The app does not scan QR codes (no camera use, no entitlement,
  no usage string).
- **D-2 (existing test edited).** `MacBundleTypeTests.noDocumentClassOrURLTypes`
  asserted the Mac has no `CFBundleURLTypes` (step 22). It is renamed
  `noDocumentClassOrImportedTypes` and loses only that line; the URL type is
  pinned exactly by the new `SetupLinkSchemeTests`. The brief does not name
  this test; the orchestrator's instruction allows the `CFBundleURLTypes`
  entry, which that assertion forbids.
- **D-3 (DESIGN.md, edited by this plan).** 4.1 Tokens: the apps' 401,
  rotation, revocation and 404 behaviour. 4.4 step 22 Declaration and
  Receiving: the one URL type, and setup links go to `AppModel`. 4.5: a new
  "Pinned by step 24" block (setup link, where it applies, whose token,
  resuming). 4.12 Summaries: a pass also runs after each delivery pass.
- **D-4.** Two gaps found while checking "what is already true" are closed
  in this step (Mac summary resume, iPhone Stop on the token screen). They
  are small, wiring only, and in the brief's spirit ("resumes work", "loses
  no local data").

## 9. Out of scope

- Any change to earmark or to the contract.
- Making the QR code or the link inside the apps (the runbook uses Python
  and Shortcuts).
- Universal links (need a public domain and an associated-domains
  entitlement).
- Storing or caching the `whoami` label; showing it on the setup screen.
- `keychain-access-groups` on the Mac (the operator's open decision from
  step 23).
- Moving the device checks into `apps/LIVE-CHECKLIST.md` (the orchestrator
  does that from the verifier's UNVERIFIED list).
- Retiring the CLI (step 25).

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option.

1. **No QR scanning in the app.** A custom URL scheme link
   (`earshot://setup?url=...`) shown as a QR code that the iPhone's Camera
   app opens. No camera entitlement or usage string.
2. **The link carries the URL only,** never a token, and the parser refuses
   any other field.
3. **The link applies only on the first-run setup screen** and only fills
   the address; it never checks or saves. Elsewhere it is refused, so a
   crafted link cannot redirect the stored token.
4. **Both apps register the scheme** (the Mac too, for family members with
   a Mac); the step 22 test assertion against Mac URL types changes (D-2).
5. **The `whoami` label is asked live** each time Settings loads, through
   the 401 watch, and not stored.
6. **Family members are TestFlight internal testers** (App Store Connect
   users with least access), because builds are uploaded internal-only and
   external testing needs Apple's review.
7. **One token and one WireGuard peer per device**, labelled
   `<name>-phone` / `<name>-mac`, so a lost device is cut off alone.
8. **The iPhone token screen shows a running recording with Stop.**
9. **Mac summaries resume after the token is saved** (summary pass after
   each delivery pass).
10. **The rotate command** is written as `earmark token rotate <label>`,
    with an instruction to confirm it with `earmark token --help`; it could
    not be checked from the sandbox.
