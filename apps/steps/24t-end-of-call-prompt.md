# Step 24t: End-of-call prompt

**For the operator, before this step is worth anything on a device.** This
step, like 24w, depends on a sandboxed earshot seeing other apps' Core Audio
process objects. 24w's device check W1 ("call audio look, other process
objects N", N greater than 0) has not been reported yet. If N is 0, this step
never asks anything: the failure is silent and safe (the user stops the
recording as today). Run W1 first, or T1 below, which reads the same line.

No decision in `apps/DESIGN.md` section 2 changes. Decision 11 (no
auto-stop) holds: nothing here stops a recording without the user's action.
No new entitlement, Info.plist key, permission prompt or dependency. The step
is planned as one step, about the size of 24w. If it fails verification twice
on the app layer, it splits cleanly into A (EarshotCore: `CallEndWatch`, the
recorder's `watchCall` and `answerCallEnd`, texts, core tests) and B (model,
menu view, notifications, debug seams, app tests, docs).

The decisions the brief left open:

- **Time before asking: 10 s** of quiet measured by the injected clock, seen
  on looks every 2 s, so the question comes 10 to 12 s after the last sign of
  the call (section 5.2 justifies it).
- **One watcher.** The model's existing 2 s tick now calls a new
  `MacRecorder.watchCall()`, which makes one HAL read per tick and feeds it to
  both 24w's follower (only when 24w's own rule says it would have looked)
  and this step's `CallEndWatch`. `followCallMicrophone()` stays as it is, so
  24w's tests and read counts are untouched.
- **Notification actions:** "Stop" and "Keep Recording" on a category
  registered when a Call recording starts; answers reach the model through
  `MacNotifications`' delegate and a main-actor handler; an answer applies only
  to the question still open in the running recording.
- **Asking again:** after Keep Recording, only once a call app has taken a
  microphone again and that has ended in turn. After a withdrawal (a microphone
  taken again before an answer), the next end asks as the first did.

## 1. Outcome

During a Call recording, earshot notes every other process that runs
microphone input, at Start or later. When every such process has, for 10 s,
neither microphone input running nor audio output running (a process that
has quit counts as quiet), earshot asks "The call seems to have ended. Stop
the recording?" in the menu window with **Stop** and **Keep Recording**
buttons, and, when notifications are allowed, in a notification with the
same two actions. Stop ends the recording exactly as the Stop button does.
Keep Recording, or no answer, leaves it recording. If a process takes a
microphone again before an answer, the question disappears from both places.
In-person recordings, recordings during which no other process ran microphone
input, and the iPhone never see the question. The recording's files are not
touched by any of this.

## 2. Findings

### 2.1 The code as it is (this branch, 2549396 + brief)

- **`MacRecorder`** (`apps/EarshotCore/Sources/EarshotCore/MacRecorder.swift`)
  holds a lock-protected `State`, an injected `Clock`, and 24w's
  `follower: CallMicrophoneFollower?` (Call mode only). `followCallMicrophone()`
  reads the HAL (`input.audioActivity()`) only when `follower.needsLook` is
  true, logs "call audio look, other process objects N" once per recording,
  and switches when the follower says so. `status()` builds
  `MacRecordingStatus`. `stop()` resets `State`.
- **24w's core tests pin the read count.** `MacRecorderFollowTests` asserts
  `activityReads == 0` for a call where no 24w rule can act
  (`foundAtStartWithSoundNeverLooks`) and that reads stay at 1 after a switch
  (`noLookAfterSwitch`). So the call-end look cannot be added inside
  `followCallMicrophone()`; it needs its own entry point (4.3).
- **`AudioActivitySnapshot`** (`CallMicrophoneFollow.swift`) carries every
  process object: `CoreAudioHAL.processInputUses()` appends one
  `AudioProcessInputUse` per object, with `pid`, `isRunningInput`,
  `isRunningOutput` (devices only for running input). The comment on the
  snapshot already says "Step 24t can read the same snapshot."
- **`MacRecorderModel`** (`apps/macOS/App/Recorder/MacRecorderModel.swift`):
  `startPolling()` ticks every 0.5 s; each tick calls `pollOnce(checkInputs:
  ticks % 2 == 0)` and, every 4th tick when `followsOnTick`, calls
  `startFollowIfIdle()`, which runs `recorder.followCallMicrophone()` in a
  detached task held in `followTask`, then `pollOnce(checkInputs: false)`.
  `performStop` cancels `pollTask` and `followTask`. `followTicksEnabled`
  (DEBUG) is false in the test model; tests drive looks with
  `followForTesting()`.
- **`MacNotifications`** (`apps/macOS/App/Transcription/MacNotifications.swift`):
  a `final class: NSObject, UNUserNotificationCenterDelegate, @unchecked
  Sendable` with `shared`, static async `post` functions that set the
  delegate, check authorization (`.authorized`/`.provisional`) and add a
  request; `askOnce()` runs only after a recording is saved; `willPresent`
  returns `[.banner, .list]`. No categories, no actions, no `didReceive`.
  Nothing touches the center at launch.
- **The test model** (`RecorderDebugSupport.swift`, DEBUG): `forTesting`
  builds the recorder and model with `SystemClock()`, a
  `SyntheticCaptureInput` whose `audioActivity()` returns `.empty`, or, after
  `setOtherAppMicrophone(name)`, one process (pid 2, input and output
  running) on that device with `ownPID` 1. Helper types
  (`MemoryPreferenceStore`, `SilenceNotificationBox`) live at top level in
  that file, not inside test suites.
- **`RecorderChannelOutput.append`** calls `sink.append` synchronously
  (`CaptureChannelOutput.swift`), so a test that advances a clock and pushes
  audio in one synchronous main-actor step leaves no window for the real
  poll's stall check.
- **App test files** are picked up by directory (`project.yml`:
  `sources: [macOS/Tests, Shared/Tests]`); no project edit is needed.

### 2.2 How the two signals behave in each case

The rule (5.1) watches every process that ran microphone input during the
recording, and a watched process is "active" while it runs input **or**
output. What the user sees:

| Case | Signals | Result |
|---|---|---|
| Call app keeps the microphone while muted (Zoom's default is believed to be this; unchecked) | input running | Active; never asks while muted. |
| Call app releases the microphone while muted but plays the call | output running | Active; never asks while muted. |
| Call app releases the microphone while muted and stops its output when nobody speaks | none | Asks after 10 s of that. Keep Recording; it asks again only after the app takes the microphone again (unmute) and goes quiet again. Device checks T2/T3 find out whether this happens. |
| Leave the meeting, app stays open | Both stop (expected) | Asks 10 to 12 s later. If the app keeps an idle output running after the meeting, it never asks; the user stops as today. |
| Quit the call app | Process gone | Counts as quiet; asks 10 to 12 s later. |
| Browser call in a tab | The browser's audio process runs the call's input and output; after the call it may still play another tab's audio | Asks once that other audio has been stopped for 10 s, or never. Nothing else differs: no false question, just a late or missing one. |
| Another always-on input client (a noise-suppression app holding the real microphone, for example) | input running throughout | Never asks. Safe failure; noted in the checklist. |
| No other process ever runs input (record a podcast, FaceTime blocked by the sandbox, or 24w's W1 shows N = 0) | — | Never asks. |
| In-person recording | — | Never looks, never asks. |

Every failure mode is "no question" or "a question the user answers with Keep
Recording"; none stops a recording.

### 2.3 Cost of the shared watcher

- **Looks.** One look every 2 s (every 4th 0.5 s tick), for the whole of a
  Call recording, from the first tick to Stop. Before this step a call where
  no 24w rule could act did no looks; now it does one every 2 s, because a
  call app can appear at any time and an end can only be seen by looking.
- **Per look**, as measured on paper for 24w (2.3 there): `processInputUses()`
  (1 list read + 3 reads per process object + device reads for processes
  running input), `allDevices()` (1 + 4 per device), the default input; about
  130 property reads on a Mac with 30 audio clients and 10 devices, a few
  milliseconds, off the main actor. About 0.1 to 0.3 % of one core. Not
  measured here; T9 checks CPU on a Mac.
- **Stops** when the recording stops: `performStop` cancels the poll and the
  look in flight, and `watchCall()` reads nothing once the recorder is idle
  (tested in core and app).
- **A cheaper read was considered** (process objects only, no device list,
  when 24w has nothing to decide). Rejected for this step: it would add a
  second `MacCaptureInput` requirement and a second HAL code path that only a
  Mac can test, to save perhaps 40 reads every 2 s.

### 2.4 Notifications with actions (macOS)

Checked against Apple's documentation (fetched, `developer.apple.com`
documentation JSON for `UNUserNotificationCenterDelegate` and "Declaring
your actionable notification types"):

- `userNotificationCenter(_:didReceive:) async` exists on macOS 10.14+ next to
  the completion-handler form. `response.actionIdentifier` is the action's
  identifier; `response.notification.request.content.userInfo` carries the
  request's `userInfo`; `content.categoryIdentifier` must name a registered
  category or no actions show.
- `UNNotificationAction(identifier:title:options:)` and
  `UNNotificationCategory(identifier:actions:intentIdentifiers:options:)`;
  `center.setNotificationCategories(_:)` replaces the whole set. Apple says to
  register categories at launch. earshot's rule is that nothing touches the
  notification center at launch, so the category is registered when a Call
  recording starts, at least 10 s before any question can be posted (5.6).
- Apple's docs do not say when the delegate must be set; the general advice
  is "early". The delegate here is set at recording start and again on every
  post (as `post` does today). A response can only matter while the
  recording runs, and the app is running then, so a late delegate cannot
  lose an answer that matters.
- On macOS a banner shows custom actions under an "Options" button; the
  "Alerts" style shows them as buttons. Not checkable here; T4 checks it.
- Not checked (needs Xcode): whether `UNNotificationResponse` is `Sendable`
  in the current SDK. The plan avoids the question: the delegate reads the
  two strings it needs before its first `await` and passes only those (4.7).

### 2.5 Checked in this sandbox

- `swift --version`: 6.0.3.
- **Probe** (`swiftc -swift-version 6`, a scratch file, deleted): a
  `Sendable, Equatable` struct holding `Set<Int32>`, `Date?` and an enum with
  an associated `String`, with the observe logic of 5.1. Script: input seen at
  t, quiet looks at t+2 and t+11.999 give nothing, t+12 asks ("r-1", 10 s
  after the first quiet look at t+2), a new process taking input withdraws it,
  and a process whose pid is the own pid is ignored. Compiles with no
  warnings; `phase == .watching` compiles on the enum with associated values.
- **Read:** `apps/contract/api-v1.md` is not involved (no earmark change).
- **Not checkable here** (needs a Mac, Xcode, call apps): everything in the
  table in 2.2 marked expected or unchecked; how macOS shows the actions;
  the app layer compiling under Swift 6 strict concurrency (CI's macOS job is
  its first compiler). T1 to T10 check them.

## 3. Files

EarshotCore (sandbox-tested):

| File | Change |
|---|---|
| `Sources/EarshotCore/CallEndWatch.swift` (new) | `CallEndWatch`, `CallEndEvent`, `CallEndAnswer`, `CallEndAnswerOutcome`, `CallEndText`. |
| `Sources/EarshotCore/MacRecorder.swift` | `State.callEnd`; `MacRecordingStatus.callEndQuestion`; `watchCall()`; `followCallMicrophone()` and `watchCall()` share one private `look(watchingCallEnd:)`; `answerCallEnd(_:questionID:)`. |
| `Tests/EarshotCoreTests/Support/CallEndFixtures.swift` (new) | Snapshots: a process holding input, playing only, gone; several processes. |
| `Tests/EarshotCoreTests/CallEndWatchTests.swift` (new) | The pure rule. |
| `Tests/EarshotCoreTests/CallEndTextTests.swift` (new) | Exact texts, identifiers, action mapping, no description conformances. |
| `Tests/EarshotCoreTests/MacRecorderCallEndTests.swift` (new) | Through `MacRecorder` with `FakeMacCaptureInput` and `FakeClock`. |
| `Tests/EarshotCoreTests/MacRecorderSharedWatchTests.swift` (new) | `watchCall()` does for 24w exactly what `followCallMicrophone()` does. |

App layer (compiled and tested by CI's macOS job):

| File | Change |
|---|---|
| `apps/macOS/App/Recorder/MacRecorderModel.swift` | `CallEndNotifier`; question state; poll tick body extracted to `pollTick(_:watching:)`; `startFollowIfIdle()` calls `recorder.watchCall()`; posting and withdrawal chained; `callEndStopTapped`, `callEndKeepTapped`, `notificationAnswered`; withdrawal at stop; handler wiring in `live`. |
| `apps/macOS/App/Recorder/RecorderMenuView.swift` | The question line and its two buttons. |
| `apps/macOS/App/Transcription/MacNotifications.swift` | `prepareCallEnd()`, `post(callEndQuestion:)`, `withdrawCallEnd()`, `didReceive`, the main-actor answer handler. |
| `apps/macOS/App/Recorder/RecorderDebugSupport.swift` | `TestClock`; `CallEndNotificationBox`; `SyntheticCaptureInput` playing-only state and a read counter; `forTesting` uses both; new seams (4.8). |
| `apps/macOS/Tests/RecorderCallEndTests.swift` (new) | App wiring tests (6.3). |

Docs: `apps/DESIGN.md` section 4.3 (a new "End-of-call question" bullet and
one sentence in the 24w "After Start" paragraph) and section 7 ("No
auto-stop" gains one sentence), text in 5.9; `apps/LIVE-CHECKLIST.md` a new
"Step 24t" section after "Step 24u" (7.3).

Not touched: `apps/iOS`, `apps/Shared`, `apps/macOS/Support` (entitlements,
Info.plist), `apps/project.yml`, `apps/ci`, `.github/`, `CallMicrophoneFollow.swift`,
`CoreAudioHAL.swift`, `MacAudioInput.swift`, `AudioCapture.swift`, every
existing test file, `bin/`, `python/`, `tests/`, `etc/`, `install.sh`,
`apps/PLAN.md`, DESIGN section 2.

## 4. Interfaces

### 4.1 `CallEndWatch.swift` (EarshotCore)

```swift
/// The rule that decides a call has ended (step 24t). Pure. Holds process ids
/// in memory for the length of one recording; never stored, logged or shown.
public struct CallEndWatch: Sendable, Equatable {
    /// Seconds every watched process must stay quiet before earshot asks.
    public static let quietSeconds: TimeInterval = 10

    public enum Phase: Sendable, Equatable {
        case watching                 // no question open; an end asks
        case asking(id: String)       // a question is open
        case kept                     // Keep Recording; waits for a microphone to be taken again
    }

    /// `recordingID` prefixes the question ids ("<recordingID>-1", "-2", ...).
    public init(recordingID: String)

    public let recordingID: String
    public private(set) var phase: Phase          // starts .watching
    /// How many processes have run microphone input in this recording (for a log count).
    public var seenCount: Int { get }
    /// The open question's id, or nil.
    public var openQuestionID: String? { get }

    /// Applies one look taken at `now`.
    public mutating func observe(_ snapshot: AudioActivitySnapshot, at now: Date) -> CallEndEvent
    /// The user's answer to question `questionID`.
    public mutating func answer(_ answer: CallEndAnswer, questionID: String) -> CallEndAnswerOutcome
}

public enum CallEndEvent: Sendable, Equatable {
    case none
    case asked(id: String)    // a question opened
    case withdrawn            // the open question closed: a microphone was taken again
    case rearmed              // after Keep Recording, a microphone was taken again
}

/// The two answers. rawValue is logged.
public enum CallEndAnswer: String, Sendable, CaseIterable {
    case stop, keep
    /// CallEndText.stopActionID -> .stop, keepActionID -> .keep, anything else nil
    /// (the default action and the dismiss action are not answers).
    public init?(actionIdentifier: String)
}

public enum CallEndAnswerOutcome: Sendable, Equatable {
    case stopRecording   // the caller stops the recording as the Stop button does
    case keptRecording
    case ignored         // no such open question
}

public enum CallEndText {
    public static let line = "The call seems to have ended. Stop the recording?"
    public static let stopButton = "Stop"
    public static let keepButton = "Keep Recording"
    public static let notificationTitle = "The call seems to have ended"
    public static let notificationBody = "earshot is still recording. Stop the recording, or keep recording?"
    public static let notificationID = "earshot-call-ended"
    public static let categoryID = "earshot-call-ended"
    public static let stopActionID = "earshot-call-end-stop"
    public static let keepActionID = "earshot-call-end-keep"
    /// The userInfo key holding the question id.
    public static let questionKey = "question"
}
```

`CallEndWatch` stores `seen: Set<Int32>`, `quietSince: Date?` and
`asked: Int` privately. None of these types conforms to
`CustomStringConvertible`, `CustomDebugStringConvertible` or `Encodable`.

### 4.2 `MacRecordingStatus` (EarshotCore)

One new stored property, last in the initializer with a default so every
existing call compiles unchanged:

```swift
/// The open end-of-call question's id; nil when none (and always when idle or in person).
public let callEndQuestion: String?
public init(phase:frames:folderName:mode:microphoneNotice:silenceWarning:microphoneOffer:
            callEndQuestion: String? = nil)
```

### 4.3 `MacRecorder` (EarshotCore)

```swift
// State gains:
var callEnd: CallEndWatch?      // Call mode only, set in start() next to the follower

/// The model's 2 s look (steps 24w and 24t): one HAL read serves both.
/// Reads when 24w's follower would look, or in any Call recording. Blocking;
/// call off the main actor. Does nothing when not recording or in person.
public func watchCall()

/// Unchanged behaviour (step 24w): looks only when the follower would.
public func followCallMicrophone()

/// The user's answer. .stopRecording leaves the recording running: the caller
/// stops it as the Stop button does. .ignored when not recording or the id is
/// not the open question of this recording.
public func answerCallEnd(_ answer: CallEndAnswer, questionID: String) -> CallEndAnswerOutcome
```

`start()` sets `s.callEnd = CallEndWatch(recordingID: UUID().uuidString)`
inside the same `if request.mode == .call` block that makes the follower.
`status()` passes `s.callEnd?.openQuestionID` (only when `s.phase ==
.recording`).

Shared look, as private `look(watchingCallEnd: Bool)`:

```swift
// 1. Under the lock: guard phase == .recording and follower != nil.
//    wantFollow = follower.needsLook(nearSilent: nearSilent(s))      // as today
//    wantEnd    = watchingCallEnd && s.callEnd != nil
//    recordingID = s.callEnd?.recordingID
// 2. guard wantFollow || wantEnd else return            // no read
// 3. snapshot = input.audioActivity(); now = clock.now()
// 4. Under the lock: guard phase == .recording (else nothing).
//    logCount as today (once per recording).
//    if wantFollow: action = follower.observe(snapshot, nearSilent: ...)   // exactly today's call
//    if wantEnd, s.callEnd?.recordingID == recordingID: event = callEnd.observe(snapshot, at: now)
// 5. Outside the lock, in this order: the count log line (as today); the
//    call-end log line for the event (5.8); then performSwitch if action says so.
```

`followCallMicrophone()` is `look(watchingCallEnd: false)` and must give
byte-identical behaviour to today's body (same reads, same log lines in the
same order). The follower's `observe` is called only when `wantFollow` was
true, exactly as today.

### 4.4 `CallEndNotifier` (app, `MacRecorderModel.swift`)

```swift
/// How the model reaches notifications for the end-of-call question.
struct CallEndNotifier: Sendable {
    var prepare: @Sendable () async -> Void            // category + delegate + clear a leftover
    var post: @Sendable (_ questionID: String) async -> Void
    var withdraw: @Sendable () async -> Void
    static let none = CallEndNotifier(prepare: {}, post: { _ in }, withdraw: {})
    static let system = CallEndNotifier(
        prepare: { await MacNotifications.prepareCallEnd() },
        post: { await MacNotifications.post(callEndQuestion: $0) },
        withdraw: { MacNotifications.withdrawCallEnd() })
}
```

### 4.5 `MacRecorderModel` additions (app)

```swift
init(..., notifySilence: ... = { _ in }, callEndNotifier: CallEndNotifier = .none)   // new last parameter

/// CallEndText.line while a question is open, else nil.
private(set) var callEndQuestionText: String?
/// The open question's id, else nil.
private(set) var callEndQuestionID: String?
@ObservationIgnored private(set) var callEndNotifyTask: Task<Void, Never>?
@ObservationIgnored private var postedCallEndID: String?

/// The poll loop's body: tick n polls, checks inputs on even ticks and, when
/// `watching`, starts a look every 4th tick.
func pollTick(_ ticks: Int, watching: Bool)

/// Menu "Stop": answers the open question; stops as the Stop button does.
func callEndStopTapped() async
/// Menu "Keep Recording".
func callEndKeepTapped()
/// A notification action. Maps the identifier with CallEndAnswer(actionIdentifier:).
func notificationAnswered(actionIdentifier: String, questionID: String) async
```

`startPolling()`'s loop becomes `self.pollTick(ticks, watching: self.followsOnTick)`;
`pollTick` holds today's two statements unchanged. `startFollowIfIdle()`
keeps its name, its guard and its `followTask`, and calls
`recorder.watchCall()` in place of `recorder.followCallMicrophone()`.

### 4.6 Menu window (app, `RecorderMenuView.swift`)

In the `.recording` content, after the "Switch to" button and before the
Stop button:

```swift
if let text = recorder.callEndQuestionText {
    Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
    HStack {
        Button(CallEndText.stopButton) { Task { await recorder.callEndStopTapped() } }
        Button(CallEndText.keepButton) { recorder.callEndKeepTapped() }
    }
}
```

### 4.7 `MacNotifications` additions (app)

```swift
/// Registers the call-end category and the delegate, and removes a call-end
/// notification left from an earlier run. Never asks for permission.
nonisolated static func prepareCallEnd() async
/// Posts the question when notifications are allowed (same check as post(_:)).
/// identifier CallEndText.notificationID, categoryIdentifier CallEndText.categoryID,
/// title/body from CallEndText, userInfo [CallEndText.questionKey: questionID].
nonisolated static func post(callEndQuestion questionID: String) async
/// removeDeliveredNotifications and removePendingNotificationRequests for notificationID.
nonisolated static func withdrawCallEnd()
/// Set by MacRecorderModel.live; receives (actionIdentifier, questionID).
@MainActor static var callEndAnswerHandler: (@MainActor (String, String) -> Void)?
@MainActor static func deliverCallEndAnswer(actionIdentifier: String, questionID: String)

func userNotificationCenter(_ center: UNUserNotificationCenter,
                            didReceive response: UNNotificationResponse) async
```

The category: actions `UNNotificationAction(identifier: CallEndText.stopActionID,
title: CallEndText.stopButton, options: [])` and `(keepActionID,
keepButton, [])`, `UNNotificationCategory(identifier: CallEndText.categoryID,
actions: [stop, keep], intentIdentifiers: [], options: [])`.

`didReceive`: before any `await`, read `let action = response.actionIdentifier`,
`let category = response.notification.request.content.categoryIdentifier`,
`let id = response.notification.request.content.userInfo[CallEndText.questionKey] as? String`.
If `category != CallEndText.categoryID` or `id == nil`, return (other
notifications behave as today). Else `await deliverCallEndAnswer(actionIdentifier:
action, questionID: id)`. Only `String`s cross to the main actor.

### 4.8 Debug seams (app, `RecorderDebugSupport.swift`, all `#if DEBUG`, top level)

```swift
/// A clock that is the system clock plus an offset the test moves forward.
final class TestClock: Clock, @unchecked Sendable {
    func now() -> Date                       // Date() + offset
    func sleep(seconds: TimeInterval) async throws   // as SystemClock
    func advance(by seconds: TimeInterval)
}

/// What the test model's call-end notifier did.
final class CallEndNotificationBox: @unchecked Sendable {
    var notificationsAllowed: Bool           // default true; false mirrors MacNotifications' check
    var prepared: Int { get }
    var posted: [String] { get }             // question ids, only when allowed
    var withdrawals: Int { get }
}
```

`SyntheticCaptureInput` gains `setOtherAppPlaying(_ playing: Bool)` and
`activityReads: Int`. `audioActivity()` increments the counter, returns
today's snapshot when a microphone name is set, else, when playing, one
process `AudioProcessInputUse(pid: 2, isRunningInput: false, isRunningOutput:
true, inputDevices: [])` with `ownPID` 1 and today's two devices, else
`.empty` as today.

`forTesting` builds one `TestClock` and passes it to both the recorder and the
model in place of `SystemClock()` (identical behaviour while the offset is
0), passes a `CallEndNotifier` that records into a new box, and keeps the
clock and box on the model (`testClock`, `callEndBox`, DEBUG stored
properties next to `silenceBox`).

New `MacRecorderModel` seams:

```swift
/// Moves the clock `seconds` forward and feeds `seconds` of audio to every
/// track, in one synchronous step (so the stall check never sees a gap).
func passTimeForTesting(seconds: Double)
/// Another app plays audio without a microphone (only while no microphone name is set).
func setOtherAppPlayingForTesting(_ playing: Bool)
/// How many times the input was asked for an activity snapshot.
var activityReadsForTesting: Int { get }
/// Runs the poll loop's body for tick `n` with watching on, then waits for a look it started.
func pollTickForTesting(_ n: Int) async
/// Waits for the posting and withdrawal tasks started so far.
func settleCallEndNotificationsForTesting() async
var callEndPostedForTesting: [String] { get }
var callEndWithdrawalsForTesting: Int { get }
var callEndPreparedForTesting: Int { get }
func setNotificationsAllowedForTesting(_ allowed: Bool)
```

## 5. Behaviour and edge cases

### 5.1 The rule (`CallEndWatch.observe`)

For one snapshot at `now`:

1. `others` = processes whose `pid != snapshot.ownPID`.
2. `holding` = pids in `others` with `isRunningInput`. Add them to `seen`.
   Any device counts; the device list is not consulted (the brief says
   "apps that hold a microphone"; requiring a pickable device would miss a
   call app whose devices could not be read).
3. If `seen` is empty: `.none` (nothing to watch; this is how "no other app
   ever held a microphone" never asks).
4. `active` = some process in `others` whose pid is in `seen` and that runs
   input or output. A seen pid missing from the snapshot (quit) is not
   active. A process never seen holding input (a music player) is ignored,
   whatever it plays.
5. If `active`:
   - `quietSince = nil`.
   - If `holding` is not empty: phase `.asking` becomes `.watching` and
     returns `.withdrawn`; phase `.kept` becomes `.watching` and returns
     `.rearmed`.
   - Otherwise `.none`. Output alone never withdraws a question and never
     re-arms after Keep.
6. Else (all quiet): only in `.watching`:
   - If `quietSince` is set and `now >= quietSince` and
     `now - quietSince >= quietSeconds`: `asked += 1`, id
     `"\(recordingID)-\(asked)"`, phase `.asking(id:)`, `quietSince = nil`,
     return `.asked(id)`.
   - If `quietSince` is nil, or `now < quietSince` (the wall clock went
     back): `quietSince = now`.
   - In `.asking` and `.kept`, quiet looks do nothing (one question at a
     time; no question again until a microphone is taken again).

The first quiet look starts the 10 s; the question opens at the first look
at least 10 s after it. A missed or late look cannot shorten the time
because the clock, not a look count, measures it.

### 5.2 Why 10 s

- **Long enough.** Call apps briefly stop and restart audio IO when they
  change device (a Bluetooth headset switching profile takes 2 to 5 s), when
  moving from a waiting room into the meeting, and on reconnects. A
  muted, silent stretch with the output stopped would need the app to stop
  its output, which is what the two-signal rule guards against. 10 s covers
  device changes with margin.
- **Short enough.** The user is still at the Mac: the question arrives 10
  to 12 s after the call's audio stops, the "few seconds of the chosen time"
  the brief's device check expects.
- **The cost of a wrong guess is one click** on Keep Recording, and a
  question that never comes costs what it costs today.

### 5.3 Answers (`CallEndWatch.answer`)

- `.stop` with the open question's id: `.stopRecording`. The phase stays
  `.asking`; the recording's state is reset by the stop that follows.
- `.keep` with the open question's id: phase `.kept`, `.keptRecording`.
- Any other id (a withdrawn question, an earlier one, another recording's),
  or no open question: `.ignored`. A Stop for a withdrawn question is
  ignored too: the user could only press it in a race with the withdrawal,
  and a question no longer shown is not an instruction to stop.
- `MacRecorder.answerCallEnd` returns `.ignored` when not recording, or in
  person (no watch). It logs "call end answer <stop|keep>" for an applied
  answer, and "call end answer ignored" otherwise.

### 5.4 The model

- **Start.** After a successful Call start, enqueue `callEndNotifier.prepare`
  (5.6). In person: nothing.
- **pollOnce** (inside its existing `.recording` branch): read
  `status.callEndQuestion`. If it differs from `postedCallEndID`: enqueue a
  withdrawal when `postedCallEndID != nil`, then enqueue a post when the new
  value is not nil, and set `postedCallEndID` to it. Set
  `callEndQuestionID = status.callEndQuestion` and `callEndQuestionText =
  status.callEndQuestion == nil ? nil : CallEndText.line`.
- **Enqueueing.** Every prepare, post and withdrawal runs in a task chained
  on the previous one (`let previous = callEndNotifyTask; callEndNotifyTask =
  Task { await previous?.value; await work() }`), so a withdrawal never
  overtakes the post it withdraws.
- **callEndStopTapped**: guard a question id and `.recording`; `let outcome
  = recorder.answerCallEnd(.stop, questionID: id)`; on `.stopRecording`,
  `await stopTapped()` with no arguments, the same call the Stop button
  makes (reason `.manual`).
- **callEndKeepTapped**: `recorder.answerCallEnd(.keep, questionID: id)`, then
  `pollOnce(checkInputs: false)`, which clears the line and enqueues the
  withdrawal.
- **notificationAnswered**: map the identifier; nil (default action,
  dismiss): nothing. Then as above with the given id. If the recording has
  stopped (or a different one runs), the recorder answers `.ignored` and
  nothing happens; the recording that is running is never stopped by an
  answer to another recording's question.
- **performStop**: after the recorder has stopped (where it clears
  `microphoneOfferName` today), set `callEndQuestionText`,
  `callEndQuestionID` and `postedCallEndID` to nil, enqueue a withdrawal
  when a question was posted, and `await callEndNotifyTask?.value` before
  returning, so Quit (which awaits the stop) cannot leave the notification
  behind. `performStart` clears the two published fields as it clears the
  notice.
- **The tick.** `pollTick(ticks, watching:)` = `pollOnce(checkInputs: ticks %
  2 == 0)`; `if watching, ticks % (MacRecorder.followIntervalSeconds * 2) ==
  0 { startFollowIfIdle() }`. Behaviour identical to today's loop body.

### 5.5 The poll-loop gap from 24w

Closed as far as can be without timing: the loop body moves into
`pollTick(_:watching:)` and the loop is one line calling it with
`followsOnTick`. `pollTickWatchesEveryFourthTick` (6.3) proves the body
starts a look on tick 4 and not on ticks 1 to 3, through the real model with
no sleep. What remains unproven by a test is that the loop calls
`pollTick` with `watching: true` in a Release build, which is one line read
by the verifier, plus T1 on a device.

### 5.6 Notifications

- **Prepare** at Call start: set the delegate, `setNotificationCategories`
  with the one category, and `withdrawCallEnd()` (a leftover from a crash).
  No authorization check is needed for these and no prompt can appear.
- **Post** only when authorized or provisional, as today; never asks. No
  sound (the default content has none). Fixed identifier, so a second
  question replaces the first.
- **Withdraw** removes delivered and pending requests with the identifier;
  it is called when the question is withdrawn, answered with Keep, after a
  Stop, and at every stop with a question posted.
- **Not allowed**: nothing is posted; the menu window still shows the line
  and buttons (they depend only on the recorder's status).
- **Answers from Notification Center** go through the same delegate while
  earshot runs, which it does for as long as the recording does. An
  answer after the recording has stopped finds no open question and is
  ignored; the notification has already been withdrawn by then in any case.
- **Live wiring**: `MacRecorderModel.live` passes `.system` and sets
  `MacNotifications.callEndAnswerHandler = { [weak model] action, id in
  Task { await model?.notificationAnswered(actionIdentifier: action, questionID: id) } }`.
  Setting a static closure touches no notification API, so nothing runs at
  launch.

### 5.7 What is not affected

- The files: the watch only reads the HAL and the recorder's state; nothing
  writes `meeting.json` or a WAV for it (tested: the record and frames are
  unchanged by a question and by an answer until stop).
- Step 24w: the follower is called exactly when it was, with the same
  snapshot shape; `followCallMicrophone()` is unchanged; the model's look
  still goes through `followTask` and `followTicksEnabled`.
- The menu-bar label (no new symbol; a later step could add one).

### 5.8 Privacy and logging

- Process ids live in `CallEndWatch.seen` for the length of the recording
  and go when `stop()` resets the state. Nothing about other processes is
  written, sent, shown or logged beyond counts. The question names no app.
- Log lines (all `info`), fixed text and integers only:
  - "call end asked, call apps seen N" (N = `seenCount`);
  - "call end question withdrawn";
  - "call end watch rearmed";
  - "call end answer stop", "call end answer keep", "call end answer ignored".
  24w's "call audio look, other process objects N" now appears in every
  Call recording (once), which also settles 24w's W1 question on any call.

### 5.9 DESIGN.md text (the implementer adds it)

Section 4.3, a new bullet after "Silence warning":

> - **End-of-call question (Mac, step 24t).** During a call, earshot looks at
>   Core Audio's process objects about every 2 s for the whole recording
>   (the same look as step 24w, one read serving both). Every process other
>   than earshot's that runs microphone input, at Start or later, is
>   watched. When every watched process has, for 10 s, neither input nor
>   output running (one that has quit counts), the menu window shows "The
>   call seems to have ended. Stop the recording?" with Stop and Keep
>   Recording, and, when notifications are allowed, a notification with the
>   same two actions. Stop stops the recording as the Stop button does;
>   Keep Recording or no answer leaves it running. A process taking a
>   microphone again withdraws the question from both places. After Keep
>   Recording, earshot asks again only after a microphone has been taken
>   again and that has ended in turn. It never asks in person or when no
>   other process ran input. Process ids are held in memory for the
>   recording only; the only log lines are fixed words and counts.
>   EarshotCore's `CallEndWatch` decides it.

In the 24w "After Start" paragraph of section 4.5, after "and only while it
could act:" list, add: "Step 24t's end-of-call question shares these looks
and makes them throughout a call (4.3); the follower still acts only in the
cases above."

Section 7, "No auto-stop", append: "During a call, earshot asks whether to
stop once the call seems to have ended (step 24t); it still never stops on
its own."

## 6. Tests

### 6.1 Fakes

- Core: `FakeMacCaptureInput` (existing, unchanged: `scriptActivity`,
  `activityReads`), `FakeClock` (existing, `advance(by:)`), `MemoryLogSink`
  via `MacRecorderHarness` (existing). New `Support/CallEndFixtures.swift`:
  `enum CallEndFixtures` with `ownPID` 100, `holding(_ pids: [Int32],
  output: Bool = false)`, `playing(_ pids:)` (output only, no input),
  `quiet` (no processes), `own(holding: Bool)` (a process with pid 100), and
  `snapshot(_ processes:)`. All top level; no type nested in a suite.
- App: `TestClock`, `CallEndNotificationBox`, the `SyntheticCaptureInput`
  additions, all in `RecorderDebugSupport.swift` at top level.

### 6.2 Core tests (`swift test`)

`CallEndWatchTests` (pure; times are `Date(timeIntervalSince1970: 1_000) + s`):

| Test | Proves |
|---|---|
| `noQuestionWithoutAMicrophoneApp` | Only output-playing processes, then nothing, for 60 s: `.none` throughout. |
| `asksTenSecondsAfterTheLastSign` | Held at t0; quiet at t2; quiet at t11.999 gives `.none`; quiet at t12 gives `.asked("r-1")`. |
| `quitAppCountsAsEnded` | Held, then absent from the snapshot: asks after 10 s. |
| `appHeldAtStartIsWatched` / `appTakenLaterIsWatched` | First look holding; or quiet looks first, then holding, then quiet 10 s: asks. |
| `mutedKeepingMicrophoneNeverAsks` | Holding input for 120 s: never asks. |
| `mutedPlayingAudioNeverAsks` | Input released, output running for 120 s: never asks. |
| `playingResetsQuietTime` | Quiet 8 s, one output look, quiet 9 s: no question; quiet 10 s: asks. |
| `everyWatchedAppMustBeQuiet` | Two held; one quits, the other plays: never asks; the other stops: asks 10 s later. |
| `unwatchedPlayerIsIgnored` | A process that never held input plays throughout: the watched one's end still asks. |
| `ownProcessIgnored` | Only own pid holding: `seenCount` 0, never asks. |
| `oneQuestionAtATime` | After `.asked`, further quiet looks return `.none` and the id stays. |
| `microphoneTakenAgainWithdraws` | Asking; output-only look: still asking; holding look: `.withdrawn`, `openQuestionID` nil; quiet 10 s: `.asked("r-2")`. |
| `keepWaitsForANewCall` | Keep; quiet 60 s and output-only looks: no question; holding: `.rearmed`; quiet 10 s: `.asked("r-2")`. |
| `answers` | Stop on open id: `.stopRecording`; keep on open id: `.keptRecording` and phase `.kept`; stale, withdrawn, unknown ids, and any answer with nothing open: `.ignored`. |
| `clockGoingBackRestartsQuietTime` | Quiet at t20, then t5, then t14.999: no question; t15: asks. |

`CallEndTextTests`: every `CallEndText` string equals the literal in 4.1;
`CallEndAnswer(actionIdentifier:)` maps the two ids and returns nil for
`"com.apple.UNNotificationDefaultActionIdentifier"`,
`"com.apple.UNNotificationDismissActionIdentifier"` and `""`; `CallEndWatch`,
`CallEndEvent`, `CallEndAnswerOutcome` are not `CustomStringConvertible`,
`CustomDebugStringConvertible` or `Encodable` (the `value is` form used in
`CallMicrophoneFollowerTests`); `CallEndWatch.quietSeconds == 10`; the line
and the notification texts contain none of the fixture device names.

`MacRecorderCallEndTests` (harness with `FakeClock`; a Call recording on
`.systemDefault` with near audio fed so no 24w rule wants a look):

| Test | Proves |
|---|---|
| `asksInACall` | holding, quiet, clock +10, `watchCall()`: `status().callEndQuestion` is the id; log "call end asked, call apps seen 1". |
| `noQuestionWhenNoAppHeldAMicrophone` | Quiet snapshots for 60 s of looks: reads happen, never a question. |
| `inPersonNeverLooks` | In person: `watchCall()` reads 0 times; `answerCallEnd` is `.ignored`. |
| `noReadAfterStop` | After `stop()`, `watchCall()` reads nothing; status has no question. |
| `filesUntouchedUntilStop` | `meeting.json` bytes and channel frames are the same before the question, after it and after `answerCallEnd(.stop)`; phase is still `.recording`; `stop()` then writes `stop_reason` "manual". |
| `keepClearsQuestion` | `.keptRecording`; question nil; log "call end answer keep". |
| `answerAfterStopIgnored` | Ask, `stop()`, answer: `.ignored`. |
| `earlierRecordingsAnswerIgnored` | Ask in A, stop, start B, ask in B; answer `.stop` with A's id: `.ignored`; with B's: `.stopRecording`. |
| `withdrawnInStatus` | Asking, then holding: status question nil; log "call end question withdrawn". |
| `logLinesCarryNoNamesOrPids` | No log message contains "200", "201", "USB Camera", "usb-1", "Test Microphone". |

`MacRecorderSharedWatchTests` (24w through the shared look):

| Test | Proves |
|---|---|
| `watchCallSwitchesAsFollowDoes` | 24w's `automaticNoneAtStartLooksUntilFound` script through `watchCall()`: switch targets `["usb-1"]` after the third look, "call microphone switched, rule appeared" logged. |
| `watchCallDoesNotFeedFollowerWhenItWouldNotLook` | Explicit choice, near not silent, another app on usb-1: `watchCall()` reads (call end), but `status().microphoneOffer` stays nil and `takeSilenceNotification()` stays nil after near goes silent until a look while silent. |
| `followCallMicrophoneDoesNotWatchCallEnd` | Holding then quiet for 20 s using only `followCallMicrophone()` (Automatic, none at Start, so it reads): no question ever. |
| `countLineOnceWithBothEntryPoints` | Mixed `watchCall()` and `followCallMicrophone()` calls: one "call audio look" line. |

The 24w suites (`MacRecorderFollowTests`, `CallMicrophoneFollowerTests`,
`MacRecorderSilenceNotificationTests`, `MacRecorderNearSwitchTests`) run
unchanged and must pass: they are the proof that 24w's behaviour is
unchanged.

### 6.3 App tests (`apps/macOS/Tests/RecorderCallEndTests.swift`)

`@MainActor @Suite(.serialized) struct RecorderCallEndTests`, `@testable
import EarshotMac` only. No helper types inside the suite; private methods
only (a `makeModel(mode:)` like 24w's, and one that reads the delivered
`meeting.json` under `<root>/business/<the one folder>/`). Every test records
in **Call** mode unless its name says in person, uses the default Automatic
choice with no start notice (so 24w's follower never switches), and drives
time only with `passTimeForTesting` and looks only with `followForTesting`
or `pollTickForTesting`. No `Task.sleep`, no waiting on the real poll.
Texts are the literals of 4.1.

Script used below, "call then end": `startTapped`; `passTimeForTesting(1)`;
`setOtherAppMicrophoneForTesting("USB Camera")`; `followForTesting`;
`setOtherAppMicrophoneForTesting(nil)`; `followForTesting` (quiet starts);
`passTimeForTesting(10)`; `followForTesting`.

| Test | Proves |
|---|---|
| `questionAfterCallEnds` | After the script, minus the last two steps: `callEndQuestionText == nil`. After `passTimeForTesting(10)` and a look: `== "The call seems to have ended. Stop the recording?"`; after settling, `callEndPostedForTesting.count == 1` and `callEndPreparedForTesting == 1`. |
| `nineSecondsIsNotEnough` | Quiet look, `passTimeForTesting(9)`, look: no question. |
| `mutedAppPlayingAsksNothing` | Microphone then `setOtherAppPlayingForTesting(true)` with the name nil; six rounds of `passTimeForTesting(10)` + look: no question, nothing posted. |
| `notificationsOffMenuStillAsks` | `setNotificationsAllowedForTesting(false)`; the script: the line shows, nothing posted. |
| `menuStopStopsLikeStopButton` | `callEndStopTapped()`: `activityName == "idle"`; the delivered `meeting.json` has `stop_reason` "manual"; one withdrawal recorded. |
| `menuKeepKeepsRecording` | `callEndKeepTapped()`: still recording, line nil, one withdrawal; `passTimeForTesting(30)` + look: no question; microphone again, look, gone, look, `passTimeForTesting(10)`, look: line again, two posts. |
| `notificationStopAnswer` | `notificationAnswered(actionIdentifier: "earshot-call-end-stop", questionID: callEndQuestionID!)`: idle. |
| `notificationDefaultActionIsNoAnswer` | The default action identifier: still recording, line still shown. |
| `answerAfterStopDoesNothing` | Keep the id; `stopTapped()`; one withdrawal; start a second Call recording; answer Stop with the old id: still `"recording"`. |
| `microphoneTakenAgainWithdraws` | Question up; microphone again; look: line nil, one withdrawal. |
| `inPersonNeverAsks` | In person; the script: no line, `activityReadsForTesting == 0`. |
| `pollTickWatchesEveryFourthTick` | Call recording, audio pushed: `pollTickForTesting(1)`, `(2)`, `(3)`: reads 0; `pollTickForTesting(4)`: reads 1. |
| `watchStopsWhenRecordingStops` | After `stopTapped()`, `followForTesting()`: reads unchanged, `followTask == nil`. |

How the four recent CI losses are avoided:

1. **Nested helper isolation:** no type is declared inside a test suite;
   the box, clock and input are top-level DEBUG types in the app.
2. **A kind of meeting the code skips:** every positive test is a Call
   recording; in-person appears only in the negative test whose point is the
   skip. The synthetic snapshot's other process has pid 2 and `ownPID` 1,
   so it is never treated as earshot itself.
3. **Text the code does not produce:** the app tests assert only the
   literals that `CallEndTextTests` pins in core, and model state
   (`activityName`, counts, ids), not composed sentences.
4. **Timing:** the 10 s are on `TestClock`, moved by the test; the real poll
   loop never looks (`followTicksEnabled` false); `passTimeForTesting`
   pushes audio in the same synchronous step as it moves the clock, so the
   real poll's stall check (5 s) never sees a gap; notification tasks are
   awaited, not slept on.

24w's `RecorderMicrophoneFollowTests` runs unchanged and must pass (its
looks now go through `watchCall()`).

### 6.4 Acceptance criteria to tests

| Criterion | Tests |
|---|---|
| Call mode only; notes apps holding a microphone at Start or later | `appHeldAtStartIsWatched`, `appTakenLaterIsWatched`, `inPersonNeverLooks`, `inPersonNeverAsks` |
| Ended after ~10 s with neither microphone nor audio; quit counts; muted-but-playing does not end | `asksTenSecondsAfterTheLastSign`, `quitAppCountsAsEnded`, `mutedPlayingAudioNeverAsks`, `mutedKeepingMicrophoneNeverAsks`, `playingResetsQuietTime`, `everyWatchedAppMustBeQuiet`, `nineSecondsIsNotEnough`, `mutedAppPlayingAsksNothing` |
| Asks in a notification and the menu; menu asks without notifications | `questionAfterCallEnds`, `notificationsOffMenuStillAsks`, T4, T6 |
| Stop as the Stop button; Keep or no answer keeps recording; nothing stops on its own | `menuStopStopsLikeStopButton`, `notificationStopAnswer`, `menuKeepKeepsRecording`, `notificationDefaultActionIsNoAnswer`, `filesUntouchedUntilStop` (stop only on `stop()`) |
| Microphone taken again withdraws from both places | `microphoneTakenAgainWithdraws` (core and app), `withdrawnInStatus`, T5 |
| After Keep, asks again only after a new call ends | `keepWaitsForANewCall`, `menuKeepKeepsRecording` |
| No question without another app's microphone, none in person | `noQuestionWithoutAMicrophoneApp`, `noQuestionWhenNoAppHeldAMicrophone`, `ownProcessIgnored`, `inPersonNeverAsks` |
| One watcher; interval and cost stated; stops at stop; 24w unchanged | `MacRecorderSharedWatchTests`, `pollTickWatchesEveryFourthTick`, `noReadAfterStop`, `watchStopsWhenRecordingStops`, the unchanged 24w suites, section 2.3, T9 |
| Other apps' activity in memory only, counts only, no app named | `logLinesCarryNoNamesOrPids`, `CallEndTextTests` (no description conformances, no names), T8 |
| Files unaffected until stop | `filesUntouchedUntilStop` |
| iPhone unchanged; no entitlement or dependency; app tests do not import EarshotCore | the file list (section 3), the verifier's diff check, `make check`'s import checks |
| Added: an answer to another recording's question never stops the running one | `earlierRecordingsAnswerIgnored`, `answerAfterStopDoesNothing` |
| Added: no notification is left behind after a stop or quit | `menuStopStopsLikeStopButton`, `answerAfterStopDoesNothing` (withdrawal recorded), T7 |
| Added: the poll loop's body schedules the look | `pollTickWatchesEveryFourthTick` |

## 7. Verification

### 7.1 In the sandbox

A `make check` baseline may be running in this tree; run one `make check`
after the implementation, not several. Before it, the focused runs:

```sh
cd apps/EarshotCore && swift test --filter 'CallEnd|SharedWatch|MacRecorderFollow|CallMicrophoneFollower|MacRecorderSilence|MacRecorderNearSwitch'
make check
git diff --stat 4e206f5   # the brief's commit; files only as section 3 lists
grep -rn "import EarshotCore" apps/macOS/Tests/RecorderCallEndTests.swift   # must print nothing
git diff 4e206f5 -- apps/macOS/Support apps/iOS apps/Shared .github bin python tests etc install.sh   # must be empty
```

The verifier also reads: the loop in `startPolling()` is one call to
`pollTick(ticks, watching: self.followsOnTick)`; `followCallMicrophone()`
behaves as before (4.3); `didReceive` reads its strings before any `await`.

### 7.2 What CI's macOS job proves

That the app compiles in Swift 6 strict concurrency with the new delegate
method, the main-actor handler and the closures in `CallEndNotifier`; and
that `RecorderCallEndTests` and 24w's `RecorderMicrophoneFollowTests` pass
with the synthetic input. It does not prove anything about Core Audio,
notifications on screen, or call apps (no audio hardware, no UI).

### 7.3 Device checks (`apps/LIVE-CHECKLIST.md`, new "Step 24t: End-of-call prompt" section after "Step 24u")

Preamble: a TestFlight Mac build made after step 24t was merged; Zoom and
Microsoft Teams installed, a second person or device to join calls,
notifications for earshot allowed with style Alerts (System Settings >
Notifications > earshot), Console filtered on subsystem `earshot` with Info
messages. Delete the meetings afterwards.

- [ ] **T1. Zoom, Record before joining, muted.** Call, title "Zoom end",
      Record, then join a Zoom meeting. → Console shows "call audio look,
      other process objects N" with N greater than 0. Mute in Zoom and stay
      muted for a minute while the other side talks, then stays silent for
      30 s. → No question. Note whether the menu bar's microphone indicator
      stayed on while muted, and report it. Unmute, talk, leave the
      meeting (Zoom stays open). → Within about 10 to 14 s the menu window
      shows "The call seems to have ended. Stop the recording?" with Stop
      and Keep Recording, and a notification "The call seems to have
      ended" appears with the same two actions. Console: "call end asked,
      call apps seen <n>". Click Stop in the notification. → The recording
      saves as with the Stop button; `meeting.json` `stop_reason` is
      `manual`; the notification is gone from Notification Center.
- [ ] **T2. Teams, the same.** Repeat T1 with Microsoft Teams. Report
      whether a question came while muted.
- [ ] **T3. Keep Recording.** In a Zoom or Teams call recording, leave the
      meeting, wait for the question, click Keep Recording in the menu
      window. → The line and the notification go; the recording runs. Wait
      a minute. → No question. Join a meeting again, then leave. → The
      question comes again 10 to 14 s later. Stop with the menu window's
      Stop under the question. → Saved, `stop_reason` `manual`.
- [ ] **T4. Answer from Notification Center.** Get the question, let the
      banner go, open Notification Center and choose Keep Recording (under
      Options if shown as a banner). → The menu window's line goes, the
      recording runs. Report how the actions were shown.
- [ ] **T5. Rejoin before answering.** Leave, wait for the question, join
      again without answering. → Within about 2 s of the call app taking
      the microphone the line goes from the menu window and the
      notification from Notification Center. Console: "call end question
      withdrawn".
- [ ] **T6. Notifications off.** Turn off earshot's notifications, repeat
      leaving a call. → The menu window asks; no notification. Turn them
      back on.
- [ ] **T7. Stop or quit with a question open.** Get the question; press
      the main Stop (or Quit earshot). → The notification is gone from
      Notification Center.
- [ ] **T8. Browser call and no call.** Record a call held in a browser tab
      while another tab plays music; end the call. → A question either
      comes after the music stops for 10 s or not at all; report which.
      Record 2 minutes in Call mode with no call app open, and a recording
      in person during a call. → No question in either. In Console over
      T1 to T8: no app name, bundle ID or process number; the only call-end
      lines are "call end asked, call apps seen <n>", "call end question
      withdrawn", "call end watch rearmed", "call end answer
      <stop|keep|ignored>".
- [ ] **T9. Cost.** During a 10-minute call recording, Activity Monitor's
      CPU for earshot. → Under 2 % on average, about what it was before
      this step.
- [ ] **T10. Step 24w unchanged.** Repeat 24w's W1. → The same result as
      before this step.

## 8. Deviations

- **The watch looks throughout every Call recording**, where 24w looked only
  while one of its rules could act. The brief asks for this ("one watcher
  ... how often it looks for this step's purpose"); 24w's own decisions are
  unchanged.
- **Process ids are held for the recording's length**, not one decision.
  The brief's privacy line says "held in memory for the decision only";
  for this rule the decision spans the recording. They are never stored,
  logged or shown, and are dropped at stop. Recorded in the DESIGN text
  (5.9).
- **A Stop answer to a withdrawn question is ignored** (5.3). The brief
  does not say; this is the conservative reading of "nothing stops
  without the user's action" on a question no longer shown.
- **The category is registered at Call start**, not at launch as Apple
  suggests, to keep the existing rule that nothing touches the notification
  center at launch (2.4).
- **`forTesting` uses a `TestClock`** in place of `SystemClock`; identical
  until a test moves it. No existing test is edited.

## 9. Out of scope

- A menu-bar symbol or sound to draw attention to the question.
- Naming the call app, or treating apps differently (Zoom vs a browser).
- Calendar-based or cloud end-of-meeting signals (decision 1).
- A cheaper process-only HAL read (2.3).
- Anything on the iPhone.
- What to do if the device checks show a call app stops its output while
  muted and silent: a follow-up could lengthen the quiet time for the case
  where the microphone was released first. Decided after T1/T2.

## Orchestrator additions (2026-12-09)

- `TestClock` can be frozen (`freeze()`, via `freezeClockForTesting()`): a fixed
  base plus the offset, so real time cannot move it. Only `RecorderCallEndTests`
  freezes it (in `makeModel`); every other test keeps `Date() + offset`, which
  with offset 0 is the system clock as before.
- LIVE-CHECKLIST: T2 spells out the whole of T1 for Teams; T3 is done once with
  Zoom and once with Teams.
- The Core test `watchCallDoesNotFeedFollowerWhenItWouldNotLook` is renamed
  `watchCallReadsForCallEndWhereFollowWouldNot`; it checks only what it proves
  (`followCallMicrophone()` does not read, `watchCall()` does, 24w changes nothing).

