# Step 24v: iPhone share extension

**For the operator: nothing blocks the step, no decision in section 2 of the
design changes, and no answer is needed.** The step needs exactly the two
approved entitlements and no other capability. Choices the brief left to the
planner are made below and recorded in `apps/DESIGN.md` (4.5, 4.17, the new
4.18, section 5 rule 2, section 6, section 8). The ones worth knowing:

- **No token migration is needed, and none is written.** Apple's
  documentation (Findings 1) says an app with no Keychain group stores items
  in its app ID group, and that an app's first `keychain-access-groups` entry
  becomes its default. The approved group `<Team ID>.<prefix>.earshot.ios` is
  the iPhone app's own app ID, so the token is already in it. The update
  never reads, rewrites, moves or deletes the token, so no migration can
  fail halfway or lose it. What the app does on its first launch after the
  update is publish a small **share setup** (the earmark URL, glossary and
  language) as a second device-only Keychain item. Until it has done that,
  the extension says "Open earshot first, then share the link again."
- **The extension's copy of the settings goes in the Keychain, not the App
  Group.** The brief allows only waiting links and job handoffs in the App
  Group container. The extension needs the earmark URL and the options that
  Add Link sends, and the Keychain is the only other shared place.
- **The time limit is 10 seconds for one request.** The extension sends
  `POST /v1/links` alone, without asking `whoami` first. An older earmark
  answers 404, and the app later shows 24u's fixed "cannot transcribe links
  yet" message.
- **CI's simulator run signs both iPhone targets from an empty entitlements
  file**, which is exactly what it signs the app with today. It cannot test
  the two groups without a team, and the default Keychain group is the app ID
  either way. The groups are checked in the files by `make check` and on a
  device. This changes `apps/ci/check-apple.sh` only. `ci.yml` is unchanged,
  so no host action is needed.

## Orchestrator notes (2026-12-09)

The operator said today that the apps will be renamed "SoundMargin" in a
later step that is not yet briefed. This step keeps the name "earshot", as the
app shows today, and is planned so that the rename is cheap:

- The extension's name in the share sheet comes from the same single setting
  as the app's: `INFOPLIST_KEY_CFBundleDisplayName: earshot` under the
  project-level `settings.base` of `apps/project.yml`. No target sets it, and
  a test pins that (6.1).
- Every user-facing string of the extension is in one EarshotCore type,
  `ShareText`. Every string that names the app is built from
  `ShareText.appName`, so the rename changes one constant (plus the project
  setting). The extension's Swift code holds no literal user-facing text.
- Bundle identifiers, the App Group (`group.<prefix>.earshot.ios`) and the
  Keychain group keep "earshot". So do the share setup's Keychain service
  name (`earshot.earmark`, the token's) and the Info.plist key
  `EarshotAppGroup`. Users never see any of these.

## Orchestrator additions (2026-12-09)

After the plan was written, the orchestrator asked for an amendment, using
facts the earmark session sent from earmark's source (`sources.py`,
`youtube/links.py`, `resolve/apple.py`, `jobs.py` `_link_dedupe_key`). The
problem: the YouTube app puts a fresh `si` item on each share, so comparing
links by their text made "shared twice gives one item" fail in the normal
YouTube case. The amendment compares links by a **link identity** that
follows earmark's rules: a YouTube video id; an Apple Podcasts store, show
and episode; or the text without its `#fragment`. The identity is computed
from the text on every read, so no stored format changes. The sections
changed are listed under "Amended sections" at the end of this note.

Fixes after verification: DESIGN.md's section 5 heading was restored; the
adopt test was renamed `ruleThreeAdoptsWhenThePromptAndLanguageMatch`; one long
line in `APPLE-SETUP.md` was wrapped.

The `loadObject` completion handler in `ShareExtensionModel.firstURLText()` is
marked `@Sendable`, so it cannot be inferred main-actor isolated and trap off the main queue.

What the contract pins, and what rests only on earmark's word (checked
against `apps/contract/api-v1.md` section 19):

| Fact | Where |
|---|---|
| The duplicate key is the token holder, the same link, `initial_prompt` and `language` | Contract: "A request identical to one of the same token holder's ... Identical means the same link, the same `initial_prompt` and the same `language`". That the key holds the source and a canonical URL is earmark's word. |
| One YouTube video in any of its link forms is the same link | Contract: "one YouTube video in any of its link forms (`youtu.be/<id>`, `youtube.com/watch?v=<id>`, `/shorts/<id>`, ...)". The hosts `m.`, `music.` and `youtube-nocookie.com`, the forms `/live/`, `/embed/`, `/v/`, dropping every query item but `v`, and the 11-character id are earmark's word. |
| One Apple episode in the same store is the same link, whatever its slug or extra parameters | Contract: "one Apple episode in the same store, whatever the link's slug or extra parameters". The hosts `podcasts.apple.com` and `itunes.apple.com` and the path `/<cc>/podcast/[<slug>/]id<show>?i=<episode>` are earmark's word. |
| A direct link is the same apart from its `#fragment` | Contract: "a direct link with the same text apart from its `#fragment`". |
| `POST /v1/links` contacts nothing before it answers | Contract: "The server classifies the link without contacting anything." "Well under a second" is earmark's word. |
| A show link, a channel, a playlist and a bad id are refused with fixed 422 texts | Contract: the section 19 table ("This links to a whole show...", "This YouTube link is not a single video...", "This YouTube link has no valid video id."). |

Where a rule rests only on earmark's word, the local rule is safe either way.
A link that does not parse cleanly falls back to the direct rule, which is
never less strict than text equality. A link that the local rule accepts but
earmark would refuse is answered with a 422, and a refused link never becomes
an item.

**Amended sections:**
- this section (new);
- 2 (Findings item 3, item 7);
- 3 (Files 1 and 2);
- 4.6 (`LinkIdentity`, `madeLinks`);
- 5.1;
- 5.4 (rules 3 and 4, the "One library item" paragraph);
- 5.11 (one bullet);
- 6.1 (the "shared twice" row);
- 6.2 (one new row);
- 7.3 (V3, V4, new V13);
- 8 (new item 8);
- 9 (item 4).

`apps/DESIGN.md` 4.18's import bullet is changed to match.

## 1. Outcome

The iPhone app embeds a share extension, `EarshotShare`, that the share sheet
offers as "earshot" for exactly one web link: from Safari, the YouTube app and
Apple Podcasts, but not for photos, files or plain text. Tapping it shows a
small sheet. The extension checks the link with 24u's rule and reads the token
and the share setup from the Keychain group it shares with the app. It writes
a handoff file in the App Group folder and sends `POST /v1/links` once, with a
10-second timeout. It then shows one line: sent; earmark's refusal text
verbatim; that earshot will send the link later; or "Open earshot first".
When the app next becomes active, its link pass imports every handoff into
24u's ledger: one item per link, whoever sent it. A job the extension started
is followed and not sent again, a saved link is sent, and the meeting appears
as 24u makes it. The app and the extension each hold exactly the App Group and
the Keychain group. `apple_config.py` and its tests allow those two and nothing
else, and the extension has its own privacy manifest. `RELEASE.md`,
`APPLE-SETUP.md`, `DESIGN.md` and `LIVE-CHECKLIST.md` are updated. The Mac is
unchanged: no file under `apps/macOS` or `apps/Shared/Sources` changes.

## 2. Findings

What was checked, and how.

1. **Keychain groups** (Apple's documentation, fetched as JSON from
   developer.apple.com: "Sharing access to keychain items among a collection
   of apps" and `kSecAttrAccessGroup`). The facts the plan rests on, quoted:
   - "The list of an app's access groups consists of the following string
     identifiers, in this order: The strings in the app's
     keychain-access-groups; The app ID string; The strings in the
     com.apple.security.application-groups."
   - "If you don't explicitly set a group, keychain services defaults to the
     app's first access group, which is either the first keychain access
     group, or the app ID when the app has no keychain groups."
   - "By default, the SecItemUpdate, SecItemDelete, and SecItemCopyMatching
     methods search all the app's access groups."
   - The app ID is "your team ID" plus the bundle ID, and "you can add
     another app signed by the same Apple Developer team to the app's
     default keychain access group".
   - "Starting in iOS 8, when an app belongs to an app group, it can also use
     this mechanism to share keychain items." An app group "can't ever be the
     default".

   The iPhone entitlements file is empty today (`apps/iOS/Support/EarshotiOS.entitlements`),
   and `KeychainItem` names no group, so today's token is in
   `<Team ID>.<prefix>.earshot.ios`. After this step the app's first group is
   `$(AppIdentifierPrefix)<prefix>.earshot.ios`, the same string, so new
   writes go to the same place. The extension's groups are that group, its own
   app ID and the App Group. Its query names no group, so it finds the token.
   No code needs the group's string, so no Team ID is built at run time;
   `$(AppIdentifierPrefix)` is filled in at signing. The Mac took the same
   approach in step 24a (DESIGN 4.5). Not checkable here: that signing accepts
   another target's app ID as a group for the extension. It does when the
   profile holds `<Team ID>.*`, as automatic signing's profiles do, but that
   is device check V1.
2. **The App Group container** (`FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`):
   "In iOS, the value is nil when the group identifier is invalid." "The
   system creates only the Library/Caches subdirectory automatically, but you
   can create others yourself." "When all the apps in a given app group are
   removed from the device, the system ... removes the corresponding group
   directory." So a reinstall starts with no `Shares` folder. The plan uses
   the folder's existence as "the app has been set up since it was
   installed". Keychain items survive a reinstall, so they cannot be used for
   that.
3. **Activation rule keys** (the `NSExtensionActivationRule` topic list):
   `NSExtensionActivationSupportsAttachmentsWithMin/MaxCount`,
   `...FileWithMaxCount`, `...ImageWithMaxCount`, `...MovieWithMaxCount`,
   `...Text`, `...WebPageWithMaxCount`, `...WebURLWithMaxCount` ("The
   maximum number of HTTP URLs that the app extension supports"),
   `NSExtensionActivationUsesStrictMatching`. The plan uses only
   `NSExtensionActivationSupportsWebURLWithMaxCount = 1`. A file URL is a
   file and not an HTTP URL, an image is an image, and plain text needs the
   Text key, so none of those activate it.
   **What each host hands an extension was not checkable here.** Safari
   shares the page's URL (and a web page, which this rule does not ask for).
   The YouTube app and Apple Podcasts are widely reported to share a
   `public.url` item, the video's or episode's link, but that is not Apple
   documentation, and both apps can change. earmark has no device record
   of it either: its Shortcut was never run on a phone. Device checks V3 and
   V4 settle it. If one of them offers only text, the extension does not appear there,
   and widening the rule to text would break the brief's "not for plain
   text". The checklist then asks the operator to report it rather than
   guess.
4. **Loading the URL** (NSItemProvider's documentation JSON):
   `func canLoadObject<T>(ofClass: T.Type) -> Bool` and
   `func loadObject<T>(ofClass: T.Type, completionHandler: (T?, (any Error)?) -> Void) -> Progress`
   (T is bridgeable: `URL`). The handler runs on an unspecified queue. The
   plan resumes a `CheckedContinuation<String?, Never>` with
   `url?.absoluteString` (a `String`, which is Sendable). It captures nothing
   else, and the provider stays on the main actor (5.8).
5. **Extension limits** (Apple's App Extension Programming Guide, archived):
   "Memory limits for running app extensions are significantly lower than
   the memory limits imposed on a foreground app"; "the system may
   aggressively terminate extensions"; "An extension that launches too
   slowly is terminated by the system"; background URL sessions are the
   documented way to outlive the extension; "If you include the
   UIBackgroundModes key in your app extension's Info.plist file, the
   extension will be rejected". Apple publishes no number for either limit.
   The plan keeps the extension small (it holds no audio and no transcript,
   does one small request, and starts its work after the first frame). It
   needs no background session, because a link that is not answered in time
   is kept in the App Group and sent by the app.
6. **XcodeGen** (`Docs/ProjectSpec.md` on GitHub): target type
   `app-extension`. A dependency's `embed` "Defaults to true for application
   target", meaning the target that lists the dependency is an application,
   as EarshotiOS is. The plan still writes `embed: true`. Project-level
   `settings.base` is inherited by every target, as `SWIFT_VERSION` already
   is. The `info:` and `entitlements:` target keys are refused by
   `apple_config.py` (FORBIDDEN_SETTINGS), so the plan uses `INFOPLIST_FILE`
   and `CODE_SIGN_ENTITLEMENTS` as the app does.
7. **The code as it is.**
   - `LinkLedger` refuses a second entry with the same link text
     (`alreadyListed`). `LinkJobStore.save` removes an entry whose job id
     another entry holds (`duplicateJob`). Three 24u tests pin that another
     text for the same video is a different link to the ledger
     (`LinkLedgerTests.addRefusesTheSameText`,
     `LinkLedgerTests.duplicateJobRemovesTheLaterEntry`,
     `LinkTranscriberTests.sameJobIdFromTwoEntriesMakesOneMeeting`), so
     the ledger's check stays on text (Deviations 8).
   - `LinkTranscriber.performPass` is the one place a pass reads the ledger.
     It runs only when `makeClient()` gives a client (set up), and it knows
     which entries are running (`tasks`).
   - `EarmarkClient.send` is `private` to `EarmarkClient.swift`, so the new
     one-request submit goes into that file's Links extension.
     `prepareLinkRequest` sets `timeout: requestTimeout` (60). `HTTPRequest.timeout`
     is a `var`.
   - `AtomicFile.write` writes `.<name>.tmp-<UUID>` and then renames, so a
     reader that skips names starting with "." never sees a half-written file.
   - `KeychainItem`, `URLSessionTransport`, `OSLogSink` and
     `DeviceFileProtection` (all in `Shared/Sources`) use no
     `UIApplication`. They can be compiled into the extension unchanged.
   - `IOSAppConfigTests.entitlementsStayEmpty` and two tests in
     `apps/ci/test_apple_config.py` assert that the iPhone entitlements are
     empty. The brief names "the entitlement allowlist and its tests", so
     those are updated.
   - `ClipboardRuleTests.noAppSourceReadsThePasteboard` scans `iOS/App` and
     `Shared/Sources` only. 24u's plan says the extension's folder must be
     added.
   - `check-apple.sh` tests the iPhone app on the simulator, ad hoc signed
     with its (empty) entitlements file, and builds Release for a device
     unsigned. Its comments and DESIGN 6 record that Xcode 27 refused to sign
     the Mac's `keychain-access-groups` ad hoc without a profile.
8. **Dead ends to avoid.**
   - Do not move or copy the token. It is already in the shared group.
   - Do not give the extension write access to the ledger
     (`Meetings/.earshot-links.json` is in the app's own container, which
     the extension cannot reach anyway).
   - Do not have the app and the extension write one shared queue file:
     `NSLock` does not work across processes. One file per share avoids
     locking.
   - Do not use a background `URLSession` in the extension. Its answer would
     arrive in the app's process, which has no handler for it.
   - Do not widen the activation rule to text or web pages.
   - Do not call `UIApplication.shared` or any `BackgroundTaskBox` in the
     extension: both are unavailable in app extensions.
   - Do not add `UIBackgroundModes` to the extension.
   - Do not import EarshotCore in any app test.

Not checkable from this sandbox, and planned from the documentation above
instead: whether Xcode's ad hoc simulator signing would take the two groups
(avoided, 5.10), the share sheet on a device, what the YouTube and Podcasts
apps hand over, Keychain sharing between the two targets, profile generation
for the new App ID, and the extension's memory.

## 3. Files

Implementation order: 1 to 3 (EarshotCore with tests; `swift test` green),
then 4 (CI scripts and their tests; `make lint` green), then 5 to 7 (app
layer, which CI compiles), then 8 (docs).

**1. EarshotCore, new sources**

- `Sources/EarshotCore/ShareText.swift`: every user-facing string of the
  extension.
- `Sources/EarshotCore/ShareSetup.swift`: `ShareSetup`,
  `ShareSetupAction`, the publish rule.
- `Sources/EarshotCore/ShareHandoff.swift`: `ShareHandoff`, `ShareInbox`,
  `ShareInboxError`.
- `Sources/EarshotCore/ShareSender.swift`: `ShareSaveReason`,
  `ShareOutcome`, `ShareSender`.
- `Sources/EarshotCore/ShareImport.swift`: `ShareImportStep`,
  `ShareImport.decide`.
- `Sources/EarshotCore/LinkIdentity.swift`: `LinkIdentity` and
  `LinkAddress.identity` (amendment).

**2. EarshotCore, changed sources**

- `EarmarkClient.swift`: in the Links extension, `submitLinkDirectly`.
- `LinkTranscriber.swift`: `LinkTranscriberEnvironment.shareInbox` (new last
  init parameter, default nil); the import at the start of `performPass`.
- `LinkMeeting.swift`: `madeLinks(in:)`, returning identities.

**3. EarshotCore tests**

New: `ShareTextTests.swift`, `ShareSetupTests.swift`,
`ShareHandoffTests.swift`, `ShareInboxTests.swift`,
`ShareSenderTests.swift`, `ShareImportPlanTests.swift`,
`LinkIdentityTests.swift`,
`ShareImportTests.swift`, `ShareExtensionConfigTests.swift`,
`LinkDirectSubmitTests.swift`, `Support/ShareFiles.swift` (helpers: a temp
group container with a `Shares` folder, `writeHandoff(...)` writing raw JSON
the way the extension does, `inboxNames()`).

Changed (support, additive): `Support/LinkHarness.swift`, where
`transcriber(...)` gains `shareInbox: ShareInbox? = nil` and passes it to the
environment.

Changed (existing tests; see Deviations 1):
- `IOSAppConfigTests.swift`: `entitlementsStayEmpty` becomes
  `entitlementsHoldOnlyTheTwoGroups`.
- `ClipboardRuleTests.swift`: the scan also covers `iOS/Share` and
  `iOS/Common`.

Fakes: the existing `FakeTransport`, `FakeClock`, `MemoryLogSink`,
`GatedTransport` and `ContractExamples` (and 24u's section 19 table parser in
`LinkFixedTextTests`; if it is private, copy the parsing into
`Support/ShareFiles.swift` and do not edit that test). Nothing new in
`Fakes/`.

**4. CI scripts** (`apps/ci`, no workflow change)

- `apple_config.py`: the share target's entitlements and manifest; the two
  iPhone groups (4.9).
- `test_apple_config.py`: the fixture tree gains the share files; the
  iPhone tests follow the new rule (4.9).
- `check-apple.sh`: the simulator run is signed from a temporary empty
  entitlements file; the extension's bundled manifest is checked (5.10).
- `test_check_apple.py`: two new tests for those two lines.

**5. Project and plists**

- `apps/project.yml`: the `EarshotShare` target; EarshotiOS gains
  `iOS/Common` in its sources and the dependency on EarshotShare (4.8).
- `apps/iOS/Support/EarshotiOS.entitlements`: the two groups.
- `apps/iOS/Support/EarshotShare.entitlements` (new): the same two groups.
- `apps/iOS/Support/Info.plist`: gains `EarshotAppGroup`.
- `apps/iOS/Support/EarshotShare-Info.plist` (new): `EarshotAppGroup` and
  `NSExtension`. It lives in `iOS/Support`, outside every target's
  `sources`. A plist inside a sources folder would be copied as a resource,
  and Xcode would then fail with two commands producing `Info.plist`.
- `apps/iOS/Share/PrivacyInfo.xcprivacy` (new): inside the extension's
  sources, so it is bundled as the app's own manifest is.

**6. iPhone app and extension code**

- `apps/iOS/Common/SharedContainer.swift` (new; compiled into both
  targets): the group identifier from Info.plist, the inbox, and
  `KeychainItem.shareSetup`.
- `apps/iOS/Share/ShareViewController.swift` (new): the principal class.
- `apps/iOS/Share/ShareExtensionModel.swift` (new): loads the URL, reads
  the Keychain, runs `ShareSender`, closes.
- `apps/iOS/Share/ShareView.swift` (new): the SwiftUI sheet.
- `apps/iOS/App/Links/ShareSetupPublisher.swift` (new): writes or removes
  the share setup.
- `apps/iOS/App/Links/LinkModel.swift`: `live` passes `shareInbox:`; new
  `syncShareSetup()`.
- `apps/iOS/App/Links/LinkDebugSupport.swift`: `forTesting` gains
  `sharesFolder: URL? = nil`; new `ShareSetupPublisher` test seam.
- `apps/iOS/App/Transcription/PhoneRootView.swift`: calls
  `links.syncShareSetup()` on `.active`, `.background` and a route change.

**7. iPhone app tests (CI)**

- `apps/iOS/Tests/ShareExtensionBundleTests.swift` (new).
- `apps/iOS/Tests/ShareKeychainGroupTests.swift` (new).
- `apps/iOS/Tests/ShareSetupWiringTests.swift` (new).
- `apps/iOS/Tests/ShareImportWiringTests.swift` (new).

**8. Docs**

- `apps/DESIGN.md`: already edited by this plan (Deviations 6).
- `apps/APPLE-SETUP.md`: sections 7 and 10 (5.12).
- `apps/RELEASE.md`: sections 1, 4 and 6 (5.12).
- `apps/LIVE-CHECKLIST.md`: new "Step 24v" section at the end (7.3).

Not touched: everything under `apps/macOS` and `apps/Shared` (Sources and
Tests), `apps/ci/ci.yml`, `.github/`, `bin/`, `python/`, `tests/`, `etc/`,
`install.sh`, the app's `PrivacyInfo.xcprivacy`, `Package.swift`, DESIGN
section 2, `apps/PLAN.md`.

## 4. Interfaces

All new EarshotCore types are `Sendable` and public unless marked. Signatures
are exact unless marked "shape".

### 4.1 `ShareText` (ShareText.swift)

```swift
/// Every user-facing string of the share extension (DESIGN 4.18). Strings that name the
/// app are built from appName, so a rename changes one constant.
public enum ShareText {
    public static let appName = "earshot"
    public static let title = "Send to earmark"
    public static let sending = "Sending the link to earmark…"
    public static let done = "Done"
    public static let sent = "Sent to earmark. Open \(appName) to see the transcript when it is ready."
    public static let savedUnreachable = "earmark could not be reached. \(appName) will send the link when you next open it."
    public static let savedTokenRejected = "earmark did not accept the token. Open \(appName) and enter it again; \(appName) will then send the link."
    public static let savedEarmarkTooOld = "This earmark cannot transcribe links yet. \(appName) has kept the link: update earmark, then open \(appName)."
    public static let savedOther = "\(appName) could not send the link now. It will try again when you next open \(appName)."
    public static let notSetUp = "Open \(appName) first, then share the link again."
    public static let couldNotSave = "\(appName) could not save the link. Try again in a moment."
    public static let noLink = "\(appName) takes a web link only."
    public static let notALink = "\(appName) sends only a whole web link that starts with https:// or http://."
    public static let tooLong = "This link is too long. earmark takes links of up to 2048 characters."
    public static let refusedWithoutText = "earmark refused this link."
    /// Every constant above except appName, for tests.
    public static let all: [String]
}
```

The implementer may reword these texts, but must keep them in this type,
build every one that names the app from `appName`, and use no em-dash. Tests
compare against the constants, never against literals (5.11).

### 4.2 `ShareSetup` (ShareSetup.swift)

```swift
/// What the extension needs besides the token (DESIGN 4.5): earmark's URL and the options
/// Add Link would send. Kept in a Keychain item, never in a file.
public struct ShareSetup: Sendable, Equatable {
    public static let schema = 1
    public let endpoint: EarmarkEndpoint
    /// InitialPrompt.trim(settings.glossary).text and WhisperLanguage.normalize(settings.language),
    /// exactly as LinkEntry.new computes them.
    public let options: LinkOptions
    /// nil when settings.language is not a Whisper language.
    public init?(endpoint: EarmarkEndpoint, settings: EarshotSettings)
    /// {"initial_prompt":<string|null>,"language":<string|null>,"schema":1,"server":"<endpoint.description>"},
    /// keys sorted, compact, "/" not escaped. An empty prompt is written as null.
    public func encoded() -> Data
    /// nil for: nil data, not a JSON object, schema not 1, server missing or not
    /// EarmarkEndpoint(string:), initial_prompt or language neither string nor null,
    /// a language WhisperLanguage.normalize refuses.
    public static func decode(_ data: Data?) -> ShareSetup?
}

public enum ShareSetupAction: Sendable, Equatable { case leave, write(Data), remove }

extension ShareSetup {
    /// ready nil (still loading) -> leave. ready false -> remove when stored != nil, else leave.
    /// ready true: endpoint nil or ShareSetup(endpoint:settings:) nil -> remove when stored != nil,
    /// else leave; encoded() == stored -> leave; else write(encoded()).
    public static func action(ready: Bool?, endpoint: EarmarkEndpoint?, settings: EarshotSettings,
                              stored: Data?) -> ShareSetupAction
}
```

### 4.3 Handoff and inbox (ShareHandoff.swift)

```swift
/// One share, as the extension left it in the App Group (DESIGN 4.18).
public struct ShareHandoff: Sendable, Equatable {
    public static let schema = 1
    /// A UUID string; also the file's name before ".json".
    public let id: String
    public let link: LinkAddress
    /// Whole seconds.
    public let sharedAt: Date
    /// As sent (ShareSetup.options); nil when none.
    public let initialPrompt: String?
    public let language: String?
    /// nil: a link waiting to be sent. Else the job earmark accepted.
    public var jobID: JobID?
    public var options: LinkOptions { LinkOptions(initialPrompt: initialPrompt, language: language) }
    public init(id: String, link: LinkAddress, sharedAt: Date, initialPrompt: String?, language: String?,
                jobID: JobID? = nil)
    /// {"id","initial_prompt","job_id","language","schema":1,"shared_at","url"}: keys sorted, compact,
    /// "/" not escaped, nulls written, shared_at ISO 8601 UTC whole seconds (as the ledger's added_at).
    public func encoded() throws -> Data
    /// nil unless: a JSON object; schema 1; id a UUID string (LinkLedger's rule); url passes
    /// LinkAddress.check; shared_at parses; job_id null or a valid JobID; initial_prompt and language
    /// strings or null. Other keys are ignored.
    public static func decode(_ data: Data) -> ShareHandoff?
}

public enum ShareInboxError: Error, Sendable, Equatable {
    /// The Shares folder does not exist: the app has not been set up since it was installed.
    case missing
}

/// <group container>/Library/Application Support/Shares: one <id>.json per share.
public struct ShareInbox: Sendable {
    public static let maxFileBytes = 65_536
    public let folder: URL
    public init(folder: URL)
    /// container/Library/Application Support/Shares
    public static func folder(inGroupContainer container: URL) -> URL
    /// The folder exists and is a directory.
    public var exists: Bool { get }
    /// App only. Creates the folder (with intermediate folders) if needed, then protect(folder).
    public func prepare(protect: (URL) throws -> Void) throws
    /// Extension. Throws .missing when the folder does not exist (never creates it). Then
    /// protect(folder), then AtomicFile.write(handoff.encoded(), to: folder/<id>.json), which
    /// replaces an earlier file of the same id.
    public func save(_ handoff: ShareHandoff, protect: (URL) throws -> Void) throws
    /// Removes folder/<id>.json; nothing when it is absent. Never throws.
    public func discard(id: String)
    /// The readable handoffs, oldest sharedAt first, then id. Removes, and counts in one log line
    /// "shared link files unreadable, removed <n>" (only when n > 0): every name starting with "."
    /// (an atomic write's leftover), every ".json" over maxFileBytes, unreadable by decode, or whose
    /// stem is not the decoded id. Leaves other names alone. [] when the folder is missing.
    public func collect(logger: AppLogger?) -> [ShareHandoff]
}
```

### 4.4 Direct submit (EarmarkClient.swift, in the Links extension)

```swift
/// POST /v1/links alone (no whoami), with `timeout` on the request: for the share
/// extension (DESIGN 4.18). Same answers as submitLink after its version check:
/// 404 -> LinksUnsupportedError(serverVersion: nil); other non-2xx -> EarmarkError
/// (token redacted); no answer -> EarmarkError(noResponse:) through send(_:).
/// Throws EarmarkRequestError.unknownLanguage before sending.
public func submitLinkDirectly(_ link: LinkAddress, options: LinkOptions = LinkOptions(),
                               timeout: TimeInterval) async throws -> AcceptedJob
```

Body: `var prepared = try prepareLinkRequest(link, options: options).request;
prepared.timeout = timeout; return try acceptedLinkJob(from: try await
send(prepared))`, with `Task.checkCancellation()` first as `submitLink` has.

### 4.5 Sender (ShareSender.swift)

```swift
public enum ShareSaveReason: String, Sendable, CaseIterable { case unreachable, tokenRejected, earmarkTooOld, other }

public enum ShareOutcome: Sendable, Equatable {
    case sent
    case saved(ShareSaveReason)
    /// earmark's detail, verbatim (already token-redacted by EarmarkError).
    case refused(detail: String)
    case notALink(LinkInputProblem)
    case noLink
    case notSetUp
    case couldNotSave
    /// The ShareText line: sent, saved* by reason, refused -> detail (refusedWithoutText when it is
    /// empty after trimming whitespace), notALink -> tooLong for .tooLong else notALink, noLink,
    /// notSetUp, couldNotSave.
    public var message: String { get }
    /// True for refused, notALink, noLink, notSetUp and couldNotSave (shown in red).
    public var isProblem: Bool { get }
}

/// The whole share, decided here so `swift test` reaches it (DESIGN 4.18).
public struct ShareSender: Sendable {
    public static let timeout: TimeInterval = 10
    public init(inbox: ShareInbox?, clock: any Clock, logger: AppLogger,
                protect: @escaping @Sendable (URL) throws -> Void)
    /// See 5.2. Sends at most one request, through `transport`.
    public func share(_ text: String?, setupData: Data?, token: EarmarkToken?,
                      transport: any HTTPTransport) async -> ShareOutcome
}
```

Log lines (category chosen by the caller, `share` in the app): `shared link
sent`, `shared link saved for later <reason>` (the enum's raw value, which
`LogMessage` allows), `shared link refused`, `share without setup`, `shared
link could not be saved`, `shared link job id not saved`, `share without a web
link`. No link, host, title, server or detail text.

### 4.6 Import (ShareImport.swift, LinkTranscriber.swift, LinkMeeting.swift)

```swift
public enum ShareImportStep: Sendable, Equatable {
    case add(LinkEntry)
    case adopt(entryID: String, job: JobState)
    /// Remove the file; queue the job for deletion when non-nil.
    case drop(deleteJob: JobID?)
    /// Leave the file for the next pass.
    case wait
}

public enum ShareImport {
    /// The rules of 5.4, first match wins. Pure.
    public static func decide(_ handoff: ShareHandoff, entries: [LinkEntry], busy: Set<String>,
                              madeLinks: Set<LinkIdentity>, settings: EarshotSettings) -> ShareImportStep
}

// LinkTranscriberEnvironment: new stored property and last init parameter
/// The App Group inbox; nil on the Mac, in 24u's tests, and when the group is unavailable.
public var shareInbox: ShareInbox?          // init(..., shareInbox: ShareInbox? = nil)

// LinkMeeting
/// The identity of source_url of every visible folder directly in root whose meeting.json is a
/// link and whose source_url passes LinkAddress.check (others are skipped).
public static func madeLinks(in root: URL) -> Set<LinkIdentity>
```

The link identity (LinkIdentity.swift, amendment):

```swift
/// What earmark treats as the same link (contract section 19, and earmark's own rules).
/// Pure; Foundation only; a plain scan of the text, never URLComponents (24u's dead end).
public enum LinkIdentity: Sendable, Hashable {
    /// The 11-character video id, case kept.
    case youtube(videoID: String)
    /// Country code lowercased; show and episode ids as digits.
    case applePodcastEpisode(country: String, show: String, episode: String)
    /// The text up to (not including) the first "#", byte for byte.
    case direct(String)
    /// The rules of 5.4a, applied to LinkAddress.text.
    public static func of(_ link: LinkAddress) -> LinkIdentity
}
extension LinkAddress {
    public var identity: LinkIdentity { LinkIdentity.of(self) }
}
```

Import log lines (category `links`): `shared links imported <n>`, `shared
links merged <n>` (one line each per pass, only when non-zero), and `shared
links folder could not be prepared`.

### 4.7 App and extension code (shape)

```swift
// iOS/Common/SharedContainer.swift (both targets)
enum SharedContainer {
    /// Info.plist "EarshotAppGroup"; nil when missing or still holding "$(".
    static var groupIdentifier: String? { get }
    /// ShareInbox over containerURL(forSecurityApplicationGroupIdentifier:); nil when either is nil.
    static func inbox() -> ShareInbox?
}
extension KeychainItem {
    static let shareSetup = KeychainItem(service: "earshot.earmark", account: "share-setup")
}

// iOS/App/Links/ShareSetupPublisher.swift
enum ShareSetupPublisher {
    /// Reads the stored item, applies ShareSetup.action, writes or deletes. Blocks: call off the
    /// main actor. Errors are logged ("share setup could not be written") and otherwise ignored.
    nonisolated static func sync(ready: Bool?, item: KeychainItem = .shareSetup,
                                 preferences: FilePreferenceStore = PhonePreferences.shared)
}

// LinkModel
/// Maps app?.screen (.ready -> true, .setup/.chooseMeetingsFolder -> false, .loading or no app -> nil)
/// and runs ShareSetupPublisher.sync in Task.detached. Does nothing when needsSetup is false (tests).
func syncShareSetup()

// LinkDebugSupport (#if DEBUG)
static func forTesting(root:, host:, protocolClasses:, token:, glossary:, language:, defaultContext:,
                       sharesFolder: URL? = nil) -> LinkModel     // sharesFolder -> ShareInbox(folder:)
extension ShareSetupPublisher {
    /// sync over a FilePreferenceStore at `preferencesFile` holding `server` and settings with
    /// `glossary` and `language`, into `item`; returns the item's text afterwards (nil when none).
    static func syncForTesting(ready: Bool?, service: String, preferencesFile: URL, server: String?,
                               glossary: String, language: String?) -> String?
}

// iOS/Share/ShareViewController.swift
final class ShareViewController: UIViewController   // @MainActor by inheritance
    // viewDidLoad: embeds UIHostingController(rootView: ShareView(model:)) as a child filling the view.
    // viewDidAppear (once): model.start(items: extensionContext?.inputItems ?? [], context: extensionContext)

// iOS/Share/ShareExtensionModel.swift
@MainActor @Observable final class ShareExtensionModel {
    enum Phase: Equatable { case sending, finished(message: String, isProblem: Bool) }
    private(set) var phase: Phase = .sending
    func start(items: [Any], context: NSExtensionContext?)
    func close()                 // context?.completeRequest(returningItems: [], completionHandler: nil)
}

// iOS/Share/ShareView.swift
struct ShareView: View        // ShareText.title; ProgressView + ShareText.sending, or
                              // Text(verbatim: message) (red when isProblem) and a ShareText.done button.
```

### 4.8 `apps/project.yml`

The EarshotiOS target gains `iOS/Common` in `sources` (`[iOS/App, iOS/Common,
Shared/Sources]`) and a second dependency:

```yaml
    dependencies:
      - package: EarshotCore
      - target: EarshotShare
        embed: true
```

A new target, after EarshotiOSTests:

```yaml
  EarshotShare:
    type: app-extension
    platform: iOS
    sources:
      - iOS/Share
      - iOS/Common
      - Shared/Sources/KeychainItem.swift
      - Shared/Sources/URLSessionTransport.swift
      - Shared/Sources/OSLogSink.swift
      - Shared/Sources/DeviceFileProtection.swift
    dependencies:
      - package: EarshotCore
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios.share
        CODE_SIGN_ENTITLEMENTS: iOS/Support/EarshotShare.entitlements
        INFOPLIST_FILE: iOS/Support/EarshotShare-Info.plist
        TARGETED_DEVICE_FAMILY: "1"
        SKIP_INSTALL: YES
        APPLICATION_EXTENSION_API_ONLY: YES
```

`INFOPLIST_KEY_CFBundleDisplayName` stays only under the project's
`settings.base`. `SKIP_INSTALL: YES` matters: without it the archive also holds
the bare `.appex` and becomes a generic archive, which cannot be uploaded.
EarshotCore is linked statically into both binaries (a Swift package's default
product). They are separate processes, so the two copies do not clash. The
extension's binary grows only by the parts of EarshotCore its code reaches
(dead stripping in Release). `Package.swift` is not changed. The app's test
target is unchanged. App tests still import only `EarshotiOS` (the DEBUG
seams), never EarshotCore.

### 4.9 Entitlements, plists, manifest, `apple_config.py`

Both `.entitlements` files are exactly:

```xml
<dict>
    <key>com.apple.security.application-groups</key>
    <array><string>group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios</string></array>
    <key>keychain-access-groups</key>
    <array><string>$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios</string></array>
</dict>
```

`iOS/Support/Info.plist` gains `<key>EarshotAppGroup</key><string>group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios</string>`.
`iOS/Support/EarshotShare-Info.plist` holds that same key and:

```xml
<key>NSExtension</key>
<dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.share-services</string>
    <key>NSExtensionPrincipalClass</key><string>$(PRODUCT_MODULE_NAME).ShareViewController</string>
    <key>NSExtensionAttributes</key>
    <dict>
        <key>NSExtensionActivationRule</key>
        <dict>
            <key>NSExtensionActivationSupportsWebURLWithMaxCount</key><integer>1</integer>
        </dict>
    </dict>
</dict>
```

Nothing else: no `UIBackgroundModes`, no usage string, no display name.

`iOS/Share/PrivacyInfo.xcprivacy`: `NSPrivacyTracking` false,
`NSPrivacyTrackingDomains` [], `NSPrivacyCollectedDataTypes` [],
`NSPrivacyAccessedAPITypes` with one entry: `NSPrivacyAccessedAPICategoryFileTimestamp`
with reasons `["C617.1"]`. EarshotCore's file code linked into the extension
reads file metadata in the App Group container, which is C617.1's case. The
extension uses no UserDefaults and no disk-space API, so it declares neither.

`apple_config.py`:
- `ENTITLEMENT_FILES` gains `"iOSShare": "iOS/Support/EarshotShare.entitlements"`;
  `ALLOWED_ENTITLEMENTS["iOSShare"] = frozenset()`.
- `MANIFESTS` gains `"iOSShare": "iOS/Share/PrivacyInfo.xcprivacy"`;
  `MANIFEST_REASONS["iOSShare"] = {"C617.1"}`; `--platform` accepts
  `iOSShare`.
- New constants `APP_GROUPS = "com.apple.security.application-groups"`,
  `IOS_TARGET = "EarshotiOS"`, and a helper `ios_groups(project_yml) ->
  (keychain, app_group) | None`, which returns
  `APP_ID_PREFIX + bundle` and `"group." + bundle` for EarshotiOS's bundle
  ID from project.yml.
- In the entitlement loop, for `"iOS"` and `"iOSShare"`: `keychain-access-groups`
  must be exactly `[keychain]`, and `com.apple.security.application-groups`
  exactly `[app_group]` (each else "must be exactly [...] (the iPhone app's
  group)"). Each is required ("... is missing"). Any other key is refused by
  the empty allowlist as now. `cannot find EarshotiOS's PRODUCT_BUNDLE_IDENTIFIER`
  is reported when the bundle is missing.
- The docstring's sentence about refusing the group on the iPhone is
  replaced by the rule above.

## 5. Behaviour and edge cases

### 5.1 The activation rule

Exactly one key, `NSExtensionActivationSupportsWebURLWithMaxCount = 1` (one
HTTP or HTTPS URL), because it matches what earmark takes (one link) and
nothing the brief excludes:
- photos are images (`...ImageWithMaxCount` absent);
- a Files item is a file URL (`...FileWithMaxCount` absent);
- plain text needs `...SupportsText` (absent);
- a Safari page's web-page item needs `...WebPageWithMaxCount` (absent; the
  page's URL item still matches).

No predicate string (`SUBQUERY`), no strict-matching key. Two links at once
(rare) do not offer it. Known: Safari hands the URL. Device checks: the
YouTube app and Apple Podcasts (V3, V4), and that it is not offered elsewhere
(V5). earmark has no device record of what those two apps hand over (its
Shortcut was never run on a phone), so V3 and V4 stay device checks. The rule
is not widened if one of them offers only text: "not plain text" is the
operator's rule.

### 5.2 A share, in order (`ShareSender.share`)

1. `text` nil → `.noLink` (log `share without a web link`).
2. `LinkAddress.check(text)` fails → `.notALink(problem)`; nothing saved
   or sent.
3. `inbox` nil, or `!inbox.exists`, or `ShareSetup.decode(setupData)` nil,
   or `token` nil → `.notSetUp` (log `share without setup`); nothing saved
   or sent.
4. `handoff = ShareHandoff(id: UUID().uuidString, link, sharedAt: whole
   seconds of clock.now(), initialPrompt: setup.options.initialPrompt,
   language: setup.options.language)`; `inbox.save(handoff, protect:)`.
   On any error → `.couldNotSave`; nothing sent (log `shared link could not
   be saved`). Saving first means a link is never sent without the app
   knowing of it.
5. `EarmarkClient(endpoint: setup.endpoint, token:, transport:)
   .submitLinkDirectly(link, options: setup.options, timeout: 10)`.
6. The answer:
   - accepted → `handoff.jobID = job.id`; `inbox.save` again (an error is
     logged `shared link job id not saved` and ignored: the saved link is
     then sent by the app, and earmark's 600-second dedupe returns the same
     job) → `.sent`.
   - `EarmarkError` with status 413, 415 or 422 → `inbox.discard(id:)` →
     `.refused(detail: error.detail)`.
   - `EarmarkError` with `reason == .unauthorized` → `.saved(.tokenRejected)`.
   - `EarmarkError` for which `JobRunner.isTransient` holds (no answer,
     including the 10-second timeout; 502, 503, 504) → `.saved(.unreachable)`.
   - `LinksUnsupportedError` → `.saved(.earmarkTooOld)`.
   - `CancellationError` → `.saved(.unreachable)` (the sheet was closed;
     the file stays).
   - anything else (500, an unreadable 2xx, `EarmarkRequestError`) →
     `.saved(.other)`.

   A saved outcome keeps the file as it is (no job id), so the app sends the
   link when it next becomes active (5.4, rule 4).

**The time limit is one request with a 10-second timeout.** earmark answers
`POST /v1/links` "without contacting anything" (contract section 19), so a
reachable server answers in well under a second. WireGuard's on-demand
tunnel usually comes up in one or two seconds. URLSession's
`waitsForConnectivity` is false in `URLSessionTransport`, so with no network
the request fails at once, not after 10 seconds. Ten seconds is long enough
for a slow tunnel on a cellular network, and short enough that someone
looking at the sheet is not kept waiting. Asking `whoami` first would double
the worst case and add a request the brief rules out. The extension never
retries.

**Memory and lifetime.** The extension holds one URL, two small Keychain
values and one small JSON file. It loads no audio and no transcript, and it
starts its work in `viewDidAppear`, so its first frame is not delayed (an
extension that launches slowly is terminated). If the system ends it, or the
user closes the sheet, during step 5, the file from step 4 is already on disk
and the app sends the link later. A share is never half-recorded.

### 5.3 The share setup and "open earshot first"

`LinkModel.syncShareSetup()` runs on `.active`, on `.background` and on a
route change. The background call covers settings edited just before the
user leaves for Safari. It maps the app's screen, then
`ShareSetupPublisher.sync` reads the stored item and applies
`ShareSetup.action`:
- ready: write when it differs;
- setup screen (never set up, token rejected, token missing): remove;
- loading: leave.

The App Group's `Shares` folder is made by the app's first link pass with a
client (5.4 step 1), which also runs on `.active` when the app is set up.

The extension says "Open earshot first" (`.notSetUp`) when any of these is
missing:
- the token (never set up);
- the share setup (the app has not been opened since this update, or it is
  on its setup screen);
- the `Shares` folder (earshot was reinstalled and not set up yet; the
  folder went with the old install, but Keychain items survive a reinstall,
  so the folder is the guard).

Nothing is saved in that case. The user opens earshot and shares again.

**The token is never touched by this step.** It stays the item 24u and
earlier wrote, in the app ID group (Findings 1). The extension reads it with
`KeychainTokenStore().read()`, as the app does. A Keychain error in the
extension reads as "no token" (`.notSetUp`). The share setup item is written
with `KeychainItem.write`, so it is device-only, not synchronizable, and
readable after first unlock, like the token.

### 5.4 The import (start of each link pass)

In `performPass`, after `makeClient()` gave a client and the settings were
read, and before `ledger.entries()`:

1. `shareInbox` nil → skip. Else `try inbox.prepare(protect:
   env.protectFolder)` (`DeviceFileProtection.protectFolder`: excluded from
   backup and the meetings folder's class, set again on every pass). An
   error is logged and the import skipped.
2. `handoffs = inbox.collect(logger:)`; empty → done.
3. `madeLinks = LinkMeeting.madeLinks(in: root)` (read only when there is a
   handoff).
4. For each handoff, oldest first: `entries = try ledger.entries()` (an
   error stops the import and leaves every file);
   `ShareImport.decide(h, entries:, busy: Set(tasks.keys), madeLinks:,
   settings:)`, first match wins (J is `h.jobID`):
   1. An entry's `id == h.id` → `.drop(deleteJob: nil)` (already imported).
   2. J non-nil and an entry's `job.jobID == J` → `.drop(nil)` (the job is
      followed; this covers a YouTube link shared twice with different
      `si=` parameters, which earmark dedupes to one job).
   3. An entry `e` with `e.link.identity == h.link.identity` (the first in
      ledger order):
      - J nil → `.drop(nil)`;
      - `e.job.jobID` non-nil → `.drop(J)` (e follows its own job; J is
        never followed by anyone);
      - `busy` holds `e.id` → `.wait`;
      - `e.job.phase` is `.submitting` or `.failed`, and `h.options ==
        e.options` (the same trimmed prompt and lowercased language) →
        `.adopt(e.id, JobState(key: e.job.key, phase: .waiting, jobID: J,
        startedAt: e.job.startedAt, submittedAt: h.sharedAt))`. The test is
        the options and not the request key, because the key also holds
        the text: with another `si=` the keys differ while earmark's
        dedupe would hand the entry's own POST the same job J, and
        `.drop(J)` would then delete the job the entry is about to follow.
        With different options earmark never returns J to the entry, so
        dropping and deleting it is safe;
      - else → `.drop(J)`.
   4. `madeLinks` holds `h.link.identity` → `.drop(J)` (already a
      meeting).
   5. The key cannot be computed (unknown language) → `.drop(J)`.
   6. → `.add(LinkEntry(id: h.id, link: h.link, addedAt: h.sharedAt,
      context: RecordingChoices.phoneStart(settings), initialPrompt:
      h.initialPrompt, language: h.language, job: J.map { JobState(key:,
      phase: .waiting, jobID: $0, startedAt: h.sharedAt, submittedAt:
      h.sharedAt) } ?? JobState(key:, phase: .submitting, startedAt:
      h.sharedAt)))`.
5. Execute:
   - `.add`: `ledger.add`; on success or `alreadyListed`, `inbox.discard`;
     another error stops the import.
   - `.adopt`: `ledger.update(id:)` sets `job`; clear `held` and `statusMap`
     for the id; `inbox.discard`.
   - `.drop`: `await discard(J)` when non-nil (the existing deletion-queue
     path; a 404 or 410 for a job already gone is the queue's existing
     business); `inbox.discard`.
   - `.wait`: nothing.

   Then the pass goes on as in 24u: an added `waiting` entry is polled and
   never POSTed; a `submitting` one is sent (with `whoami` first, as 24u's
   `submitLink` does).

The file is removed only after the ledger holds its result, so a kill at any
point repeats the step harmlessly: rules 1 to 3 make it idempotent. The
extension writes only new or rewritten `<id>.json` files through atomic
renames, and the app only reads and removes them, so the two processes never
write the same file and no lock is needed. The app imports only while active.
On an iPhone the extension runs in another app's foreground, so they do not
overlap in practice, and the rules stay correct even if they do. The case:
the app imports the first version of a file, and the extension then rewrites
it with the job id. That arrives as a second file of the same id, which rule
1 drops, while the entry's own POST gets the same job from earmark's dedupe.

**One library item.** These cases give one item, at any time apart, and
whatever `si=`, `t=`, slug or fragment the text carries:
- a link shared twice (rule 3, or rule 2 for the same job);
- a link shared and then added with Add Link… (24u's `alreadyListed`,
  same text only);
- a link added and then shared (rule 3);
- a link shared again after it became a meeting (rule 4).

What remains:
- the same Apple episode in two stores (`/us/` and `/gb/`), which earmark
  also treats as two links;
- the same audio at two direct URLs;
- a link written in a form the local rule does not parse (it falls back to
  its text);
- Add Link… of the same video with other text while a shared one is still
  in the ledger, which follows 24u's text check. earmark's dedupe merges it
  within 600 seconds; after that it is a second item.

Add Link… also keeps 24u's behaviour of adding a link that is already a
meeting.

**Existing data.** No stored format changes. The ledger keeps `url` and
`meeting.json` keeps `source_url` as text, and the identity is computed from
that text whenever it is compared. So entries and meetings made by step 24u
take part at once. The ledger's own reading still drops duplicates by text,
as 24u pinned. Two 24u entries for one video under different texts stay two
entries, and an import merges into the first of them in ledger order.

### 5.4a The link identity (`LinkIdentity.of`)

A plain scan of `LinkAddress.text`, with no percent-decoding:
- **Parts.** The scheme is up to `://`. The authority runs up to the first
  `/`, `?` or `#`. The host is the authority without a port, ASCII
  lowercased. The path runs up to `?` or `#`. The query runs from `?` up to
  `#`. Query items are split on `&`, and an item's name is the text before
  its first `=`.
- **Fallback.** An authority holding `@` falls back to the direct rule.
  earmark refuses such links.

1. **YouTube.** The host is exactly one of `youtu.be`, `youtube.com`,
   `www.youtube.com`, `m.youtube.com`, `music.youtube.com` or
   `youtube-nocookie.com`. The id is taken from:
   - `youtu.be/<id>`;
   - `/watch` with exactly one query item named `v`, whose value is the id;
   - `/shorts/<id>`, `/live/<id>`, `/embed/<id>` or `/v/<id>`.

   The path has exactly those segments and no trailing `/`. The id is
   exactly 11 characters of `A-Z a-z 0-9 - _`. Every other query item and
   the fragment are ignored. → `.youtube(videoID: id)`.
2. **Apple Podcasts.** The host is `podcasts.apple.com` or
   `itunes.apple.com`. The path is `/<cc>/podcast/<slug>/id<show>` or
   `/<cc>/podcast/id<show>`, where `<cc>` is two ASCII letters, `<show>` is
   one or more ASCII digits, and the slug is any one non-empty segment.
   There is exactly one query item named `i`, whose value is one or more
   ASCII digits. Other query items, the slug and the fragment are ignored.
   → `.applePodcastEpisode(country: cc lowercased, show:, episode:)`.
3. **Anything else**, including a YouTube or Apple host whose link does not
   fit its rule exactly (two `v` items, a 10-character id, a show link with
   no `i`) → `.direct(text up to the first "#")`.

Two different texts can share an identity only under rules 1 and 2, which
merge exactly what the contract calls the same link, or under rule 3 when
they differ only after `#`. So the identity is never less strict than text
equality for links earmark treats as different.

The goal says "the transcript is in the library when the user next opens
earshot". On that activation the import adds the entry, the pass polls once,
and if earmark is done the meeting is made within seconds (V2). The
notification and the `.transcript` warm happen as for any link. There is no
`.submit` warm, because the extension makes no request but the POST.

### 5.5 Never logged, never in the container

- The link, its host, earmark's detail and the server URL never reach a log
  line. Every new log call is a string literal, with only an `Int` or the
  `ShareSaveReason` raw value interpolated.
- The App Group folder holds only `<id>.json` handoffs: their keys are
  pinned (6.1), and the token is never an input of `ShareHandoff`. The share
  setup and the token are Keychain items only.
- `apple_config.py` already refuses direct logging in `apps/iOS` (which now
  includes `iOS/Share` and `iOS/Common`), iCloud words in every config file
  under `apps/iOS`, and synchronizable Keychain items.

### 5.6 Protection and backup

`DeviceFileProtection.protectFolder` is applied to the `Shares` folder:
- by the extension before every save (`ShareInbox.save` calls `protect`);
- by the app on every pass (`prepare`).

It sets "complete until first user authentication" on the folder and its
files, and excludes the folder from backup. `isExcludedFromBackup` on a
folder covers its contents, as for the meetings folder. Files written later
take the folder's class. Nothing else is written in the group container (the
extension's URLSession is ephemeral, and nothing uses the group's
UserDefaults).

### 5.7 The extension's sheet

`ShareView`:
- a `NavigationStack` titled `ShareText.title`;
- while `.sending`, a `ProgressView` and `Text(verbatim: ShareText.sending)`;
- when `.finished`, `Text(verbatim: message)` (red when `isProblem`) and one
  button `ShareText.done` that calls `model.close()`.

There is no Cancel while sending: the sheet's own swipe-down closes it, and
the file is already saved. There is no automatic dismissal. earmark's text is
shown with `Text(verbatim:)` only, never as a link or Markdown (DESIGN rule
5). The view holds no literal user-facing string.

### 5.8 Loading the URL and the Keychain in the extension (Swift 6)

`ShareExtensionModel.start` runs on the main actor:

```swift
for case let item as NSExtensionItem in items {
    for provider in item.attachments ?? [] where provider.canLoadObject(ofClass: URL.self) {
        let text = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in c.resume(returning: url?.absoluteString) }
        }
        ...first non-nil wins
    }
}
```

The provider never leaves the main actor, and the closure captures only the
continuation. Then the Keychain is read off the main actor, in one
`Task.detached` returning `(EarmarkToken?, Data?)`: `KeychainTokenStore().read()`
(errors → nil) and `KeychainItem.shareSetup.read()` (errors → nil).
`EarmarkToken` and `Data` are Sendable. Then `await ShareSender(inbox:
SharedContainer.inbox(), clock: SystemClock(), logger: AppLogger.app("share"),
protect: { try DeviceFileProtection.protectFolder($0) }).share(text,
setupData:, token:, transport: URLSessionTransport())`, and `phase =
.finished(message: outcome.message, isProblem: outcome.isProblem)`.
`absoluteString` is used without change; `LinkAddress.check` trims and checks
it. `ShareViewController` is `final`, and the principal class is
`$(PRODUCT_MODULE_NAME).ShareViewController` (module `EarshotShare`).

### 5.9 What the extension does not do

There is no polling, no transcript fetch, no `whoami`, no warm call, no
deletion, no ledger or meetings access, no notification, no `UIApplication`,
no background task and no background URL session. The one request is the
POST, sent through `URLSessionTransport`, which refuses redirects and keeps
no cache or cookies.

### 5.10 CI (`check-apple.sh`)

- Before `run_tests EarshotiOS`, write `SIM_ENTITLEMENTS="${TMP}/simulator.entitlements"`
  holding an empty plist dict, with a `printf` of the XML in the script. Then
  pass `CODE_SIGN_ENTITLEMENTS="${SIM_ENTITLEMENTS}"` to that run, after the
  existing signing settings. The comment says why: the two groups need a
  team's provisioning profile, which this run does not have (Xcode 27
  already refused the Mac's group ad hoc, step 24b). The empty file is
  exactly what both targets were signed with before this step, so the
  simulator Keychain tests keep their app identifier, and the default
  Keychain group is the app ID with or without the group. The setting is
  given on the command line, so it applies to the app, the extension and the
  test bundle alike.
- After the existing iPhone manifest check, add
  `python3 -I "${APPS}/ci/apple_config.py" --check-manifest
  "${DERIVED}/Build/Products/Release-iphoneos/EarshotiOS.app/PlugIns/EarshotShare.appex/PrivacyInfo.xcprivacy"
  --platform iOSShare`. The unsigned Release device build already builds and
  embeds the extension.
- `apps/ci/ci.yml` is unchanged; no host action.

If CI's macOS job fails anyway on the extension (embedding, signing,
`APPLICATION_EXTENSION_API_ONLY`), the fix belongs in `project.yml` or
`check-apple.sh`. Never drop the entitlements from the files.

### 5.11 Failure classes that have cost CI rounds: warnings for the implementer

- **Isolation of nested helpers.** In `@MainActor` suites
  (`ShareSetupWiringTests`, `ShareImportWiringTests`), a helper type nested
  in the suite does not inherit its isolation. Mark it `@MainActor` itself,
  or put it outside the suite as `LinkEarmark` is (a stub handler closure
  must touch no main-actor state).
- **A test built on an item the code skips by design.** Import tests must
  use links that pass `LinkAddress.check` (`LinkHarness.youtube` and
  friends) and UUID ids. A handoff with a bad id or URL is removed by
  `collect`, so a merge test built on one proves nothing. Likewise a "made
  link" fixture must be a visible folder whose `meeting.json` has `mode`
  `link` and `source_url` (`madeLinks` skips everything else). An
  identity test must use ids of exactly 11 valid characters and real Apple
  path shapes, or it only exercises the direct fallback. A busy
  entry must really have a running task (hold its POST with
  `GatedTransport`).
- **Asserting text the code does not produce.** EarshotCore tests compare
  with `ShareText.*` constants and with section 19 texts read from the
  contract. They do not retype either. App tests cannot import EarshotCore,
  so they assert structure (files, requests, bundle keys), not message text.
- **Timing.** No sleeps and no `Date() + offset` clocks. EarshotCore tests use
  a frozen `FakeClock`. The handoff's `shared_at` and the ledger's
  `added_at` come from it. App tests await `runPassAndWaitForTesting()` and
  write fixed ISO dates in handoff JSON.

### 5.12 Docs

- **`APPLE-SETUP.md`**:
  - section 10: the intro says the step is built; step 5 adds "Xcode makes a
    profile for each of the two targets; if Signing & Capabilities says a
    profile lacks App Groups, repeat step 2 or 3, then build again"; a new
    step 7: "earshot in the share sheet: in Safari tap Share; if earshot is
    not in the row of apps, scroll to More and turn it on (or add it to
    Favorites)";
  - section 7: one sentence that the share extension's waiting links are
    kept in a folder excluded from backup, and the token and the share
    setup in device-only Keychain items.
- **`RELEASE.md`**:
  - section 1: the second App ID `<prefix>.earshot.ios.share` and the App
    Group are registered in the portal (gate G8); the uploaded iPhone build
    also holds the extension's binary, `Info.plist`, entitlements (App Group
    and Keychain group) and privacy manifest; the never-list is unchanged;
  - section 4: step 5 notes that one archive of the `EarshotiOS` scheme
    holds both targets, and that automatic signing shows two profiles in
    Review (`EarshotiOS.app` and `EarshotShare.appex`);
  - section 6 gains three entries: "Distribute or Archive says a profile
    does not include the App Groups capability or the
    `com.apple.security.application-groups` entitlement: finish
    `APPLE-SETUP.md` section 10, then archive again"; "Archive appears under
    Other Items / is a generic archive: `EarshotShare` must have
    `SKIP_INSTALL: YES` in `apps/project.yml`; report it"; "earshot is not
    in the share sheet: see `APPLE-SETUP.md` section 10 step 7".

## 6. Tests

All new unless marked. EarshotCore tests use `FakeTransport`, a frozen
`FakeClock`, `MemoryLogSink` and temp folders. App tests use `StubURLProtocol`,
temp folders, scratch Keychain services, and the models' idle points.

### 6.1 Acceptance criteria → tests

| Criterion (brief) | Tests |
|---|---|
| Offered for a web link from Safari, YouTube, Podcasts; not photos, files, plain text; rule pinned | `ShareExtensionConfigTests.activationRuleIsOneWebURL` (the extension Info.plist's rule dict is exactly `{NSExtensionActivationSupportsWebURLWithMaxCount: 1}`; extension point `com.apple.share-services`; principal class `$(PRODUCT_MODULE_NAME).ShareViewController`; no `UIBackgroundModes`); `ShareExtensionBundleTests.embeddedExtensionHasTheRule` (CI: `Bundle.main.builtInPlugInsURL/EarshotShare.appex` exists; its `NSExtension` dict has that rule, extension point and a principal class ending `.ShareViewController`); device V1, V3, V4, V5 |
| Name in the share sheet is the app's | `ShareExtensionConfigTests.displayNameIsSetOnceForTheProject` (project.yml has exactly one `INFOPLIST_KEY_CFBundleDisplayName`, at project level, value `ShareText.appName`); `ShareExtensionBundleTests.extensionDisplayNameIsTheAppsName` (the appex's `CFBundleDisplayName` equals `Bundle.main`'s); device V1 |
| Exactly the two approved entitlements on app and extension; allowlist and its tests updated for them only | `IOSAppConfigTests.entitlementsHoldOnlyTheTwoGroups` (edited; both files equal, each exactly the two keys and values of 4.9); `test_apple_config.py`: `test_ios_groups_pass`, `test_ios_keychain_group_wrong_value_fails`, `test_ios_keychain_group_missing_fails`, `test_ios_app_group_wrong_value_fails`, `test_ios_app_group_missing_fails`, `test_ios_app_group_second_value_fails`, `test_share_groups_must_match_the_app`, `test_share_extra_entitlement_fails`, `test_share_entitlements_not_wired_fails`, `test_ios_groups_follow_project_yml`, `test_ios_bundle_id_missing_fails`; existing `test_ios_entitlement_fails` (network.client still refused) and `test_repository_tree_passes`; `make lint` (`apple_config.py --check`) |
| Extension reads the token from the shared group; device-only; existing install keeps working; "open earshot first" until opened once | `ShareKeychainGroupTests.defaultGroupIsTheAppID` (CI: a scratch `KeychainItem` written with no group is stored in a group that ends with `Bundle.main.bundleIdentifier` and does not start with `group.`, so the token's group is the app ID group the extension names); existing `KeychainItemTests.queriesAreDeviceOnly` and `storedItemIsDeviceOnly` (the share setup uses the same `KeychainItem`); `ShareSetupTests.actionRules` (ready writes; same data leaves; setup screen removes; loading leaves; no endpoint or unknown language removes); `ShareSenderTests.notSetUpWithoutSetupTokenOrFolder` (each of the three missing → `.notSetUp`, `message == ShareText.notSetUp`, no request, no file); `ShareSetupWiringTests.readyWritesSetupRemovesLoadingLeaves` (CI, scratch service); verification grep that no file under `apps/iOS` or `apps/Shared` changes the token's `KeychainItem.token`; device V1 (update without retyping the token) and V9 |
| On a share: POST at once; one confirmation or earmark's refusal text; job recorded in the App Group; app tracks it like 24u | `LinkDirectSubmitTests.sendsOnlyThePost` (one request, `POST /v1/links`, no whoami; headers and body as `prepareLinkRequest`; timeout equals the argument); `LinkDirectSubmitTests.notFoundIsUnsupported`; `LinkDirectSubmitTests.errorsAreRedacted`; `ShareSenderTests.sentRecordsTheJob` (`.sent`; one request; body `url` equals the shared text, `initial_prompt` and `language` from the setup; `Authorization` bearer; the file `<id>.json` decodes with `jobID` equal to the 202's); `ShareSenderTests.fileIsWrittenBeforeTheRequest` (FakeTransport handler sees the file, `job_id` null); `ShareSenderTests.everyRefusalTextIsShownVerbatim` (the 413, 415 and 18 section 19 422 texts, read from `apps/contract/api-v1.md`, as `detail`; `message` equals each; file removed); `ShareSenderTests.emptyDetailUsesTheFallback`; `ShareImportTests.jobHandoffIsFollowedNotSent` (a handoff with a job id becomes a `waiting` entry; the pass polls, makes the meeting, DELETEs; no POST; file gone); `ShareImportWiringTests.sharedJobBecomesAMeeting` (CI: a handoff file written by the test in `sharesFolder`; `runPassAndWaitForTesting()`; one meeting folder with `mode` `link`; no POST among the stub's requests; the file is gone) |
| Unreachable within the planner's time: saved in the App Group, says earshot sends later; app sends saved links when next active | `ShareSenderTests.timeoutIsTenSeconds` (the request's `timeout == ShareSender.timeout == 10`); `ShareSenderTests.noAnswerSavesTheLink` (transport failure → `.saved(.unreachable)`, `message == ShareText.savedUnreachable`, file with `job_id` null); `ShareSenderTests.serverBusySavesTheLink` (503); `ShareSenderTests.tokenRejectedSavesTheLink` (401); `ShareSenderTests.oldEarmarkSavesTheLink` (404 → `.earmarkTooOld`); `ShareSenderTests.otherErrorSavesTheLink` (500); `ShareSenderTests.cancelledSavesTheLink`; `ShareImportTests.savedLinkIsSentByTheApp` (whoami, POST, meeting, file gone); `ShareImportWiringTests.savedLinkIsSentWhenActive` (CI); PhoneRootView's `.active` → `links.runPass()` already exists (24u); device V6 |
| A link shared twice gives one library item | `LinkIdentityTests` (6.2); `ShareImportTests.sharedTwiceGivesOneItem` (two files, same text, one with J and one without; one entry, one meeting, at most one POST); `ShareImportTests.sharedTwiceWithOtherSiGivesOneItem` (an entry for `https://youtu.be/k3Jx9Qp2LmA?si=aaaa` following J; a handoff for `https://youtu.be/k3Jx9Qp2LmA?si=bbbb` with J2: dropped, J2 in the deletion queue, one entry); `ShareImportTests.sharedAgainInAnotherFormAfterItIsAMeetingIsDropped` (a link meeting with `source_url` `https://youtu.be/k3Jx9Qp2LmA?si=aaaa`; a handoff for `https://www.youtube.com/watch?v=k3Jx9Qp2LmA&si=bbbb` with J: dropped, J queued, no second folder); `ShareImportTests.otherSiWaitingToSendAdoptsTheJob` (entry `submitting` for one `si`, same options, handoff with J for another `si`: adopted, no DELETE of J, no POST); `ShareImportTests.sharedTwiceSameJobOtherText` (rule 2); `ShareImportTests.shareThenAddLinkIsRefused` (`add` → `.alreadyListed`); `ShareImportTests.addLinkThenShareIsMerged` (entry waiting with J: handoff J dropped, no DELETE; handoff J2: dropped, J2 in the deletion queue); `ShareImportTests.sharedAfterItIsAMeetingIsDropped`; `ShareImportTests.waitingToSendEntryAdoptsTheJob` (no POST); `ShareImportTests.runningEntryLeavesTheFileForLater` (`GatedTransport`); `ShareImportTests.otherOptionsDropAndDelete`; `ShareImportPlanTests.*` (each rule of 5.4 in order, including the first-match order); `ShareImportWiringTests.sharedAndAddedGivesOneItem` (CI); device V8 |
| Extension does nothing else | `ShareSenderTests.atMostOneRequest` (over every outcome, the request count is 0 or 1 and only `POST /v1/links`); verification greps (7.1: no `submitLink(`, `requireLinks`, `fetch`, `JobRunner`, `UIApplication`, `BackgroundTaskBox` or `background(withIdentifier` in `apps/iOS/Share`) |
| Not set up → says to open earshot | `ShareSenderTests.notSetUpWithoutSetupTokenOrFolder`; `ShareTextTests.notSetUpNamesTheApp`; device V9 |
| App Group holds only saved links and handoff, never the token; protected and excluded from backup | `ShareHandoffTests.keysAreExactly` (the encoded object's keys are exactly `id, initial_prompt, job_id, language, schema, shared_at, url`); `ShareSenderTests.tokenNeverReachesTheInbox` (after sent, saved and refused shares, no file under the inbox holds the token's bytes, and only `<uuid>.json` names exist); `ShareSetupTests.keysAreExactly` (`initial_prompt, language, schema, server`); `ShareInboxTests.saveAndPrepareProtectTheFolder` (protect called with the folder on each); `ShareImportTests.passPreparesAndProtectsTheFolder`; device V10 (the backup size; protection classes cannot be read in the simulator) |
| Privacy manifest; no iCloud key; apple config check passes | `ShareExtensionConfigTests.privacyManifestIsMinimal` (tracking false, two empty arrays, one FileTimestamp entry `C617.1`); `test_apple_config.py`: `test_share_manifest_missing_fails`, `test_share_manifest_wrong_reasons_fails`, `test_icloud_in_share_info_plist_fails`; `test_check_apple.py`: `test_share_manifest_is_checked_in_the_build`; `ShareExtensionBundleTests.extensionBundlesItsManifest` (CI); `make lint` |
| The link is never logged | `ShareSenderTests.logsHoldNoLinkHostOrServer` (every `MemoryLogSink` line over sent, saved, refused, not set up and could-not-save contains neither the link, its host, the server's host nor the detail); `ShareImportTests.importLogsHoldNoLink`; `apple_config.py --check` (no direct logging in `apps/iOS`); verification grep (every new log call is a literal) |
| The Mac is unchanged | verification: `git diff --stat origin/apps...HEAD -- apps/macOS apps/Shared` is empty |
| App test code does not import EarshotCore | verification grep (7.1); the new app tests use `@testable import EarshotiOS` and Foundation, Security or Testing only |
| `make check`; LIVE-CHECKLIST "Step 24v"; RELEASE covers the extra target | `make check`; 7.3; 5.12 |

### 6.2 Criteria added by the planner

| Criterion | Tests |
|---|---|
| Link identity follows earmark's rules and never merges what earmark keeps apart | `LinkIdentityTests.sameVideoInEveryForm` (one id through `youtu.be/<id>`, `youtu.be/<id>?si=a`, `?si=b&t=42`, `youtube.com/watch?v=<id>`, `www.`, `m.`, `music.`, `watch?si=x&v=<id>&list=y`, `/shorts/<id>`, `/live/<id>`, `/embed/<id>` on `youtube-nocookie.com`, `/v/<id>`, `http://` and a `#t=1` fragment: all `.youtube(videoID:)` equal); `.differentVideosDiffer`; `.youtubeThatDoesNotParseFallsBack` (10- or 12-character id, an invalid character, two `v` items, no `v`, `/watch/` with a trailing slash, `/shorts/<id>/x`, a channel `/@name`, a playlist, `youtube.com.example.org`, a user name: each `.direct` of its text without fragment); `.appleEpisodeWithAndWithoutSlug` (`/us/podcast/the-show/id123?i=456`, `/us/podcast/id123?i=456`, with `&uo=4` added, `itunes.apple.com`, `/US/`: all equal); `.twoEpisodesOfOneShowDiffer` (`i=456` and `i=789`); `.twoStoresDiffer` (`/us/` and `/gb/`); `.appleThatDoesNotParseFallsBack` (a show link with no `i`, `i=abc`, two `i`, `id` without digits, a three-letter country); `.directIgnoresOnlyTheFragment` (with and without `#part` equal; another query, another case of the host, `http` vs `https`: different); `.identityOfTheTextNotDecoded` (`%76=` is not `v=`) |
| Formats are pinned and round-trip | `ShareHandoffTests.formatIsPinned` (exact bytes for one handoff with and one without a job id); `ShareHandoffTests.roundTrip`; `ShareHandoffTests.decodeRefuses` (not JSON, schema 2, bad id, `../x` id, ftp url, bad date, bad job id, prompt of wrong type); `ShareSetupTests.formatIsPinned`, `.roundTrip` (endpoint description round-trips through `EarmarkEndpoint(string:)`), `.decodeRefuses` (nil, not JSON, schema 2, `http://` server, unknown language, wrong types) |
| The share setup's options equal what Add Link sends | `ShareSetupTests.optionsMatchAddLink` (for a table of glossaries, including over-long and blank, and languages, including `"EN"` and nil, `ShareSetup.options` equals `LinkEntry.new(...).options`) |
| The inbox never shows half a file and cleans its leftovers | `ShareInboxTests.collectSkipsAndRemovesDotfiles`; `.collectRemovesUnreadable` (not JSON, misnamed stem, over 64 KiB, schema 2) and leaves a `.txt`; `.collectOrdersOldestFirst`; `.saveReplacesTheSameId`; `.saveRefusesAMissingFolder` (throws `.missing`, creates nothing); `.discardOfAMissingFileIsQuiet`; `.collectOfAMissingFolderIsEmpty` |
| Import is idempotent across kills | `ShareImportTests.fileLeftAfterAddIsDroppedNextPass` (entry added, file left in place by the test: next pass drops it, rule 1, one entry); `ShareImportTests.unreadableLedgerLeavesEveryFile`; `ShareImportTests.notSetUpLeavesFilesAlone` (no client: nothing imported, files kept) |
| Imported entries carry the handoff's facts | `ShareImportTests.entryTakesTheHandoffsFacts` (id, `addedAt == sharedAt`, prompt, language, key equal to `LinkJob` of them, context `RecordingChoices.phoneStart(settings)`) |
| No inbox, no change to 24u | every existing `LinkTranscriberTests` test unchanged (environment default `shareInbox: nil`) |
| Every text in one type, no em-dash, app name from one constant | `ShareTextTests.allTextsAreListedAndDistinct`; `.noEmDash`; `.appNameIsWrittenOnce` (see below); `ShareSenderTests.messagesAreShareTexts` (each outcome's `message` is the matching constant) |
| Project wiring | `ShareExtensionConfigTests.projectWiresTheExtension` (in project.yml: an `EarshotShare:` target block with `type: app-extension`, bundle id `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios.share`, `CODE_SIGN_ENTITLEMENTS: iOS/Support/EarshotShare.entitlements`, `INFOPLIST_FILE: iOS/Support/EarshotShare-Info.plist`, `SKIP_INSTALL: YES`, `APPLICATION_EXTENSION_API_ONLY: YES`, sources without `iOS/App`; EarshotiOS lists `- target: EarshotShare` with `embed: true`, and `iOS/Common`); `ShareExtensionConfigTests.appGroupKeyMatchesTheEntitlement` (both Info.plists' `EarshotAppGroup` equal the entitlement's group); `ShareExtensionBundleTests.versionsAndIdentifiersMatchTheApp` (CI: appex `CFBundleShortVersionString` and `CFBundleVersion` equal the app's; bundle ID is the app's plus `.share`; `EarshotAppGroup` equals the app's and is `"group." + app bundle ID`) |
| Pasteboard rule covers the extension | `ClipboardRuleTests.noAppSourceReadsThePasteboard` (edited: also scans `iOS/Share` and `iOS/Common`) |
| CI signs the simulator run from an empty copy | `test_check_apple.py`: `test_simulator_run_uses_empty_entitlements` (the `run_tests EarshotiOS` line holds `CODE_SIGN_ENTITLEMENTS="${SIM_ENTITLEMENTS}"`; `SIM_ENTITLEMENTS="${TMP}/` is assigned before it; the written content is an empty `<dict/>`) |

`ShareTextTests.appNameIsWrittenOnce`: assert `ShareText.appName == "earshot"`, assert that every
`ShareText.all` entry containing "earshot" was declared by interpolating
`appName`, checked by reading `ShareText.swift`'s source via `RepoFiles` and
requiring that the literal word `earshot` appears in it exactly once (in
`appName`). This is a source scan, like `ClipboardRuleTests`.

### 6.3 App tests (CI's macOS job)

All `@Suite(.serialized)`. The wiring suites are `@MainActor`. Each uses its
own temp root and a host under `example.invalid`. Everything here uses
`@testable import EarshotiOS`, Foundation, Security and Testing only.

- `ShareExtensionBundleTests` (not main-actor): `embeddedExtensionHasTheRule`,
  `extensionDisplayNameIsTheAppsName`, `versionsAndIdentifiersMatchTheApp`,
  `extensionBundlesItsManifest` (the appex's `PrivacyInfo.xcprivacy` has
  tracking false and empty arrays). Read the appex with `Bundle(url:)` and
  its `infoDictionary`.
- `ShareKeychainGroupTests.defaultGroupIsTheAppID`: enabled by
  `KeychainHost.canUseDataProtectionKeychain`. Scratch
  `KeychainItem(service: "earshot.tests.\(UUID())", account: "token")`,
  write, `storedAttributes()[kSecAttrAccessGroup]` ends with
  `Bundle.main.bundleIdentifier!` and does not start with `group.`; delete in
  `defer`. It asserts nothing about the Team ID prefix, since the
  simulator's may be empty.
- `ShareSetupWiringTests` (`@MainActor`):
  `readyWritesSetupRemovesLoadingLeaves`. With
  `ShareSetupPublisher.syncForTesting` over a scratch service and a temp
  preferences file: ready with server `https://earmark.example.invalid` →
  text decodes as JSON with `server` and `schema` 1; ready again → the same
  text; `ready: nil` → unchanged; `ready: false` → nil. Delete the scratch
  item at the end.
- `ShareImportWiringTests` (`@MainActor`). `LinkModel.forTesting(...,
  sharesFolder:)`, and handoff JSON written by the test (fixed
  `shared_at`, a UUID id, `job_id` `LinkEarmark.jobID` or null, file
  `<id>.json` in the folder):
  - `sharedJobBecomesAMeeting`;
  - `savedLinkIsSentWhenActive` (one POST, meeting, file gone);
  - `sharedAndAddedGivesOneItem` (after the import, `add` of the same
    text → `.refused`; one meeting at the end).

  Reuse 24u's `LinkEarmark.handler`; it is file-level in
  `LinkWiringTests.swift` and visible to the new file.

## 7. Verification

### 7.1 In the sandbox

```sh
make check                                                    # the gate, nothing loosened
cd apps/EarshotCore && swift test --filter 'Share|LinkDirectSubmit|IOSAppConfig|ClipboardRule'
cd /home/sandy/dev/earshot   # repo root for the rest
python3 -I -m unittest discover -s apps/ci -p 'test_apple_config.py'
python3 -I -m unittest discover -s apps/ci -p 'test_check_apple.py'
python3 -I apps/ci/apple_config.py --check
# The Mac and the shared sources are unchanged:
git diff --stat origin/apps...HEAD -- apps/macOS apps/Shared                 # empty
# No CI workflow or CLI change:
git diff --stat origin/apps...HEAD -- .github apps/ci/ci.yml bin python tests etc install.sh   # empty
# Exactly the two groups, the same in both files:
diff apps/iOS/Support/EarshotiOS.entitlements apps/iOS/Support/EarshotShare.entitlements    # no difference
# No Team ID, bundle prefix or hostname written anywhere new:
git diff origin/apps...HEAD | grep -E '^\+' | grep -nE '[A-Z0-9]{10}\.|\.(com|net|org)\b' | grep -v example   # review: only placeholders
# The extension does nothing else:
grep -rnE 'submitLink\(|requireLinks|JobRunner|UIApplication|BackgroundTaskBox|background\(withIdentifier|UIPasteboard|whoami' apps/iOS/Share apps/iOS/Common   # nothing
# No literal user-facing text in the extension's Swift (every Text and Button takes ShareText or a message):
grep -nE 'Text\("|Button\("' apps/iOS/Share/*.swift                          # nothing
# App tests import no EarshotCore:
grep -rln 'import EarshotCore' apps/iOS/Tests apps/macOS/Tests apps/Shared/Tests   # nothing
# Existing tests edited: only the two named in Deviations 1, and test_apple_config.py:
git diff --name-status origin/apps...HEAD -- apps/EarshotCore/Tests apps/iOS/Tests apps/ci   # M only for IOSAppConfigTests.swift, ClipboardRuleTests.swift, Support/LinkHarness.swift, test_apple_config.py, apple_config.py, check-apple.sh
# Section 2 of the design untouched (lines 28 to 83):
git diff -U0 origin/apps...HEAD -- apps/DESIGN.md | grep '^@@'                # no hunk starting in 28-83
# Every new log call is a literal:
grep -nE 'logger\??\.(info|error)' apps/EarshotCore/Sources/EarshotCore/Share*.swift
```

The token's item is untouched: `git diff origin/apps...HEAD --
apps/Shared/Sources/KeychainItem.swift` is empty, and no new code calls
`KeychainItem.token.write`, `.delete` or `KeychainTokenStore().save`/`delete`.

### 7.2 What CI's macOS job proves

`make check-apple` generates the project with the new target. It compiles the
app and the extension under Swift 6 with `APPLICATION_EXTENSION_API_ONLY`,
which is their first compiler. It embeds the extension, runs the new app
tests and every existing iPhone and Mac test in the simulator and on the Mac,
builds the Release device app with the extension, and checks both bundled
iPhone manifests. It proves nothing about the share sheet, the host apps'
items, Keychain or App Group sharing between the targets, signing with a
team, or the portal. Those are device checks.

### 7.3 On a device (`apps/LIVE-CHECKLIST.md`, new "Step 24v" section)

Run with TestFlight iPhone builds against the Spark at contract 1.5, Console
open with a filter on subsystem `earshot`. Start from an iPhone with a
set-up earshot from a build before step 24v. The implementer writes this
section with these items:

- [ ] **V1. Update without retyping the token.** Install the step 24v build
      over the old one, and do not open earshot. In Safari open a YouTube
      video page, tap Share. → earshot is offered (under More the first
      time: turn it on). Tap it. → "Open earshot first, then share the
      link again." Tap Done. Open earshot. → The library, no setup or token
      screen. Share the same page again. → "Sent to earmark. Open earshot
      to see the transcript when it is ready."
- [ ] **V2. The transcript arrives.** After V1, wait a few minutes and open
      earshot. → Within a few seconds the link's row is replaced by a
      meeting with the video's title, "Link" and the duration, as in 24u's
      U1. No second item.
- [ ] **V3. The YouTube app.** In the YouTube app, Share a video. → earshot
      is in the share sheet (scroll the row or More). Send it. → "Sent to
      earmark…", and the meeting appears as in V2. Report whether earshot
      was offered, and nothing more (the link is never logged). Change
      nothing if it was not.
- [ ] **V4. Apple Podcasts.** In Podcasts, an episode > Share. → earshot is
      offered; sending gives the episode as a meeting. Report whether
      earshot was offered, and nothing more.
- [ ] **V5. Not offered elsewhere.** Share a photo from Photos, a PDF from
      Files, and selected text from Notes. → earshot is not in any of the
      three share sheets.
- [ ] **V6. Unreachable.** Airplane Mode on. Share a Safari link to earshot.
      → Within about 10 seconds "earmark could not be reached. earshot will
      send the link when you next open it." Airplane Mode off, open
      earshot. → A row "Sending to earmark", then the meeting.
- [ ] **V7. A refusal.** Share a YouTube channel page from Safari. → "This
      YouTube link is not a single video. Share a video, not a channel,
      playlist or search." Open earshot. → No row for it.
- [ ] **V8. Shared twice.** Share one Safari link twice in a row. → Both
      say "Sent to earmark…". Open earshot. → One row, then one meeting.
      While it is still a row, Add Link… with the same link. → "This link
      is already in the list." After it is a meeting, share it once more
      and open earshot. → Still one item.
- [ ] **V9. Not set up.** Delete earshot, install it again from TestFlight,
      do not open it. Share a Safari link to earshot. → "Open earshot
      first, then share the link again." Open earshot. → The setup screen
      (the token may be filled in from before, per `RELEASE.md` section 5).
      Finish setup and share again. → "Sent to earmark…".
- [ ] **V10. Backup.** Before and after sharing three links with Airplane
      Mode on (so they wait), Settings > [your name] > iCloud > Manage
      Account Storage > Backups > this iPhone. → earshot's size does not
      change. Then open earshot with the network on. → All three are sent.
- [ ] **V11. Logs.** In Console over V1 to V9. → No link, host, title or
      earmark address in any earshot line. The share lines are only
      `shared link sent`, `shared link saved for later <reason>`, `shared
      link refused`, `share without setup`; the app adds `shared links
      imported <n>` and `shared links merged <n>`.
- [ ] **V12. The token is untouched.** After V1 to V11, Settings in earshot
      shows the same earmark connection, and an ordinary recording still
      uploads (24u's and earlier checks unchanged).
- [ ] **V13. YouTube twice, ten minutes apart.** In the YouTube app share
      one video to earshot. Wait more than ten minutes (past earmark's
      dedupe window), share the same video again from the YouTube app, then
      open earshot and wait until it is done. → One item for the video,
      not two. Open earshot between the two shares on a second try (so the
      first is already a meeting). → Still one item.

## 8. Deviations

1. **Two existing tests are edited.**
   - `IOSAppConfigTests.entitlementsStayEmpty` becomes
     `entitlementsHoldOnlyTheTwoGroups`, and `test_apple_config.py`'s
     `test_ios_keychain_group_fails` becomes the iPhone-group tests of 6.1.
     They asserted that the iPhone entitlements are empty, which this step
     must change. The brief names "the entitlement allowlist and its tests".
   - `ClipboardRuleTests.noAppSourceReadsThePasteboard` is widened to the
     extension's folders, as step 24u's plan required. Widening a scan makes
     the test stricter.
   - `Support/LinkHarness.swift` gains one optional parameter; it is a
     support file, not a test.
2. **No token migration.** The orchestrator's brief for this plan asked for
   "a migration on the app's first launch after the update". The token needs
   none (Findings 1), and writing one would add the only path that could
   lose it. The first launch after the update publishes the share setup
   instead. That is what makes the extension say "Open earshot first" until
   then, which the acceptance criterion asks for.
3. **The extension's settings are a Keychain item**, not a file in the App
   Group, so the container holds only waiting links and handoffs as the
   brief requires. They are the earmark URL, glossary and language, which
   until now lived only in the preferences file (DESIGN 4.5 now says so).
4. **The extension sends `POST /v1/links` without `whoami`**, unlike 24u's
   Add Link. This keeps the extension to one request, as the brief requires,
   and inside its time limit. An earmark older than 1.5 answers 404, and the
   app's pass then shows 24u's fixed message.
5. **The simulator test run is signed from an empty entitlements file**
   (`check-apple.sh`; DESIGN section 6 now says so). Its purpose: CI cannot
   sign the groups without a team. The brief does not name `check-apple.sh`;
   no workflow file changes.
6. **`apps/DESIGN.md` edited by this plan**:
   - 4.5: the iPhone's groups, and the share setup;
   - 4.17: "When" names the import;
   - new 4.18;
   - section 5 rule 2: the App Group folder;
   - section 6: the simulator signing (beyond the brief's sections 4 and 5,
     because section 6 is where CI signing is described);
   - a section 8 decision.

   Section 2 is untouched.
7. **Add Link… still adds a link that is already a meeting** (24u's
   behaviour); only an import drops one. The brief's "shared twice" is about
   the extension, and changing Add Link is out of this step.

8. **Links are compared by identity in the import, but 24u's ledger check
   stays on text** (amendment). Swapping the ledger's `alreadyListed` test to
   identity is a one-line change. Three existing 24u tests pin the opposite,
   though (Findings 7), so it would mean editing them and changing step
   24u's Add Link behaviour. The import's rules 3 and 4 carry the brief's
   criterion. Add Link… is unchanged.

## 9. Out of scope

- Renaming the apps (the later "SoundMargin" step).
- A share extension or Add Link on the Mac.
- Showing an item in earshot before the app is opened. The extension never
  polls, and the app imports on activation.
- Treating as one link what earmark treats as two: the same Apple episode in
  two stores, or the same audio at two direct URLs. Also Add Link… comparing
  by identity (24u's check stays on text; Deviations 8).
- A background URL session for the extension.
- Any change to the upload path, `PhoneTranscriber`, 24u's statuses or
  Add Link's sheet.
- CI workflow changes; the CLI; `apps/PLAN.md`.
