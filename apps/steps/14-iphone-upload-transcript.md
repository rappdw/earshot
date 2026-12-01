# Step 14: iPhone upload and transcript

No operator decision is needed and no section 2 decision changes. Open
questions were settled by the orchestrator's rule (the recommended option) and
are listed under "Orchestrator decisions (dark mode, 2026-11-30)" at the end.
What the operator should know:

- **No new entitlement, and no new Info.plist key.** Local notifications,
  `UIApplicationDelegateAdaptor` and the background URLSession need none.
  `EarshotiOS.entitlements` stays an empty dict.
- **The transcript notification mostly arrives while earshot is still
  running.** earmark has no push and no long poll, and iOS suspends the app
  soon after it leaves the screen. Polling runs while the app is open, while
  it records in the background, and for the short grace time iOS gives after
  leaving the app. A transcript that finishes after that is fetched (and
  notified) the next time earshot opens. A background poller
  (`BGAppRefreshTask`) was left out: it needs a new background mode and iOS
  runs it rarely.
- **The notification never names the meeting.** It shows on the lock screen,
  so it says only "Transcript ready".

`apps/DESIGN.md` changes are listed in section 8.

## 1. Outcome

When a recording stops (and once it has been encoded), earshot uploads it on
its own through the background session, on any network. earmark's job is
saved in the meeting folder's `.earmark.json` (`far` slot), so a kill during
upload or polling continues the same job at the next launch. The recordings
list shows each meeting's status: Uploading with a percentage, Waiting,
Transcribing, Done, Waiting for earmark (unreachable, retried when the app is
next active), or Failed with the reason and a Retry button. On success
`transcript.json` and `transcript.md` are written with the `ROOM` label, the
job is deleted on earmark, and a local notification says the transcript is
ready (if allowed). Tapping a Done meeting opens a transcript screen that
shows timestamps and text as selectable plain text.

- **EarshotCore** gains the whole decision layer, tested on Linux:
  `PhoneTranscriber` (an actor: passes over the meetings folder, upload
  start, upload answers, polling, transcript writing, DELETE, statuses),
  `TranscriptionPlan` (the pure per-meeting decision), `TranscriptionStatus`
  and `TranscriptionProblem` (row texts), `BackgroundUploading` (the seam the
  app's `BackgroundUploads` satisfies), `TranscriptPage` (the transcript
  screen's lines and plain text), `PhoneMeetingsLocation.uploadStaging`, and a
  fix in `RecordingFinisher`: a capture WAV shorter than its 44-byte header is
  discarded with its folder.
- **iOS app** gains `TranscriptionModel` (the observable wiring: background
  session, client factory, notifications, background grace time),
  `PhoneAppDelegate` (background session relaunch events),
  `TranscriptScreen` and `TranscriptTextView` (read-only `UITextView`), row
  status and Retry in `PhoneHomeView`, and two hooks on `RecorderModel`.
- **Shared** gains `BackgroundUploads: BackgroundUploading` (one line).

## 2. Findings

### 2.1 Background URLSession relaunch (fetched from Apple's documentation)

Fetched as JSON from `developer.apple.com/tutorials/data/documentation/...`
on 2026-11-30:

- `UIApplicationDelegate.application(_:handleEventsForBackgroundURLSession:completionHandler:)`
  is not deprecated and has an async form:
  `optional func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String) async`.
  Discussion: "If a URL session finishes its work when your app is not
  running, the system launches your app in the background ... use the
  provided identifier to create a new URLSessionConfiguration and URLSession
  object ... configure ... in the same way". "If your app already has a
  session object with the specified identifier and is running or suspended,
  you do not need to create a new session object". "At launch time, the app
  does not call this method if there are uploads or downloads in progress but
  not yet finished."
- "Downloading files in the background": store the completion handler at
  once; call it when `urlSessionDidFinishEvents(forBackgroundURLSession:)`
  arrives, on the main queue; "As part of your launch time setup, recreate
  the background session ... using the same session identifier"; use one
  session; a transfer started in the background is treated as discretionary;
  a rate limiter delays tasks started while the app is in the background, and
  is reset when the app comes to the foreground.
- SwiftUI's equivalent, `Scene.backgroundTask(.urlSession(_:)) { ... }`
  (iOS 16+), has no completion handler: "The system considers the task
  completed when the action closure that you provide returns." It would need
  its own wait for `urlSessionDidFinishEvents`. **Decision:** use
  `@UIApplicationDelegateAdaptor` with the **async** delegate method, which
  maps directly onto step 11's `BackgroundUploads.handleEvents(forSessionIdentifier:completionHandler:)`
  (store, drain the completion handlers, then call the system's handler on
  the main actor). The async form returns when that handler runs, through a
  `CheckedContinuation`, which also avoids passing UIKit's non-`@Sendable`
  completion closure into a `@Sendable` parameter (the app builds in Swift 6
  mode, `project.yml` `SWIFT_VERSION: "6.0"`).
- Because events can be delivered as soon as the session exists, the session
  must exist before anything else needs it and must route events to code that
  is ready. The plan creates the transcriber first, then the session, then
  binds the two (section 5.9).

### 2.2 Notifications (fetched)

`UNUserNotificationCenter.requestAuthorization(options:) async throws -> Bool`
exists (iOS 10+); "Always call this method before scheduling any local
notifications"; ask "in a context that helps people understand why".
Subsequent calls do not prompt again. `add(_:)` and `notificationSettings()`
have async forms in the SDK (the overview page lists only completion forms;
the async forms are the standard Swift imports of both, so the implementer
may use either). Foreground presentation needs a
`UNUserNotificationCenterDelegate` answering `willPresent`; without one, a
notification posted while earshot is on screen is not shown. No entitlement
and no Info.plist key is needed for local notifications.

### 2.3 earmark (contract and Python reference)

- No long poll and no push in `apps/contract/api-v1.md`; a transcript of a
  queued or running job is 409. So the transcript can only arrive by polling
  while the app runs (see the note at the top).
- `python/transcribe.py` `run()`: a `skipped` channel becomes the warning
  `"<channel>: earmark skipped the job (<error or 'no reason given'>)"`, no
  segments, and the transcript is still written; jobs are deleted after the
  outputs are written; `generated_at` is
  `datetime.now().astimezone().isoformat(timespec="seconds")`, which
  `MeetingTime.isoSeconds` already produces. `languages[channel]` is the
  transcript's language, else the job view's; `JobRunner` does not expose the
  job view, so the plan passes `jobLanguage: nil` (section 8).
- `JobRunner.run` ends a `skipped` job as `.failed(JobFailure(reason: .skipped, detail: job.error ?? "skipped"))`
  after one DELETE (step 04). The transcriber turns that into the CLI's
  transcript (section 5.5).

### 2.4 The code as it is

- `BackgroundUploads` (Shared) exists but nothing creates it. Its `start` is
  synchronous `throws`; its completion closure deletes the staged body after
  the handler returns. `inFlightTickets()` lists running and suspended tasks.
- `UploadTicket.meeting` is any non-empty string. Step 11's orchestrator note
  forbids a folder name there. **Decision:** the ticket's `meeting` is the
  job's request key (16 hex digits of a SHA-256 over the audio's name, size,
  mtime, prompt and language). It is opaque, needs no new file, and it is the
  same key `recordUpload` already checks against the saved state, so finding
  the meeting after a relaunch is "the folder whose `far` slot holds this
  key".
- `JobRunner.run` POSTs through the foreground transport when the state is
  `.submitting` or the key differs. The transcriber therefore calls `run`
  only when the saved phase is `waiting`, `done` or `deleting` **and** the
  saved key equals the current key; every submit goes through
  `prepareUpload` and the background session.
- `RecordingFinisher.finishDetailed` on a WAV under 44 bytes:
  `WAVRecording.repair` throws `.notARecording`, the marker is removed and
  the zero-audio folder stays (`keptWAV(.notARecording)`). Step 13's
  carry-forward: a kill between creating `far_remote.wav` and writing its
  header leaves exactly that. Fix in the finisher (section 5.8); the
  transcriber's 1024-byte minimum is the second guard. The existing test
  `foreignWAVIsKeptAndUnmarked` uses 100 bytes and is unaffected.
- `MeetingRecorder.start` writes the marker, then the WAV, then (after the
  input starts) `meeting.json`; so the marker is present for the whole
  recording and the encode. `RecordingFinisher.isUnfinished` is the "do not
  upload" test.
- `RecorderModel` keeps its private `BackgroundTaskBox`; the plan moves it to
  its own file so `TranscriptionModel` can use it.
- App test code cannot name EarshotCore types (DESIGN 3); `@testable import
  EarshotiOS` is how iOS tests reach app types.
- `apps/ci/apple_config.py` forbids `Logger(` and friends outside
  `OSLogSink.swift`; nothing in this plan logs other than through `AppLogger`.

### 2.5 Probes (Swift 6.0.3, Linux, `-swift-version 6`)

- A synchronous `throws` method satisfies an `async throws` protocol
  requirement, so `BackgroundUploads` conforms to `BackgroundUploading`
  without a wrapper. Compiled and ran.
- An actor holding `[String: Task<Void, Never>]`, spawning tasks that call
  back into the actor, and a `waitForIdle()` that awaits each task until the
  map is empty, compiles in Swift 6 mode and runs. This is the test hook that
  replaces sleeps.

### 2.6 Not checkable here

Everything under `apps/iOS` and `apps/Shared` (UIKit, SwiftUI,
UserNotifications, URLSession background behaviour) cannot be compiled in
the sandbox; CI's macOS job is the first compiler. The relaunch path, the
lock-screen notification and upload on cellular are device checks (section
7). The planned UIKit and SwiftUI APIs are long-standing ones
(`UIApplicationDelegateAdaptor`, `scenePhase`, `UITextView`,
`UIViewRepresentable`, `beginBackgroundTask`, `NavigationLink(value:)`,
`navigationDestination(for:)`).

## 3. Files

EarshotCore (`apps/EarshotCore/Sources/EarshotCore/`):

| File | Change |
|---|---|
| `PhoneTranscriber.swift` | New. The actor, its environment, the `BackgroundUploading` protocol, `TranscriptReadyNotice`. |
| `TranscriptionPlan.swift` | New. `MeetingTranscriptionFacts`, `TranscriptionStep`, `TranscriptionPlan.decide`. |
| `TranscriptionStatus.swift` | New. `TranscriptionStatus`, `TranscriptionProblem`, `UploadPercent`. |
| `TranscriptPage.swift` | New. Lines and plain text for the transcript screen. |
| `RecordingTypes.swift` | Add `PhoneMeetingsLocation.uploadStagingFolderName` and `uploadStaging(applicationSupport:)`. |
| `RecordingFinisher.swift` | A capture WAV shorter than `WAVRecording.headerSize` in a marked folder: remove the folder, `.discarded`. |
| `UploadTicket.swift` | Doc comment only: `meeting` is the job's request key (step 14), never a folder name. |

EarshotCore tests (`apps/EarshotCore/Tests/EarshotCoreTests/`):

| File | Purpose |
|---|---|
| `Fakes/FakeBackgroundUploads.swift` | New fake `BackgroundUploading`. |
| `Support/PhoneHarness.swift` | New: temp meetings root and staging, a finished meeting, fakes, transcriber builder, recorded statuses, notices, token rejections. |
| `TranscriptionPlanTests.swift` | New. |
| `PhoneTranscriberUploadTests.swift` | New. |
| `PhoneTranscriberResultTests.swift` | New. |
| `PhoneTranscriberRelaunchTests.swift` | New. |
| `TranscriptionStatusTests.swift` | New. |
| `TranscriptPageTests.swift` | New. |
| `RecordingFinisherHeaderTests.swift` | New (no existing test is edited). |

App layer:

| File | Change |
|---|---|
| `apps/Shared/Sources/BackgroundUploads.swift` | `extension BackgroundUploads: BackgroundUploading {}`. Nothing else. |
| `apps/iOS/App/Transcription/TranscriptionModel.swift` | New. `@MainActor @Observable`, `static let shared`. |
| `apps/iOS/App/Transcription/PhoneAppDelegate.swift` | New. `UIApplicationDelegate` (launch, background session events) and `UNUserNotificationCenterDelegate` (foreground presentation). |
| `apps/iOS/App/Transcription/TranscriptScreen.swift` | New. The transcript screen and `TranscriptTextView`. |
| `apps/iOS/App/Transcription/PhoneRootView.swift` | New. Wraps `RootView`; watches `scenePhase` and the route. |
| `apps/iOS/App/BackgroundTaskBox.swift` | New. `BackgroundTaskBox` moved out of `RecorderModel.swift` (made internal, unchanged otherwise). |
| `apps/iOS/App/EarshotiOSApp.swift` | Delegate adaptor, `init()` building the models and connecting them, `PhoneRootView`, `TranscriptionModel` in the environment. |
| `apps/iOS/App/Recording/RecorderModel.swift` | Remove the private `BackgroundTaskBox`; `RecordingRow.folderName`; hooks `onRecordingSaved` and `onRecordingsChanged`. |
| `apps/iOS/App/Recording/PhoneHomeView.swift` | Row status from `TranscriptionModel`, Retry, link to the transcript. |
| `apps/iOS/Tests/TranscriptionWiringTests.swift` | New simulator tests (section 6). |
| `apps/LIVE-CHECKLIST.md` | New "Step 14: iPhone upload and transcript" section, items U1 to U10 (section 7). |
| `apps/DESIGN.md` | Done by this planner (section 8). |

Nothing under `bin/`, `python/`, `tests/`, `etc/`, `.github/`, `apps/ci/`,
`project.yml`, `Info.plist`, entitlements or privacy manifests changes.

## 4. Interfaces

### 4.1 `TranscriptionStatus.swift`

```swift
public enum TranscriptionProblem: Sendable, Equatable {
    case jobFailed(detail: String)              // JobFailure .failed
    case refused(status: Int?, detail: String)  // JobFailure .refused, or recordUpload .refused
    case lost                                   // JobFailure .lost
    case unreadableAudio                        // EarmarkRequestError .fileMissing/.fileEmpty/.fileChanged
    case unknownLanguage                        // EarmarkRequestError .unknownLanguage
    case couldNotStage                          // EarmarkRequestError .stagingFailed, or BackgroundUploading.start threw
    case earmarkError(status: Int?, detail: String) // any other EarmarkError that is not transient and not 401
    case couldNotSave                           // transcript or job state write failed
    case unexpected                             // anything else

    public init(_ failure: JobFailure)          // .failed -> jobFailed, .refused -> refused, .lost -> lost, others -> unexpected
    public var message: String
}

public enum WaitReason: String, Sendable, CaseIterable { case unreachable, tokenRejected }

public enum TranscriptionStatus: Sendable, Equatable {
    case notNeeded                  // nothing to show from this step (recording, saving, no audio, ignored)
    case uploading(percent: Int?)
    case waiting
    case transcribing
    case done
    case waitingForEarmark(WaitReason)
    case failed(TranscriptionProblem)

    public var text: String         // "" for .notNeeded
    public var canRetry: Bool       // true only for .failed
    public var isDone: Bool
}

public enum UploadPercent {
    /// nil when expected <= 0; else floor(100 * sent / expected) clamped to 0...100.
    public static func of(sent: Int64, expected: Int64) -> Int?
}
```

Texts, exact (earmark's `detail` is inserted verbatim; when it is empty, the
parenthesis or the `: detail` part is left out):

| Value | `text` |
|---|---|
| `.notNeeded` | `""` |
| `.uploading(nil)` | `Uploading` |
| `.uploading(42)` | `Uploading 42%` |
| `.waiting` | `Waiting` |
| `.transcribing` | `Transcribing` |
| `.done` | `Done` |
| `.waitingForEarmark(.unreachable)` | `Waiting for earmark. earshot tries again when you open it.` |
| `.waitingForEarmark(.tokenRejected)` | `Waiting for earmark. It did not accept the token.` |
| `.failed(p)` | `Failed: ` + `p.message` |

| Problem | `message` |
|---|---|
| `jobFailed(d)` | `earmark could not transcribe it (d).` |
| `refused(s, d)` | `earmark refused the recording (HTTP s): d` (no ` (HTTP s)` when s is nil) |
| `lost` | `earmark lost the job several times.` |
| `unreadableAudio` | `The recording's audio could not be read.` |
| `unknownLanguage` | `The language in Settings is not one earmark knows.` |
| `couldNotStage` | `earshot could not prepare the upload. Free some space and tap Retry.` |
| `earmarkError(s, d)` | `earmark answered with an error (HTTP s): d` (no ` (HTTP s)` when s is nil) |
| `couldNotSave` | `earshot could not save the transcript.` |
| `unexpected` | `Something went wrong. Tap Retry.` |

### 4.2 `TranscriptionPlan.swift`

```swift
public struct MeetingTranscriptionFacts: Sendable, Equatable {
    public var isUnfinished: Bool          // RecordingFinisher.isUnfinished
    public var hasTranscript: Bool         // transcript.json is a file
    public var isIgnored: Bool             // .earshot-ignore
    public var audioBytes: Int64?          // size of folder.audio(.far), nil when none
    public var saved: JobState?            // MeetingJobStateFile(folder, .transcription(channel: "far")).load()
    public var currentKey: Result<String, TranscriptionProblem>? // the spec's requestKey() now; nil when there is no audio
    public var uploadInFlight: Bool        // a running ticket's meeting == saved?.key
    public var isBusy: Bool                // the transcriber already has a task for this folder
    public var held: TranscriptionStatus?  // in-memory .failed or .waitingForEarmark from this process
    public var retryRequested: Bool
    public init(...)                       // memberwise, all parameters labelled
}

public enum TranscriptionStep: Sendable, Equatable {
    case leave                             // busy: keep the current status
    case show(TranscriptionStatus)         // nothing to start
    case upload(startOver: Bool)           // prepareUpload, then a background upload
    case awaitUpload                       // in flight: status uploading (keep a known percent)
    case poll                              // JobRunner.run
    case finish(JobState)                  // transcript stored: JobRunner.finish (DELETE, clear)
}

public enum TranscriptionPlan {
    public static func decide(_ facts: MeetingTranscriptionFacts) -> TranscriptionStep
}
```

`decide`, first matching rule wins:

1. `isBusy` → `.leave`.
2. `hasTranscript`: saved phase `.done` or `.deleting` with a job id →
   `.finish(saved)`; otherwise `.show(.done)`.
3. `isUnfinished` → `.show(.notNeeded)`.
4. `audioBytes` nil or below `LibraryPending.minimumAudioBytes` (1024) →
   `.show(.notNeeded)`.
5. `isIgnored` → `.show(.notNeeded)`.
6. `retryRequested` and saved phase `.failed` → `.upload(startOver: true)`.
7. `held` is `.failed` and not `retryRequested` → `.show(held)`.
8. `currentKey` is `.failure(p)` → `.show(.failed(p))`.
9. saved nil → `.upload(startOver: false)`.
10. saved phase `.deleting` → `.poll`.
11. saved key differs from the current key → `.upload(startOver: false)`
    (`prepareUpload` deletes the old job and starts over, as the CLI does).
12. saved phase `.submitting`: `uploadInFlight` → `.awaitUpload`; else
    `.upload(startOver: false)`.
13. saved phase `.waiting` or `.done` → `.poll`.
14. saved phase `.failed` → `.show(.failed(TranscriptionProblem(saved.failure!)))`
    (the decoder guarantees a failure; use `?? .unexpected`).

A held `.waitingForEarmark` does not stop rules 9 to 13: every pass retries.

### 4.3 `PhoneTranscriber.swift`

```swift
/// The background session, as the transcriber needs it. BackgroundUploads conforms.
public protocol BackgroundUploading: Sendable {
    func start(_ upload: PreparedUpload, meeting: String, slot: String, now: Date) async throws -> UploadTicket
    func inFlightTickets() async -> [UploadTicket]
}

public struct TranscriptReadyNotice: Sendable, Equatable {
    public static let title = "Transcript ready"
    public static let body = "A recording has been transcribed. Open earshot to read it."
    /// "earshot.transcript." + the job's request key.
    public let identifier: String
}

public struct PhoneTranscriberEnvironment: Sendable {
    public var root: URL                 // <Application Support>/Meetings
    public var stagingDirectory: URL     // <Application Support>/Uploads
    public var clock: any Clock
    public var timeZone: TimeZone
    public var policy: JobRunnerPolicy
    public var logger: AppLogger
    public var uploads: any BackgroundUploading
    /// nil when no server or no token is stored. Its transport is the app's TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    public var settings: @Sendable () async -> EarshotSettings
    public var notify: @Sendable (TranscriptReadyNotice) async -> Void
    /// Called for a 401 to a background upload (answers that bypass the transport).
    public var tokenRejected: @Sendable () async -> Void
    /// Called with the folder name whenever a meeting's status changes.
    public var statusChanged: @Sendable (String, TranscriptionStatus) async -> Void
    public init(...)                      // all fields labelled; policy defaults to JobRunnerPolicy()
}

public actor PhoneTranscriber {
    public static let slot = MeetingJobStateFile.farChannel   // "far"
    public init(environment: PhoneTranscriberEnvironment)

    /// One pass over every meeting (section 5.1). Returns once uploads are
    /// started and polls are spawned, not when they finish.
    public func runPass() async
    /// Clears the held problem for the folder and runs a pass with retryRequested for it.
    public func retry(folderName: String) async
    /// A background upload's answer (from BackgroundUploads' completion).
    public func uploadFinished(_ ticket: UploadTicket, result: UploadResult) async
    /// Byte progress of a background upload.
    public func uploadProgress(_ ticket: UploadTicket, sent: Int64, expected: Int64) async
    /// The last status of each folder that has one.
    public func statuses() -> [String: TranscriptionStatus]
    /// True while any poll, finish or orphan DELETE task is running.
    public var hasWork: Bool { get }
    /// Awaits every task spawned so far (and those they spawn) until none is left.
    public func waitForIdle() async
}
```

The runner for a folder (internal helper):

```swift
JobRunner(spec: TranscriptionJob(audio: folder.audio(.far)!,
                                 options: TranscriptionOptions(initialPrompt: settings.glossary,
                                                               language: settings.language),
                                 stagingDirectory: environment.stagingDirectory),
          client: client, clock: environment.clock,
          store: MeetingJobStateFile(folder: folder, slot: .transcription(channel: "far")),
          policy: environment.policy)
```

The transcript written on success:

```swift
TranscriptDocument.assemble(
    title: folder.transcriptTitle(),
    results: [ChannelResult(channel: .far, speaker: SpeakerLabel.room,
                            outcome: .transcribed(transcript, jobLanguage: nil))],
    requestedLanguage: try? WhisperLanguage.normalize(settings.language),   // the language sent
    generatedAt: MeetingTime.isoSeconds(clock.now(), timeZone: timeZone))
```

and on a skipped job the same with `outcome: .skipped(reason: r)`, where `r`
is nil when `failure.detail` is `"skipped"` or empty (the runner's fallback
when earmark gave no error), else the detail. `assemble` then writes the
CLI's warning and no segments.

### 4.4 `TranscriptPage.swift`

```swift
public struct TranscriptLine: Sendable, Equatable, Identifiable {
    public let id: Int              // index in the page
    public let timestamp: String    // TranscriptDocument.timestamp(segment.start), "HH:MM:SS"
    public let speaker: String?     // nil unless the page shows speakers
    public let text: String         // the segment's text, verbatim
}

public struct TranscriptPage: Sendable, Equatable {
    public static let noSpeech = "earmark found no speech in this recording."
    public let title: String        // document title, else the folder name
    public let lines: [TranscriptLine]
    /// Segments with empty text are left out (as transcript.md does). Speakers
    /// are shown only when the kept segments have more than one distinct speaker.
    public init(document: TranscriptDocument, folderName: String)
    /// Each line "[HH:MM:SS] text" or "[HH:MM:SS] SPEAKER: text", joined by "\n\n";
    /// noSpeech when there are no lines. No Markdown, no escaping.
    public var plainText: String
}
```

### 4.5 Other EarshotCore additions

```swift
extension PhoneMeetingsLocation {
    public static let uploadStagingFolderName = "Uploads"
    /// applicationSupport/Uploads (not inside Meetings, so the library never sees it).
    public static func uploadStaging(applicationSupport: URL) -> URL
}
```

### 4.6 App layer

```swift
// apps/iOS/App/Transcription/TranscriptionModel.swift
@MainActor @Observable
final class TranscriptionModel {
    static let shared: TranscriptionModel          // built on first use by live()
    private(set) var statuses: [String: StatusRow] // folder name -> what the row shows
    struct StatusRow: Equatable { let text: String; let canRetry: Bool; let isDone: Bool }

    func connect(app: AppModel, recorder: RecorderModel) // sets the weak app, recorder hooks
    func runPass()                                  // no-op unless app.screen == .ready
    func retry(folderName: String)
    func recordingSaved()                           // ask for notifications once, then runPass()
    func handleBackgroundEvents(identifier: String) async
    func enteredBackground()                        // grace background task while work is left
    func transcriptPage(folderName: String) async -> TranscriptPageResult
}
enum TranscriptPageResult { case page(title: String, text: String), unreadable }
```

`TranscriptPageResult` carries Foundation types only, so the screen and the
simulator tests need no EarshotCore type. The unreadable text is "The
transcript could not be read."

```swift
// apps/iOS/App/Transcription/PhoneAppDelegate.swift
@MainActor final class PhoneAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_:didFinishLaunchingWithOptions:) -> Bool   // touches TranscriptionModel.shared, sets the notification delegate
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String) async
    nonisolated func userNotificationCenter(_:willPresent:) async -> UNNotificationPresentationOptions // [.banner, .list]
}
```

`RecorderModel` additions: `var onRecordingSaved: (@MainActor () -> Void)?`
(called once at the end of `finish(_:)` for a stopped recording) and
`var onRecordingsChanged: (@MainActor () -> Void)?` (called at the end of
`recoverAtLaunch()`). `RecordingRow` gains `let folderName: String`
(`entry.folder.name`).

Settings keys: none new. Preferences read: `earshot.server-url`,
`earshot.settings` (through `StoredConfiguration`). No new file format; the
job state file is step 04's `.earmark.json`.

## 5. Behaviour and edge cases

### 5.1 A pass

`runPass()` and `retry` never overlap: a pass in progress sets a flag; a
call during it marks "run again" (merging retry folder names) and returns;
the running pass loops once more when it ends. Only a pass prepares uploads
and sweeps the staging folder, so the actor's reentrancy at `await` points
cannot delete a body between staging and start.

1. `client = await makeClient()`. nil → return (nothing changes).
2. `settings = await settings()`.
3. `inFlight = await uploads.inFlightTickets()`.
4. Sweep: delete every regular file directly in `stagingDirectory` whose name
   is not the `bodyFileName` of a ticket in `inFlight` or of a ticket this
   process started and has not had an answer for. Errors ignored.
5. Scan `root` with `MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone:)`.
   A scan error → return. For each entry, in scan order: gather facts,
   `decide`, act:
   - `.leave`: nothing.
   - `.show(s)`: set status `s`.
   - `.awaitUpload`: status `.uploading(percent:)` with the last percent known
     for that key, else nil. Remember key → folder name.
   - `.upload(startOver)`: `prepareUpload(startOver:)`.
     `.noUploadNeeded` → decide again for this folder once (facts reloaded)
     and act, but never upload twice in one pass.
     `.upload(prepared, state)` → `uploads.start(prepared, meeting: state.key, slot: "far", now: clock.now())`;
     remember key → folder name and ticket id as the awaited ticket for the
     key; status `.uploading(nil)`. If `start` throws: delete
     `prepared.bodyURL`, hold `.failed(.couldNotStage)`.
     `prepareUpload` throwing is classified (5.4).
   - `.poll`: spawn a poll task (5.3).
   - `.finish(state)`: spawn a task running `runner.finish(state)`; then
     status `.done`. No notification (it was sent when the transcript was
     written, or the app died before; it is not repeated).
6. Statuses of folders no longer in the scan are dropped.

`retry(folderName:)` removes that folder's held status, then runs a pass
with `retryRequested` for it. The app calls `runPass` on `scenePhase ==
.active` when the route is ready, when the route becomes `.ready`, after
launch recovery, and after a recording is saved.

### 5.2 An upload's answer

`uploadFinished(ticket, result)`:

1. `client = await makeClient()`; nil → log "upload answer dropped: not set
   up" and return. The state stays `submitting`; the next pass uploads again.
2. Find the folder: the remembered key → folder name, else scan `root` for
   the folder whose `far` slot's saved key equals `ticket.meeting`. Not found:
   if the result is a response that `client.acceptedJob(from:)` reads, DELETE
   that job (best effort, `try?`), log "upload answer for no meeting", return.
3. If another ticket for the same key is awaited (started in this process,
   `id` differs) and the result is not an accepted response: ignore it (a
   stale answer, such as a force-quit cancel delivered after a new upload
   started). Otherwise clear the awaited ticket for the key.
4. `record = runner.recordUpload(result)`:
   - `.accepted` → status `.waiting`, spawn a poll task.
   - `.refused(f)` → status `.failed(TranscriptionProblem(f))` (stored in the
     job state, so it survives a relaunch).
   - `.notAccepted(e)`: `e.isTokenRejection` → hold
     `.waitingForEarmark(.tokenRejected)`, `await tokenRejected()`;
     `JobRunner<TranscriptionJob>.isTransient(e)` → hold
     `.waitingForEarmark(.unreachable)`; otherwise hold
     `.failed(.earmarkError(status: e.status, detail: e.detail))`.
   - `.superseded(orphan)` → DELETE the orphan, best effort; then run a pass.
   - `recordUpload` throws (store I/O) → hold `.failed(.couldNotSave)`.
5. The staged body is deleted by `BackgroundUploads` after this returns.

### 5.3 Polling

A poll task runs `runner.run(progress:)` (never with `startOver`), and is
registered in the busy map for the folder until it ends. Progress:
`phase .waiting` with status `running` → `.transcribing`; `.waiting` with any
other or no status → `.waiting`; `.done` → `.transcribing`; `.deleting` →
leave. A `retrying` report changes nothing.

Outcomes:

- `.finished(transcript, state)`: write the transcript (4.3) with
  `folder.writeTranscript`; then `runner.finish(state)` (DELETE; a failed
  DELETE is reported, not thrown, and logged); status `.done`; then
  `notify(TranscriptReadyNotice(identifier: "earshot.transcript." + state.key))`.
  A write failure → hold `.failed(.couldNotSave)`; the state stays `done`, so
  Retry fetches again (rule 7 is cleared by `retry`, rule 13 polls).
- `.failed(f, _)` with `f.reason == .skipped`: write the skipped transcript
  (4.3), clear the store (`MeetingJobStateFile.clear()`; the runner saved
  `.failed`), status `.done`, notify. Write failure → `.failed(.couldNotSave)`.
- `.failed(f, _)` otherwise → status `.failed(TranscriptionProblem(f))`.
- `.cleanedUp` → run a pass.

Thrown errors (5.4). `CancellationError` → no status change.

### 5.4 Classifying a thrown error

| Error | Result |
|---|---|
| `EarmarkError` with `isTokenRejection` | hold `.waitingForEarmark(.tokenRejected)`. From a poll, `TokenRejectionWatch` already routed the app; do not call `tokenRejected` again. From `prepareUpload` (its `deleteOnce` of an old job) the same. |
| `EarmarkError` where `JobRunner.isTransient` | hold `.waitingForEarmark(.unreachable)` |
| other `EarmarkError` | hold `.failed(.earmarkError(status:detail:))` |
| `EarmarkRequestError.unknownLanguage` | `.failed(.unknownLanguage)` |
| `.fileMissing`, `.fileEmpty`, `.fileChanged` | `.failed(.unreadableAudio)` |
| `.stagingFailed` | `.failed(.couldNotStage)` |
| any other `EarmarkRequestError`, `JobRunnerError` | `.failed(.unexpected)` |
| `CancellationError` | nothing |
| anything else (store I/O) | `.failed(.couldNotSave)` |

Held statuses live in memory only; a relaunch forgets them and the next pass
tries again. Statuses that come from the job state (`refused`, `failed`,
`lost`) persist.

### 5.5 Speaker, title, language

Every iPhone recording is in-person, so the far speaker is always
`SpeakerLabel.room` (`"ROOM"`), not `folder.speakerLabel(...)` (which gives
`REMOTE` when `meeting.json` is unreadable). Title is
`folder.transcriptTitle()`. `requestedLanguage` is the normalized language
that was sent, nil for detect.

### 5.6 The ticket

`ticket.meeting` is `state.key` (16 lowercase hex digits). No folder name,
title or slug ever reaches `taskDescription`. `slot` is `"far"`.

### 5.7 Progress

`uploadProgress` maps the ticket's key to a folder through the remembered
map (unknown → ignored), computes `UploadPercent.of`, and emits a status only
when the percent changes, so SwiftUI is not flooded.

### 5.8 The headerless WAV (carry-forward)

In `RecordingFinisher.finishDetailed`, after the temporary FLACs are removed
and the WAV is found to be a file: if its size is below
`WAVRecording.headerSize` (44), remove the whole folder and return
`(.discarded, false)`. This runs only for folders with the marker (our own
recordings). A WAV of 44 bytes or more keeps today's behaviour (a foreign
header is still `.keptWAV(.notARecording)`).

### 5.9 App wiring

- `TranscriptionModel.live()` (run once by `shared`): creates
  `<Application Support>/Uploads` and calls
  `DeviceFileProtection.protectFolder` on it before anything is staged (a
  failure is logged, and the pass still runs). Builds, in this order: a
  `UploadsProxy` (a small `BackgroundUploading` holding an optional
  `BackgroundUploads` behind a lock; unset → `start` throws, `inFlightTickets`
  returns `[]`), the `PhoneTranscriber` with that proxy, then
  `BackgroundUploads(stagingDirectory:onProgress:onCompletion:)` whose
  closures call the transcriber directly, then `proxy.set(uploads)`. The
  session therefore exists (and is recreated after a relaunch) as soon as
  `shared` is first touched, and every event finds a ready transcriber.
- `makeClient`: reads the endpoint with `StoredConfiguration.endpoint(in: UserDefaults.standard)`
  on the main actor, the token with `KeychainTokenStore().read()` off the
  main actor (`try?`, nil on error), and builds the client on
  `TokenRejectionWatch(wrapping: URLSessionTransport(), onRejected:)`, whose
  `onRejected` calls the connected `AppModel.tokenRejected()` (weak; nil
  before `connect`). It does not depend on the route, so a background
  relaunch, where no scene may connect and `AppModel.launch()` may not run,
  can still record an answer.
- `settings`: `StoredConfiguration.settings(in: UserDefaults.standard)` on the
  main actor.
- `statusChanged`: hops to the main actor and stores the row's `text`,
  `canRetry`, `isDone`.
- `notify`: reads `notificationSettings()`; posts a
  `UNNotificationRequest(identifier:content:trigger: nil)` with the notice's
  title and body only when the status is `.authorized`, `.provisional` or
  `.ephemeral`. Errors ignored.
- `recordingSaved()`: if the notification authorization status is
  `.notDetermined`, `requestAuthorization(options: [.alert, .sound])` (the
  user just stopped a recording, so the reason is clear); then `runPass()`.
- `EarshotiOSApp.init()`: builds `AppModel(services: .live())` and
  `RecorderModel.live()`, calls `TranscriptionModel.shared.connect(app:recorder:)`
  (which sets `recorder.onRecordingSaved = { shared.recordingSaved() }` and
  `recorder.onRecordingsChanged = { shared.runPass() }`), and stores both in
  `@State` with `State(initialValue:)`. `@UIApplicationDelegateAdaptor(PhoneAppDelegate.self)`.
  The window shows `PhoneRootView(model:)` with `recorder` and
  `TranscriptionModel.shared` in the environment.
- `PhoneRootView`: `RootView(model:)` plus `.onChange(of: scenePhase)`:
  `.active` → `runPass()`; `.background` → `enteredBackground()`; and
  `.onChange(of: model.route)` → `runPass()` when the screen is `.ready`.
  `RootView` (Shared) is not changed.
- `PhoneAppDelegate.application(_:didFinishLaunchingWithOptions:)`: touch
  `TranscriptionModel.shared`; set `UNUserNotificationCenter.current().delegate = self`;
  return true. The async `handleEventsForBackgroundURLSession`: await
  `TranscriptionModel.shared.handleBackgroundEvents(identifier:)`, which
  resumes a checked continuation from the completion handler given to
  `uploads.handleEvents`, or at once when the identifier is not
  `earshot.uploads`.
- `enteredBackground()`: if the transcriber `hasWork`, begin a
  `BackgroundTaskBox` named "earshot transcription"; a task awaits
  `waitForIdle()` and ends it; the expiration handler ends it too. Work left
  over is suspended with the app and continues (or fails transiently and is
  retried) when it resumes.
- `PhoneHomeView` row: when the recorder's own status (`Recording`,
  `Saving`) is empty, show `transcriptions.statuses[row.folderName]?.text`
  as `Text(verbatim:)` (secondary colour; red for a failure); a
  `Button("Retry")` with `.buttonStyle(.borderless)` when `canRetry`; a done
  row is a `NavigationLink(value: TranscriptRoute(folderName:))` with
  `.navigationDestination(for: TranscriptRoute.self) { TranscriptScreen(...) }`.
- `TranscriptScreen`: loads `transcriptPage(folderName:)` (which reads
  `transcript.json` off the main actor and builds `TranscriptPage`),
  `.navigationTitle(title)` (a `String`, so shown verbatim), and shows the
  plain text in `TranscriptTextView`. While loading: `ProgressView()`.
- `TranscriptTextView: UIViewRepresentable` with
  `static func makeTextView(text: String) -> UITextView`: `isEditable = false`,
  `isSelectable = true`, `dataDetectorTypes = []`, `isScrollEnabled = true`,
  `font = .preferredFont(forTextStyle: .body)`, `adjustsFontForContentSizeCategory = true`,
  `text = text` (plain `text`, never `attributedText`). Selection of any
  range and Copy come from `UITextView`; no link is detected or tappable
  (DESIGN 5.5).

### 5.10 Things that are easy to get wrong

- Never call `run` on a `.submitting` state or a key mismatch: it would POST
  through the foreground transport. Rules 11 and 12 send those to
  `prepareUpload`.
- Never pass a folder name, title or path to a log line; `AppLogger`'s
  `LogMessage` refuses them anyway. Use fixed text and enum cases.
- The background session's answer for a 401 does not pass through
  `TokenRejectionWatch`; `uploadFinished` calls `tokenRejected` itself.
- Body deletion order: the transcriber never deletes a body it started,
  except when `start` throws. `BackgroundUploads` deletes after the answer is
  recorded; the sweep deletes only bodies no task names.
- The marker check comes before the audio check, so a recording in progress
  (or being encoded) is never uploaded.
- `generated_at` uses the injected clock and time zone.
- Text from earmark is shown with `Text(verbatim:)` or as plain
  `UITextView.text`; never as `LocalizedStringKey`, Markdown or attributed
  text.

## 6. Tests

All EarshotCore tests use temp folders (removed in `defer`), `FakeTransport`,
`FakeClock`, `MemoryLogSink`, and `FakeBackgroundUploads`; no socket, no
sleep. `waitForIdle()` replaces waiting.

**Fakes and support.**

- `Fakes/FakeBackgroundUploads.swift`: `final class FakeBackgroundUploads: BackgroundUploading, @unchecked Sendable`
  (lock-protected). `start` builds the real `UploadTicket(upload:meeting:slot:stagingDirectory:createdAt:)`
  (throws when nil), records `(ticket, request, bodyBytes)` (reading the
  body file at start), and adds the ticket to `inFlight` unless
  `failNextStart` is set (then throws). `var inFlight: [UploadTicket]`
  settable; `func finish(_ ticket:)` removes it.
- `Support/PhoneHarness.swift`: makes `root` and `staging` in a temp dir; `func
  meeting(title: "Weekly sync", audioBytes: 4096, format: "flac") -> MeetingFolder`
  writes a finished in-person `meeting.json` (`MeetingRecord.newRecording`)
  and the audio; `func transcriber(settings:) -> PhoneTranscriber` with the
  fakes, `TestEnv.client(transport)` as `makeClient` (or nil when
  `configured = false`), recording `statuses` (an ordered log of
  `(folder, status)`), `notices`, and `tokenRejections` in lock-protected
  boxes; `func savedState(_ folder:) -> JobState?`; `func accepted(_ ticket:, id:)`
  builds the 202 `UploadResult.response`.

**Acceptance criteria → tests.**

| Criterion | Tests |
|---|---|
| Stopping a recording starts the upload through the background session, with no further tap | Core `PhoneTranscriberUploadTests.passStartsBackgroundUpload` (a finished meeting: one `start`, request `POST /v1/transcriptions` with a `.file` body in `staging`, slot `far`, saved state `.submitting` with the request key, **no** request on `FakeTransport`, status `.uploading(nil)`); `unfinishedRecordingIsNotUploaded` (marker present: no start, status `.notNeeded`); `transcribedMeetingIsNotUploaded`; `shortAudioIsNotUploaded` (0, 43 and 1023 byte `far_remote.wav`: no start); `ignoredMeetingIsNotUploaded`; `notSetUpDoesNothing` (`makeClient` nil: no start, no status). iOS `TranscriptionWiringTests.stopCallsRecordingSaved` (`RecorderModel.forTesting`, record 2 s, stop: `onRecordingSaved` called exactly once, after the FLAC exists). "Any network": step 11's `backgroundConfigurationUploadsOnAnyNetwork` (unchanged) plus device check U1. |
| The ticket carries an opaque reference (carry-forward) | Core `PhoneTranscriberUploadTests.ticketNamesNoFolder` (title `Weekly sync`: `taskDescription` contains neither the folder name, nor `weekly-sync`, nor `Weekly sync`; `ticket.meeting` equals the saved key and matches `^[0-9a-f]{16}$`). |
| No empty or under-44-byte WAV is uploaded (carry-forward) | Core `RecordingFinisherHeaderTests.headerlessWAVIsDiscarded` (arguments 0 and 43 bytes, marker present, no `meeting.json`: `finish` returns `.discarded`, folder gone); `recoverRemovesHeaderlessRecording` (`recover(in:)` removes it, outcome `.discarded`); `fullHeaderKeepsOldBehaviour` (a 44-byte valid header with no samples: `.discarded` as before through `frames == 0`; a 100-byte foreign file still `.keptWAV(.notARecording)`); plus `shortAudioIsNotUploaded` above. |
| Job state is saved in the meeting folder; a kill during upload or polling continues the same job | Core `PhoneTranscriberRelaunchTests.relaunchDuringUploadWaitsForIt` (saved `.submitting`, fake `inFlight` holds a ticket with that key, a new transcriber's pass: no new start, status `.uploading(nil)`; then `uploadFinished(accepted)` on that new instance finds the folder by key, saves `.waiting` with the job id, and polls to done); `relaunchDuringPollingContinuesSameJob` (first transcriber: upload, accepted with id J, one poll `running`; drop it; a new transcriber over the same root: pass sends `GET /v1/jobs/J`, never a POST, writes the transcript, DELETEs J; exactly one `start` overall); `cancelledUploadIsUploadedAgain` (saved `.submitting`, nothing in flight, `uploadFinished(.noResponse(URLError(.cancelled)))`: status `.waitingForEarmark(.unreachable)`; next pass starts one upload with the same key and the saved `startedAt` unchanged); `staleAnswerDoesNotHideNewUpload` (a new upload is awaited for the key; a `.noResponse` for an older ticket id leaves the status `.uploading`). |
| The row shows uploading with progress, waiting, transcribing, done, failed with reason and Retry | Core `TranscriptionStatusTests.textsAreExact` (every row of the table in 4.1); `problemTextsQuoteEarmarkVerbatim` (detail `<b>x</b> [a](https://e.invalid)` appears unchanged; empty detail and nil status forms); `onlyFailedCanRetry`; `uploadPercent` (0/0 → nil, 1/3 → 33, 3/3 → 100, sent > expected → 100). `PhoneTranscriberResultTests.progressReportsPercentOnChange` (progress 10/100, 10/100, 55/100: statuses `.uploading(10)`, `.uploading(55)` only); `statusesFollowTheJob` (accepted → `.waiting`; poll `queued` → `.waiting`; `running` → `.transcribing`; done → `.done`, in that order); `jobFailureShowsReasonAndRetryStartsOver` (poll answers `failed` with error `the audio could not be decoded`: `.failed(.jobFailed(detail:))` verbatim, saved `.failed`; a new transcriber's pass shows the same failure and starts nothing; `retry` starts one new upload with a fresh `.submitting` state); `refusalIsStoredAndShown` (`uploadFinished` with 413: `.failed(.refused(status: 413, ...))`, persisted). `TranscriptionPlanTests` (one test per rule 1 to 14, plus `heldUnreachableStillUploads` and `retryClearsHeldFailure`). |
| When earmark is unreachable the recording waits and retries when next active; nothing is lost | Core `PhoneTranscriberResultTests.unreachableUploadWaitsAndRetries` (`uploadFinished(.noResponse)`: status `.waitingForEarmark(.unreachable)`, state still `.submitting`, audio and `meeting.json` untouched, no new start until the next pass, which starts exactly one); `unreachablePollingWaitsAndResumes` (policy `maxPollRetries: 1`; two no-response polls: status `.waitingForEarmark(.unreachable)`, state `.waiting` with the same job id; next pass polls that id and finishes); `serverErrorUploadWaits` (503 answer: same as no response). App: `PhoneRootView` calls `runPass` on `.active` (by reading; device check U3). |
| On success: transcript.json and transcript.md with ROOM, the job deleted, a notification | Core `PhoneTranscriberResultTests.successWritesRoomTranscriptAndDeletes` (transcript segments `hello`, `world`: `transcript.json` parses with both segments' `speaker == "ROOM"`, `channel == "far"`, `title == "Weekly sync"`, `generated_at == MeetingTime.isoSeconds(clock.now(), tz)`; `transcript.md` equals `doc.markdown(folderName:)` and contains `**[00:00:00] ROOM:** hello`; one `DELETE /v1/jobs/<id>` after the transcript exists; `.earmark.json` removed; one notice with identifier `earshot.transcript.<key>`); `roomEvenWhenRecordIsUnreadable` (`meeting.json` replaced by `not json`: speaker still `ROOM`); `skippedJobWritesWarningTranscript` (job `skipped`, error `the audio is silent`: transcript with no segments and warning `far: earmark skipped the job (the audio is silent)`, store cleared, `.done`, one notice; and with no error: `(no reason given)`); `noNoticeOnFailure`; `killAfterTranscriptFinishesDelete` (transcript present and saved `.done` with id: pass sends only `DELETE`, clears the store, sends no notice, status `.done`); `writeFailureIsShownAndRetryFetchesAgain` (a directory named `transcript.json` with a file inside is created before the result, so the atomic rename fails whatever the user, root included: `.failed(.couldNotSave)`, state still `.done`; the directory removed, `retry`: one `GET .../transcript`, no POST, transcript written). |
| 401 routes to the token screen | Core `PhoneTranscriberResultTests.unauthorizedUploadRoutesToToken` (`uploadFinished` with 401: `tokenRejections == 1`, status `.waitingForEarmark(.tokenRejected)`, state `.submitting`, the token text does not appear in any status or log entry). Polling 401: covered by `TokenRejectionWatch` (step 12) on the client's transport. |
| A superseded upload's job is not left on earmark | Core `PhoneTranscriberResultTests.supersededOrphanIsDeleted` (saved `.waiting` with job A; `uploadFinished` accepted with job B: one `DELETE /v1/jobs/B`, state still A). `answerForUnknownMeetingDeletesJob` (no folder holds the key: accepted job DELETEd, nothing written). |
| Stale staged bodies are swept | Core `PhoneTranscriberUploadTests.passSweepsOrphanBodies` (two files in `staging`, one named by an in-flight ticket: the other is deleted, the named one kept). |
| Settings changed after upload restart the job | Core `PhoneTranscriberUploadTests.changedGlossaryStartsOver` (saved `.waiting` with key K and job A; glossary changed: pass DELETEs A and starts one upload with the new key). |
| The transcript screen shows timestamps and text, selectable, plain | Core `TranscriptPageTests.linesHaveTimestampsAndText` (`[00:01:02] hello`); `emptySegmentsAreSkipped`; `speakersOnlyWhenSeveral` (all `ROOM`: no speaker; `ROOM` and `YOU`: `[00:00:01] YOU: hi`); `noSpeechNotice`; `textIsVerbatim` (`**bold** <a href="x">` and `https://e.invalid` unchanged in `plainText`); `titleFallsBackToFolderName`. iOS `TranscriptionWiringTests.transcriptTextViewIsReadOnlyPlainText` (`TranscriptTextView.makeTextView(text:)`: not editable, selectable, `dataDetectorTypes == []`, `text` equal to the input including a URL). |
| Logging carries no meeting text or token | Core `PhoneTranscriberResultTests.logsCarryNoMeetingText` (after a success and a failure with a detail that contains the title and the token: no `MemoryLogSink` entry contains the title, the folder name, the detail or `TestEnv.tokenText`). |

Every new EarshotCore test file is a `struct` suite with `@Test` functions
(Swift Testing), like the existing ones. No test relies on file permissions
(CI may run as root).

## 7. Verification

**Sandbox (the verifier runs):**

```sh
make check
cd apps/EarshotCore && swift test --filter 'PhoneTranscriber|TranscriptionPlan|TranscriptionStatus|TranscriptPage|RecordingFinisherHeader'
grep -rn "taskDescription\|meeting:" apps/iOS/App/Transcription apps/EarshotCore/Sources/EarshotCore/PhoneTranscriber.swift
git diff --stat main...HEAD -- bin python tests etc install.sh .github apps/ci apps/project.yml apps/iOS/Support apps/macOS   # expect nothing
```

The verifier also reads the app-layer files against section 5.9 (they are
thin: no branch that decides transcription behaviour outside EarshotCore).

**CI's macOS job** (`make check-apple`) proves both apps compile with the new
iOS files and the `BackgroundUploads` conformance, and runs the simulator
tests: `TranscriptionWiringTests.stopCallsRecordingSaved` and
`transcriptTextViewIsReadOnlyPlainText`, plus all earlier suites unchanged.

**Device checks** (add to `apps/LIVE-CHECKLIST.md` under "Step 14: iPhone
upload and transcript"; the verifier lists them as UNVERIFIED):

- U1, cellular. Turn Wi-Fi off (WireGuard on demand over cellular). Record
  1 minute, Stop. → the row shows Uploading with a rising percentage, then
  Waiting or Transcribing, then Done, with no tap.
- U2, locked upload. Record 10 minutes, Stop, lock the phone at once, wait 5
  minutes, unlock and open earshot. → the row is Transcribing or Done
  without a second upload (earmark's log shows one POST for it).
- U3, unreachable. Turn off WireGuard (or stop earmark). Record 30 s, Stop.
  → the row shows "Waiting for earmark. earshot tries again when you open
  it." Turn WireGuard back on, leave earshot and open it again. → it uploads
  and reaches Done; the recording plays the same length.
- U4, killed while uploading. Record 20 minutes, Stop, and while the row says
  Uploading, open the app switcher and swipe earshot away. Open it. → the row
  uploads again (Uploading from 0%) and reaches Done once; earmark has no job
  left for it afterwards.
- U5, killed while polling. Record 5 minutes, Stop, wait for Transcribing,
  swipe earshot away, wait 2 minutes, open it. → Done without a new upload
  (no second POST in earmark's log); `GET /v1/jobs/<id>` resumes for the same
  id.
- U6, notification. Allow notifications when asked after the first Stop.
  Record 30 s, Stop, and stay in earshot. → a banner "Transcript ready" with
  "A recording has been transcribed. Open earshot to read it." and no title.
  Record 30 s again, Stop, and lock the phone at once. → the same
  notification on the lock screen if the transcript finished within iOS's
  grace time; otherwise it appears when earshot is next opened. Deny
  notifications in Settings and repeat: no notification, the row still
  reaches Done.
- U7, transcript screen. Tap a Done meeting. → each line shows `[HH:MM:SS]`
  and the text; long-press selects a range and Copy works; a URL spoken into
  the recording is plain text, not a link.
- U8, token revoked. Revoke the phone's token on earmark, record 30 s, Stop.
  → earshot goes to the token screen; after entering a valid token the
  meeting uploads and reaches Done.
- U9, relaunch delivery. Record 30 minutes, Stop, lock the phone, and from
  Xcode's Debug menu (or by memory pressure) let the system terminate earshot
  while the upload runs (not a swipe). → after the upload finishes the app is
  relaunched in the background; on opening earshot the row is Waiting,
  Transcribing or Done, never a second upload.
- U10, protection. On a device, while an upload runs, check (Run tests on
  device, or Files via Xcode container download) that `Library/Application Support/Uploads`
  is excluded from backup with protection "complete until first user
  authentication".

## 8. Deviations

- **DESIGN.md (agent contracts; section 2 untouched):**
  - 4.3: a capture WAV shorter than its 44-byte header is removed with its
    folder (carry-forward from step 13).
  - 4.7: the ticket's meeting reference is the job's request key, never a
    folder name or title; the sentence that a background upload's
    `Authorization` header is held by the system's transfer service while it
    runs (carry-forward from step 11).
  - New 4.8 "iPhone transcription": when passes run, upload only through the
    background session, the staging folder, ROOM, skipped jobs, settings at
    upload time, statuses, the notification text.
- **`skipped` becomes a transcript, not a failure** on the iPhone, as the CLI
  does; `JobRunner` still ends the job as `.failed(.skipped)` (step 04
  unchanged) and the transcriber converts it.
- **`jobLanguage` is nil.** The CLI falls back to the job view's language
  when the transcript has none; `JobRunner` does not return the job view.
  earmark's transcript carries its language, so the difference appears only
  if earmark omits it.
- **Notifications are presented in the foreground too** (`[.banner, .list]`),
  so the operator can check them without leaving the app; the brief did not
  say.
- **Changing the glossary or language restarts unfinished jobs** (their
  request key changes), matching the CLI's request-key rule. A transfer of
  the same audio may then be repeated.
- **`BackgroundTaskBox` moves** from a private type in `RecorderModel.swift`
  to its own internal file, unchanged.

## 9. Out of scope

- The full library (search, rename, delete, summaries): step 15. Sharing and
  audio retention: step 16.
- A background poller (`BGAppRefreshTask`) or background download tasks to
  fetch transcripts while suspended.
- Tapping the notification to open the meeting (it opens the app).
- Two-channel call uploads (`CallJob` is not an `UploadJobSpec`): Mac, step 20.
- Step 13 carry-forwards not named in this brief: `RecordingFinisher`'s
  `Date()` fallback through the injected clock, a test pinning the finishing
  order, and `/tmp` cleanup of older suites. Step 11 hardening ideas (a
  redirect-refusal stub test, an internal `LogEntry` initialiser).

## Orchestrator decisions (dark mode, 2026-11-30)

The operator is away; each open question took the recommended option.

1. **Relaunch handling through `@UIApplicationDelegateAdaptor`** with the
   async `handleEventsForBackgroundURLSession`, not SwiftUI's
   `.backgroundTask(.urlSession)`, because step 11's uploader already stores
   and calls the system completion handler after draining its handlers.
2. **The ticket's meeting reference is the job's request key**, over a random
   id with an index file, or a hash of the folder name.
3. **Every submit goes through the background session**, even with the app
   in the foreground; `run` only polls.
4. **Polling runs only while the app runs** (foreground, recording in the
   background, or the background-task grace time). No `BGAppRefreshTask`,
   no new background mode.
5. **Notification permission is asked after the first recording is saved**,
   with `[.alert, .sound]`; the notification names no meeting and is shown
   in the foreground too.
6. **A skipped job is written as an empty transcript with the CLI's
   warning.**
7. **The speaker is always `ROOM`** on the iPhone.
8. **Failures earmark gave persist; transport and local problems are held in
   memory** and retried on the next pass or by Retry.
9. **The headerless WAV is discarded by `RecordingFinisher`** at stop or
   recovery, and the transcriber also skips audio under 1024 bytes.
10. **The transcript screen is a read-only `UITextView`** with data detectors
    off, so any range can be selected and nothing becomes a link.
11. **No new entitlement and no Info.plist change.**

- **(Orchestrator, after verification.)** Accepted after round 3. Rounds 1
  and 2 failed on untested status mappings (running and queued); round 3
  added a test that kills each branch of `applyProgress` on its own. Carried
  forward, not fixed here: a second background-events handler would
  overwrite the first (U9 covers it); `transcriptPage(folderName:)` does not
  reject `..` (read-only, names come from the app's own list); the
  skipped-job notice re-hashes the audio instead of using the saved key.

