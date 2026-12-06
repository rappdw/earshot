# Step 24m: iPhone upload waiting status

No operator decision is needed and no agreed design decision changes. The
step is planned as briefed (option (a) of issue #48). All of the logic goes
in EarshotCore; the iPhone app needs no code change, because the row already
shows `TranscriptionStatus.text` and the transcriber finds its new file from
the meetings root it already has.

The shapes that matter most:

- **A new status, `TranscriptionStatus.awaitingAnswer`**, text
  "Uploading, waiting for earmark's answer. Nothing is lost; earshot keeps trying."
  In flight, no Retry.
- **The threshold is 120 seconds** (`UploadAnswerWait.threshold`), counted
  from the first time this upload's progress reported every byte sent.
- **`PhoneTranscriber` keeps that time per upload ticket** in memory and in
  `Meetings/.earshot-upload-sent.json` (ticket ids and whole-second times
  only), so a relaunched process knows it.
- **A timer task per waiting upload** (`env.clock.sleep`) flips the row when
  the threshold passes. It is not part of `hasWork` or `waitForIdle()`; tests
  await it with the new `waitForAnswerTimers()`.
- **Nothing about the upload changes.** No request is added, nothing is
  cancelled, restarted or re-staged. The answer, when it comes, goes through
  `uploadFinished` exactly as now.

## 1. Outcome

On the iPhone, while a background upload is still sending, the row shows
"Uploading NN%" as now. Once the progress has reported every byte sent and
no answer has arrived for 2 minutes, the row shows "Uploading, waiting for
earmark's answer. Nothing is lost; earshot keeps trying." with no Retry
button. When the answer arrives, the row moves on exactly as before (Waiting,
Transcribing, Done, or the existing Waiting for earmark / Failed texts). The
time all bytes were sent is kept on disk per upload, so if iOS ends earshot
while `nsurlsessiond` keeps the upload, the reopened app shows the waiting
text at once (or after only the rest of the 2 minutes). `apps/DESIGN.md` 4.8
describes the status, `apps/LIVE-CHECKLIST.md` iPhone item 25 is rewritten
and a "Step 24m" section lists the device checks. The Mac is unchanged.

## 2. Findings

### 2.1 The code as it is (read)

- `apps/EarshotCore/Sources/EarshotCore/TranscriptionStatus.swift`: the enum
  `TranscriptionStatus` has `.notNeeded`, `.uploading(percent: Int?)`,
  `.waiting`, `.transcribing`, `.done`, `.waitingForEarmark(WaitReason)`,
  `.failed(TranscriptionProblem)`. `text` and `isInFlight` are exhaustive
  switches; `text(for:)`, `canRetry` and `isDone` are not. `UploadPercent.of`
  returns nil for `expected <= 0`, else a floor percentage clamped to 0...100.
  The status texts live here, so this is where the new text goes.
- `PhoneTranscriber.swift` (actor):
  - `uploadProgress(_:sent:expected:)` ignores a ticket whose key has no
    folder in `keyToFolder` or whose folder's status is not `.uploading`;
    dedupes on `lastPercent[key]`; sets `.uploading(percent:)`.
  - `uploadFinished(_:result:)` sets `startedBodies[ticket.id] = nil` first,
    then (after `makeClient`) records the answer through
    `JobRunner.recordUpload` and sets `.waiting`, `.failed`, or holds
    `.waitingForEarmark(...)`. A stale answer (another ticket is awaited for
    the key, and this one carries no accepted job) returns early.
  - `process(...)`, step `.awaitUpload`: sets
    `.uploading(percent: lastPercent[key])`. After a relaunch `lastPercent` is
    empty, so the row shows "Uploading" (no percentage) until the answer:
    test `relaunchDuringUploadWaitsForIt` pins `.uploading(percent: nil)`.
  - `hasWork` is `!tasks.isEmpty`; `waitForIdle()` awaits `tasks`.
    `TranscriptionModel.enteredBackground()` holds a background task while
    `hasWork`, then `waitForIdle()`. A 2-minute timer must therefore not be in
    `tasks`, or every background entry would hold the app for up to 2 minutes
    and `TranscriptionPlan` would see the folder as busy (`isBusy` →
    `.leave`).
  - `forget(folderName:)` cancels the folder's task and forgets its key and
    percent; "awaited uploads are left alone".
  - `performPass` asks `env.uploads.inFlightTickets()` and sweeps staged
    bodies not named by an in-flight ticket or `startedBodies`.
- `apps/iOS/App/Transcription/TranscriptionModel.swift`: `show(_:forFolder:)`
  turns any status into `StatusRow(text: status.text, canRetry:, isDone:,
  isInFlight:)`. `PhoneHomeView.rowBody` shows `status.text` with no line
  limit, red only when `canRetry`, and a Retry button only when `canRetry`.
  So a new status case needs no app change.
- `apps/Shared/Sources/BackgroundUploads.swift`, `BackgroundUploader.swift`:
  progress comes from `didSendBodyData` (`totalBytesSent`,
  `totalBytesExpectedToSend`); the answer from `didCompleteWithError`. Not
  touched.
- `PhoneMeetingsLocation` (`RecordingTypes.swift`) already places a hidden
  app file in the meetings root: `.earmark-deletions.json`.
  `MeetingLibrary.scan` skips names starting with "." (`MeetingLibrary.swift`
  line 82), so a hidden file there is never a meeting. The meetings root is
  protected and excluded from backup by `RecorderModel`
  (`DeviceFileProtection.protectFolder(root)`), as DESIGN 5.2 requires.
- `MacTranscriber` produces `TranscriptionStatus` too, but never through
  `PhoneTranscriber`; `MacPendingRow.actions` and `MacLibraryRow.line` switch
  with `default`, so a new case compiles there unchanged and the Mac never
  produces it.
- No existing test sends a 100% progress (grep for `uploadProgress` in the
  tests: only `PhoneTranscriberResultTests.progressReportsPercentOnChange`,
  with 10 and 55). So nothing new happens in any existing test: no timer, no
  file, no extra sleep on the shared `FakeClock`.
- `apps/EarshotCore/Tests/EarshotCoreTests/Fakes/GatedTransport.swift` is the
  pattern for a gated fake (continuations, cancellation handler, no sleeps).
- `EarmarkClient.uploadTimeout` is 600 s (idle timeout of the upload request).

### 2.2 earmark and the contract (read)

- `apps/contract/api-v1.md` section 2: `POST /v1/transcriptions` answers 202
  `{"job_id", "status"}` once the upload is received and queued; the
  transcription itself runs later and is polled. So a healthy earmark answers
  within seconds of the last byte (it reads and hashes the file for dedupe,
  at most 1 GiB).
- Issue #48 (read with `gh issue view 48`): the proxy dropped the connection
  (`NSURLErrorDomain -1005`); `nsurlsessiond` retried silently about 1, 2, 4,
  8, 17 and 33 s apart, then after about a minute, then at its own discretion,
  and never told the app. When earmark returned, one retry succeeded with one
  POST, then Done.

### 2.3 Choosing the threshold: 120 seconds

- earmark answers a submit within seconds of the last byte (2.2), so a
  healthy upload never reaches 2 minutes without an answer. Bytes reported
  sent can still sit in the phone's socket buffer on a slow uplink; tens of
  seconds at worst for a few MB on cellular. 2 minutes leaves a wide margin.
- The quick retries in issue #48 add up to about 65 s, plus the one about a
  minute later: about 2 minutes. After that iOS retries at its own pace,
  which is when the user most needs the honest text.
- The operator asked for "a minute or two". 120 s is the upper end, chosen
  so the text never shows on a slow but healthy upload.

### 2.4 Probes

Swift 6.0.3 on Linux (aarch64), a scratch package built with
`-swift-version 6`:

- An actor holding `[UUID: (key: String, task: Task<Void, Never>)]`, arming
  a `Task { [self] in try await clock.sleep(seconds: s); await self.elapsed(id) }`
  with an injected `Clock` and a FakeClock-style clock that returns at once
  and advances: compiles in Swift 6 mode with no warnings, fires, and the
  fake time moved by exactly 120 s.
- `JSONEncoder` (`.sortedKeys`) of `{"uploads": [{"ticket": UUID, "sent_at": Int64}]}`
  gives `{"uploads":[{"sent_at":1795856400,"ticket":"83241D8B-..."}]}`
  (UUIDs encode uppercase); it decodes back equal; decoding garbage returns
  nil under `try?`.

### 2.5 Dead ends

- **Do not check earmark's health before or during an upload** (option (b),
  not chosen) and do not send any request on the timer. The brief forbids
  new network calls.
- **Do not cancel, restart or re-stage the background upload** when the
  threshold passes, and do not call `uploads.start` again. The retry inside
  `nsurlsessiond` is what delivers it when earmark returns.
- **Do not put the timer in `tasks`.** It would make `hasWork` true for 2
  minutes (the app holds a background task while `hasWork`), and
  `TranscriptionPlan` would `.leave` the folder.
- **Do not store the sent time in `.earmark.json` or the meeting folder.**
  `.earmark.json` is the CLI's job-state format and travels in bundles; the
  sent time belongs to one upload on one phone.
- **Do not store it in the upload staging folder.** `sweepStaging` removes
  every file there that no running upload names.
- **Do not write it into the task's `taskDescription`.** Whether a changed
  description survives in `nsurlsessiond` across a relaunch cannot be checked
  here, and the ticket format is shared with step 14's relaunch logic.
- **Do not use `UserDefaults`** (DESIGN 5.2: nothing earshot writes is kept
  there on the iPhone).
- **Do not reset the sent time when a later progress event reports fewer
  bytes** (a silent retry may resend the body). The time is the first time
  every byte was sent; resetting it would make the text come and go with
  each retry.

### 2.6 Not checkable here

Whether `didSendBodyData` fires again during `nsurlsessiond`'s silent
retries, what the row shows while the phone is locked, and the relaunch
through the debug exit switch. Planned from the code, issue #48's device log
and the contract; checked by the operator on a device (section 7).

## 3. Files

| File | Change |
|---|---|
| `apps/EarshotCore/Sources/EarshotCore/TranscriptionStatus.swift` | New case `.awaitingAnswer`, its `text`, `isInFlight` true. New `public enum UploadAnswerWait` (threshold and the two pure functions). |
| `apps/EarshotCore/Sources/EarshotCore/UploadSentLog.swift` (new) | `UploadSentLog`: the file of ticket id → first all-sent time. Foundation only. |
| `apps/EarshotCore/Sources/EarshotCore/RecordingTypes.swift` | `PhoneMeetingsLocation.uploadSentLogFileName` and `uploadSentLog(root:)`. |
| `apps/EarshotCore/Sources/EarshotCore/PhoneTranscriber.swift` | Sent times, answer timers, `waitForAnswerTimers()`, the changes in 5.2 to 5.7. |
| `apps/EarshotCore/Tests/EarshotCoreTests/Fakes/GatedClock.swift` (new) | A `Clock` whose sleeps wait for the test (section 6). |
| `apps/EarshotCore/Tests/EarshotCoreTests/Support/PhoneHarness.swift` | `transcriber(policy:clock:)`: an optional clock override (default: the harness's `FakeClock`). `sentLogURL` (root/.earshot-upload-sent.json) for assertions. Nothing else changes. |
| `apps/EarshotCore/Tests/EarshotCoreTests/UploadAnswerWaitTests.swift` (new) | Pure threshold and status tests. |
| `apps/EarshotCore/Tests/EarshotCoreTests/UploadSentLogTests.swift` (new) | The file. |
| `apps/EarshotCore/Tests/EarshotCoreTests/PhoneTranscriberAnswerWaitTests.swift` (new) | The transcriber behaviour, including relaunch. |
| `apps/DESIGN.md` | 4.8: the Statuses bullet and a new "Waiting for the answer" bullet (text in 5.9). |
| `apps/LIVE-CHECKLIST.md` | iPhone item 25 rewritten; new "Step 24m" section after "Step 24l" (text in 5.10). Nothing else in the file changes. |

No change under `apps/iOS`, `apps/macOS`, `apps/Shared`, `project.yml`,
`Makefile`, `apps/ci/`, `.github/`, or the command-line tool. No existing
test function is edited. `apps/PLAN.md` only gets the loop's status flip.

## 4. Interfaces

### 4.1 `TranscriptionStatus`

```swift
public enum TranscriptionStatus: Sendable, Equatable {
    ...
    /// iPhone (step 24m): every byte of the upload was sent and no answer
    /// came for UploadAnswerWait.threshold. The system keeps retrying it.
    case awaitingAnswer
}
```

- `text`: `"Uploading, waiting for earmark's answer. Nothing is lost; earshot keeps trying."`
  (exact; ASCII apostrophe as in the other texts).
- `text(for: .mac)`: falls to `default` (same text); the Mac never produces it.
- `canRetry` false, `isDone` false, `isInFlight` **true** (add it next to
  `.uploading, .waiting, .transcribing`; update that doc comment to list it).

### 4.2 `UploadAnswerWait` (in `TranscriptionStatus.swift`, after `UploadPercent`)

```swift
/// When an iPhone upload whose bytes are all sent stops showing a percentage (step 24m).
public enum UploadAnswerWait {
    /// 2 minutes: earmark answers within seconds of the last byte, and iOS's
    /// quick silent retries are spent by then (DESIGN 4.8).
    public static let threshold: TimeInterval = 120

    /// sentAt nil: .uploading(percent: percent).
    /// now - sentAt >= threshold: .awaitingAnswer.
    /// Otherwise: .uploading(percent: percent ?? 100).
    /// A now before sentAt counts as no time passed.
    public static func status(percent: Int?, sentAt: Date?, now: Date) -> TranscriptionStatus

    /// Seconds until status(...) becomes .awaitingAnswer: nil when sentAt is
    /// nil or the threshold has passed; else threshold - max(0, now - sentAt),
    /// so never more than threshold.
    public static func remaining(sentAt: Date?, now: Date) -> TimeInterval?
}
```

### 4.3 `UploadSentLog` (new file)

```swift
/// When every byte of each running background upload was first sent, by
/// ticket id. Holds upload ids and times only (DESIGN 4.8, step 24m). Not
/// thread-safe: one PhoneTranscriber owns it.
public struct UploadSentLog: Sendable {
    public let fileURL: URL
    public init(fileURL: URL)

    /// [:] when the file is missing, unreadable, or not this format. Times are whole seconds.
    public func load() -> [UUID: Date]

    /// Writes atomically (AtomicFile.write). An empty dictionary removes the
    /// file (a missing file is not an error). Throws when it cannot write.
    public func save(_ entries: [UUID: Date]) throws
}
```

File format (`JSONEncoder`, `.sortedKeys`; entries sorted by ticket
`uuidString` so the bytes are stable):

```json
{"uploads":[{"sent_at":1795856400,"ticket":"83241D8B-D5A4-4956-AF34-C5A7B47AB8D6"}]}
```

`sent_at` is `Int64` seconds since 1970, rounded down. `load` drops an entry
whose `ticket` is not a UUID by failing the whole decode (returns [:]); the
file only ever holds what `save` wrote.

### 4.4 `PhoneMeetingsLocation`

```swift
public static let uploadSentLogFileName = ".earshot-upload-sent.json"
/// root/.earshot-upload-sent.json. Hidden, so the library never sees it.
public static func uploadSentLog(root: URL) -> URL
```

### 4.5 `PhoneTranscriber`

No change to `PhoneTranscriberEnvironment` or to any existing signature. The
transcriber builds `UploadSentLog(fileURL: PhoneMeetingsLocation.uploadSentLog(root: env.root))`
itself, so the app (which already passes the meetings root) needs no change.

New public method:

```swift
/// Awaits every answer timer started so far (and those they start) until
/// none is left. For tests; the app never calls it. Not part of hasWork or waitForIdle().
public func waitForAnswerTimers() async
```

New private state (names are a suggestion; the behaviour in section 5 is
the contract):

```swift
private let sentLog: UploadSentLog
/// Ticket id -> first time every byte was sent. nil until first loaded from sentLog.
private var sentAt: [UUID: Date]?
/// Tickets whose answer this process has handled.
private var answered: Set<UUID> = []
private struct AnswerTimer { let key: String; let token: UUID; let task: Task<Void, Never> }
private var answerTimers: [UUID: AnswerTimer] = [:]
```

### 4.6 Test fake `GatedClock`

```swift
/// A Clock whose sleeps wait until the test opens the gate, or the sleeping
/// task is cancelled (then CancellationError). No real sleeps.
final class GatedClock: Clock, @unchecked Sendable {
    init(start: Date = FakeClock.defaultStart)
    func now() -> Date
    func advance(by seconds: TimeInterval)
    /// Records seconds; if the gate is open, advances now by seconds (finite,
    /// positive) and returns. Else suspends until open() or cancellation;
    /// on open() it advances now by seconds and returns.
    func sleep(seconds: TimeInterval) async throws
    /// Opens the gate for good: wakes every held sleep, later sleeps return at once.
    func open()
    var sleeps: [TimeInterval] { get }
}
```

It must advance `now` when a sleep returns, or the timer's re-check would
find time unmoved and sleep again forever. Build it like `GatedTransport`
(lock, continuations, `withTaskCancellationHandler`, the
"cancelled before registered" check).

## 5. Behaviour and edge cases

### 5.1 The status rule

For an upload in flight, the row shows
`UploadAnswerWait.status(percent: lastPercent[key], sentAt:, now: env.clock.now())`
where `sentAt` is the recorded first all-sent time of the upload's ticket:

- no record: `.uploading(percent:)`, exactly as now;
- record, under 2 minutes ago: `.uploading(percent: lastPercent ?? 100)`;
- record, 2 minutes or more ago: `.awaitingAnswer`.

Once `.awaitingAnswer` is shown it stays until the answer arrives, the
upload stops running, or the meeting is forgotten (5.3, 5.5, 5.6).

### 5.2 Recording the time (`uploadProgress`)

In this order:

1. If `answered` contains `ticket.id`, return (a late progress event for an
   upload whose answer was handled; it must neither change the row nor make
   a record).
2. The existing guard (`keyToFolder[ticket.meeting]` and status
   `.uploading`). `.awaitingAnswer` is not `.uploading`, so later progress
   for a waiting upload is ignored: the text does not flip back.
3. If `expected > 0 && sent >= expected` and there is no record for
   `ticket.id`: record `now` rounded down to whole seconds, save the log
   (5.8), and arm the timer (5.4). An existing record is never overwritten.
4. The existing dedupe on `lastPercent` and `setStatus(.uploading(percent:))`,
   unchanged. Before the threshold, a resend reporting fewer bytes shows its
   percentage as today.

### 5.3 The answer (`uploadFinished`)

Right after `startedBodies[ticket.id] = nil`, before `makeClient` and every
early return: insert `ticket.id` into `answered`, cancel and remove
`answerTimers[ticket.id]`, and remove the ticket's record (saving the log if
it held one). Everything after that is unchanged, so the row moves on as
now: `.waiting` then polling; `.failed(...)`; held
`.waitingForEarmark(.unreachable)` for a transient error such as a dropped
connection the system gave up on; `.waitingForEarmark(.tokenRejected)`;
superseded → a pass. `setStatus` replaces `.awaitingAnswer` like any other
status.

### 5.4 The timer

Arm (only if `answerTimers[id]` is nil and `remaining(sentAt:now:)` is not
nil): a `Task` that loops

```
sleep(remaining)         // env.clock; a throw (cancellation) ends the loop
next = await self.answerTimerFired(id, key)   // nil: stop
```

and finally calls `answerTimerEnded(id, token)`, which removes the entry
only if the token matches (the `spawn`/`endTask` pattern).
`answerTimerFired(id, key)` returns nil without changing anything unless all
of these hold: `id` not in `answered`; a record for `id`; `keyToFolder[key]`
is a folder whose status is `.uploading`; `awaited[key]` is nil or `id`. Then
it computes `remaining` again: not nil → return it (the clock moved less than
expected; sleep again); nil → `setStatus(folder.name, .awaitingAnswer)`, log
`env.logger.info("upload sent; no answer from earmark yet")` (fixed text),
return nil.

Timers are never in `tasks`: `hasWork`, `waitForIdle()` and
`TranscriptionPlan`'s `isBusy` ignore them. `waitForAnswerTimers()` loops
like `waitForIdle()` over `answerTimers.values`.

### 5.5 Passes and relaunch (`performPass`, `process`)

- **Load.** The first use of `sentAt` in a process loads `sentLog.load()`.
- **Prune.** After `inFlightTickets()`, drop every record whose id is neither
  an in-flight ticket's id nor a key of `startedBodies` (an upload this
  process started and has no answer for), cancel those ids' timers, and
  save only if something was dropped. A missing file with nothing to drop is
  not written. This removes records of uploads the system cancelled (a
  swipe-away) or answered while earshot was not running.
- **`.awaitUpload`.** Where it now sets `.uploading(percent: lastPercent[key])`:
  the candidate ids are the in-flight tickets with `meeting == key`, plus
  `awaited[key]` if any. `sentAt` is the earliest record among them (nil if
  none). Set `UploadAnswerWait.status(percent: lastPercent[key], sentAt:, now:)`.
  If it is `.uploading` and `remaining` is not nil, arm the timer for the id
  of that record with `key`. `process` already receives `inFlight`.

So after a relaunch with a record: under 2 minutes → "Uploading 100%" for
only the rest of the 2 minutes, then the waiting text; 2 minutes or more →
the waiting text at once. Without a record (the bytes finished while no
earshot process saw the progress) the row shows "Uploading" as today; that
is the "time not known" case the brief allows.

### 5.6 `forget(folderName:)`

Also cancel and remove the answer timers whose `key` maps to that folder in
`keyToFolder` (collect them before the existing loop clears `keyToFolder`).
Records stay: the upload is still running, its answer (or the next pass's
prune) removes the record.

### 5.7 What does not change

- No call to `env.uploads.start` or any `EarmarkClient` method is added; no
  upload is cancelled. `TranscriptionPlan` is unchanged.
- `startUpload` is unchanged: a new upload has a new ticket id, so an older
  ticket's record cannot apply to it (5.4's `awaited[key]` check, and the
  prune once the old one is gone).
- `MacTranscriber`, `MacPending`, `MacLibrary`: untouched.

### 5.8 The file

- Path `root/.earshot-upload-sent.json`, next to `.earmark-deletions.json`,
  inherits the meetings root's protection and backup exclusion (DESIGN
  5.2). Content: ticket UUIDs (random, created by `UploadTicket`) and times.
  No title, folder name, request key or token.
- Saved on: a new record (5.2), an answer that removes one (5.3), a prune
  that drops one (5.5). At most a few writes per upload.
- A save that throws (for example the root folder is missing) is logged with
  fixed text (`"could not save the upload sent times"`) and ignored; the
  in-memory map still drives this process.
- `UploadSentLog` is used only inside the actor; no locking.

### 5.9 `apps/DESIGN.md` 4.8 text

Replace the first sentence of the **Statuses** bullet,
"Uploading (with a percentage once bytes move), Waiting,", with
"Uploading (with a percentage once bytes move), Uploading, waiting for
earmark's answer (below), Waiting,", rewrapped; the rest of the bullet is
unchanged. Then insert after the Statuses bullet:

```
- **Waiting for the answer** (step 24m). When a proxy in front of earmark
  drops the connection instead of answering, iOS retries the background
  upload by itself and tells earshot nothing. So once an upload's progress
  has reported every byte sent and no answer has come for 2 minutes, the row
  says "Uploading, waiting for earmark's answer. Nothing is lost; earshot
  keeps trying." instead of "Uploading 100%", with no Retry. 2 minutes
  because earmark answers within seconds of the last byte, and iOS's quick
  retries are spent by then. The time every byte was first sent is kept per
  upload in `Meetings/.earshot-upload-sent.json` (upload ids and times only),
  so a relaunched earshot shows the text at once, or after the rest of the 2
  minutes; an upload's entry is removed when its answer arrives or it is no
  longer running. Nothing is cancelled, restarted or sent again, and no
  request is added. When the answer comes, the row moves on as above.
```

### 5.10 `apps/LIVE-CHECKLIST.md`

Replace iPhone item 25 (its whole text, "Stop earmark on the Spark ..."
through "Covers: U3.") with:

```
- [ ] **25.** Stop earmark's API on the Spark and leave its reverse proxy
      running, with the phone's network up (a background upload waits for a
      network that is down, so Airplane Mode would leave the row at
      Uploading). First wait until every earlier row is Done. Record 30 s,
      Stop, and keep earshot on screen (touch it now and then so the phone
      does not lock). → the row shows Uploading with a percentage, and about
      2 minutes after it reaches 100% it says "Uploading, waiting for
      earmark's answer. Nothing is lost; earshot keeps trying." with no Retry
      button. (If the proxy answers with an error instead of dropping the
      connection, the row says "Waiting for earmark. earshot tries again when
      you open it." That also passes; note which.) Start earmark again, leave
      earshot, and open it again after a few minutes (iOS chooses when to
      retry; it can take longer). → it reaches Done, the row's duration
      matches what was recorded (about 0:30), and earmark's log has one
      POST /v1/transcriptions answered 202 for it.
      Covers: U3.
```

Append after the "Step 24l" section:

```
## Step 24m: iPhone upload waiting status

M1 to M3 on the iPhone with a TestFlight build made after step 24m was
merged, at the G4a sitting; M4 with an Xcode Debug build. Delete the
meetings these make afterwards.

- [ ] **M1.** With earmark running, record 30 s and Stop. → Uploading with a
      percentage, then Waiting, Transcribing and Done, as before; the row
      never says "waiting for earmark's answer".
- [ ] **M2.** Item 25 as rewritten above. → it passes.
- [ ] **M3.** With earmark's API stopped as in item 25, record 30 s, Stop,
      and wait until the row says "Uploading, waiting for earmark's answer.
      Nothing is lost; earshot keeps trying." Lock the phone for 1 minute,
      unlock it and open earshot. → the row still says that, not "Uploading"
      or "Uploading 100%". Start earmark again; after a few minutes it
      reaches Done with one POST /v1/transcriptions.
- [ ] **M4.** Relaunch. Xcode Debug build, on Wi-Fi, earmark's API stopped
      as in item 25. In Xcode press Stop (Cmd-.) and open earshot from the
      Home screen (under the debugger iOS never ends the app). In Settings >
      Testing turn on "Quit 2 seconds after the next upload starts". Record
      30 s and Stop. → earshot closes about 2 s after the row shows
      Uploading. Wait 3 minutes without opening it, then open earshot from
      the Home screen. → the row says "Uploading, waiting for earmark's
      answer. Nothing is lost; earshot keeps trying." at once. (If it says
      only "Uploading", the upload had not reached 100% before earshot
      quit; report it and repeat once.) Start earmark again; after a few
      minutes it reaches Done, and earmark's log has one
      POST /v1/transcriptions for it.
```

## 6. Tests

All new tests are EarshotCore tests (Swift Testing, `import EarshotCore`, no
`@testable`), run by `make check` in the sandbox and by CI on macOS. Fakes:
the existing `FakeClock`, `FakeBackgroundUploads`, `FakeTransport` and
`PhoneHarness`, plus the new `Fakes/GatedClock.swift`. No sockets, no sleeps.

Recipe used below, "reach 100%": `let ticket = try await h.upload(t)`, then
`await t.uploadProgress(ticket, sent: 100, expected: 100)`, then
`await t.waitForAnswerTimers()` (so the timer's sleep runs before anything
else touches the clock). To stop the timer before it fires, queue
`h.clock.failNextSleep(with: CancellationError())` first.

### 6.1 `UploadAnswerWaitTests.swift`

- `thresholdIsTwoMinutes`: `UploadAnswerWait.threshold == 120`.
- `unknownSentTimeKeepsThePercent`: sentAt nil → `.uploading(percent: 40)`
  for 40, `.uploading(percent: nil)` for nil; `remaining` nil.
- `underThresholdShowsHundred`: sentAt = now − 119 → `.uploading(percent: 100)`
  for percent nil and for 100; `.uploading(percent: 40)` for 40;
  `remaining == 1`.
- `atThresholdAwaitsAnswer`: now − 120 and now − 3600 → `.awaitingAnswer`;
  `remaining` nil.
- `clockBeforeSentTimeWaitsWholeThreshold`: sentAt = now + 50 →
  `.uploading(percent: 100)`, `remaining == 120`.

### 6.2 `TranscriptionStatusAnswerTests` (in `UploadAnswerWaitTests.swift`)

- `awaitingAnswerText`: `.awaitingAnswer.text` equals the exact string of
  4.1; it contains "Nothing is lost" and "keeps trying" and neither "Tap" nor
  "Retry".
- `awaitingAnswerIsInFlightWithoutRetry`: `isInFlight`, `!canRetry`,
  `!isDone`; `text(for: .mac) == text`.

### 6.3 `UploadSentLogTests.swift` (temp dir from `RepoFiles.temporaryDirectory()`)

- `missingFileLoadsEmpty`.
- `roundTripsInWholeSeconds`: save two ids with 1.9 s fractions → load gives
  the same ids with times rounded down.
- `fileHoldsOnlyIdsAndTimes`: the saved bytes decode with `JSONSerialization`
  to exactly `{"uploads": [{"sent_at", "ticket"}]}` keys, ticket = the
  `uuidString`.
- `unreadableFileLoadsEmpty`: garbage bytes, and valid JSON with a bad
  ticket → [:].
- `savingEmptyRemovesTheFile`, and saving empty with no file does not throw.
- `locationIsHiddenInMeetingsRoot`: `PhoneMeetingsLocation.uploadSentLog(root:)`
  is `root/.earshot-upload-sent.json`; with that file and one meeting in a
  root, `MeetingLibrary(...).scan()` has exactly the one entry.

### 6.4 `PhoneTranscriberAnswerWaitTests.swift`

| Test | Steps | Expect |
|---|---|---|
| `percentShownWhileBytesAreSent` | upload; progress 10/100, 55/100, 99/100 | statuses `[.uploading(nil), (10), (55), (99)]`; `h.clock.sleeps` empty; no sent-log file |
| `noAnswerForTwoMinutesShowsAwaitingAnswer` | reach 100% | statuses `[.uploading(nil), .uploading(100), .awaitingAnswer]`; `h.clock.sleeps == [120]`; `h.uploads.started.count == 1`; `h.transport.requests` empty; the log file holds the ticket |
| `hundredPercentShownBeforeThreshold` | queue cancel; reach 100% | last status `.uploading(percent: 100)`; no `.awaitingAnswer` |
| `answerAfterWaitingMovesOnAsNow` | reach 100% (fires); `h.scriptDone()`; `uploadFinished(accepted)`; `waitForIdle` | statuses end `[.awaitingAnswer, .waiting, .transcribing, .done]`; one upload started; `h.calls` has no POST; transcript written; log file gone |
| `droppedAnswerAfterWaitingShowsWaitingForEarmark` | reach 100% (fires); `uploadFinished(.noResponse(URLError(.networkConnectionLost)))` | last status `.waitingForEarmark(.unreachable)`, as `unreachableUploadWaitsAndRetries` expects; one upload started |
| `refusedAnswerAfterWaitingShowsTheFailure` | reach 100% (fires); `uploadFinished(.response(JobScript.error(413, "too big")))` | last status `.failed(.refused(status: 413, detail: "too big"))`, as `PhoneTranscriberResultTests` expects; one upload started |
| `answerBeforeThresholdNeverWaits` | queue cancel; reach 100%; `scriptDone`; `uploadFinished(accepted)`; `waitForIdle` | statuses `[.uploading(nil), .uploading(100), .waiting, .transcribing, .done]` |
| `progressAfterWaitingIsIgnored` | reach 100% (fires); progress 50/100 | last status still `.awaitingAnswer` |
| `lateProgressAfterAnswerChangesNothing` | queue cancel; reach 100%; `uploadFinished(refused 413)`; progress 100/100 again; `waitForAnswerTimers` | last status `.failed(...)`; no log file; no second sleep recorded |
| `pendingTimerIsNotWork` (GatedClock via `h.transcriber(clock:)`) | upload; progress 100/100 | `hasWork == false`; `waitForIdle()` returns; then `clock.open()`, `waitForAnswerTimers()` → last status `.awaitingAnswer` |
| `answerWhileTimerPendingWins` (GatedClock) | progress 100/100; `uploadFinished(refused 413)`; `open()`; `waitForAnswerTimers()` | last status `.failed(...)`; no `.awaitingAnswer` anywhere |
| `forgetStopsTheTimer` (GatedClock) | progress 100/100; `forget(folderName:)`; `open()`; `waitForAnswerTimers()` | statuses end with `.notNeeded`; no `.awaitingAnswer`; the log file still holds the ticket |
| `relaunchResumesTheCountdown` | first: queue cancel; reach 100%. `h.clock.advance(by: 30)`. second = `h.transcriber()`; `runPass`; `waitForAnswerTimers` | second's statuses (log entries after the first's) `[.uploading(100), .awaitingAnswer]`; `h.clock.sleeps.last == 90`; `h.uploads.started.count == 1` |
| `relaunchAfterThresholdWaitsAtOnce` | as above, advance 600 | second's statuses `[.awaitingAnswer]`; no new sleep; one upload; no requests |
| `relaunchWithoutRecordShowsUploading` | upload, no progress; second transcriber's pass | `.uploading(percent: nil)` (as `relaunchDuringUploadWaitsForIt`, unchanged) and no sleep |
| `passDropsRecordsOfEndedUploads` | queue cancel; reach 100%; `h.uploads.finish(ticket)` (the system cancelled it); second transcriber `runPass` | a new upload started (count 2); the old ticket gone from the log (file gone or without it); status `.uploading(percent: nil)`, no `.awaitingAnswer` |

Existing tests stay as they are and must pass unchanged, in particular
`PhoneTranscriberResultTests.progressReportsPercentOnChange`,
`PhoneTranscriberRelaunchTests.relaunchDuringUploadWaitsForIt` and
`PhoneTranscriberProgressTests`.

### 6.5 Acceptance criteria → proof

| Criterion | Proof |
|---|---|
| While bytes are still being sent, the row shows the percentage, as now. | `percentShownWhileBytesAreSent`, `hundredPercentShownBeforeThreshold`, existing `progressReportsPercentOnChange`; `underThresholdShowsHundred`. Device M1. |
| After all bytes are sent with no answer for the threshold, the row shows the waiting text; it says nothing is lost and earshot keeps trying, and asks nothing. | `noAnswerForTwoMinutesShowsAwaitingAnswer`, `atThresholdAwaitsAnswer`, `awaitingAnswerText`, `awaitingAnswerIsInFlightWithoutRetry` (no Retry). Threshold justified in 2.3. Device item 25, M2. |
| When the answer arrives the row moves on exactly as now; nothing cancelled, restarted or duplicated. | `answerAfterWaitingMovesOnAsNow`, `droppedAnswerAfterWaitingShowsWaitingForEarmark`, `refusedAnswerAfterWaitingShowsTheFailure`, `answerBeforeThresholdNeverWaits`, `answerWhileTimerPendingWins`, `lateProgressAfterAnswerChangesNothing`; `uploads.started.count == 1` throughout. Device item 25 (one POST), M3. |
| The state survives a relaunch while the upload is in `nsurlsessiond`. | `relaunchResumesTheCountdown`, `relaunchAfterThresholdWaitsAtOnce`, `roundTripsInWholeSeconds`. Device M4. |
| No health check, no new network calls. | `noAnswerForTwoMinutesShowsAwaitingAnswer` and `relaunchAfterThresholdWaitsAtOnce` assert no transport request; reading: no new `EarmarkClient` call in the diff. |
| The Mac is unchanged. | Diff touches nothing under `apps/macOS`, `apps/Shared`, nor `MacTranscriber.swift`, `MacPending.swift`, `MacLibrary.swift`. |
| App test code does not import EarshotCore. | No app test is added; grep in section 7. |
| `make check` passes; item 25 rewritten; "Step 24m" section. | Section 7. |
| (Added) The timer never holds the app in the background or blocks a pass. | `pendingTimerIsNotWork`. |
| (Added) Deleting a meeting stops its timer. | `forgetStopsTheTimer`. |
| (Added) The file stays small, private and out of the library. | `fileHoldsOnlyIdsAndTimes`, `locationIsHiddenInMeetingsRoot`, `passDropsRecordsOfEndedUploads`. |

## 7. Verification

In the sandbox:

```
make check
git diff --stat origin/apps...HEAD
grep -rn "import EarshotCore" apps/iOS/Tests apps/macOS/Tests apps/Shared/Tests   # no output
grep -n "awaitingAnswer" apps/EarshotCore/Sources/EarshotCore/*.swift
grep -n "earshot-upload-sent" apps/EarshotCore/Sources/EarshotCore/RecordingTypes.swift apps/DESIGN.md
```

The diff lists only the files of section 3 (plus `apps/PLAN.md` and
`apps/steps/`). `awaitingAnswer` appears only in `TranscriptionStatus.swift`
and `PhoneTranscriber.swift`. The verifier also reads that
`PhoneTranscriber`'s diff adds no `env.uploads.start`, `makeClient` or
`EarmarkClient` call, that the timers are not added to `tasks`, and that
`uploadFinished`'s new lines sit before its first early return.

CI's macOS job (`make check-apple`): runs `swift test` for EarshotCore on
macOS (all of section 6) and builds both apps, proving the new enum case
compiles in the app targets (`TranscriptionModel.show`, `PhoneHomeView`,
`MacTranscriptionModel`, `MacLibraryModel`) with no source change there.

On a device (operator; the verifier lists these as UNVERIFIED): iPhone item
25 as rewritten, and M1 to M4 of the "Step 24m" section, each written there
as an action and an expected result.

## 8. Deviations

- **No change under `apps/iOS/App/`**, though the brief's Build names it.
  The status text lives in EarshotCore and the app shows `status.text`
  verbatim; the transcriber derives the file's path from the meetings root it
  already receives. Wiring a new parameter through the app would add an
  untested line for no gain.
- **The relaunch device check (M4) needs the Xcode Debug build**, because
  only the debug exit switch ends earshot without cancelling the background
  upload (a swipe-away cancels it; item 26). M1 to M3 run on TestFlight.
- **Item 25 accepts either text**: the new waiting text when the proxy drops
  the connection, or step 14's "Waiting for earmark" when it answers with an
  error. Both are honest; which one appears depends on the proxy.
- **`apps/DESIGN.md` 4.8** gains the text of 5.9, written by the implementer
  as the brief's Build names it. No section 2 decision changes.

## 9. Out of scope

- Knowing the sent time when no earshot process saw the 100% progress (for
  example the bytes finished while earshot was suspended); the row then shows
  "Uploading" as today. Reading the task's byte counts at relaunch would
  need a change to `BackgroundUploading` and is not needed for issue #48.
- The Mac (its uploads are foreground requests with their own statuses).
- Notice-level logging of the new log line (issue #52).
- The other G4a items and issues #49 to #53 (item 25's wording is done here;
  the rest of #53 is not).
