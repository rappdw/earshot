# Step 20: Mac transcription pipeline

No operator decision is needed and no section 2 decision changes. **No
entitlement, Info.plist key, privacy manifest entry, `project.yml` or
`apps/ci/` change** (no host action). Open questions were settled with the
recommended option and are listed under "Orchestrator decisions (dark mode,
2026-12-01)" at the end. Three of them shape how the brief reads:

- **Only the app's own recordings are transcribed on their own** (decision 1):
  meetings whose `meeting.json` says `profile` `mac`. The CLI archive's
  pending meetings (and any iPhone meeting) are never touched by this step;
  the pending view of step 22 is where the user chooses to send them.
- **Uploads are foreground on the Mac** (decision 2). The Mac app is never
  suspended, so `JobRunner.run` submits and polls through the app's
  `TokenRejectionWatch` transport, and the token never leaves earshot's own
  process. Quitting during an upload costs that upload; the next launch sends
  it again.
- **The status list lives in the menu and in the main window** (decision 6).
  The main window still has no library (step 21); it gains a plain list of
  this run's transcription rows with Retry, which step 21 replaces.

`apps/DESIGN.md` changed (section 8 lists each change).

## 1. Outcome

When a Mac recording has been delivered into the meetings folder (step 19),
earshot sends it to earmark with no further click: a call (both channels) as
one `POST /v1/calls` job after the `whoami` check, an in-person recording as
one `POST /v1/transcriptions` job, each with the glossary and language from
Settings. The job state is saved in the meeting folder's `.earmark.json`
(`call` slot, or `far`), so quitting and reopening resumes the same job
without uploading again. On success `transcript.json` and `transcript.md` are
written exactly as steps 05 and 08 define (near is the user's name or `YOU`,
far `REMOTE`, in person `ROOM`), the job is deleted on earmark, and a local
notification "Transcript ready" is shown if the user allowed it. The
menu-bar menu shows the three newest meetings with a plain status
(Uploading, Waiting, Transcribing, Done, Waiting for earmark, Failed with the
reason and a Retry button), and the main window lists every row of this run.
A done call with a skipped channel shows "The call channel was silent." or
"Your microphone was silent." on its row.

- **EarshotCore** gains `MacTranscriber` (an actor: passes over the meetings
  folder, scope, route, runs, results, cleanup, statuses), `MacTranscriptionRoute`
  (the pure route choice), `MacTranscriptionItem` (a row), `MacTranscriptionLocation`
  (container paths), and in `TranscriptionStatus.swift` a new problem
  `callsUnsupported` plus Mac wording (`text(for:)`, `message(for:)`).
  `TranscriptionPlan.decide` (step 14) is reused unchanged.
- **Mac app** gains `MacTranscriptionModel` (wiring), `MacNotifications`,
  `TranscriptionListView` and `TranscriptionMenuSection`, debug support for a
  wiring test, two hooks on `MacRecorderModel`, and the delegate wiring.
- **Shared** changes `MeetingsFolderAccess.restore()` so a re-resolve never
  leaves a gap without access, and `RootView`'s Mac ready screen.

## 2. Findings

### 2.1 The code as it is (read)

- `PhoneTranscriber` (step 14/15) is built around the background session:
  `prepareUpload`, `recordUpload`, tickets, a staging sweep keyed by ticket
  names, `BackgroundUploading`. None of that applies to a foreground upload.
  What is reusable without change: `TranscriptionPlan.decide` and
  `MeetingTranscriptionFacts` (pass `uploadInFlight: false`; `.awaitUpload`
  then never occurs), `TranscriptionStatus`, `TranscriptionProblem`,
  `TranscriptReadyNotice`, `UploadPercent` (unused on the Mac), the
  `spawn`/`waitForIdle` task pattern, and `PhoneTranscriber.classify(_:)`
  (internal static, same module). **Decision:** a new `MacTranscriber` actor
  beside it, reusing those pieces; `PhoneTranscriber` is not edited. A single
  generalised actor would have to carry two upload models through every
  method, which is less clean than two small actors over shared decisions.
- `JobRunner.run` submits through `spec.submit` (foreground) when the saved
  state is `.submitting` or the key differs, deletes the old job once with
  `deleteOnce` (a queued job answers 409 and is left), resubmits on 404/410 up
  to `maxResubmits`, and reports `JobProgress` with the job id after the
  accept. `CallJob.submit` calls `submitCall`, which runs `requireCalls()`
  (whoami) before every POST and throws `CallsUnsupportedError` (not an
  `EarmarkError`), leaving the saved state `.submitting` (step 08 5.1).
- `MeetingJobStateFile(.transcription(channel:))` keeps other channels'
  entries; `clear()` removes the file when no entry is left. The CLI's
  `clear_state` (`python/transcribe.py`) removes the whole file after a run,
  and its `run` never checks for an existing `transcript.json`: `write_outputs`
  overwrites. The CLI only knows `near` and `far`.
- `TranscriptDocument.fromCall` counts any status other than `skipped`
  (`transcribed`, `unknown(...)`) as transcribed. No test pins the `unknown`
  case (step 08 carry-forward); this plan adds one.
- `MacRecorderModel.runDeliveryPass` gets a `DeliveryReport` and runs after
  each stop, launch recovery and every `AppModel.launch()` that finds the
  folder (`onMeetingsFolderAvailable`). Delivered folders are complete when
  they appear (copy, check, rename); unfinished ones and copies in progress
  are hidden (`.new-*`, `.earshot-incoming-*`) or stay in the container.
  `MeetingLibrary.scan` skips hidden names, so a scan of the meetings folder
  never sees them. `RecordingFinisher.isUnfinished` checks `.earshot-recording`.
- `MacRecordingFinisher` removes a capture WAV shorter than 44 bytes before
  encoding; a failed encode keeps `<base>.wav` as the audio, which
  `MeetingAudio.find` prefers (`.wav` first, as `find_audio`).
- `MeetingsFolderAccess.usableRoot()` calls `restore()`, which today stops
  access to the current folder **before** resolving and starting access
  again. A transcription writing its state file or transcript at that moment
  could fail. Fixed in this step (5.9).
- `AppModel.earmarkTransport` and step 14's `TokenRejectionWatch(wrapping:)`
  give the 401 routing. `MacRecorderMenuView`'s `ReadyView` on the Mac shows
  `PlaceholderView`.
- `EarmarkClient.prepare*` creates the staging directory itself
  (`createDirectory(withIntermediateDirectories:)`), and deletes the staged
  body on every path after a send. A kill mid-upload leaves the body.
- `EarmarkDeletionQueue(fileURL:clock:logger:)` writes with `AtomicFile`
  (the parent must exist); `drain` stops at the first no-response, transient
  status or 401.
- CLI profiles are `obsbot`, `mba` or whatever a user's conf defines; the
  apps write `mac` and `iphone`. A CLI conf naming a profile `mac` would make
  its recordings look like the app's; accepted (noted under 9).

### 2.2 earmark contract (read)

- No job expiry: a job nobody deletes stays (contract sections 5, 9). Hence
  the deletion-queue rules in 5.6.
- Dedupe (sections 2, 13): an identical request of the same token holder
  within 600 s returns the same job, so a re-upload after quitting usually
  costs bandwidth, not a second job.
- Tokens (section 17): a job of another token holder answers 404 like an
  unknown one. A CLI job (server token) read with a person's token is "lost":
  `JobRunner` resubmits, at most `maxResubmits` times; the deletion queue
  drops a 404. Nothing retries forever.
- A call with both channels silent fails (`no speech found on any channel`);
  `skipped` is a single-channel job status.

### 2.3 Apple documentation (DocC JSON, fetched 2026-12-01)

- `ProcessInfo.ActivityOptions` (macOS 10.9+) has
  `userInitiatedAllowingIdleSystemSleep`: "performing a user-requested
  action, but the system can still sleep on idle". Used with
  `beginActivity(options:reason:)` / `endActivity(_:)` while jobs run, so App
  Nap does not slow a menu-bar app with no visible window. The page does not
  mention App Nap; that the activity prevents napping is the documented
  purpose of user-initiated activities in Apple's energy guide, and device
  check T10 checks it.
- `UNUserNotificationCenter` is available on macOS 10.14+, with no
  entitlement listed; "always assign an object to the `delegate` property
  before performing any tasks that might interact with that delegate".
  Step 14 compiled the async forms (`notificationSettings()`,
  `requestAuthorization(options:)`, `add(_:)`) and the async `willPresent`
  delegate method against the same SDK.
- `NSWorkspace.didWakeNotification` and `NSApplication.didBecomeActiveNotification`
  are long-standing AppKit notifications (step 19 already observes
  `NSWorkspace.willSleepNotification` the same way).

### 2.4 Probes (Swift 6.0.3, Linux, `-swift-version 6`)

- An actor that spawns `Task { [self] in ... }` holding an enum of two
  `JobRunner`-like generic values, driving either through one static generic
  helper `where S.Output == String`, and a `waitForIdle()` that loops until
  the task map is empty: compiles and runs. A `Task` created inside an actor
  method inherits the actor, so calls back to it need no `await` (the
  compiler warns on a needless one). The plan's run task has the same shape
  with `S.Output == EarmarkTranscript`.
- `make check` passes on the branch as cut (baseline).

### 2.5 Dead ends

- Do not upload through `BackgroundUploads` on the Mac (2.1, decision 2).
- Do not choose per-channel jobs for a call because the server is old: the
  apps never merge (decision 12); refuse with step 08's message.
- Do not compare paths built two ways (step 19 2.2). Rows are keyed by
  context folder and folder name (4.2), not by path.
- Do not call `UNUserNotificationCenter.current()` at launch: the Mac test
  host is unsigned and runs `applicationDidFinishLaunching`. The center is
  touched only when a recording is saved or a notice is posted (5.8).
- Do not write a log line with a title, folder name, path or earmark text.

### 2.6 Not checkable here

Everything under `apps/macOS` and `apps/Shared` (AppKit, SwiftUI,
UserNotifications, URLSession, App Nap, security-scoped access). CI's macOS
job compiles it and runs the wiring tests (7.2); the operator runs the device
checks (7.3).

## 3. Files

### EarshotCore, `Sources/EarshotCore/`

| Path | Change |
|---|---|
| `MacTranscriptionRoute.swift` | New. `MacTranscriptionRoute`, `MacTranscriptionLocation` (4.1). |
| `MacTranscriber.swift` | New. `MacTranscriptionItem`, `MacTranscriberEnvironment`, `MacTranscriber` (4.2, 4.3). |
| `TranscriptionStatus.swift` | Add `TranscriptionProblem.callsUnsupported(serverVersion:)`, `TranscriptionProblem.message(for:)`, `TranscriptionStatus.text(for:)` (4.4). Existing texts unchanged. |

Nothing else in Sources changes (`PhoneTranscriber`, `TranscriptionPlan`,
`JobRunner`, `CallTranscript`, `MeetingJobStateFile` stay as they are).

### EarshotCore tests, `Tests/EarshotCoreTests/` (all new; no existing test file is edited)

`Support/MacTranscriberHarness.swift`, `MacTranscriptionRouteTests.swift`,
`MacTranscriberScopeTests.swift`, `MacTranscriberCallTests.swift`,
`MacTranscriberInPersonTests.swift`, `MacTranscriberResumeTests.swift`,
`MacTranscriberStatusTests.swift`, `MacTranscriberCleanupTests.swift`,
`MacTranscriptionItemTests.swift`, `TranscriptionStatusPlatformTests.swift`,
`CallTranscriptUnknownStatusTests.swift`.

### Shared (CI compiles)

| Path | Change |
|---|---|
| `Shared/Sources/MeetingsFolderAccess.swift` | `restore()` starts access to the new URL before stopping the previous one (5.9). |
| `Shared/Sources/RootView.swift` | `ReadyView` on macOS shows `TranscriptionListView()` instead of `PlaceholderView()` (iOS branch unchanged). |

### Mac app (CI compiles), `apps/macOS/App/`

| Path | Change |
|---|---|
| `Transcription/MacTranscriptionModel.swift` | New. `@MainActor @Observable` wiring (4.5). |
| `Transcription/MacNotifications.swift` | New. Permission, posting, foreground presentation (5.8). |
| `Transcription/TranscriptionListView.swift` | New. `TranscriptionListView` (main window) and `TranscriptionMenuSection` (menu) (5.10). |
| `Transcription/TranscriptionDebugSupport.swift` | New, `#if DEBUG`: `MacTranscriptionModel.forTesting` and Foundation-typed seams (4.6). |
| `MacAppDelegate.swift` | Owns `transcription`; connects it; starts its observers (5.7). |
| `EarshotMacApp.swift` | Passes `delegate.transcription` to the menu and the library window's environment. |
| `Recorder/MacRecorderModel.swift` | Two hooks: `onDeliveryPassFinished`, `onRecordingSaved` (4.5). Nothing else. |
| `Recorder/RecorderMenuView.swift` | Takes `transcription: MacTranscriptionModel`; shows `TranscriptionMenuSection` above the footer. |

### Mac tests (CI), `apps/macOS/Tests/`

`TranscriptionWiringTests.swift` (new). Existing tests unchanged; the
`RecorderWiringTests` models get no transcription model (the hooks are nil).

### Docs

`apps/LIVE-CHECKLIST.md`: the T items of 7.3, appended to "## Mac (gate G5)".
`apps/DESIGN.md`: already changed by this planner (section 8).

Do not change: `bin/`, `python/`, `tests/`, `etc/`, `install.sh`, `.github/`,
`apps/ci/`, `apps/project.yml`, entitlements, `Info.plist`, privacy
manifests, `apps/iOS/`, `PhoneTranscriber.swift`, `TranscriptionPlan.swift`.

## 4. Interfaces

All Core types `public`, `Sendable`.

### 4.1 `MacTranscriptionRoute.swift`

```swift
public enum MacTranscriptionRoute: Sendable, Equatable {
    /// Both channels to POST /v1/calls, slot "call".
    case call(near: URL, far: URL)
    /// One channel to POST /v1/transcriptions, slot = channel.rawValue, with that speaker.
    case single(channel: MeetingChannel, audio: URL, speaker: String)
    /// Nothing to send.
    case none

    /// The route for a folder (DESIGN 4.11). Reads only file sizes.
    /// usable(c) = folder.audio(c) exists as a file of at least LibraryPending.minimumAudioBytes.
    /// 1. record.isInPerson: usable(.far) ? .single(.far, ROOM) : .none
    /// 2. usable(.near) && usable(.far): .call
    /// 3. usable(.far): .single(.far, REMOTE)
    /// 4. usable(.near): .single(.near, SpeakerLabel.near(userName:))
    /// 5. .none
    public static func choose(folder: MeetingFolder, record: MeetingRecord,
                              userName: String?) -> MacTranscriptionRoute

    /// "call", "far" or "near"; nil for .none.
    public var slotName: String? { get }
    /// Sum of the route's audio file sizes; nil for .none.
    public var audioBytes: Int64? { get }   // computed by choose; stored as associated data is fine
}

public enum MacTranscriptionLocation {
    public static let folderName = "Transcription"
    /// applicationSupport/Transcription
    public static func folder(applicationSupport: URL) -> URL
    /// applicationSupport/Transcription/Uploads
    public static func uploadStaging(applicationSupport: URL) -> URL
    /// applicationSupport/Transcription/earmark-deletions.json
    public static func deletionQueue(applicationSupport: URL) -> URL
}
```

The implementer may carry the byte count as an extra associated value or
recompute it; `audioBytes` must equal the sum of the route's files' sizes.

### 4.2 `MacTranscriptionItem` (in `MacTranscriber.swift`)

```swift
public struct MacTranscriptionItem: Sendable, Equatable, Identifiable {
    /// "business/<folder>", "personal/<folder>" or "<folder>" (DESIGN 4.6 context).
    public let id: String
    /// LibraryEntry.title, else the folder name. User text; show verbatim.
    public let title: String
    public let startedAt: Date?
    public let status: TranscriptionStatus
    /// ChannelSkipNotice messages of the stored transcript, only when status is .done; else [].
    public let notices: [String]

    public static func key(for entry: LibraryEntry) -> String
    /// startedAt descending (nil last), then id descending.
    public static func newestFirst(_ a: Self, _ b: Self) -> Bool
    /// The first `limit` of items sorted newestFirst (limit default 3).
    public static func menuItems(_ items: [Self], limit: Int = 3) -> [Self]
}
```

### 4.3 `MacTranscriber.swift`

```swift
public struct MacTranscriberEnvironment: Sendable {
    /// The meetings folder as the app holds it now (no re-resolve); nil when unavailable.
    public var root: @Sendable () async -> URL?
    /// <Application Support>/Transcription/Uploads
    public var stagingDirectory: URL
    public var clock: any Clock
    public var timeZone: TimeZone
    public var policy: JobRunnerPolicy
    public var logger: AppLogger
    /// nil when no server or no token is stored. Its transport is the app's TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    public var settings: @Sendable () async -> EarshotSettings
    public var notify: @Sendable (TranscriptReadyNotice) async -> Void
    /// A row changed; status .notNeeded means the row is gone.
    public var itemChanged: @Sendable (MacTranscriptionItem) async -> Void
    public var deletions: EarmarkDeletionQueue
    public init(root:stagingDirectory:clock:timeZone:policy: = JobRunnerPolicy(), logger:makeClient:
                settings:notify:itemChanged:deletions:)   // all labelled
}

public actor MacTranscriber {
    /// Seconds between retry passes while earmark is unreachable.
    public static let retryInterval: TimeInterval = 300
    public init(environment: MacTranscriberEnvironment)

    /// One pass (5.1). Returns once jobs are spawned, not when they finish.
    /// Passes never overlap: a call during a pass makes the pass run once more.
    public func runPass() async
    /// Clears the row's held status and runs a pass with retryRequested for it.
    public func retry(id: String) async
    /// The current rows (every key with a status other than .notNeeded).
    public func items() -> [MacTranscriptionItem]
    /// True while any job, finish or drain task runs.
    public var hasWork: Bool { get }
    /// True when some row is held .waitingForEarmark(.unreachable).
    public var wantsRetryPass: Bool { get }
    /// Awaits every task spawned so far, and those they spawn, until none is left.
    public func waitForIdle() async
}
```

### 4.4 `TranscriptionStatus.swift` additions

```swift
extension TranscriptionProblem {
    // new case in the enum:
    case callsUnsupported(serverVersion: EarmarkAPIVersion?)
    // message: CallsUnsupportedError(serverVersion:).description (both platforms)

    /// .iPhone: message. .mac: message with these two replaced:
    ///   couldNotStage -> "earshot could not prepare the upload. Free some space and click Retry."
    ///   unexpected    -> "Something went wrong. Click Retry."
    public func message(for platform: AppPlatform) -> String
}

extension TranscriptionStatus {
    /// .iPhone: text. .mac: text, except
    ///   .waitingForEarmark(.unreachable) -> "Waiting for earmark. earshot tries again every few minutes."
    ///   .failed(p) -> "Failed: " + p.message(for: .mac)
    public func text(for platform: AppPlatform) -> String
}
```

`TranscriptionProblem.init(_ failure: JobFailure)` is unchanged.

### 4.5 App layer

```swift
// Transcription/MacTranscriptionModel.swift
@MainActor @Observable
final class MacTranscriptionModel {
    struct Row: Equatable, Identifiable {        // Foundation types only
        let id: String; let title: String; let startedAt: Date?
        let statusText: String; let isFailure: Bool; let canRetry: Bool; let notices: [String]
    }
    private(set) var rows: [Row]                  // newestFirst
    var menuRows: [Row] { get }                   // MacTranscriptionItem.menuItems order, 3
    static func live(app: AppModel) -> MacTranscriptionModel
    func connect(recorder: MacRecorderModel)      // sets the recorder's two hooks
    func start()                                  // observers and the retry loop (5.7)
    func runPass()                                // no-op unless app.screen == .ready
    func retry(id: String)
    func recordingSaved()                         // ask for notifications once, then runPass()
}

// Recorder/MacRecorderModel.swift additions
@ObservationIgnored var onDeliveryPassFinished: (@MainActor () -> Void)?  // end of runDeliveryPass, every pass
@ObservationIgnored var onRecordingSaved: (@MainActor () -> Void)?        // end of performStop, only for .saved
```

`live(app:)`: `support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]`;
creates `MacTranscriptionLocation.folder(applicationSupport:)` (a failure is
logged; the queue then cannot write, and passes still run);
`EarmarkDeletionQueue(fileURL: deletionQueue(...), clock: SystemClock(), logger: AppLogger.app("deletion"))`;
a relay (`@unchecked Sendable`, weak model, as iOS's `ModelRelay`) for
`itemChanged`; `transport = TokenRejectionWatch(wrapping: URLSessionTransport()) { await relay.tokenRejected() }`
calling `app.tokenRejected()` on the main actor;
`root: { await MainActor.run { app.services.meetingsFolder.current } }`;
`makeClient`: endpoint `StoredConfiguration.endpoint(in: UserDefaults.standard)`
read on the main actor, token `try? KeychainTokenStore().read()` off the main
actor, nil when either is missing; `settings`:
`StoredConfiguration.settings(in: UserDefaults.standard)` on the main actor;
`notify`: `MacNotifications.post(_:)`; `logger: AppLogger.app("transcription")`;
`clock: SystemClock()`, `timeZone: .current`.

### 4.6 Debug support (`#if DEBUG`, Foundation-typed)

```swift
extension MacTranscriptionModel {
    /// A model over `meetingsRoot` and `applicationSupport`, an in-memory
    /// preference store holding https://<host> and the given settings, a fixed
    /// token, URLSessionTransport(protocolClasses:), and a notifier that only
    /// records identifiers. Always treated as ready (no AppModel).
    static func forTesting(meetingsRoot: URL, applicationSupport: URL, host: String,
                           protocolClasses: [AnyClass], token: String,
                           userName: String, glossary: String, language: String?) -> MacTranscriptionModel
    /// runPass, then waits until the transcriber is idle.
    func runPassAndWaitForTesting() async
    func retryAndWaitForTesting(id: String) async
    var postedNotificationIDs: [String] { get }
}
```

The model's `init` therefore takes its readiness test as a closure
(`isReady: @MainActor () -> Bool`; live: `{ app?.screen == .ready }`), and the
transcriber; nothing else differs between live and test.

## 5. Behaviour and edge cases

### 5.1 A pass (`MacTranscriber.runPass`)

1. `client = await makeClient()`; nil → return, nothing changes.
2. `root = await root()`; nil, or not an existing directory → return.
3. `settings = await settings()`.
4. Staging sweep: when no task is running, delete every regular file
   directly in `stagingDirectory` (errors ignored). With a task running, no
   sweep (its body may be there).
5. Spawn the deletion drain as a task under the reserved key `"#deletions"`
   unless one runs (`deletions.drain(using: client)`), so an unreachable
   earmark never delays the pass.
6. `scan = MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone:).scan()`;
   an error → return.
7. For each entry, in scan order, with `id = MacTranscriptionItem.key(for:)`:
   a. **Scope.** `record = try? entry.folder.readRecord()`; skip the entry
      (no status, no file touched) unless `record?.profile == MacRecorder.profile`.
   b. `route = MacTranscriptionRoute.choose(folder:record:userName: settings.userName)`.
   c. `saved` = `MeetingJobStateFile(folder, .transcription(channel: route.slotName))`
      `.load()` (nil for `.none`).
   d. `currentKey`: for `.call`, `CallJob(near:far:options: CallOptions(initialPrompt: glossary, language: language), stagingDirectory:).requestKey()`;
      for `.single`, `TranscriptionJob(audio:options: TranscriptionOptions(...), stagingDirectory:).requestKey()`;
      errors through `PhoneTranscriber.problem(for:)` (`EarmarkRequestError`)
      or `.unexpected`; nil for `.none`.
   e. Facts: `isUnfinished: RecordingFinisher.isUnfinished(folder)`,
      `hasTranscript: entry.hasTranscript`, `isIgnored: entry.isIgnored`,
      `audioBytes: route.audioBytes`, `saved`, `currentKey`,
      `uploadInFlight: false`, `isBusy: tasks[id] != nil`, `held: held[id]`,
      `retryRequested`. `step = TranscriptionPlan.decide(facts)`.
   f. Act:
      - `.leave` → nothing.
      - `.show(.done)` → only when `id` already has a status this run (a job
        of this process finished); otherwise no row (historic transcribed
        meetings are not listed).
      - `.show(s)` otherwise → set status `s` (`.notNeeded` removes the row).
      - `.upload(startOver)` / `.poll` / `.awaitUpload` → clear `held[id]`; status
        `.uploading(percent: nil)` for upload, unchanged for poll; then the
        key-change cleanup (5.6); then spawn the job task (5.2) with
        `startOver` (false for poll and awaitUpload).
      - `.finish(state)` → status `.done` (with notices, 5.4); spawn
        `runner.finish(state)`; no notification.
8. Rows whose `id` was not seen in the scan, or whose entry was skipped by
   scope, are removed (`.notNeeded`), and their held status is dropped.

`retry(id:)` removes `held[id]` and runs a pass with `retryRequested` for
`id` (merged like iPhone's `pendingRetries`).

### 5.2 A job task

Registered in `tasks[id]` until it ends (token-checked as `PhoneTranscriber.spawn`).

1. Build the runner: `.call` → `JobRunner<CallJob>`; `.single` →
   `JobRunner<TranscriptionJob>`; store
   `MeetingJobStateFile(folder, .transcription(channel: slotName))`;
   `clock`, `policy` from the environment. One static generic helper drives
   either (`where S.Output == EarmarkTranscript`).
2. `run(startOver:progress:)`. Progress goes through an `AsyncStream` to the
   actor, as `PhoneTranscriber.poll`, mapping (each branch is tested alone,
   6):
   - `retrying != nil` → no change;
   - phase `.submitting` → `.uploading(percent: nil)`;
   - phase `.waiting`, status `running` or `done` → `.transcribing`;
   - phase `.waiting`, any other or no status → `.waiting`;
   - phase `.done` → `.transcribing`;
   - `.deleting`, `.failed` → no change.
   Remember the last `jobID` seen in progress (`lastJobID`).
3. Outcomes:
   - `.finished(transcript, state)` → 5.4.
   - `.failed(f, _)`, `f.reason == .skipped`: `.single` → write the skipped
     transcript (as `PhoneTranscriber`: `ChannelResult(channel:speaker:outcome: .skipped(reason:))`,
     reason nil when detail is empty or `"skipped"`), clear the store, status
     `.done`, notify with the state's key (`try? spec.requestKey()`); a write
     failure holds `.failed(.couldNotSave)`. `.call` →
     `.failed(.jobFailed(detail: f.detail))` (persisted by the runner).
   - `.failed(f, _)` otherwise → `.failed(TranscriptionProblem(f))`.
   - `.cleanedUp` → run a pass after the task ends.
   - Thrown: `CallsUnsupportedError e` → hold
     `.failed(.callsUnsupported(serverVersion: e.serverVersion))`; otherwise
     `PhoneTranscriber.classify(error)` (nil for `CancellationError` → no
     change); a non-nil status is held.
4. After any outcome or throw: if `lastJobID` is set and the folder no longer
   exists as a directory, `deletions.add([lastJobID])` (try?) and log
   "a job's meeting is gone; queued its deletion".

### 5.3 Glossary, language, harmonize

Options are built from the pass's settings: `initialPrompt: settings.glossary`,
`language: settings.language`; `CallOptions.harmonize` nil (earmark's default,
on; the key treats nil as true). The CLI's `--no-harmonize` has no Mac
setting.

### 5.4 Storing the result

1. If `transcript.json` is now a file (another program wrote it while the job
   ran): do not write; `runner.finish(state)`; status `.done` with the stored
   document's notices; **no** notification; log "kept a transcript written
   meanwhile".
2. Else build the document with `generatedAt = MeetingTime.isoSeconds(clock.now(), timeZone:)`
   and `requestedLanguage = try? WhisperLanguage.normalize(settings.language)`:
   `.call` → `folder.makeCallTranscript(transcript, userName: settings.userName, ...)`;
   `.single(channel, _, speaker)` → `folder.makeTranscript(results: [ChannelResult(channel:speaker:outcome: .transcribed(transcript, jobLanguage: nil))], ...)`.
   `folder.writeTranscript(doc)`; failure → hold `.failed(.couldNotSave)`
   and stop (state stays `.done`; Retry fetches again, as step 14).
3. Other slots: for each of `call`, `far`, `near` other than the route's
   slot, `MeetingJobStateFile(...).load()`; when it has a job id, collect it.
   `deletions.add(ids)`; only if that succeeds (or nothing was collected),
   `clear()` those slots. Errors logged, never fatal.
4. `runner.finish(state)` (DELETE, clear); a failed DELETE is logged; if it
   is `.failed` the job id goes to the deletion queue.
5. Status `.done` with `notices = doc.channelSkipNotices.map(\.message)`;
   `notify(TranscriptReadyNotice(requestKey: state.key))`.

Notices for any `.done` status set elsewhere (5.1 `.finish`, 5.4.1) are read
from `folder.readTranscript()`; unreadable → `[]`.

### 5.5 Statuses and held problems

- Held (memory only, forgotten on relaunch): `.waitingForEarmark(_)`,
  `.failed(.couldNotSave | .callsUnsupported | .earmarkError | .unexpected | ...)`
  from throws. Persisted in the job state: earmark's `failed`, refused
  (413/415/422), lost. Exactly step 14's split.
- The app shows `status.text(for: .mac)`; `isFailure` and `canRetry` are
  `status.canRetry`.
- `wantsRetryPass` is true when any held status is
  `.waitingForEarmark(.unreachable)`. A token rejection is not retried by the
  timer: the 401 routed the app to the token screen, and saving a token runs
  `launch()`, whose delivery pass runs a transcription pass.

### 5.6 Orphans and the deletion queue

- Before spawning a job for a meeting whose saved state has a job id and a
  key different from `currentKey`, `deletions.add([saved.jobID])` (try?).
  `run` then also tries one DELETE; a 409 leaves it to the queue.
- The queue (DESIGN 4.9's rules, the existing actor) is drained at every
  pass (5.1 step 5).
- A job whose `.earmark.json` entry the CLI removed while earshot was not
  running is unknown to the app and stays on earmark (decision 4).

### 5.7 App wiring

- `MacAppDelegate.init`: builds `app`, `recorder`, then
  `transcription = MacTranscriptionModel.live(app:)` and
  `transcription.connect(recorder:)`, which sets
  `recorder.onDeliveryPassFinished = { [weak t] in t?.runPass() }` and
  `recorder.onRecordingSaved = { [weak t] in t?.recordingSaved() }`.
- `applicationDidFinishLaunching`: `transcription.start()`, then the existing
  `Task { await app.launch(); await recorder.launch() }`. The recorder's
  launch ends with a delivery pass, whose hook runs the first transcription
  pass.
- `start()`: observers for `NSApplication.didBecomeActiveNotification` and
  `NSWorkspace.shared.notificationCenter`'s `didWakeNotification`, each
  calling `runPass()`; a retry loop `Task` on the main actor:
  `while !Task.isCancelled { try? await Task.sleep(for: .seconds(MacTranscriber.retryInterval)); if await transcriber.wantsRetryPass { runPass() } }`.
  `Task.sleep` lives only here, in the app layer.
- `runPass()`: returns unless `isReady()`; `Task { await transcriber.runPass(); await self.holdActivityWhileBusy() }`.
- `holdActivityWhileBusy()`: when no activity is held and
  `await transcriber.hasWork`, `activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Sending recordings to earmark")`,
  then `Task { await transcriber.waitForIdle(); end it; activity = nil }`.
- Quit is not delayed by transcription (`applicationShouldTerminate` is
  unchanged). The saved state resumes at the next launch.
- `itemChanged` hops to the main actor and updates `rows` (remove on
  `.notNeeded`), kept sorted with `MacTranscriptionItem.newestFirst`.

### 5.8 Notifications (`MacNotifications`)

`final class MacNotifications: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable`
with `static let shared`. `nonisolated static func post(_ notice:) async`:
set `center.delegate = shared` (idempotent), read `notificationSettings()`,
post `UNNotificationRequest(identifier: notice.identifier, content: title and body only, trigger: nil)`
only when `.authorized`, `.provisional` or `.ephemeral`; errors ignored.
`static func askOnce() async`: set the delegate; when the status is
`.notDetermined`, `requestAuthorization(options: [.alert, .sound])`.
`recordingSaved()` calls `askOnce()` then `runPass()`. Delegate
`willPresent` answers `[.banner, .list]`. Nothing touches the center at
launch (2.5). No title or text of the meeting is in a notification.

### 5.9 `MeetingsFolderAccess.restore()`

New order: read the bookmark; resolve; on a usable URL (not in the Trash),
call `startAccessingSecurityScopedResource()` on it; **then** stop access to
the previous `current` (if any) and set `current` to the new URL when access
was granted (else nil); refresh a stale bookmark as today. On every failure
path (no bookmark, resolution error, Trash): stop the previous access and set
`current = nil`, as today. The returned status is unchanged in every case.

### 5.10 Views

- `TranscriptionMenuSection(model:)` in `RecorderMenuView`, between the
  messages and the footer's `Divider()`, only when `menuRows` is non-empty:
  a caption "Transcriptions", then per row `Text(verbatim: title)` (or
  "Untitled" when empty), `Text(verbatim: statusText)` (red when
  `isFailure`), each notice as `Text(verbatim:)`, and `Button("Retry")` when
  `canRetry`.
- `TranscriptionListView` (main window, ready screen): the
  `PlaceholderView` header, then a `List` of every row in the same layout
  plus the date (`startedAt`, `.formatted(date: .abbreviated, time: .shortened)`),
  or, when empty, "Recordings you make with the menu-bar item are
  transcribed here." Reads the model from the environment
  (`.environment(delegate.transcription)` on the library window in
  `EarshotMacApp`).
- All earmark-derived text (failure details) and titles are shown with
  `Text(verbatim:)`, never `LocalizedStringKey` or Markdown.

### 5.11 Things not to do

- No `BackgroundUploads`, no `URLSessionConfiguration.background` on the Mac.
- Never read, write or upload anything in a meeting that is not `profile`
  `mac` (5.1 a), or in a hidden folder, or one with `.earshot-recording`.
- No path, title, folder name, device name or earmark text in a log line.
- No new entitlement, Info.plist key, privacy manifest entry or
  `project.yml` change.
- Swift traps: no `try` inside `#require(...)`/`#expect(...)` (bind first);
  no string interpolation in a test trait's comment; no captured `var` in a
  `@Sendable` closure (use a `let` or a locked box); no `@MainActor static let`
  or default-argument closure that awaits a nonisolated async function; app
  tests await the model's `...AndWaitForTesting` methods, never sleep or poll.
- Darwin's `FileManager.copyItem` and `moveItem` need the destination's
  parent to exist: every test creates `business/` and `personal/` (the
  harness does) before placing folders there.

## 6. Tests

EarshotCore tests use temp folders removed in `defer`, `FakeTransport`,
`FakeClock`, `MemoryLogSink`; no socket, no sleep; `waitForIdle()` replaces
waiting. New test files are `struct` suites with `@Test` functions.

**Support.** `Support/MacTranscriberHarness.swift`: a temp dir with
`Meetings/` (and its `business/`, `personal/`), `AppSupport/Transcription/Uploads`,
the deletion queue file path; `transport`, `clock`, `sink`; lock-protected
`settings` (default `EarshotSettings()`), `configured` and `rootAvailable`
flags; an ordered `items` log of `MacTranscriptionItem`; `notices`.
Builders: `callMeeting(context: "business", title: "Weekly sync", nearBytes: 4096, farBytes: 4096, format: "flac", profile: MacRecorder.profile) -> MeetingFolder`
(a finished `meeting.json` with mode `call`, via `MeetingRecord.newRecording`),
`inPersonMeeting(...)`, `cliMeeting(profile: "obsbot")`, `iPhoneMeeting()`;
`transcriber(policy:) -> MacTranscriber`; `statuses(of id:) -> [TranscriptionStatus]`;
`callState(_:)`, `farState(_:)`, `calls` ("METHOD /path"); `scriptCallDone(id:)`
(whoami 1.3, `JobScript.accepted`, `CallScript.job(done)`, `CallScript.transcript`,
`JobScript.deleted`) and `scriptSingleDone(id:texts:)`; `callTranscript(nearSkipped:farSkipped:)`
building a call answer JSON. Reuses `MultipartParser` for form checks.

### 6.1 Brief criteria

| Criterion | Tests |
|---|---|
| A call goes to `/v1/calls`, an in-person recording to `/v1/transcriptions`, with the glossary and language from settings | `MacTranscriberCallTests.callGoesToCallsWithSettings` (glossary `"  Kubernetes, Alex "`, language `"DE"`: requests begin `GET /v1/whoami`, `POST /v1/calls`; the form's parts are `initial_prompt` = `Kubernetes, Alex`, `language` = `de`, `near`, `far`; no `/v1/transcriptions` request). `MacTranscriberInPersonTests.inPersonGoesToTranscriptionsWithSettings` (parts `initial_prompt`, `language`, `file`; no whoami, no `/v1/calls`). `MacTranscriberCallTests.oldServerShowsReasonAndUploadsNothing` (whoami `"1.1"`: requests exactly `["GET /v1/whoami"]`; status `.failed(.callsUnsupported(serverVersion: 1.1))`, `text(for: .mac)` = `Failed: ` + step 08's known-version text; call state `.submitting`, no failure saved; a second pass sends nothing; `retry` with whoami `1.3` transcribes). `MacTranscriptionRouteTests` (one test each: `callWithBothChannels`, `inPersonIsRoomFar`, `callMissingNearIsRemoteFar`, `callMissingFarIsNearWithUserName`, `channelUnder1024BytesCountsAsMissing` (1023 bytes), `nothingUsableIsNone`, `slotNames`, `audioBytesIsTheSum`). |
| Job state lives in the meeting folder; quitting and reopening resumes | `MacTranscriberResumeTests.callStateIsInTheCallSlot` (while polling, a handler reads `.earmark.json`: `jobs.call.job_id` is set, no `far` or `near` key). `relaunchWhilePollingSendsNoSecondUpload` (first transcriber: whoami, POST accepted J, first `GET /v1/jobs/J` throws `CancellationError`; `waitForIdle`; state `.waiting` J; a new transcriber over the same root: requests `GET /v1/jobs/J`, transcript, `DELETE J`, and no POST; transcript written). `relaunchWhileSubmittingUploadsOnce` (saved `.submitting` with the current key: exactly one POST). `inPersonResumesTheFarSlot` (saved `far` `.waiting` J written as the CLI shape `{"job_id","key","submitted_at"}`: no POST, finishes). `transcriptWithDeletingStateOnlyDeletes` (transcript present, saved `.deleting` J: only `DELETE J`, store cleared, no notice). |
| The menu and the library show a plain status per meeting, with the failure reason and Retry | Each status branch alone, `MacTranscriberStatusTests`: `submittingShowsUploading` (first status of the row is `.uploading(nil)`), `queuedShowsWaiting` (accept `queued`, then job `failed`: log has `.waiting`, no `.transcribing`), `runningShowsTranscribing` (poll `running` then `failed`: `.transcribing` appears after `.waiting`), `fetchShowsTranscribing` (saved call `.done` with job J, so the run starts in phase `.done`; the transcript answers 503 past the limit: the row's log is exactly `[.transcribing, .waitingForEarmark(.unreachable)]`), `successShowsDone`, `resubmitShowsUploadingAgain` (404 on the first poll: `.uploading(nil)` appears twice), `retryingReportChangesNothing` (polls answer `queued`, 503, `queued`, then `failed`: the row's log is exactly `[.uploading(nil), .waiting, .failed(.jobFailed(...))]`), `jobFailedShowsReasonVerbatim` (error `<b>x</b> [a](https://e.invalid)`: `Failed: earmark could not transcribe it (<b>x</b> [a](https://e.invalid)).`, saved `.failed`; a new transcriber shows the same and sends nothing), `refusedShowsHTTPAndDetail` (POST 422), `lostShowsLost` (404 four times), `unreachableShowsMacWaitingText` (no response past the retry limit: `.waitingForEarmark(.unreachable)`, `text(for: .mac)` exact), `tokenRejectedShowsWaiting` (401 on POST), `retryStartsAFailedJobOver` (after `jobFailed`, `retry(id:)`: one new POST, fresh `.submitting`), `retryClearsHeldFailure` (held `.couldNotSave` stays across a plain pass, cleared by retry). `TranscriptionStatusPlatformTests.macTexts` (every status and problem on `.mac`, exact), `iPhoneTextsUnchanged` (`text(for: .iPhone) == text` for every case), `callsUnsupportedMessages` (known and unknown version). `MacTranscriptionItemTests.keyNamesContextAndFolder`, `titleFallsBackToFolderName`, `menuShowsNewestThree`, `newestFirstOrder`. App (CI) `TranscriptionWiringTests.failureShowsReasonAndRetry` (stub 422 on POST: the row's `statusText` starts `Failed: earmark refused the recording (HTTP 422)`, `canRetry`; `retryAndWaitForTesting` with the stub now accepting: `Done`). |
| Results are written as steps 05 and 08 define; the job is deleted on earmark; a notification says the transcript is ready | `MacTranscriberCallTests.callResultMatchesTheStep08Fixture` (settings user `Alex`, language `en`, clock at `2026-11-30T08:30:00Z`, time zone +01:00, title `Weekly sync`, contract example answer: `transcript.json` and `transcript.md` equal `Tests/Fixtures/call-transcript/both.transcript.json` and `both.transcript.md` byte for byte). `MacTranscriberInPersonTests.inPersonResultIsRoom` (segments `hello`, `world`: every speaker `ROOM`, channel `far`, `transcript.md` = `doc.markdown(folderName:)`). `callMissingNearResultIsRemote`. `MacTranscriberCallTests.jobDeletedAfterTranscriptExists` (the transport handler checks at `DELETE` time that `transcript.json` exists; `.earmark.json` gone after). `notifiedOnceWithTheKey` (one notice `earshot.transcript.<call key>`; no title in it). `noNotificationOnFailure`. `MacTranscriberInPersonTests.skippedJobWritesWarningTranscript` (job `skipped`, error `the audio is silent`: no segments, warning `far: earmark skipped the job (the audio is silent)`, `.done`, one notice). `MacTranscriberCallTests.skippedCallIsAFailure`. App (CI) `TranscriptionWiringTests.deliveredCallIsTranscribed` (recorder `forTesting` records a call for 2 s and stops; `runPassAndWaitForTesting`; the stub saw `GET /v1/whoami`, `POST /v1/calls`, the poll, the transcript and `DELETE`; the delivered folder has `transcript.json` and `transcript.md`; the row reads `Done`; `postedNotificationIDs` has one id starting `earshot.transcript.`). |
| A skipped channel shows the "call channel was silent" warning on the meeting | `MacTranscriberCallTests.skippedFarShowsCallChannelSilent` (answer with far skipped `silent (peak -91.0 dB)`: the `.done` item's `notices == ["The call channel was silent."]`). `skippedNearShowsMicrophoneSilent`. `finishedLaterShowsNoticeFromFile` (transcript with a far skip on disk and saved `.deleting`: the `.done` item carries the notice). `CallTranscriptUnknownStatusTests.unknownStatusCountsAsTranscribed` (step 08 carry-forward: a channel with status `"partial"` is listed in `channels.transcribed` with its language and duration, not in `skipped`, and gives no notice). |

### 6.2 Criteria added by this plan

| Criterion | Tests |
|---|---|
| Only the app's own recordings are transcribed; CLI and iPhone meetings, unfinished, hidden and ignored folders never are | `MacTranscriberScopeTests.cliPendingMeetingIsLeftAlone` (profile `obsbot`, call audio, no transcript: zero requests, no item, no `.earmark.json`, folder listing unchanged). `iPhoneMeetingIsLeftAlone`. `unreadableRecordIsLeftAlone` (`meeting.json` = `not json`). `unfinishedMarkerIsNeverTranscribed` (`.earshot-recording` in a mac folder in `business/`). `incomingCopyIsNeverTranscribed` (`business/.earshot-incoming-<name>` holding a mac record and audio: zero requests, no item). `ignoredIsNotTranscribed`. `alreadyTranscribedListsNothing` (a mac meeting with `transcript.json`: no item, no request). |
| Never upload a WAV shorter than its header (step 13 carry-forward) | `MacTranscriberScopeTests.headerlessWAVIsNeverUploaded` (in person, `far_remote.wav` of 0 and 43 bytes: no request, no item). `MacTranscriptionRouteTests.shortNearWAVSendsFarAlone` (call with `near_me.wav` 43 bytes, `far_remote.flac` 4096: `.single(.far, REMOTE)`). |
| The CLI's runs do not lose the app's work or leave its jobs (step 08 carry-forward) | `MacTranscriberCleanupTests.transcriptWrittenMeanwhileIsKept` (the handler writes a `transcript.json` with text `cli` when the transcript is fetched: the file still says `cli` after, `DELETE` sent, no notice, `.done`). `stateRemovedMidPollStillDeletes` (the handler removes `.earmark.json` on the first poll: transcript written, `DELETE` sent). `otherSlotJobsAreQueuedAndCleared` (`.earmark.json` holds a CLI `far` job X with another key besides the app's call: after the result, X is DELETEd by the drain and `.earmark.json` is gone). |
| Superseded and orphaned jobs reach the deletion queue | `MacTranscriberCleanupTests.changedGlossaryQueuesTheOldJob` (saved call `.waiting` A with the old key: DELETE A answered 409, one new POST; the queue file holds A; the next pass's drain deletes it). `folderRemovedDuringJobQueuesIt` (the handler removes the meeting folder on the first poll: the queue holds J afterwards). `queueIsDrainedEachPass` (a queued id is DELETEd by a pass with nothing else to do). |
| Staged bodies do not pile up | `MacTranscriberCleanupTests.stagingSweptWhenIdle` (two stale files in staging: gone after a pass with no work). `stagingEmptyAfterUpload`. |
| Nothing happens without a server, token or folder | `MacTranscriberScopeTests.notSetUpDoesNothing`, `noRootDoesNothing` (zero requests, no item). |
| Waiting for earmark is retried by timer | `MacTranscriberStatusTests.unreachableWantsRetryPass` (true after an unreachable hold; false after the next successful pass), `failureWantsNoRetryPass`. |
| Logs carry no meeting text or token | `MacTranscriberCleanupTests.logsCarryNoMeetingText` (after a success and a failure whose detail holds the title and the token: no log entry contains the title, the folder name, the detail or `TestEnv.tokenText`). |
| Existing behaviour unchanged | The existing suite passes untouched (`make check`), including every `PhoneTranscriber*`, `TranscriptionPlan*`, `TranscriptionStatus*` and `RecorderWiringTests`. |

### 6.3 App tests (CI), `apps/macOS/Tests/TranscriptionWiringTests.swift`

`@MainActor @Suite(.serialized)`; each test registers its own stub host under
`example.invalid` with `StubURLProtocol` and unregisters it; temp folders
created with their parents; `MacRecorderModel.forTesting` delivers into the
same meetings root. Tests: `deliveredCallIsTranscribed`,
`failureShowsReasonAndRetry` (6.1), and `cliMeetingIsNotSent` (a folder with
a `meeting.json` of profile `obsbot` and 4 KB of audio: after a pass the stub
recorded no request and `rows` is empty).

## 7. Verification

### 7.1 Sandbox (repo root)

```sh
make check
swift test --package-path apps/EarshotCore --filter 'MacTranscri|TranscriptionStatusPlatform|CallTranscriptUnknownStatus'
git diff --stat origin/apps -- bin python tests etc install.sh .github apps/ci apps/project.yml apps/macOS/Support apps/iOS   # expect nothing
git diff origin/apps -- apps/EarshotCore/Sources/EarshotCore/PhoneTranscriber.swift apps/EarshotCore/Sources/EarshotCore/TranscriptionPlan.swift apps/EarshotCore/Tests   # Sources: nothing; Tests: only new files
grep -rn "background(withIdentifier\|BackgroundUploads" apps/macOS   # expect nothing
grep -rn "import EarshotCore" apps/macOS/Tests apps/Shared/Tests   # expect nothing
python3 -I apps/ci/apple_config.py --check
grep -n "Step 20" apps/LIVE-CHECKLIST.md
```

The verifier also reads the app layer against 5.7 to 5.10 (it is thin: no
branch deciding transcription outside EarshotCore; `UNUserNotificationCenter`
touched only in `MacNotifications`, never at launch; `restore()` order;
`Text(verbatim:)` for titles and statuses; log lines interpolate only
integers, booleans and `CaseIterable` enums).

### 7.2 CI's macOS job (`make check-apple`)

Proves both apps compile with the new Mac files, the hooks, the `RootView`
change and the `restore()` change in Swift 6 mode, and runs
`TranscriptionWiringTests` (the recorder-to-transcript path with real files
over the stub transport, a failure with Retry, a CLI meeting left alone) plus
all earlier suites unchanged. It proves no real earmark, notification, App
Nap or bookmark behaviour.

### 7.3 Operator checks (append verbatim to "## Mac (gate G5)"; the verifier lists them as UNVERIFIED)

```markdown
- [ ] T1 (Step 20.) With earmark 1.3 reachable, record a 1-minute call
      ("Weekly sync", Business) with a video playing and you talking, and
      Stop. Leave the menu closed. → Within a few minutes, with no click, a
      "Transcript ready" notification (allow notifications when asked after
      the first Stop); it names no meeting. The menu's Transcriptions section
      shows "Weekly sync" with Uploading, then Waiting or Transcribing, then
      Done. The folder has `transcript.json` and `transcript.md`; your lines
      are labelled with your Settings name (or YOU) and the video's REMOTE;
      earmark's log shows one `POST /v1/calls`, then a `DELETE` of that job.
- [ ] T2 (Step 20.) Record 30 seconds in person and Stop. → Done; every line
      in `transcript.md` is ROOM; earmark's log shows `POST /v1/transcriptions`.
- [ ] T3 (Step 20.) Record a 10-minute call, Stop, and when the row says
      Waiting or Transcribing, Quit earshot. Relaunch. → The row continues to
      Done with no second `POST` in earmark's log.
- [ ] T4 (Step 20.) Turn WireGuard off (or stop earmark), record 30 s, Stop.
      → The row reads "Waiting for earmark. earshot tries again every few
      minutes." Turn it back on and do nothing. → Within about 5 minutes the
      row reaches Done.
- [ ] T5 (Step 20.) Record a call with your microphone muted the whole time.
      → Done, with "Your microphone was silent." under the row. Record a call with no system audio playing.
      → "The call channel was silent."
- [ ] T6 (Step 20.) Revoke the Mac's token on the Spark, record 30 s, Stop.
      → The window goes to the token screen and the row waits. Enter a valid
      token. → The row reaches Done.
- [ ] T7 (Step 20.) Deny notifications in System Settings, record 30 s,
      Stop. → No notification; the row still reaches Done.
- [ ] T8 (Step 20.) Pick a CLI meeting in your archive with audio and no
      transcript (`earshot pending` lists it). Launch earshot and wait 5
      minutes. → It gets no `.earmark.json`, no transcript, no row, and
      earmark's log shows no upload for it.
- [ ] T9 (Step 20.) Open the earshot window. → A list of this run's
      transcriptions with title, date and status; a failed one has Retry.
- [ ] T10 (Step 20.) Close every earshot window, record a 20-minute call,
      Stop, and leave the Mac idle with the screen on (not asleep). → The
      transcript arrives as quickly as in T1 (App Nap does not hold it back).
```

## 8. Deviations

- **Only `profile` `mac` meetings are transcribed automatically** (decision
  1). The brief's "a stopped recording is transcribed" is met; CLI and iPhone
  meetings wait for step 22's pending view.
- **Foreground uploads** (decision 2), unlike the iPhone's background session.
- **Mac wording** for two statuses and two problems ("every few minutes",
  "click Retry"), through `text(for:)` and `message(for:)`; iPhone texts are
  unchanged.
- **New problem `callsUnsupported`**, held in memory until Retry, using step
  08's message.
- **The main window shows a transcription list** until step 21's library.
- **Skip notices show on rows of this run**; step 21's detail view shows them
  from `transcript.json` for every meeting.
- **Other `.earmark.json` entries are removed and their jobs deleted** after
  a transcript is written (step 08 carry-forward).
- **A transcript written meanwhile by another program is kept**, not
  overwritten (the CLI's `write_outputs` would overwrite; the app does not).
- **`MeetingsFolderAccess.restore()` order** changes (start the new access
  before stopping the old).
- **`apps/DESIGN.md`** (agent contracts only; section 2 untouched):
  - 4.2: a finishing CLI run deletes the whole `.earmark.json`, `call` entry
    included.
  - 4.5: the access order when the bookmark is resolved again.
  - New 4.11 "Mac transcription": scope, when, route, upload, settings,
    results, statuses, deletion queue.

## 9. Out of scope

- The library window, its search, summaries, rename, delete, Reveal in
  Finder, the persistent skip notice in a detail view (step 21).
- Transcribing CLI or iPhone meetings, `.wav` conversion for upload, Ignore
  and Delete recording (step 22's pending view).
- A ledger of the app's jobs, to find a job whose `.earmark.json` entry the
  CLI removed while earshot was not running (decision 4).
- Upload progress percentages (the foreground transport reports none).
- A limit on how many jobs run at once (decision 5).
- A setting for `harmonize` (earmark's default, on, is sent as no field).
- A CLI conf that names a capture profile `mac`: its recordings would be
  taken for the app's. No shipped profile has that name.

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option. No
entitlement was added (notifications need only the user's permission).

1. **Scope: only meetings with `profile` `mac` are transcribed on their own.**
   Options were (a) only the app's own recordings, (b) every pending meeting
   in the archive, (c) (a) plus meetings that already have a job state.
   (b) would upload the CLI's whole backlog (including recordings the
   operator meant to skip) the first time the app runs, which is step 22's
   choice to offer, not this step's to make; (c) would race a running CLI on
   its own jobs. Chosen: (a).
2. **Foreground uploads on the Mac.** The Mac has no background URLSession
   requirement: the app is never suspended, `JobRunner.run` already submits
   through the foreground transport, a 401 passes through
   `TokenRejectionWatch`, and the token stays in earshot's process instead of
   the system's transfer service. Cost: a quit during an upload repeats it at
   the next launch (earmark's 600 s dedupe usually returns the same job).
   App Nap is held off by a user-initiated activity while jobs run.
3. **Calls never fall back to per-channel jobs.** A call with both channels
   goes to `/v1/calls`; a server below 1.2 refuses it with step 08's message
   until Retry, because the apps do not merge (decision 12). A call missing a
   usable channel sends the other channel alone, as `resolve_inputs` does.
4. **CLI interplay without a job ledger.** The app keeps a transcript it
   finds written meanwhile, deletes its own job anyway, and after writing a
   transcript deletes and removes the other entries of `.earmark.json`. A
   call job whose entry the CLI deleted while earshot was not running is
   left on earmark; this needs the CLI and the app to transcribe the same
   new recording, the CLI is retired at step 25, and a ledger would add a
   second state store to keep in step.
5. **No concurrency limit.** Each meeting's job runs at once; earmark queues
   jobs, and a Mac has a few recordings at a time.
6. **Statuses in the menu (three newest) and a plain list in the main
   window**, with Retry, until step 21.
7. **Notification permission is asked after the first recording is saved**,
   with `[.alert, .sound]`, the iPhone's text, shown in the foreground too.
8. **Retry timer every 300 seconds** while a meeting waits for an
   unreachable earmark, plus passes on activation and wake.

## Orchestrator additions

- **Failed transcript write (verifier round 1).** The two writes are made one
  after the other by `MacTranscriber`. A failed json write removes nothing.
  `transcript.md` is never removed. Only when this call's json write succeeded
  and its md write failed is `transcript.json` removed, so a json-only folder
  is not read as finished and Retry fetches again. Tests:
  `failedJSONWriteLeavesUserMarkdownAlone`,
  `failedMarkdownWriteRemovesOnlyOurJSONAndRetries`,
  `transcriptPairFromTheCLIIsNeverRemoved`.
- **One write path, no overwriting (verifier round 2).** Finished results and
  skipped single-channel jobs both go through `storeDocument`. A transcript
  present before or appearing during the write is kept, the job still ends
  (DELETE, or the saved state cleared), and no notice is posted. Files are
  published with `ExclusiveFile` (temporary file, `link(2)`, `unlink`, through
  Foundation as `AtomicFile` uses `rename`). An existing regular file at the
  json or md name is the "written meanwhile" case: both files stay. After an
  md failure our json is removed only when device and inode still match what
  was recorded at publish. `MacTranscriberEnvironment.writeHook` (nil in the
  app) lets tests act between the check and the json write and between the
  two writes. Tests: `MacTranscriberRaceTests`.
- **Round 3.** `MacNotifications` no longer lists `.ephemeral` (unavailable on
  macOS); it is the only switch over a UserNotifications or AppKit enum in the
  Mac files. Our json is removed after an md failure only when device, inode
  and bytes all still match. Approved by the orchestrator: when link(2) fails
  with ENOTSUP, EOPNOTSUPP, EPERM, EXDEV, EMLINK or ENOSYS, `ExclusiveFile`
  checks that the target is absent and renames the temporary file onto it, and
  logs "exclusive link unavailable, using rename"; EEXIST still means written
  meanwhile. `MacTranscriberEnvironment.linkFile` (nil in the app) injects a
  failing link in tests. A crash between the json and md writes leaves a
  json-only folder that the next pass treats as transcribed (DESIGN 4.11).
- **Round 5 (one fix).** Removing our own json after an md failure never
  unlinks the public name: `ExclusiveFile.removeIfUnchanged` renames it to
  `.transcript.json.discard-<UUID>`, checks device, inode and bytes there,
  unlinks it if ours, else links it back; if the name is taken it stays hidden
  (logged, never deleted). `storeDocument` first sweeps this app's
  `.transcript.json.tmp-*` and `.transcript.md.tmp-*` files older than a
  minute (by the injected clock). Tests: `fileSwappedAfterTheRenameEndsAtThePublicName`,
  `swappedFileStaysHiddenWhenTheNameIsTaken`, `staleTemporariesAreSweptAndNothingElse`,
  `aCLIWriterRacingTheCleanupNeverLosesItsJSON` (500 seeded iterations, a real
  second thread, in-place and atomic writers).

## Orchestrator decisions after verification (dark mode, 2026-12-01)

- Rounds 1 to 4 tightened transcript writing so the app never overwrites or
  deletes a transcript the CLI or the user wrote (one write path, exclusive
  link(2) publish with a rename fallback, identity and byte checks, rename
  aside before removing our own json, a sweep of stale temporaries), and
  removed a macOS-unavailable `UNAuthorizationStatus.ephemeral` case. Round 4
  reached the limit; a narrow fifth round closed the check-then-unlink race.
- **Accepted residual risk.** A focused check after round 5 found one window
  left: a CLI writer already inside `open(path, "w")` on our
  `transcript.json` when we rename it aside writes into our inode after we
  have compared and unlinked it, so the CLI's json is lost. It needs the CLI
  and the app to finish the same Mac-profile meeting within microseconds of
  each other, with the app's `transcript.md` write failing at that moment.
  It was seen only with the writer's timing pinned to the window (1 to 2 per
  20,000 runs) and never in 59,000 end-to-end runs. Two uncoordinated writers
  without a lock cannot close it fully; the CLI is retired at step 25. The
  orchestrator accepted it rather than add a deferred-discard design.
  Step 20a corrects the window: it is a writer still inside `open()`, not any
  writer holding a handle (see `apps/steps/20a-race-test.md`).
- Known, not fixed: on a volume without hard links, a swapped CLI file that
  cannot be linked back stays as a hidden `.transcript.json.discard-*` file
  even when `transcript.json` is free (nothing is deleted; the event is
  logged).

