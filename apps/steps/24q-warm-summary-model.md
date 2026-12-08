# Step 24q: Warm the summary model

**For the operator: nothing blocks the step and no decision is needed.**
The brief left four choices to the planner. They are made below and recorded
in `apps/DESIGN.md` (4.1 and section 8), and each is easy to reverse:

- **How the version is known: asked for, not kept from setup.** The setup
  check's `ConnectionInfo` is never stored, and the Spark went to 1.4 after
  everyone had set up (gate G6), so a version kept from setup would never
  warm on an existing install until setup is run again. The warmer asks
  `GET /v1/whoami` and remembers a version of 1.4 or later, per server URL,
  in memory for the life of the process. Cost: the first attempt in a
  process is `whoami` + warm (2 requests); later attempts are the warm call
  alone (1 request); against an older server, one `whoami` per attempt and
  no warm call. Never more than one `whoami` per attempt, and attempts are
  at most one per 2 minutes, so at most 2 extra requests per 2 minutes.
- **The 2-minute limit survives a relaunch.** iOS ends suspended apps often
  and relaunches earshot for background-session events; with a limit kept
  only in memory, open a meeting, relaunch, open again would send two calls
  inside a minute, against the brief's "per device". The time of the last
  attempt (a time only) goes in a small file: `Meetings/.earshot-summary-warm.json`
  on the iPhone (beside `.earshot-upload-sent.json`, so it is excluded from
  backup and protected like it), `<Application Support>/Transcription/summary-warm.json`
  on the Mac (beside the deletion queue).
- **Where each trigger is wired.** In EarshotCore wherever it can be: the
  submit and transcript-arrived triggers are inside `PhoneTranscriber` and
  `MacTranscriber` (a new environment closure), so `swift test` proves them.
  "Opened" is a one-line call from the iPhone's `MeetingScreen` (`.task`)
  and from the Mac library's `select`/`selectMany` (one key); the rule
  (transcript and no notes) is in EarshotCore.
- **A 401 to the warm call (or its `whoami`) does not send the app to the
  token screen.** The brief says every outcome is ignored apart from one log
  line and no text is shown; DESIGN 4.5 said every later request goes
  through `TokenRejectionWatch`. The warm call uses the plain transport, and
  4.5 now names it as the one exception (Deviation 1). The next real request
  still finds a rejected token.

Two smaller choices, also in the plan: a transcript that earmark *skipped*
(no words) sends no warm call, since there is nothing to summarize; a
transcript picked up by a poll after a relaunch does send one (the brief says
none is *owed*, not that it is forbidden, and the user is in the app).

This plan has already edited `apps/DESIGN.md` (4.1, 4.5, 4.8, 4.9, 4.11,
4.12, section 8). Section 2 is untouched. The implementer does not rewrite
those paragraphs but corrects them if the code has to differ, and says so.

## 1. Outcome

Both apps send `POST /v1/summaries/warm`, with no body and only the bearer
token, fire-and-forget, when a recording is submitted for transcription
(iPhone upload start; every Mac submit, Transcribe Again included), when the
user opens a meeting that has a transcript and no summary, and when a
transcript from a finished job is written while the app runs. EarshotCore's
new `SummaryWarmer` actor decides everything: the 2-minute limit (kept in a
file), the version check through `whoami`, the request, and the one log
line. Nothing the user sees changes except the wait after Summarize. The
transcribers, the summarizer and the screens behave exactly as before
whatever the warm call does. `apps/LIVE-CHECKLIST.md` gains a "Step 24q"
section.

## 2. Findings

What was checked, and how:

- **The contract** (`apps/contract/api-v1.md` section 18, read in full):
  tokens as for summaries, 401 for a bad token; the body is not read, send
  none; 503 when summaries are off; 202 `{"state": ...}` at once with
  `loading`, `always_loaded`, and any other string to be accepted; no rate
  limit, no 429; nothing created. Section 16: `whoami` answers
  `{"label","api_version"}`, `api_version` is `"1.4"` now. Section 12 has a
  fenced example `<!-- api-v1-example:summary-warm -->` (`{ "state": "loading" }`)
  that `ContractExamples.data("summary-warm")` can read in a test.
- **Issue #54** (`gh issue view 54 -R rappdw/earshot --comments`): the same
  rules as the brief; the operator's 2026-12-08 comment adds trigger 3 and
  says the contract is unchanged and earmark ignores a warm call while a load
  is under way.
- **The version is not stored anywhere today.** `grep` for `apiVersion`,
  `ConnectionInfo` and `whoami()` across `apps/Shared`, `apps/iOS`,
  `apps/macOS` and EarshotCore: `ConnectionInfo` lives only in the setup
  form's state; `EarmarkClient.requireCalls()` asks `whoami` itself before
  each call upload. Hence the decision above.
- **Every app client is built on `TokenRejectionWatch`.**
  `iOS/App/Transcription/TranscriptionModel.swift:149`,
  `iOS/App/Library/LibraryModel.swift:101`,
  `macOS/App/Transcription/MacTranscriptionModel.swift:152`,
  `macOS/App/Library/MacLibraryModel.swift:210`. A warm client built from
  those would send the app to the token screen on a 401. The warmer gets its
  own `makeClient` on a plain `URLSessionTransport()`. No `make check` lint
  requires every transport to be wrapped (grep of `apps/ci`, `Makefile`).
- **Where "submit" is.** iPhone: `PhoneTranscriber.startUpload` after
  `env.uploads.start` returns a ticket (the background session has the
  task). Mac: `MacTranscriber.process` reaches `TranscriptionPlan`'s
  `.upload(startOver:)` and calls `start(..., showUploading: true)`; that is
  the only path to a new upload, and it covers the pending view's Transcribe,
  Retry, a resubmitted `submitting` state after a quit, and Transcribe Again
  (`replaces`). `start` returns early when the meeting is reserved or the
  route is `.none`; `process` returns before `start` when `deferAgain` holds
  a Transcribe Again job back.
- **Where "a transcript arrives" is.** iPhone: `PhoneTranscriber.poll`,
  `.success(.finished)` after `store` succeeds. Mac:
  `MacTranscriber.storeDocument`, `stored == .ours` with ending `.finished`.
  The `.skipped` branches write a transcript with no segments; `submitSummary`
  refuses an empty transcript, so warming then is pointless.
- **Where "opens a meeting" is.** iPhone: `MeetingScreen` is pushed only for
  a row with `transcript.json` (`MeetingRoute`), and also from the row menu's
  Open Transcript; it already has three `.task` modifiers. Mac:
  `MacLibraryModel.select(_:)` and `selectMany(_:)` are the user's selection
  (the list binding at `MacLibraryView.swift:169/191`, the pending view at
  `MacPendingView.swift:54`, and `reveal(key:)` after an import);
  `reloadDetail()` also runs for FSEvents and must not warm.
- **The fire-and-forget pattern compiles on Swift 6.0.3 on Linux in Swift 6
  mode.** Probe in the scratchpad (`swiftc -swift-version 6`): an actor with
  a `nonisolated` `fire()` that creates `Task { await self.warm(); done() }`
  while holding an `NSLock` of a `final class TaskTracker: @unchecked
  Sendable`, inserting the task under the same lock, the task's `done()`
  removing it under the lock; `waitForIdle()` loops over a snapshot until
  empty. 100 fires, then `waitForIdle()`: 0 left, no warnings. Inserting
  under the lock is what makes a task that ends at once still get removed
  (its `done()` blocks until the insert is made).
- **`AtomicFile.write` needs the folder to exist** and writes a hidden
  `.<name>.tmp-<UUID>` beside the target. The iPhone's Meetings root is
  created and protected by `RecorderModel` (`DeviceFileProtection.protectFolder`)
  and already holds `.earshot-upload-sent.json` and `.earmark-deletions.json`,
  hidden so the library never lists them. The Mac's `Transcription` folder is
  created at launch by `MacTranscriptionModel.live`.
- **`LogMessage`** interpolates only integers, doubles, booleans and
  String-backed `CaseIterable` enums, so two enums give a fixed line that
  cannot carry earmark's `state`, a title or a path.
- **Test seams that exist:** `FakeTransport` (scripted, records requests,
  `setHandler` routes by URL), `GatedTransport` (holds every request until
  released, `waitForRequest()`), `FakeClock` (`advance(by:)`, `set(now:)`),
  `MemoryLogSink`, `ContractExamples`, `PhoneHarness`, `MacTranscriberHarness`,
  and on the app side `StubURLProtocol` (in `Shared/Tests/Fakes`, compiled
  into both app test bundles per `project.yml`) with the `forTesting`
  factories of `MacLibraryModel`, `MacTranscriptionModel` and
  `LibraryModel`.

Not checkable here: anything about URLSession on a device (that a POST with
`HTTPBody.none` goes out with no body; it maps to no `httpBody` in
`URLSessionTransport`, `Shared/Sources/URLSessionTransport.swift:91/120`),
how fast the Spark loads the model, and the SwiftUI `.task` timing. Those are
in the device checklist (7.3) and CI's macOS job (7.2). I did not run
`make check` (the orchestrator's baseline was running).

Dead ends to avoid:

- Do not reuse `env.makeClient` of a transcriber or the summarizer for the
  warm call: their transport is `TokenRejectionWatch`.
- Do not track the warm task in a transcriber's `tasks`, `hasWork` or
  `waitForIdle()`: the iPhone's `enteredBackground` keeps the app running
  while those have work, which would keep it running for the warm call.
- Do not put an `await` between the 2-minute check and the claim: two
  triggers at once would both pass.
- Do not warm from `reloadDetail()` or `apply(_:forKey:)` on the Mac: they
  run on every file change of the open meeting.
- Do not edit existing tests or the existing `forTesting` calls; new
  parameters get defaults that keep today's behaviour (no warmer), so
  existing stub handlers never see a warm request.

## 3. Files

EarshotCore (sources):

- `Sources/EarshotCore/EarmarkClient.swift` (change): `warmSummaryModel()`
  on `EarmarkClient`, in this file so it can use the private
  `baseHeaders()`/`send`/`httpError`.
- `Sources/EarshotCore/EarmarkIdentity.swift` (change):
  `EarmarkAPIVersion.summaryWarm` (1.4) and `supportsSummaryWarm`.
- `Sources/EarshotCore/SummaryWarmer.swift` (new): `SummaryWarmState`,
  `SummaryWarmTrigger`, `SummaryWarmResult`, `SummaryWarmOutcome`,
  `SummaryWarmRule`, `SummaryWarmStamp`, `SummaryWarmerEnvironment`,
  `SummaryWarmer`, and the private task tracker.
- `Sources/EarshotCore/RecordingTypes.swift` (change):
  `PhoneMeetingsLocation.summaryWarmStampFileName` and `summaryWarmStamp(root:)`.
- `Sources/EarshotCore/MacTranscriptionRoute.swift` (change):
  `MacTranscriptionLocation.summaryWarmStamp(applicationSupport:)`.
- `Sources/EarshotCore/PhoneTranscriber.swift` (change): environment
  closure `warmSummaryModel` and its two calls.
- `Sources/EarshotCore/MacTranscriber.swift` (change): the same, two calls.

EarshotCore (tests), all new files except the two harnesses:

- `Tests/EarshotCoreTests/SummaryWarmClientTests.swift`
- `Tests/EarshotCoreTests/SummaryWarmRuleTests.swift`
- `Tests/EarshotCoreTests/SummaryWarmStampTests.swift`
- `Tests/EarshotCoreTests/SummaryWarmerTests.swift`
- `Tests/EarshotCoreTests/PhoneTranscriberWarmTests.swift`
- `Tests/EarshotCoreTests/MacTranscriberWarmTests.swift`
- `Tests/EarshotCoreTests/Support/WarmLog.swift` (new): `final class
  WarmTriggerLog: @unchecked Sendable` recording triggers under a lock,
  `var triggers: [SummaryWarmTrigger]`, `func record(_:)`.
- `Tests/EarshotCoreTests/Support/PhoneHarness.swift` and
  `Support/MacTranscriberHarness.swift` (additive change only): a
  `let warms = WarmTriggerLog()` and an optional `var warmOverride:
  (@Sendable (SummaryWarmTrigger) -> Void)?`; the environment passes
  `warmSummaryModel: { [self] t in (warmOverride ?? warms.record)(t) }`
  (or equivalent). No existing line's behaviour changes.

App layer:

- `apps/iOS/App/Transcription/TranscriptionModel.swift`: build the warmer in
  `live()`, keep it as `let warmer: SummaryWarmer`, pass the closure to the
  environment.
- `apps/iOS/App/Library/LibraryModel.swift`: `init` gains
  `warmer: SummaryWarmer? = nil`; `live` passes `transcriptions.warmer`;
  new `func meetingOpened(folderName: String)`.
- `apps/iOS/App/Library/MeetingScreen.swift`: one `.task { library.meetingOpened(folderName: route.folderName) }`.
- `apps/iOS/App/Library/LibraryDebugSupport.swift`: a second DEBUG factory
  and a wait helper (4.9).
- `apps/macOS/App/Transcription/MacTranscriptionModel.swift`: `make(...)`
  gains `warmer: SummaryWarmer? = nil`; the model keeps it; `live` builds it;
  new `func meetingOpened(key: String, root: URL)`.
- `apps/macOS/App/Library/MacLibraryModel.swift`: `select(_:)` and
  `selectMany(_:)` (one key) call `transcription.meetingOpened(key:root:)`.
- `apps/macOS/App/Transcription/TranscriptionDebugSupport.swift` and
  `apps/macOS/App/Library/LibraryDebugSupport.swift`: a `warms: Bool = false`
  parameter on `forTesting`, and wait helpers.
- `apps/iOS/Tests/SummaryWarmWiringTests.swift` (new),
  `apps/macOS/Tests/SummaryWarmWiringTests.swift` (new).

Docs:

- `apps/DESIGN.md`: already edited by this plan (Deviation 3).
- `apps/LIVE-CHECKLIST.md`: new "Step 24q" section after "Step 24p" (7.3).
- `apps/PLAN.md`: status row 24q to `done` is the orchestrator's, not the
  implementer's, unless the loop says otherwise.

Nothing under `bin/`, `python/`, `tests/`, `etc/`, `install.sh`,
`apps/contract`, `apps/project.yml`, `apps/ci`, `.github/`, entitlements or
`Info.plist`/`PrivacyInfo.xcprivacy` changes.

## 4. Interfaces

### 4.1 `EarmarkClient` and the version

```swift
extension EarmarkAPIVersion {
    /// The first version with POST /v1/summaries/warm.
    public static let summaryWarm = EarmarkAPIVersion(major: 1, minor: 4)
    public var supportsSummaryWarm: Bool { self >= .summaryWarm }
}

/// The `state` of a 202 from POST /v1/summaries/warm. Never holds earmark's text.
public enum SummaryWarmState: Sendable, Equatable {
    case loading
    case alwaysLoaded
    /// Any other string, no "state", a non-string "state", or a body that is not a JSON object.
    case other
}

extension EarmarkClient {
    /// POST /v1/summaries/warm with no body (contract section 18). One request,
    /// no retry. 202: the state (never throws for the body). Any other status:
    /// EarmarkError from the response, token redacted (401 .unauthorized,
    /// 503 .unavailable, 404 .notFound, else .other). No response: EarmarkError
    /// .noResponse. Cancelled: CancellationError.
    public func warmSummaryModel() async throws -> SummaryWarmState
}
```

The request: `HTTPRequest(method: .post, url: endpoint.url(path: "/v1/summaries/warm"),
headers: baseHeaders(), body: .none, timeout: EarmarkClient.requestTimeout)`.
Headers are exactly `Authorization: Bearer <token>` and `Accept:
application/json`, in that order (what `baseHeaders()` gives). No
`Content-Type`, no `Content-Length`. Only status 202 is accepted.

### 4.2 `SummaryWarmer.swift`

```swift
public enum SummaryWarmTrigger: String, Sendable, CaseIterable {
    case submit       // a recording submitted for transcription
    case opened       // the user opened a meeting with a transcript and no summary
    case transcript   // a finished job's transcript was written
}

/// What one attempt that got past the limit came to. Each is one log line.
public enum SummaryWarmResult: String, Sendable, CaseIterable {
    case accepted                         // 202, any body
    case tokenRejected = "token-rejected" // 401 to the warm call
    case unavailable                      // 503 to the warm call
    case otherStatus = "other-status"     // any other status to the warm call
    case noResponse = "no-response"       // the warm call got no answer (or was cancelled)
    case serverTooOld = "server-too-old"  // whoami gave a version below 1.4; nothing sent
    case versionUnknown = "version-unknown" // whoami failed, 404, unreadable, api_version missing or not a version; nothing sent
}

public enum SummaryWarmOutcome: Sendable, Equatable {
    case notSetUp                  // makeClient gave nil: nothing claimed, sent or logged
    case tooSoon                   // inside 2 minutes of the last attempt: nothing sent or logged
    case done(SummaryWarmResult)   // the slot was claimed and one line logged
}

public enum SummaryWarmRule {
    public static let minimumInterval: TimeInterval = 120

    /// True when last is nil, when now < last (a clock moved back), or when
    /// now.timeIntervalSince(last) >= minimumInterval.
    public static func isDue(now: Date, last: Date?) -> Bool

    /// transcript.json is a regular file and nothing at all is at notes.md
    /// (a file, an unreadable file, a directory or a dangling symlink all
    /// count as a summary). Reads no file contents.
    public static func wantsWarm(_ folder: MeetingFolder) -> Bool

    /// nil (send) when identity.apiVersion supports the route;
    /// .serverTooOld when it parsed and is below 1.4; .versionUnknown when
    /// apiVersion is nil.
    public static func versionResult(_ identity: EarmarkIdentity) -> SummaryWarmResult?

    /// For an error of the warm call itself: EarmarkError .unauthorized ->
    /// .tokenRejected; .unavailable -> .unavailable; .noResponse -> .noResponse;
    /// any other EarmarkError -> .otherStatus; CancellationError and any other
    /// error -> .noResponse.
    public static func result(forWarmError error: any Error) -> SummaryWarmResult
}

/// The time of the last attempt, in whole seconds. Holds a time only.
public struct SummaryWarmStamp: Sendable {
    public let fileURL: URL
    public init(fileURL: URL)
    /// nil when the file is missing, unreadable, or not {"sent_at": <integer>}.
    public func load() -> Date?
    /// {"sent_at": <Int64(date.timeIntervalSince1970.rounded(.down))>}, sorted
    /// keys, through AtomicFile.write. Throws when it cannot write.
    public func save(_ date: Date) throws
}

public struct SummaryWarmerEnvironment: Sendable {
    public var clock: any Clock
    public var logger: AppLogger
    /// Where the last attempt's time is kept; nil keeps it in memory only.
    public var stampFile: URL?
    /// nil when no server or no token is stored. Its transport must be the
    /// plain one, never TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    public init(clock: any Clock, logger: AppLogger, stampFile: URL?,
                makeClient: @escaping @Sendable () async -> EarmarkClient?)
}

public actor SummaryWarmer {
    public init(environment: SummaryWarmerEnvironment)

    /// One attempt (5.1). Never throws, never retries.
    public func warm(_ trigger: SummaryWarmTrigger) async -> SummaryWarmOutcome

    /// nil when folder is nil or SummaryWarmRule.wantsWarm(folder) is false
    /// (nothing claimed or logged); else warm(.opened).
    public func warmIfUnsummarized(_ folder: MeetingFolder?) async -> SummaryWarmOutcome?

    /// Starts warm(trigger) in a new Task and returns at once.
    @discardableResult
    public nonisolated func fire(_ trigger: SummaryWarmTrigger) -> Task<SummaryWarmOutcome, Never>

    /// Starts a Task that awaits `folder()`, then warmIfUnsummarized; returns at once.
    @discardableResult
    public nonisolated func meetingOpened(
        _ folder: @escaping @Sendable () async -> MeetingFolder?) -> Task<SummaryWarmOutcome?, Never>

    /// Awaits every task fire/meetingOpened started so far, and any started
    /// meanwhile, until none is left. For tests and DEBUG helpers.
    public nonisolated func waitForIdle() async
}
```

State inside the actor: `last: Date?`, `loadedStamp: Bool` (the file is read
once, at the first attempt that gets a client), `known: Set<String>` (the
`endpoint.description` of servers whose `whoami` said 1.4 or later). The task
tracker is a `nonisolated let` of a private `final class ...: @unchecked
Sendable` with an `NSLock` and `[UUID: Task<..., Never>]` (two maps or a
type-erased `Task<Void, Never>` wrapper; the probe's pattern in section 2).

Log line, the only one the warmer writes, at info level, category of the
logger given:

```swift
env.logger.info("summary warm \(trigger): \(result)")
// e.g. "summary warm submit: accepted", "summary warm opened: server-too-old"
```

### 4.3 Locations

```swift
extension PhoneMeetingsLocation {
    public static let summaryWarmStampFileName = ".earshot-summary-warm.json"
    /// root/.earshot-summary-warm.json. Hidden, so the library never sees it.
    public static func summaryWarmStamp(root: URL) -> URL
}
extension MacTranscriptionLocation {
    /// applicationSupport/Transcription/summary-warm.json
    public static func summaryWarmStamp(applicationSupport: URL) -> URL
}
```

(Declare them inside the existing enums, matching their neighbours.)

File format, both platforms: `{"sent_at":1795856400}` (JSON object, one
integer key, seconds since 1970 UTC, rounded down). No other key.

### 4.4 Transcriber environments

```swift
// PhoneTranscriberEnvironment and MacTranscriberEnvironment, each:
/// Asks for the summary model to be warmed (step 24q). Must return at once;
/// the transcriber never waits for the call. Default: nothing.
public var warmSummaryModel: @Sendable (SummaryWarmTrigger) -> Void
// init gains a last parameter: warmSummaryModel: @escaping @Sendable (SummaryWarmTrigger) -> Void = { _ in }
```

Calls (exact places):

- `PhoneTranscriber.startUpload`, in the `do` after `env.uploads.start(...)`
  returned and after `await setStatus(name, .uploading(percent: nil))`:
  `env.warmSummaryModel(.submit)`. Not in the `catch` (upload could not
  start) and not on `.noUploadNeeded`.
- `PhoneTranscriber.poll`, `.success(.finished)`, after `store` succeeded,
  `finishRemote`, `filesChanged`, `setStatus(.done)`, before or after
  `notify` (either; say which in a comment): `env.warmSummaryModel(.transcript)`.
  Not in the `.skipped` branch, not in `process`'s `.finish` (resumed) path.
- `MacTranscriber.start`, after the `switch job.route` that spawns (the
  `.none` case returns, the reserved check returns earlier):
  `if showUploading { env.warmSummaryModel(.submit) }`.
- `MacTranscriber.storeDocument`, case `.ours`, after `setStatus(.done, ...)`:
  `if case .finished = ending { env.warmSummaryModel(.transcript) }`. Not in
  `.existing` or `.failed`. Transcribe Again results (`job.replaces`) are
  included.

### 4.5 iPhone wiring

`TranscriptionModel.live()`:

```swift
let plain = URLSessionTransport()          // never wrapped in TokenRejectionWatch
let warmer = SummaryWarmer(environment: SummaryWarmerEnvironment(
    clock: SystemClock(), logger: AppLogger.app("summary-warm"),
    stampFile: PhoneMeetingsLocation.summaryWarmStamp(root: root),
    makeClient: { PhoneEarmarkAccess.makeClient(transport: plain) }))
// PhoneTranscriberEnvironment(..., warmSummaryModel: { trigger in warmer.fire(trigger) })
```

`TranscriptionModel` keeps `let warmer: SummaryWarmer` (its private `init`
gains the parameter). `LibraryModel.live(transcriptions:retention:)` passes
`warmer: transcriptions.warmer`.

```swift
// LibraryModel
func meetingOpened(folderName: String) {
    let root = self.root
    warmer?.meetingOpened { PhoneMeetingsLocation.folder(named: folderName, in: root) }
}
```

`MeetingScreen.body` gains `.task { library.meetingOpened(folderName: route.folderName) }`
next to the existing `.task` modifiers.

DEBUG (`LibraryDebugSupport.swift`), Foundation-typed so app tests need not
import EarshotCore:

```swift
/// forTesting(root:) plus a summary warmer talking to https://<host> through
/// URLSessionTransport(protocolClasses:) with `token`, its stamp in root.
static func forTesting(root: URL, host: String, protocolClasses: [AnyClass], token: String) -> LibraryModel
/// meetingOpened, then waits for the warmer.
func meetingOpenedAndWaitForTesting(folderName: String) async
```

### 4.6 Mac wiring

`MacTranscriptionModel.make(...)` gains `warmer: SummaryWarmer? = nil`
(last parameter), passes
`warmSummaryModel: { trigger in _ = warmer?.fire(trigger) }` into the
environment, and the model keeps `let warmer: SummaryWarmer?` (its `init`
gains `warmer: SummaryWarmer? = nil`). `live(app:)` builds:

```swift
let plain = URLSessionTransport()
let warmer = SummaryWarmer(environment: SummaryWarmerEnvironment(
    clock: SystemClock(), logger: AppLogger.app("summary-warm"),
    stampFile: MacTranscriptionLocation.summaryWarmStamp(applicationSupport: support),
    makeClient: {
        let endpoint = await MainActor.run { StoredConfiguration.endpoint(in: app.services.preferences) }
        guard let endpoint, let token = try? KeychainTokenStore().read() else { return nil }
        return EarmarkClient(endpoint: endpoint, token: token, transport: plain)
    }))
```

```swift
// MacTranscriptionModel
func meetingOpened(key: String, root: URL) {
    warmer?.meetingOpened { MacMeetingsLocation.folder(key: key, in: root) }
}

// MacLibraryModel.select(_ key:) after setSelection(key), when key != nil:
//   if let key, let root = rootProvider() { transcription.meetingOpened(key: key, root: root) }
// MacLibraryModel.selectMany(_ keys:) after setSelection(many:), when keys.count == 1: the same with keys.first.
```

(`rootProvider` is the library's existing `@MainActor () -> URL?`,
`MacLibraryModel.swift:163`.)

DEBUG: `MacTranscriptionModel.forTesting(..., warms: Bool = false)`: when
true, a `SummaryWarmer` over the same stub `URLSessionTransport(protocolClasses:)`
and endpoint/token, `SystemClock()`, stamp
`MacTranscriptionLocation.summaryWarmStamp(applicationSupport:)`, passed to
`make`. `MacLibraryModel.forTesting(..., warms: Bool = false)` forwards it.
Helpers: `MacTranscriptionModel.waitForWarmForTesting() async` (`await
warmer?.waitForIdle()`), `MacLibraryModel.selectAndWaitForWarmForTesting(_ key:) async`
(select, await the detail task, then the transcription's warm wait).

## 5. Behaviour and edge cases

### 5.1 One attempt, `SummaryWarmer.warm(trigger)`, in this order

1. `guard let client = await env.makeClient() else { return .notSetUp }`.
2. With no `await` from here to step 4: if the stamp has not been loaded,
   `last = max(last, stamp.load())` (nil-aware) and mark it loaded.
3. `guard SummaryWarmRule.isDue(now: env.clock.now(), last: last) else { return .tooSoon }`.
4. `last = now`; `try? stamp.save(now)` (a failed write is not logged and
   does not stop the attempt).
5. If `known` lacks `client.endpoint.description`: `try await
   client.whoami()`; any thrown error gives `.versionUnknown`; else
   `SummaryWarmRule.versionResult(identity)`; non-nil: log it, return
   `.done(it)`; nil: insert the endpoint into `known`.
6. `try await client.warmSummaryModel()`: success gives `.accepted`
   whatever the state; an error gives `SummaryWarmRule.result(forWarmError:)`.
   A `.notFound` error also removes the endpoint from `known`.
7. Log the one line, return `.done(result)`.

So: one log line per claimed attempt, none for `notSetUp` or `tooSoon`; at
most one `whoami` and at most one warm POST per attempt; the slot is spent
whether or not anything is sent.

### 5.2 Decisions that are easy to get wrong

- **Claim before the network.** Steps 2 to 4 have no suspension point, so
  concurrent attempts (two triggers in the same instant) send one request.
  Step 1's `await` is before the check, which is fine.
- **The 2-minute window** is `now - last >= 120` is due, `< 120` is too
  soon, and `now < last` is due (and is overwritten). After a relaunch
  `last` is the stored whole second, so the window can be up to a second
  shorter; that is accepted.
- **Only a positive version is remembered.** An older server is asked again
  at the next attempt (at most once per 2 minutes), so an upgrade is picked
  up without a relaunch. A cached server answering the warm call 404 is
  forgotten.
- **The warm request has no body** (`HTTPBody.none`), no `Content-Type`.
  The `whoami` before it is the existing `EarmarkClient.whoami()`.
- **Nothing reaches the user.** The warmer has no status, notify or
  token-rejected hook; its client's transport is plain. A 401 is logged as
  `token-rejected` and nothing else happens.
- **Nothing waits.** `fire` and `meetingOpened` are synchronous and
  `nonisolated`; the transcribers call a synchronous closure; the screens
  call synchronous model methods. The warmer's tasks are its own; the
  transcribers' `hasWork`/`waitForIdle()` never include them, so the
  iPhone's background grace time (`enteredBackground`) never waits for a
  warm call.
- **The warm call never starts a summary.** The warmer has no access to
  transcripts, writes nothing in a meeting folder, and its only routes are
  `GET /v1/whoami` and `POST /v1/summaries/warm`. The summarizers are not
  touched; Summarize does not look at the warmer.
- **iPhone: an ordinary request.** The warmer's transport is a new
  `URLSessionTransport()` (the ephemeral foreground session of 4.7), never
  `BackgroundUploads`. Nothing about the background session changes.
- **"While the app is running."** Trigger 3 fires only where a poll writes
  a transcript in this process. Nothing wakes the app or begins background
  time for it. If the process is suspended mid-request, the request fails
  and is ignored. A poll that finds a job finished while the app was not
  running (after a relaunch) also fires it: allowed, not owed, and the user
  is in the app.
- **Skipped jobs** (earmark `skipped`, no segments) do not warm: an empty
  transcript cannot be summarized.
- **Opened.** iPhone: every appearance of `MeetingScreen` asks (SwiftUI may
  run `.task` again when the screen reappears; the limit absorbs it). The
  rule reads only file existence: `transcript.json` is a regular file and
  `notes.md` does not exist. A Mac meeting waiting to be transcribed again
  that has no notes still warms; harmless. A multiple selection does not
  warm. FSEvents reloads do not warm.
- **The trigger order.** On a short recording the submit attempt spends the
  slot; the transcript attempt inside 2 minutes is `tooSoon`, and opening
  the meeting right after is too. That is the intended behaviour: the model
  stays loaded 10 minutes.
- **Privacy.** The request carries only `Authorization` and `Accept`. The
  log line is two enum words. The stamp file holds one integer. No title,
  folder name, key, length, transcript or `state` text goes anywhere.

## 6. Tests

All Swift Testing, no sockets, no sleeps: `FakeTransport` with a handler
routing on `request.url.path`, `GatedTransport` where a request must hang,
`FakeClock`, `MemoryLogSink`, temporary folders. Fakes stay in
`Tests/EarshotCoreTests/Fakes` and `Support` (only `WarmTriggerLog` is new).

### 6.1 Brief criteria

| Brief criterion | Tests |
|---|---|
| Sends `POST /v1/summaries/warm` with no body | `SummaryWarmClientTests.postsToWarmRouteWithNoBody` (method POST, path `/v1/summaries/warm`, also under an endpoint with a path prefix `.../earmark`, `body == .none`), `...headersAreOnlyTokenAndAccept` (field names exactly `["Authorization", "Accept"]`, value `Bearer test-token-not-real-0001`) |
| (1) on submit: iPhone upload start | `PhoneTranscriberWarmTests.uploadStartWarmsOnce` (one `.submit` after the pass, ticket started), `...failedUploadStartDoesNotWarm` (`FakeBackgroundUploads` throws: no trigger), `...awaitedUploadDoesNotWarmAgain` (second pass while the upload is in flight: still one) |
| (1) every Mac submit, Transcribe Again included | `MacTranscriberWarmTests.callSubmitWarms`, `...inPersonSubmitWarms`, `...pendingTranscribeWarms` (`transcribe(id:)` of a CLI meeting), `...transcribeAgainWarms` (a TranscribeAgainFixtures meeting), `...resumedPollDoesNotWarm` (saved `waiting` state: `.poll`, no `.submit`), `...deferredTranscribeAgainDoesNotWarmUntilStarted` |
| (2) opening a meeting with a transcript and no summary | `SummaryWarmRuleTests.wantsWarmWithTranscriptAndNoNotes`, `...notWithNotes`, `...notWithUnreadableNotes` (notes.md mode 000), `...notWithNotesDirectory`, `...notWithoutTranscript`, `...notWithTranscriptMarkdownOnly`; `SummaryWarmerTests.meetingOpenedWarmsUnsummarized`, `...meetingOpenedSkipsSummarizedWithoutClaiming` (nothing sent, and an immediately following `.submit` is sent), `...meetingOpenedNilFolderDoesNothing`; app: iOS/Mac wiring tests (6.3) |
| (3) a transcript arrives while running | `PhoneTranscriberWarmTests.finishedTranscriptWarms` (`.submit` then `.transcript` after `waitForIdle`), `...skippedJobDoesNotWarmForTranscript`, `...resumedFinishDoesNotWarm` (`.finish` path from a saved `done` state with the transcript present); `MacTranscriberWarmTests.finishedTranscriptWarms`, `...transcribeAgainResultWarms`, `...skippedChannelDoesNotWarmForTranscript`, `...transcriptWrittenMeanwhileDoesNotWarm` (`writeHook` `.beforeJSON` writes transcript.json: `.existing`) |
| For (3) not woken or kept running | `PhoneTranscriberWarmTests.warmIsNotTranscriberWork` (real `SummaryWarmer` on a `GatedTransport` that never answers: after the transcript, `hasWork == false` and `waitForIdle()` returns while the warm request is held); reading: no `BackgroundTaskBox`, no `beginBackgroundTask` added |
| Fire-and-forget: one request, no retry, nothing waits | `SummaryWarmerTests.fireReturnsBeforeAnswer` (`GatedTransport`: `fire` returns, `waitForRequest()` then sees the held whoami; release, release; `waitForIdle`), `...noRetryAfterFailure` (warm answers 503 then the queue is empty: exactly 2 requests; `FakeClock.sleeps` empty), `...noRetryAfterNoResponse` |
| Upload, transcription, meeting screen unchanged whatever the call does | `PhoneTranscriberWarmTests.statusesSameWithHangingWarm` and `...statusesSameWithFailingWarm` (the same scripted job run with a no-op closure and with a real warmer on a hanging / 401 / 503 / throwing transport: equal `statuses()` sequences, equal notices, equal files); `MacTranscriberWarmTests.itemsSameWithHangingWarm`; `SummaryWarmerTests.summarizeDoesNotWaitForWarm` (warm held on a `GatedTransport`; `PhoneSummarizer.summarize` on another `FakeTransport` completes and writes notes.md while the warm is still held) |
| Every outcome ignored but one fixed log line | `SummaryWarmerTests.outcomes` parameterised over: 202 `loading`, 202 `always_loaded`, 202 `"warming-v2"`, 202 `{}`, 202 `[]`, 202 non-JSON, 202 empty, 401, 503, 404, 500, 429, 200, transport throws `URLError(.timedOut)`: each gives `.done(expected)`, exactly one `MemoryLogSink` entry equal to `"summary warm submit: <raw>"`, no throw; `SummaryWarmClientTests.stateDecodesContractExample` (`ContractExamples.data("summary-warm")` gives `.loading`), `...unknownStateIsOther`, `...errorsMapToReasons` |
| No text shown, no notification | `PhoneTranscriberWarmTests.noExtraNotice` (notices count unchanged with a warmer); reading: `SummaryWarmerEnvironment` has no UI or notify hook |
| Skipped below 1.4, missing or unreadable | `SummaryWarmerTests.versionGate` parameterised: whoami `"1.3"` -> `serverTooOld`, `"1.2.9"` -> `serverTooOld`, missing key -> `versionUnknown`, `1.4` (number) -> `versionUnknown`, `"v1.4"` -> `versionUnknown`, `"1.4-beta"` -> `versionUnknown`, whoami 404 -> `versionUnknown`, whoami 401/503/no response -> `versionUnknown`, body `[]` -> `versionUnknown`; in every one exactly one request (the whoami) and no POST. `"1.4"`, `"1.4.0"`, `"1.10"`, `"2.0"` -> warm sent. `SummaryWarmRuleTests.versionResult...` |
| A warm call never costs more than one whoami | `SummaryWarmerTests.secondAttemptSkipsWhoami` (1.4 server: attempt 1 = whoami + warm, attempt 2 after 120 s = warm only), `...oldServerAskedEachAttempt` (two attempts 120 s apart: whoami, whoami; no POST), `...upgradeIsPickedUpWithoutRelaunch` (1.3, then 1.4 after 120 s: second sends), `...warm404ForgetsVersion` (third attempt asks whoami again), `...versionIsPerServer` (a client for a second endpoint asks whoami) |
| At most one per 2 minutes per device, whatever triggers it | `SummaryWarmRuleTests.isDue` (nil; +119.999 false; +120 true; -1 true), `SummaryWarmerTests.limitAcrossTriggers` (`.submit` then `.opened` then `.transcript` at +0, +60, +119: one request set; at +120: another), `...concurrentAttemptsSendOnce` (10 `fire`s at the same instant on a `GatedTransport`: one whoami held, the other 9 `.tooSoon`), `...skippedAttemptSpendsSlot` (old server at +0, then +60 is `.tooSoon`), `...notSetUpDoesNotSpendSlot` |
| Limit survives a relaunch (planner's decision) | `SummaryWarmerTests.relaunchInsideWindowIsTooSoon` (warmer A sends at T; new warmer B on the same stamp file at T+119 -> `.tooSoon`, no request; at T+120 -> sent), `...clockMovedBackIsDue` (stamp at T+600, now T -> sent, stamp rewritten to T), `...unreadableStampIsDue`, `...stampWriteFailureStillSends` (stamp path inside a missing folder); `SummaryWarmStampTests.roundTripWholeSeconds`, `...fileIsExactlySentAt` (bytes `{"sent_at":1795856400}`), `...missingIsNil`, `...garbageIsNil`, `...noTemporaryLeft` |
| Only the bearer token is sent; nothing in the log | `SummaryWarmClientTests.headersAreOnlyTokenAndAccept`; `SummaryWarmerTests.logAndRequestsCarryNoMeetingData` (a meeting titled "Secret plan" in folder `2026-11-20_140000_secret-plan` opened and warmed: every request's URL, headers and body, every log entry and the stamp file bytes contain neither the title, the folder name, the token text, nor any transcript word) |
| Summaries only on a tap; never starts one; Summarize does not wait | `SummaryWarmerTests.neverStartsSummary` (after `.opened` with `.accepted`: no request to `/v1/summaries`, no `.earmark-summary.json`, no `notes.md` in the folder); `...summarizeDoesNotWaitForWarm` (above) |
| iPhone: an ordinary request, background session untouched | `PhoneTranscriberWarmTests.warmDoesNotUseBackgroundUploads` (`FakeBackgroundUploads` starts exactly the one upload with and without a warmer; the warmer's requests go only to its own transport); reading: `TranscriptionModel.live` builds the warmer on `URLSessionTransport()` |
| No new entitlement, no new dependency | `make check` (`apple_config.py --check`, `PackageManifestTests`); 7.1 `git diff` |
| App test code does not import EarshotCore | 7.1 grep |
| `make check` passes; LIVE-CHECKLIST "Step 24q" | 7.1, 7.3 |

### 6.2 Criteria added by this plan

- **401 does not route to the token screen.** Core: the warmer has no hook
  for it; `SummaryWarmerTests.outcomes`' 401 case returns
  `.done(.tokenRejected)` and nothing else happens. App: reading
  `TranscriptionModel.live` and `MacTranscriptionModel.live` (the warmer's
  `makeClient` uses a bare `URLSessionTransport()`, 7.1 grep). Device: not
  tested (it needs a revoked token).
- **The rule's file checks never read contents** (`wantsWarm` uses
  existence and file type only): `SummaryWarmRuleTests.notWithUnreadableNotes`.
- **The stamp file is hidden on the iPhone**:
  `SummaryWarmStampTests.phoneStampIsHiddenInRoot` (name starts with `.`,
  parent is the root) and `LibraryScanTests` unaffected (a scan with the
  stamp present lists no extra entry: `SummaryWarmStampTests.scanIgnoresStamp`).
- **Existing tests untouched**: the harnesses gain additive members only.

### 6.3 App tests (CI's macOS job)

`apps/macOS/Tests/SummaryWarmWiringTests.swift`, `@MainActor
@Suite(.serialized)`, each test with its own `*.example.invalid` host
registered on `StubURLProtocol`, handler: `GET /v1/whoami` ->
`{"label":"operator","api_version":"1.4"}`, `POST /v1/summaries/warm` ->
202 `{"state":"loading"}`, anything else -> 404:

- `openingUnsummarizedMeetingWarms`: a `business/` meeting with
  `meeting.json`, `transcript.json`, `transcript.md`, no `notes.md`;
  `MacLibraryModel.forTesting(..., warms: true)`, refresh, select and wait.
  Requests are exactly whoami then warm; the warm has method POST, empty
  body, `Authorization` `Bearer <token>`.
- `openingSummarizedMeetingDoesNotWarm`: the same with `notes.md`: no
  request.
- `multipleSelectionDoesNotWarm`: two unsummarized meetings,
  `selectMany` of both: no request.

`apps/iOS/Tests/SummaryWarmWiringTests.swift`:

- `openingUnsummarizedMeetingWarms` and `openingSummarizedMeetingDoesNotWarm`
  through `LibraryModel.forTesting(root:host:protocolClasses:token:)` and
  `meetingOpenedAndWaitForTesting`.

Neither file imports EarshotCore; both use `@testable import` of the app
module, as the existing wiring tests do. The iPhone upload-start and the
Mac submit/arrival wiring are one closure each, proved in Core and right by
reading; they are not app-tested (the iPhone background session cannot be
faked in the simulator tests).

## 7. Verification

### 7.1 In the sandbox

```sh
make check
make lint
cd apps/EarshotCore && swift test --filter 'SummaryWarm|PhoneTranscriberWarm|MacTranscriberWarm|Whoami|PhoneTranscriber|MacTranscriber'
cd ../..
git diff --stat origin/apps...HEAD -- apps/contract apps/project.yml apps/ci Makefile .github bin python tests etc install.sh '*.entitlements' '*.plist' '*.xcprivacy'   # expect nothing
grep -rn "import EarshotCore" apps/macOS/Tests apps/iOS/Tests apps/Shared/Tests   # expect nothing
git diff origin/apps...HEAD -- apps/EarshotCore/Tests | grep -E '^-[^-]' | head   # expect nothing: additions only
grep -rn "summaries/warm" apps/EarshotCore/Sources apps/iOS apps/macOS apps/Shared   # only EarmarkClient.swift
grep -n "SummaryWarmer(" apps/iOS/App apps/macOS/App -r   # each beside a bare URLSessionTransport(), no TokenRejectionWatch
grep -rn "logger\.\(info\|error\|debug\)" apps/EarshotCore/Sources/EarshotCore/SummaryWarmer.swift   # exactly one: "summary warm \(trigger): \(result)"
grep -n "Step 24q" apps/LIVE-CHECKLIST.md
git diff -U0 origin/apps...HEAD -- apps/DESIGN.md | grep '^@@'   # no hunk inside section 2 (lines 28-75)
```

The verifier also reads:

- `SummaryWarmer.warm`: steps 2 to 4 have no `await`; the stamp is saved
  before any request; one log line per `.done`.
- The four call sites of `warmSummaryModel` (4.4) and nowhere else.
- `MacLibraryModel`: warm only in `select`/`selectMany` (one key), not in
  `reloadDetail`/`apply`.
- `MeetingScreen`: one added `.task`, nothing that awaits the warmer.

### 7.2 CI's macOS job (`make check-apple`)

It proves the app files compile against the iOS and macOS SDKs, the new
wiring tests pass with real `URLSession` + `StubURLProtocol` (so the warm
request really leaves with an empty body and only the token header), and the
existing wiring tests still pass with the new defaulted parameters. It does
not reach the Spark. No workflow change, so no host action.

### 7.3 Operator checks (new `apps/LIVE-CHECKLIST.md` section)

The implementer adds this after "Step 24p":

```
## Step 24q: Warm the summary model

Run with TestFlight builds of both apps made after step 24q was merged,
against the Spark (earmark 1.4). Console open on the Mac with a filter on
subsystem `earshot` and category `summary-warm` (for the iPhone, select the
phone in Console's sidebar). On the Spark, a terminal that lists the model
server's loaded models (for Ollama, `ollama ps`). "Cold" below means no
summary or warm call for 11 minutes, so the list shows no model.

- [ ] **Q1. iPhone, submit.** Cold. Record 1 minute on the iPhone and stop.
      → Within seconds of the row showing Uploading, Console shows one line
      `summary warm submit: accepted`, and the Spark's list shows the model
      within about 90 seconds. The row goes Uploading, Waiting or
      Transcribing, Done as before; no new text, no alert, only the usual
      "Transcript ready" notification.
- [ ] **Q2. iPhone, Summarize does not wait.** As soon as Q1's row is Done
      and at least 90 seconds after stopping, open it, Summary, tap
      Summarize. → The summary appears in about 10 seconds, not about 90.
- [ ] **Q3. iPhone, opened.** At least 2 minutes after the last
      `summary warm` line, open a meeting that has a transcript and no
      summary. → One line `summary warm opened: accepted`. Go back and open
      it again at once → no new line. Open a meeting that has a summary →
      no line.
- [ ] **Q4. iPhone, limit across a relaunch.** Within 2 minutes of Q3's
      line, swipe earshot away in the app switcher, open it again and open
      an unsummarized meeting → no new line. Once 2 minutes have passed
      since Q3's line, open it again → one `summary warm opened` line.
- [ ] **Q5. iPhone, a transcript that arrives later, and a failed call.**
      Turn on Airplane Mode. Record 30 seconds and stop. → The row shows
      the usual Uploading status, nothing else; Console shows one line
      `summary warm submit: ` followed by `no-response` or
      `version-unknown`. Keep earshot open for 3 minutes, then turn Airplane
      Mode off. → The upload finishes and the row turns Done as before, and
      at about that moment Console shows `summary warm transcript: accepted`.
- [ ] **Q6. Mac, submit and Summarize.** Cold. Record a 1-minute call on
      the Mac and stop. → One line `summary warm submit: accepted`. When the
      row is Done (and at least 90 seconds after stopping), select it and
      click Summarize → the summary appears in about 10 seconds.
- [ ] **Q7. Mac, opened and the limit.** At least 2 minutes after the last
      line, select a meeting with a transcript and no summary → one line
      `summary warm opened: accepted`. Select another such meeting at once
      → no line. Quit earshot from the menu bar, open it again within the
      2 minutes, select one → no line.
- [ ] **Q8. Mac, Transcribe Again.** At least 2 minutes after the last
      line, Transcribe Again… an older call (step 24p) → one line
      `summary warm submit: accepted` when its row shows Uploading.
- [ ] **Q9. Nothing about the meeting in the log.** Read every
      `summary-warm` line of Q1 to Q8. → Each is exactly
      `summary warm <submit|opened|transcript>: <word>`, with no title,
      folder name, length or earmark text.
```

## 8. Deviations

1. **A 401 to the warm call (or its `whoami`) does not send the app to the
   token screen** (DESIGN 4.5 changed). 4.5 said every later request goes
   through `TokenRejectionWatch`. The brief's "every outcome is ignored
   apart from one fixed log line" and "no text is shown" require the
   exception; the next real request still reports a rejected token.
2. **One fixed log line carries two fixed words** (the trigger and the
   result), not a single constant text. It is still fixed text from two
   closed lists, and it is what lets the operator check Q1 to Q8 on a
   device. If the operator wants one constant line, drop both
   interpolations; the tests change in one place.
3. **`apps/DESIGN.md` edited by this plan:** 4.1 (a new bullet for the warm
   call), 4.5 (the 401 exception), 4.8 and 4.11 (the transcriber closure
   and where it is called), 4.9 and 4.12 (opening a meeting), section 8
   (asking `whoami` and remembering only 1.4 or later; the persisted
   limit). Section 2 is unchanged.
4. **Skipped transcripts do not warm, and a transcript picked up after a
   relaunch does.** The brief's trigger 3 says "a transcript arrives"; a
   skipped job has nothing to summarize, and "no warm call is owed" for a
   later launch reads as not required, not forbidden.

## 9. Out of scope

- Any change to earmark or to the contract.
- Warming before a long recording ends (for example on record start), or
  keeping the model loaded while a meeting is open: not in the brief.
- Showing anything about the model's state in the apps.
- A retry, or a second attempt when the first was `tooSoon` or failed.
- Changing how `requireCalls()` asks `whoami` before a call upload (it could
  share the remembered version later; not needed now).
- `apps/PLAN.md` status rows and gates.
