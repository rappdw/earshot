# Step 24w: Call microphone after Start

**For the operator, before this step is worth anything on a device.** Step
24n's device check N2 is still unticked. Nobody has seen yet whether a
**sandboxed** earshot can see other apps' microphone use (Core Audio process
objects). The 2026-12-08 recording is consistent with either cause: Zoom
opened the webcam after Start, or the sandbox hides Zoom from earshot. This
plan fixes the first cause fully. Under the second cause, earshot never sees
another app, so it never switches and never offers a switch. The silence
warning and its new notification still work, because they depend only on
earshot's own samples. This step adds one Console line that settles the
question ("call audio look, other process objects N", a count only). The
first device check (W1) asks for it. If N is 0, the operator decides on a
follow-up. The option I see is a weaker per-device signal
(`kAudioDevicePropertyDeviceIsRunningSomewhere`, rejected for the Start
choice in 24n 2.2), used only to offer a switch when the near channel is
silent. **Recommendation: build this step as planned and run W1 first.**

No decision in `apps/DESIGN.md` section 2 changes. No new entitlement,
Info.plist key or permission prompt is needed. The step is planned as one
step. If it fails verification twice on the app layer, it splits cleanly
into A (EarshotCore, fakes, core tests) and B (capture, model, view,
notification, app tests, docs).

The shapes that matter most:

- **How earshot looks again: a timer, not a Core Audio listener.** While a
  Call recording runs, the menu model asks the recorder to follow about
  every 2 s (every 4th poll tick of the existing 0.5 s poll). The recorder
  reads the HAL only when a rule could act: Automatic after "No call
  microphone found", or any choice while the near channel is silent. Once
  the recording has switched, it never reads again. When the recording
  stops, the poll stops. One look is the same read step 24n does at Start.
- **The switch is make-before-break.** The new device's IO starts while
  the old one keeps recording. On the writer queue, when the new device's
  first buffer arrives, earshot does four things in order. It flushes the
  old near output, pads the near file with zeros for the measured gap (or
  drops the overlap), stops the old device and writes the new device's
  samples. The far channel is never touched. If the new device fails to
  start, or gives no audio within 2 s, it is stopped and the old device
  carries on as if nothing happened.
- **Time before the switch is kept as recorded.** Nothing earlier in
  `near_me` is rewritten.
- **All rules live in EarshotCore:** `CallMicrophoneFollower` (pure),
  `NearSwitchGap` (pure), and `MacRecorder.followCallMicrophone()`,
  `useOfferedMicrophone()`, `nearSourceChanged(gapFrames:)` and
  `takeSilenceNotification()`. They are tested on Linux with
  `FakeMacCaptureInput`.

## 1. Outcome

A Call recording on Automatic that found no call microphone at Start keeps
looking. As soon as another app is using a pickable microphone (by step
24n's ordering), the near channel moves to it. The menu window's line
changes from "No call microphone found; recording X." to "The recording
moved to Y, the microphone the call is using." Automatic also moves when
the near channel has been silent for 30 s and another app is using a
different microphone.

An explicit choice (System default or a named device) is never moved by
earshot. When it is silent and another app uses a different microphone,
the warning names that microphone and a "Switch to Y" button moves this
recording. The setting is not changed.

Every recording switches at most once and never switches back. After a
switch, `near_device` names the new microphone. Two new additive fields
record the earlier one and when the switch happened. `near_me` and
`far_remote` stay sample-aligned: the gap is filled with zeros and nothing
on the far channel moves. The silence warning is also posted as a
notification once per recording, when notifications are allowed. In-person
recordings and the iPhone are unchanged.

## 2. Findings

### 2.1 The code as it is (read on this branch, ab8fceb + brief)

- **`MacRecorder`** (`apps/EarshotCore/Sources/EarshotCore/MacRecorder.swift`)
  - **Writes.** It owns the WAV writers and counts frames per channel.
    `append` runs under the recorder lock, called from the capture's
    writer queue.
  - **The silence warning** is computed in `status()` from `frames[.near]`
    and `nearPeakMagnitude` (step 24n). `MacCaptureDevices` carries only
    `microphone` (name) and `microphoneNotice`.
  - **`meeting.json`** is written at Start and at Stop. `MeetingRecord`
    keeps unknown keys, and `record[field:]` sets one, keeping position
    for an existing key and appending a new key at the end.
- **`AudioCapture`** (`apps/macOS/App/Capture/AudioCapture.swift`)
  - **Each source is its own `DeviceIO`** with its own `SourceProcessor`,
    all running on one serial `writerQueue`. In a call the tap aggregate
    feeds `.far` and the microphone feeds `.near`.
  - **Alignment.** Both are placed on one time 0 by host time at their
    first buffer (`StartAlignment`, `LeadingAdjustment`). After that each
    keeps its own timeline (`CaptureTimeline` fills IO gaps up to 5 s).
    So near and far stay aligned only because each device keeps
    delivering continuously. Drift between the two clocks is accepted
    (`AlignmentTolerance`: offset -50..150 ms, spread 40 ms).
  - **Output.** Each output is a `RecorderChannelOutput` (a resampler to
    16 kHz Int16) feeding the sink. Its `finish()` flushes the resampler
    tail.
  - **Microphone loss.** `InputLossWatch` watches the Start microphone and
    calls `sink.inputLost(.microphone)`, which stops the recording.
  - **The stall watchdog.** `MacRecorder.checkInputs` stops a recording
    whose channel has had no samples for 5 s.
- **`CoreAudioHAL.processInputUses()`** (step 24n) reads every process
  object (PID, running input, running output, input-scope devices with
  sub-devices) and never logs. `CallMicrophone.inUse` turns that into
  pickable devices, best first.
- **`MacRecorderModel.pollOnce`** runs every 0.5 s on the main actor and
  sets `silenceWarningText`. `microphoneNoticeText` is set only once,
  after Start. `RecorderMenuView`'s `.recording` content shows both.
- **`MacNotifications`** posts only when authorization is `.authorized` or
  `.provisional`. It never asks during a recording: `askOnce()` runs after
  a recording is saved. The silence notification reuses `post`'s check and
  adds no prompt.
- **The `AudioCapture` notice switch must change.** Its logging switch
  (`switch resolution.notice { case nil, .noCallMicrophone?, .severalInUse? }`)
  stops being exhaustive once `CallMicrophoneNotice` gains cases (4.1).
  Add the new cases there, mapped to `.found`, with a comment that they
  never occur at Start.
- **Existing tests stay valid.** `MacRecorderTests` asserts the exact
  `meeting.json` key list for a recording without a switch, and the new
  keys appear only after a switch. `MacRecorderSilenceWarningTests`
  constructs `MacRecordingWarning.silentMicrophone(deviceName:)`, which is
  why that case is kept unchanged and the "other microphone" form is a new
  case.

### 2.2 Why make-before-break, and why gap-from-host-time

Three ways of switching the near source were considered.

1. **Stop the old device, then start the new one.** This leaves a hole
   whose length is the device start time. If the new device fails, the
   old one has to be restarted, and a failed restart leaves near with no
   source. The stall watchdog would then stop the recording after 5 s,
   which the brief forbids. Rejected.
2. **Start the new device and cut over at its first buffer (chosen).**
   - **Failure is free.** A failure before the cut leaves the old device
     untouched.
   - **The cut happens on the writer queue,** the same serial queue that
     already orders every append, so the old output's flush, the gap and
     the new samples land in that order with no lock juggling.
   - **The device can be shared.** Core Audio input devices allow more
     than one client: earshot opens the call app's device next to it,
     exactly as it opens the microphone today.
3. **How to size the gap.**
   - **(a) Re-place the new device on time 0 by host time**
     (`StartAlignment` again). This re-anchors near to the host clock. It
     moves near against far by the old microphone's accumulated drift
     (up to about 0.2 s an hour at 50 ppm). That is a step change in the
     near/far offset at the switch.
   - **(b) Measure only the gap (chosen).** The gap is the host time
     between the end of the last old buffer written and the first sample
     of the first new buffer, in 16 kHz frames. The near/far offset just
     after the switch then equals the offset just before it (within one
     frame), which is what step 24o's mix and labels need. The offset
     keeps drifting at the new device's rate, as it does today. The gap
     is normally a few ms either way. Because of make-before-break the
     new buffer can overlap the last old one by up to one IO buffer, so
     a negative gap drops that many frames from the start of the new
     audio. It never removes recorded audio.
   - **Clamps.** The gap is clamped to [-1600, +80 000] frames (-0.1 s to
     +5 s). More overlap than 0.1 s is impossible in a sane HAL. A gap of
     more than 5 s means the old device had stalled, which the watchdog
     already handles.
   - **Arithmetic.** It is done in `Double`. A probe (2.5) confirmed that
     `UInt64` subtraction is the pitfall when the new buffer starts before
     the old one ended.

### 2.3 Why a timer, and what it costs

- **The listener alternative.** A Core Audio listener would need
  `kAudioHardwarePropertyProcessObjectList` plus a listener per process on
  `IsRunningInput` and `Devices`, re-registered as processes come and go.
  24n's sources report listener storms (9+ events a second). Whether a
  sandboxed app may register listeners on other processes' objects is also
  unknown.
- **The timer.** A 2 s timer needs nothing new from the HAL. It runs the
  exact reads that Start already makes (gate G3 and step 24n), so it is
  deterministic and tested with a fake.
- **Cost per look.** One look is:
  - `processInputUses()`: 1 list read, plus 3 reads per process object,
    plus the device reads for processes running input;
  - `allDevices()`: 1 list read, plus 4 reads per device;
  - the default input.

  On a Mac with about 30 audio clients and 10 devices that is roughly 130
  property reads. Each is a message to `coreaudiod` costing tens of
  microseconds, so a look takes a few milliseconds, every 2 s, off the
  main thread.
- **When it runs.** Only while a rule can act:
  - Automatic, after "No call microphone found";
  - any choice, while the near channel is silent.

  A normal call with a working microphone does no looking at all.
- **Not measured here.** This needs a Mac. W9 checks that earshot's CPU
  stays flat.
- **A probe or tick timing could not be measured either.** The detection
  delay is up to 2 s after the call app opens its microphone, plus the
  cut-over (normally under 50 ms).

### 2.4 Permissions, sandbox and privacy

- **No permission or entitlement changes.** Opening a second input device
  uses the same `com.apple.security.device.audio-input` entitlement and
  the same TCC microphone grant, which is per app, not per device.
  `apps/macOS/Support/` is not touched.
- **Unknown, as in 24n:** whether the sandbox shows other processes' objects
  (see the top of this plan). The new Console line, "call audio look,
  other process objects N", is logged once per recording at its first
  look. It carries the count of process objects whose PID is not
  earshot's. It is a count only, which the privacy rules allow (24n logged
  counts and outcome words).
- **Privacy.**
  - **Held for one decision.** `AudioActivitySnapshot` is held only for
    one `observe` call. The follower keeps device UIDs and names only.
  - **No names or PIDs in logs.** Nothing logs a process, PID or bundle
    ID, and `LogMessage` cannot carry a String.
  - **Device names stay where they already are.** The recorder's state
    holds them, and the menu window, the notification and `meeting.json`
    show them, as `near_device` and the warning already do.

### 2.5 Checked in this sandbox

- `swift --version`: 6.0.3.
- **Probe** (`swiftc -swift-version 6`, a scratch file, deleted):
  - The gap formula
    `Int(min(80_000, max(-1_600, ((Double(next) - Double(prev)) / 1e9 * 16_000).rounded())))`
    gives 160 for +10 ms, -160 for -10 ms, 80 000 and -1 600 at the clamps.
    Half a frame rounds away from zero, to 1.
  - A plain `Sendable, Equatable` struct is not
    `CustomStringConvertible`, which the privacy test relies on.
  - Adding requirements to a class-bound protocol is source-breaking for
    every conformer, which is why the three conformers are listed in
    section 3.
- **Read.** `apps/contract/api-v1.md` section 14 is unchanged by this
  step. `AlignmentTolerance` in `AlignmentProbe.swift` was read for 2.2.
- **Not checkable here** (needs a Mac, a call app and a second
  microphone). Planned from 24n's sources and the device-proven code in
  `AudioCapture`:
  - opening a device a call app is using;
  - the first-buffer latency of a newly started device (assumed under
    2 s; usually under 0.1 s);
  - whether `AudioDeviceStop` of the old device while the new one runs
    disturbs anything;
  - the real gap sizes.

  W1 to W10 check them.

## 3. Files

EarshotCore (sandbox-tested):

| File | Change |
|---|---|
| `Sources/EarshotCore/CallMicrophoneFollow.swift` (new) | `AudioActivitySnapshot`, `CallMicrophoneFollower`, `MicrophoneFollowRule`, `MicrophoneFollowAction`, `NearSwitchGap`. |
| `Sources/EarshotCore/CallMicrophone.swift` | `CallMicrophoneNotice` gains `.moved(deviceName:)` and `.couldNotSwitch(deviceName:keptName:)`. |
| `Sources/EarshotCore/MacRecorder.swift` | Protocol additions (4.3); `MacCaptureDevices.microphoneUID`; `MacRecordingStatus.microphoneOffer`; follower state; `followCallMicrophone`, `useOfferedMicrophone`, `nearSourceChanged`, `takeSilenceNotification`; silence measured since the last switch; near drop. |
| `Sources/EarshotCore/MacRecorderText.swift` | `MacRecordingWarning.silentMicrophoneOtherInUse`, `notificationTitle`, `notificationBody`, `switchButtonTitle(deviceName:)`. |
| `Sources/EarshotCore/MeetingRecord.swift` | `setNearSwitch(to:from:atSeconds:)`, readers `nearDeviceAtStart`, `nearSwitchSeconds`, key constants. |
| `Tests/EarshotCoreTests/Fakes/FakeMacCaptureInput.swift` | Scripted snapshots and switch outcomes; counters (6.3). |
| `Tests/EarshotCoreTests/CallMicrophoneFollowerTests.swift` (new) | The pure rules. |
| `Tests/EarshotCoreTests/NearSwitchGapTests.swift` (new) | The gap arithmetic. |
| `Tests/EarshotCoreTests/MacRecorderFollowTests.swift` (new) | Through `MacRecorder`: switching, failure, looking only when needed, record fields. |
| `Tests/EarshotCoreTests/MacRecorderNearSwitchTests.swift` (new) | Sample alignment of `near_me.wav` across a switch. |
| `Tests/EarshotCoreTests/MacRecorderSilenceNotificationTests.swift` (new) | Once per recording, offer text, re-arm after a switch. |
| `Tests/EarshotCoreTests/MeetingRecordNearSwitchTests.swift` (new) | The new fields and key order. |

App layer (compiled and tested by CI's macOS job):

| File | Change |
|---|---|
| `apps/macOS/App/Capture/AudioCapture.swift` | `controlLock`; `Session.nearIO`, `nearProcessor`, `micUID`; `SourceProcessor` end-time tracking, `detach()`, standby cut-over; `switchMicrophone(toUID:)`; `microphoneUID`; notice switch made exhaustive; stop waits for a switch. |
| `apps/macOS/App/Recorder/MacAudioInput.swift` | `audioActivity()`, `switchMicrophone(to:)`, `microphoneUID` in `MacCaptureDevices`. |
| `apps/macOS/App/Recorder/MacRecorderModel.swift` | Follow every 2 s; notice, warning and offer refreshed per poll; `useOfferedMicrophone()`; silence notification. |
| `apps/macOS/App/Recorder/RecorderMenuView.swift` | The "Switch to Y" button under the warning. |
| `apps/macOS/App/Transcription/MacNotifications.swift` | `post(silence:)`. |
| `apps/macOS/App/Recorder/RecorderDebugSupport.swift` | `SyntheticCaptureInput` snapshot and switch; model seams (5.9). |
| `apps/macOS/Tests/RecorderMicrophoneFollowTests.swift` (new) | App wiring tests. |

Docs: `apps/DESIGN.md` (4.2 row unchanged; 4.3 "Capture files", "Silence
warning", "`meeting.json` on the Mac"; 4.5 the microphone bullet, as in 5.10),
and `apps/LIVE-CHECKLIST.md` (24n's N3 reworded; a new "Step 24w" section, 7.3).

Not touched: `apps/iOS`, `apps/Shared`, `apps/macOS/Support`,
`apps/project.yml`, `apps/ci`, `.github/`, `bin/`, `python/`, `tests/`,
`etc/`, `install.sh`, `CoreAudioHAL.swift` (its reads already suffice),
`MicrophoneChoice.swift`, `MicrophoneSettingsSection.swift`.

## 4. Interfaces

### 4.1 `CallMicrophoneFollow.swift` and notice cases (EarshotCore)

```swift
/// What Core Audio says about audio use at one moment. Read by the capture
/// (MacCaptureInput.audioActivity), held for one decision, never stored,
/// logged or shown. Step 24t can read the same snapshot.
public struct AudioActivitySnapshot: Sendable, Equatable {
    public var processes: [AudioProcessInputUse]
    public var devices: [AudioDeviceInfo]
    public var defaultUID: String?
    public var ownPID: Int32
    public init(processes: [AudioProcessInputUse], devices: [AudioDeviceInfo],
                defaultUID: String?, ownPID: Int32)
    public static let empty: AudioActivitySnapshot   // [], [], nil, 0
    /// Process objects whose pid != ownPID (for the one count log line).
    public var otherProcessCount: Int { get }
}

/// Why a switch happened; logged as a word.
public enum MicrophoneFollowRule: String, Sendable, CaseIterable {
    case appeared   // Automatic, Start found none, an app started using a microphone
    case silent     // Automatic, silent 30 s, an app uses a different microphone
    case offered    // explicit choice, the user pressed Switch
}

public enum MicrophoneFollowAction: Sendable, Equatable {
    case none
    case switchTo(AudioDeviceInfo, MicrophoneFollowRule)
}

/// The rule for looking again during a Call recording (step 24w). Pure.
public struct CallMicrophoneFollower: Sendable, Equatable {
    public enum Policy: Sendable, Equatable { case automatic, explicit }

    /// .automatic -> .automatic; .systemDefault and .device -> .explicit.
    public init(choice: MicrophoneChoice, startNotice: CallMicrophoneNotice?,
                currentUID: String, currentName: String)

    public let policy: Policy
    public private(set) var currentUID: String
    public private(set) var currentName: String
    /// True after a successful switch; nothing more happens in this recording.
    public private(set) var hasSwitched: Bool
    /// The target of a switch that has been asked for and not finished.
    public private(set) var pending: AudioDeviceInfo?
    /// Explicit policy only: the microphone the warning offers, or nil.
    public private(set) var offer: AudioDeviceInfo?
    /// A look has happened while the near channel was silent.
    public private(set) var lookedWhileSilent: Bool
    /// Devices a switch to which failed in this recording; never tried or offered again.
    public private(set) var refusedUIDs: Set<String>

    /// Whether a look can change anything now (5.2).
    public func needsLook(nearSilent: Bool) -> Bool
    /// Applies the rules to one snapshot (5.3). Sets `pending` when it returns .switchTo.
    public mutating func observe(_ snapshot: AudioActivitySnapshot, nearSilent: Bool) -> MicrophoneFollowAction
    /// The user pressed Switch: .switchTo(offer, .offered) and sets `pending`, or .none.
    public mutating func acceptOffer() -> MicrophoneFollowAction
    /// Ends `pending`. Success: current becomes the target, hasSwitched, offer nil.
    /// Failure: the target's uid joins refusedUIDs; offer nil if it was the target.
    public mutating func switchFinished(succeeded: Bool)
}

/// The near file across a switch of microphone.
public enum NearSwitchGap {
    public static let maxGapFrames = 80_000      // 5 s at 16 kHz
    public static let maxOverlapFrames = 1_600   // 0.1 s
    /// Host-time ns just after a buffer: firstSampleNanos + frames / sampleRate * 1e9 (rounded).
    public static func endNanos(firstSampleNanos: UInt64, frames: Int, sampleRate: Double) -> UInt64
    /// round((next - previousEnd) / 1e9 * 16000), computed in Double, clamped to
    /// [-maxOverlapFrames, maxGapFrames]; 0 when not finite. > 0: zeros to write;
    /// < 0: frames of the new audio to drop.
    public static func frames(previousEndNanos: UInt64, nextStartNanos: UInt64) -> Int
}
```

None of these conform to `CustomStringConvertible`, `CustomDebugStringConvertible`
or `Codable`.

`CallMicrophoneNotice` gains two cases. The messages are exact:

```swift
case moved(deviceName: String)
// "The recording moved to \(name), the microphone the call is using."
case couldNotSwitch(deviceName: String, keptName: String)
// "earshot could not switch to \(name); still recording \(kept)."
```

### 4.2 `MacRecordingWarning` (EarshotCore, `MacRecorderText.swift`)

```swift
public enum MacRecordingWarning: Sendable, Equatable {
    case silentMicrophone(deviceName: String)                                   // unchanged
    case silentMicrophoneOtherInUse(deviceName: String, otherName: String)     // new
    public var message: String { get }
    public static let notificationTitle = "Your side of the call is not being heard"
    public var notificationBody: String { get }
    public static func switchButtonTitle(deviceName: String) -> String  // "Switch to \(name)"
}
```

The texts are exact:

- `silentMicrophoneOtherInUse.message`: "\(name) has sent no sound for 30
  seconds, so your side of the call is not being heard. Another app is using
  \(other). earshot is still recording."
- `silentMicrophone.notificationBody`: "\(name) has sent no sound for 30
  seconds. earshot is still recording. Open earshot in the menu bar to see
  more."
- `silentMicrophoneOtherInUse.notificationBody`: "\(name) has sent no sound
  for 30 seconds. Another app is using \(other). Open earshot in the menu
  bar to switch to it."

### 4.3 `MacRecorder.swift` (EarshotCore)

```swift
public protocol MacCaptureSink: AnyObject, Sendable {
    func append(_ samples: [Int16], channel: MeetingChannel)
    func inputLost(_ source: CaptureSource)
    /// The near channel's source changed (a switch of microphone): what follows
    /// comes from another device. gapFrames > 0: write that many zeros first;
    /// < 0: drop that many of the near samples that follow. Called on the
    /// capture's serial queue, between appends.
    func nearSourceChanged(gapFrames: Int)
}

public protocol MacCaptureInput: AnyObject, Sendable {
    func startCapture(...) throws -> MacCaptureDevices   // unchanged
    func stopCapture()                                    // unchanged
    /// Reads the HAL now. Blocking, a few ms. Never logs.
    func audioActivity() -> AudioActivitySnapshot
    /// Blocking, up to about 2 s plus a device start. Moves the running call's
    /// near channel to `device` (matched by uid against the devices now
    /// connected). Returns true only after the cut-over, and only then has it
    /// called sink.nearSourceChanged. False leaves the old device recording.
    /// False when not recording, in person, or the device is the current one.
    func switchMicrophone(to device: AudioDeviceInfo) -> Bool
}

public struct MacCaptureDevices {
    public var microphone: String
    public var microphoneNotice: CallMicrophoneNotice?
    /// The resolved microphone's uid; "" when unknown.
    public var microphoneUID: String
    public init(microphone: String, microphoneNotice: CallMicrophoneNotice? = nil,
                microphoneUID: String = "")
}

public struct MacRecordingStatus {
    ... // unchanged fields
    /// Explicit choice, near silent: the name of the microphone "Switch to" moves to.
    public let microphoneOffer: String?
    public init(..., silenceWarning: MacRecordingWarning? = nil, microphoneOffer: String? = nil)
}

extension MacRecorder {
    /// Seconds between follow calls the app makes while recording.
    public static let followIntervalSeconds = 2
    /// Looks at other apps' microphones when a rule can act, and switches when
    /// one says so. Blocking; call off the main actor. Does nothing when not
    /// recording, in person, after a switch, or while a switch is pending.
    public func followCallMicrophone()
    /// Explicit choice: switches to the offered microphone. Blocking. True when
    /// the recording now uses it.
    @discardableResult public func useOfferedMicrophone() -> Bool
    /// The silence warning to post as a notification, once per recording (5.6).
    public func takeSilenceNotification() -> MacRecordingWarning?
}
```

New `State` fields: `follower: CallMicrophoneFollower?`,
`nearSilenceFromFrame: Int64 = 0`, `nearDropPending = 0`,
`silenceNotified = false`, `lookLogged = false`.

### 4.4 `MeetingRecord` (EarshotCore)

```swift
public static let nearDeviceAtStartKey = "near_device_at_start"
public static let nearSwitchSecondsKey = "near_switch_sec"
/// near_device = name (in place); near_device_at_start = previous (appended,
/// only if absent); near_switch_sec = atSeconds (appended). Nothing else moves.
public mutating func setNearSwitch(to name: String, from previous: String, atSeconds: Int)
public var nearDeviceAtStart: String? { get }
public var nearSwitchSeconds: Int? { get }
```

`meeting.json` after a switch: `"near_device": "USB Camera"`, and at the end of
the object `"near_device_at_start": "MacBook Air Microphone"` and
`"near_switch_sec": 74`. A recording without a switch has neither key. The
CLI and earlier apps ignore keys they do not know (DESIGN 4.2: additive).

### 4.5 App layer

- **`AudioCapture`**
  - `var microphoneUID: String` (like `microphoneName`).
  - `func switchMicrophone(toUID uid: String) -> Bool` (5.7).
  - A private `controlLock = NSLock()` is held by `switchMicrophone` and by
    `stop()`, so a stop waits for a switch in progress (at most about
    2.5 s).
- **`SourceProcessor`**
  - It keeps `lastEndNanos: UInt64?`, updated after every processed buffer
    with `NearSwitchGap.endNanos(firstSampleNanos: AudioConvertHostTimeToNanos(input.hostTime), frames: frames, sampleRate: rate)`.
  - `func detach() -> UInt64?` finishes its writers (flushing the
    resampler tail to the sink), sets `detached = true` so later
    `process` calls return at once, and returns `lastEndNanos`.
  - `configure` gains `cutover: ((UInt64) -> Void)? = nil`. When set, the
    processor is in standby. On its first buffer it calls
    `cutover(firstSampleNanos)` before writing, then writes that buffer
    normally.
  - `func cancelStandby() -> Bool` returns true if the cut-over already
    happened, and otherwise marks the processor cancelled (later buffers
    are ignored). Every one of these runs on `writerQueue`.
- **`MacAudioInput`**
  - `audioActivity()` returns
    `AudioActivitySnapshot(processes: CoreAudioHAL.processInputUses(), devices: CoreAudioHAL.allDevices(), defaultUID: <default input uid>, ownPID: Int32(getpid()))`.
  - `switchMicrophone(to:)` returns
    `capture?.switchMicrophone(toUID: device.uid) ?? false`, reading
    `capture` under its lock.
  - `startCapture` passes `microphoneUID: started.microphoneUID`.
- **`MacNotifications`**:
  `nonisolated static func post(silence warning: MacRecordingWarning) async`.
  It does what `post(_:)` does, with title
  `MacRecordingWarning.notificationTitle`, body `warning.notificationBody`
  and identifier `"earshot-silent-microphone"`. Update the type comment: a
  notification carries fixed text, and for this one a device name. It
  never carries a meeting title.
- **`MacRecorderModel`**
  - `private(set) var microphoneOfferName: String?`.
  - `func useOfferedMicrophone() async`.
  - A new trailing init parameter
    `notifySilence: @escaping @Sendable (MacRecordingWarning) async -> Void = { _ in }`.
    `live` passes `{ await MacNotifications.post(silence: $0) }`.
  - `@ObservationIgnored private var followTask: Task<Void, Never>?`.

## 5. Behaviour and edge cases

### 5.1 The follower exists only for Call recordings

`MacRecorder.start` creates it, only when `request.mode == .call`, in the
same `locked` block that sets `microphoneNotice`, from `request.microphone`,
`devices.microphoneNotice`, `devices.microphoneUID` and
`devices.microphone`. In person, `state.follower` is nil. Then
`followCallMicrophone`, `useOfferedMicrophone` and `takeSilenceNotification`
return at once (no HAL read). `State()` resets it on stop and abandon.

### 5.2 When a look happens (`needsLook`)

`needsLook(nearSilent:)` is true only when all of these hold:

- `!hasSwitched`
- `pending == nil`
- `(policy == .automatic && startNotice is .noCallMicrophone) || nearSilent`

`nearSilent` is the silence warning's condition (5.5). So:

- Automatic that found a microphone at Start, with sound, never looks.
- Explicit choices look only while silent.
- Nothing looks after a switch.

### 5.3 The rules (`observe`)

```
guard !hasSwitched, pending == nil → .none
if nearSilent { lookedWhileSilent = true }
found  = CallMicrophone.inUse(snapshot.processes, devices: snapshot.devices,
                              defaultUID: snapshot.defaultUID, ownPID: snapshot.ownPID)
usable = found without refusedUIDs
others = usable without currentUID
automatic:
  offer = nil
  A. startFoundNone, let c = usable.first, c.uid != currentUID → pending = c; .switchTo(c, .appeared)
  B. nearSilent, let c = others.first                          → pending = c; .switchTo(c, .silent)
  otherwise .none
explicit:
  offer = nearSilent ? others.first : nil
  .none
```

- **Rule A uses step 24n's ordering as is.** If the best device in use is
  the one being recorded, the call is already on the right microphone and
  nothing happens. A stays active, so a call app that later moves to
  another microphone is followed once.
- **Rule B can fire even when A is active.** If the best device is the
  current one but it is silent while another app uses a different
  microphone, B moves to that one.
- **No back and forth.** After one successful switch, `observe` and
  `acceptOffer` return `.none` for the rest of the recording.
- **A refused device** (its switch failed) is never tried or offered again
  in this recording. Other devices still can be.

### 5.4 `MacRecorder.followCallMicrophone()` and `useOfferedMicrophone()`

1. `locked`: return if the phase is not `.recording`, `follower` is nil,
   or `!follower.needsLook(nearSilent:)`.
2. Outside the lock, `let snapshot = input.audioActivity()`.
3. `locked`: return if the phase is no longer `.recording` or `follower`
   is nil. On the first look of the recording (`!lookLogged`), log
   `"call audio look, other process objects \(snapshot.otherProcessCount)"`.
   Then `action = follower.observe(snapshot, nearSilent:)` and store the
   follower. The snapshot is not kept.
4. If `.switchTo(target, rule)`, call `performSwitch(target, rule)` outside
   the lock.

`useOfferedMicrophone()` takes the lock, calls `follower.acceptOffer()`,
and on `.switchTo` calls `performSwitch`. It returns whether the follower
ended with `hasSwitched` and `currentUID == target.uid`.

`performSwitch(target, rule)`:

- `let ok = input.switchMicrophone(to: target)` (outside the lock).
- **Success is recorded in `nearSourceChanged`** (5.7), not here. The
  capture calls it at the cut-over, before `switchMicrophone` returns and
  before any later `stopCapture` can finish. So a stop that races the
  switch still sees the switched `meeting.json`.
- **Here,** `locked`: if `follower.pending?.uid == target.uid` (the
  cut-over never came):
  - `follower.switchFinished(succeeded: false)`;
  - `microphoneNotice = .couldNotSwitch(deviceName: target.name, keptName: follower.currentName)`.
- **Logs:** `"call microphone switched, rule \(rule)"` when `ok`, else
  `"call microphone switch failed, rule \(rule)"`.

### 5.5 The silence warning across a switch

- **Silence is measured since the last switch.** `nearSilent` =
  `phase == .recording && mode == .call && (frames[.near] - nearSilenceFromFrame) >= 480_000 && isSilentPeak(nearPeakMagnitude)`.
  `nearSilenceFromFrame` and `nearPeakMagnitude` are reset in
  `nearSourceChanged`. With no switch this is exactly step 24n's rule.
- **What `status()` returns.** `silenceWarning` is nil unless `nearSilent`.
  Then it is `.silentMicrophoneOtherInUse(microphoneName, offer.name)`
  when `follower.offer` is set, else `.silentMicrophone(microphoneName)`.
  `microphoneOffer` is `nearSilent ? follower?.offer?.name : nil`, so the
  button disappears as soon as sound arrives.
- **After a switch the warning can come back,** naming the new microphone,
  if that one is silent for 30 s too. It never switches again (5.3).

### 5.6 The notification (`takeSilenceNotification`)

It returns the warning, once per recording, when all of these hold:

- `!silenceNotified`;
- the warning is active (5.5);
- `follower.lookedWhileSilent`;
- `follower.pending == nil`.

It then sets `silenceNotified = true`. Requiring a look first has two
effects:

- Automatic gets its chance to switch (rule B) before anything is posted,
  so a switch that fixes the problem posts nothing.
- An explicit choice's notification already names the offered microphone.

**Timing.** The look happens within one follow interval (2 s) of the
warning, so the notification arrives at most about 32 s into the silence.
The model calls it on every poll and posts what it returns. When
notifications are not allowed, `post(silence:)` does nothing and the menu
line shows as now. The flag resets with `State()`, so a new recording can
notify again.

### 5.7 The switch in the capture (`AudioCapture.switchMicrophone(toUID:)`)

All of this runs under `controlLock`, off the main thread:

1. Read `session` under `stateLock`. Return false if there is none, the
   mode is not `.call`, the output is not `.sink`, there is no
   `nearProcessor`, or `uid == session.micUID`.
2. `let target = InputDeviceChoice.pickable(CoreAudioHAL.allDevices()).first { $0.uid == uid }`.
   Return false if nil. Object IDs are read fresh, never taken from the
   snapshot.
3. Do these steps, and on any throw stop and destroy what was made and
   return false:
   - `validatedFormats(id)` and `rate(id)`;
   - `RecorderChannelOutput(channel: .near, inputRate: rate, sink: sink)`;
   - `writerQueue.sync { processor.configure(rate:, routes: [.near 0..<formats.count], writers: [.near: output], separate: false, trackSilenceOnFar: false, referenceNanos: session.referenceNanos, cutover: cut) }`;
   - `DeviceIO(device: id) { … queue.async { processor.process(captured) } }`;
   - `io.start()`.
4. `cut` runs on `writerQueue` at the new device's first buffer:
   - `let end = oldNear.detach()`, which flushes the old resampler tail
     into the sink first;
   - `sink.nearSourceChanged(gapFrames: end.map { NearSwitchGap.frames(previousEndNanos: $0, nextStartNanos: firstNanos) } ?? 0)`;
   - `semaphore.signal()`.
5. `semaphore.wait(timeout: .now() + 2)`. On a timeout, run
   `writerQueue.sync { processor.cancelStandby() }`. If that says the
   cut-over did not happen: `io.stop()`, `writerQueue.sync {}`, return
   false. The old device never stopped.
6. After the cut-over:
   - `oldNearIO.stop()`, whose callbacks after `detach` were ignored
     anyway;
   - append `io` and `processor` to `session.ios` and `session.processors`,
     so stop and diagnostics include both;
   - set `nearIO` and `nearProcessor`;
   - `session.watch?.invalidate()`, then
     `session.watch = InputLossWatch(device: id, uid: uid) { lost(.microphone) }`
     when `onInputLost` is set;
   - under `stateLock`, `micName = target.name` and `micUID = uid`;
   - log `"microphone switched"`, and return true.

These follow from the ordering:

- **No gap and no shift.** All near writes happen in writer-queue order:
  the old samples, then the old tail (`detach`), then the gap zeros or
  drop (`nearSourceChanged`), then the new samples. The far processor is
  untouched.
- **The watchdog cannot fire.** Near never stops delivering for more than
  one IO buffer during a switch.
- **A new device that disappears later** stops the recording through its
  own `InputLossWatch`, as now. The old device disappearing after the
  switch does nothing. A device that disappears during the ≤ 2 s standby
  is handled by the watch still on the old device (a stop, as now) or by
  the timeout (new device).
- **Starting a near processor for the first time is unchanged.** Store
  `nearIO` and `nearProcessor` in `setUpSources` for the call branch, from
  the `makeSource(device: micDevice)` result. Store `micUID = input.uid`
  in `build()`.

### 5.8 `nearSourceChanged(gapFrames:)` in `MacRecorder`

`locked`. Return if the phase is not `.recording`, there is no near
writer, or `writerFailed`. Then:

- **`gapFrames > 0`:**
  - Append that many zero samples to the near writer, in chunks of at
    most 16 000.
  - On a write error, follow `append`'s path:
    `writerFailed = true; requestStop(.recorderExited, .fileFailed)`,
    relayed after the lock.
  - Update `frames[.near]` and `lastAudio[.near]`.
- **`gapFrames < 0`:** `nearDropPending += -gapFrames`.
- **`append(_, .near)`** first drops `min(nearDropPending, samples.count)`
  leading samples and decrements the pending count. A batch that becomes
  empty still updates `lastAudio[.near]`.
- **Silence tracking:** `nearSilenceFromFrame = writer.frameCount;
  nearPeakMagnitude = 0`.
- **If `follower?.pending` is set,** this is that switch succeeding:
  - `let previous = follower.currentName;
    follower.switchFinished(succeeded: true)`;
  - `microphoneName = target.name;
    microphoneNotice = .moved(deviceName: target.name)`;
  - `record.setNearSwitch(to: target.name, from: previous, atSeconds: Int(writer.frameCount / 16_000))`,
    store it, and `try folder.writeRecord(record)`. On failure, log
    `"record write failed after switch"`; stop rewrites it anyway.

  The write happens under the lock, so a stop cannot interleave with it.
  `stop()` takes the state only after `input.stopCapture()` returns, which
  is after the writer queue has drained.

### 5.9 App model, view and DEBUG seams

- **The poll loop** runs `startFollowIfIdle()` on every 4th tick (2 s),
  outside `pollOnce`. If `followTask == nil`, it starts
  `Task { await Task.detached { recorder.followCallMicrophone() }.value; followTask = nil; pollOnce(checkInputs: false) }`.
  `performStop` cancels and clears `followTask`. The recorder is safe
  against a late call.
- **`pollOnce`**, while recording, also sets:
  - `microphoneNoticeText = status.microphoneNotice?.message`, so the line
    changes after a switch;
  - `microphoneOfferName = status.microphoneOffer`;
  - and it posts `recorder.takeSilenceNotification()` when non-nil, through
    `notifySilence` in a `Task`.

  `performStart` and `performStop` clear `microphoneOfferName` with the
  others.
- **`useOfferedMicrophone()`** runs `recorder.useOfferedMicrophone()`
  detached, then `pollOnce(checkInputs: false)`. The stored setting is not
  touched.
- **The view.** Under the warning label, when `microphoneOfferName` is set:
  `Button(MacRecordingWarning.switchButtonTitle(deviceName: name)) { Task { await recorder.useOfferedMicrophone() } }`.
  The view may import EarshotCore, as it does now.
- **`SyntheticCaptureInput`** (DEBUG):
  - `setOtherAppMicrophone(_ name: String?)`. While a name is set,
    `audioActivity()` returns these devices:
    - `Test Microphone`: uid `test-microphone`, objectID 1, 1 input;
    - `name`: uid `name`, objectID 2, 1 input.

    It also returns `defaultUID "test-microphone"`, `ownPID 1`, and one
    process: pid 2, running input and output, reporting `uid name`.
    Otherwise it returns `.empty`.
  - `failNextSwitch()`.
  - `switchMicrophone(to:)` finishes the old near output and makes a new
    `RecorderChannelOutput(.near, 48 kHz, sink)`. It calls
    `sink.nearSourceChanged(gapFrames: 0)` and returns true, or returns
    false when a failure is scripted.
  - `startCapture` returns `microphoneUID: "test-microphone"`.
- **Model seams** take and return strings only:
  - `setOtherAppMicrophoneForTesting(_:)` and `failNextSwitchForTesting()`;
  - `followForTesting() async`, which runs one follow as a tick does and
    awaits it;
  - `setMicrophoneChoiceForTesting(deviceName:)`, which saves
    `.device(uid: name, name: name)` to the test preferences;
  - `storedMicrophoneNameForTesting: String?`, the stored device name, or
    nil for Automatic;
  - `silenceNotificationsForTesting: [String]`, bodies recorded through a
    `notifySilence` closure into a lock-protected box that `forTesting`
    passes.

### 5.10 `apps/DESIGN.md` text (the implementer writes it)

- **4.3, "Capture files":** after "(the microphone resolved at Start,
  4.5)", add "; after a switch (4.5, step 24w) the same file continues
  from the new microphone, with the gap between the two filled with
  silence".
- **4.3, "Silence warning":** replace "It never stops or switches the
  recording, it is not written anywhere" with:

  > It never stops the recording. After a switch of microphone it is
  > measured again from the switch and names the new microphone. With an
  > explicit microphone choice and another app using a different
  > microphone, it reads "<device> has sent no sound for 30 seconds, so
  > your side of the call is not being heard. Another app is using
  > <other>. earshot is still recording." with a "Switch to <other>"
  > button (step 24w). Once per recording, after earshot has looked at
  > other apps, it is also posted as a notification when notifications
  > are allowed. It is not written anywhere.

- **4.3, "`meeting.json` on the Mac":** after "`near_device` the
  microphone's name", add:

  > (after a switch, the microphone the recording ended on; then
  > `near_device_at_start` names the first one and `near_switch_sec` the
  > whole seconds of near audio before the switch, both appended and
  > present only after a switch)

- **4.5:** replace the paragraph "The device is fixed at Start. A switch
  of microphone by the call app during the recording is not followed.
  `near_device` names the device recorded. Nothing about other processes
  is stored, logged or sent (step 24n)." with:

  > **After Start (step 24w).** During a call, earshot looks again about
  > every 2 s, and only while it could act:
  >
  > - Automatic after "No call microphone found";
  > - any choice while the near channel is silent (the silence warning,
  >   4.3).
  >
  > A look is the same read as at Start. The rules are EarshotCore's
  > `CallMicrophoneFollower`:
  >
  > - **Automatic that found none at Start** moves to the best microphone
  >   another app starts using (the order above), unless that is the one
  >   being recorded.
  > - **Automatic** also moves when the near channel is silent and another
  >   app uses a different microphone.
  > - **An explicit choice is never moved on its own.** The warning names
  >   the other microphone and offers "Switch to <name>". The setting is
  >   not changed.
  >
  > The line under the time then reads "The recording moved to <name>,
  > the microphone the call is using.", or "earshot could not switch to
  > <name>; still recording <old>." when the new device does not start.
  > A recording switches at most once and never back.
  >
  > **How it switches.** The new device starts while the old one records.
  > At its first buffer the old device's audio is closed, the near file
  > is padded with zeros for the measured gap (or the overlap is
  > dropped), and the old device is stopped. Earlier near audio is kept
  > as recorded, and the far channel is untouched, so `near_me` and
  > `far_remote` stay aligned sample for sample. If the new device fails
  > or gives no audio within 2 s, the old one carries on.
  >
  > **Loss.** The recording is watched for loss on the microphone it is
  > now using.
  >
  > **Privacy.** `near_device` names the microphone the recording ended
  > on. Nothing about other processes is stored or sent. The only log
  > lines are the outcome words and one count of other process objects
  > (steps 24n, 24w).

## 6. Tests

### 6.1 Acceptance criteria → tests

| Criterion (brief) | Tests |
|---|---|
| Automatic, Start found none, keeps looking; switches when an app starts using a pickable mic, by 24n's ordering | `CallMicrophoneFollowerTests.automaticNoneAtStartSwitchesWhenAppStarts`, `.automaticNoneAtStartUsesStep24nOrder` (two devices, the one with output wins), `.automaticNoneAtStartIgnoresCurrentDevice`, `.ownProcessIgnored`; `MacRecorderFollowTests.automaticNoneAtStartLooksUntilFound` (a fake with an empty snapshot twice, then one with a device: `audioActivity` called 3 times, one switch to that device) |
| Automatic, silent 30 s while an app uses a different mic → switches | `CallMicrophoneFollowerTests.automaticSilentSwitchesToOtherInUse`, `.automaticSilentNoOtherStays`; `MacRecorderFollowTests.automaticFoundAtStartSwitchesWhenSilent` (feed 480 000 zero near frames; follow; switched, rule silent) |
| Explicit choice never switched on its own; warning names the other mic and offers one action; the setting unchanged | `CallMicrophoneFollowerTests.explicitNeverSwitchesOnItsOwn` (`.systemDefault` and `.device`), `.explicitOfferFollowsSilence`, `.explicitOfferAccepted`; `MacRecorderFollowTests.explicitOfferInStatusAndSwitch` (status warning `.silentMicrophoneOtherInUse`, `microphoneOffer`, `useOfferedMicrophone()` → true, the fake's switch target); `RecorderMicrophoneFollowTests.explicitOfferButtonSwitchesAndKeepsSetting` (app: `storedMicrophoneNameForTesting` unchanged) |
| After a switch it stays; no back and forth | `CallMicrophoneFollowerTests.settledAfterSwitch` (a later silent snapshot with the old device in use → `.none`, `needsLook` false, `acceptOffer` `.none`); `MacRecorderFollowTests.noLookAfterSwitch` (`audioActivity` count unchanged by further follow calls) |
| A microphone that disappears is handled as now | `MacRecorderFollowTests.inputLostAfterSwitchStopsAsNow` (`inputLost(.microphone)` after a switch → the stop request with `.microphoneStopped`, as before); device check W7 |
| Near stays one file aligned with far sample for sample; time before the switch kept as recorded; far untouched | `MacRecorderNearSwitchTests.gapIsFilledWithZeros`, `.overlapDropsNewSamples`, `.earlierNearAudioUnchanged`, `.farUnaffected` (read `near_me.wav` and `far_remote.wav` back with `WAVTestReader`: near = 1000s × N, then zeros × gap, then 2000s; far identical to what was fed); `NearSwitchGapTests.positiveGap`, `.overlap`, `.clamps`, `.noUnsignedUnderflow`, `.endNanos` |
| The new device fails to start → recording carries on | `MacRecorderFollowTests.failedSwitchKeepsRecording` (fake returns false without calling the sink: phase recording, notice `.couldNotSwitch`, `near_device` unchanged, appends still written, stop saves), `.refusedDeviceNotTriedAgain`; `CallMicrophoneFollowerTests.failedSwitchRefusesDevice` |
| `meeting.json` names the mic it ended on; additive fields | `MeetingRecordNearSwitchTests.setNearSwitchKeepsKeyOrder` (near_device in place, new keys last), `.readers`; `MacRecorderFollowTests.recordUpdatedAtSwitchAndAfterStop` (on disk right after the switch, and after `stop()`); the existing `MacRecorderTests` key-list tests stay green (no switch, no new keys) |
| The menu line says where it moved, in place of "No call microphone found" | `MacRecorderFollowTests.noticeBecomesMoved` (`status().microphoneNotice == .moved("USB Camera")`); `CallMicrophoneTests` gains `movedAndCouldNotSwitchMessages` (exact texts); `RecorderMicrophoneFollowTests.automaticSwitchShowsMovedLine` (app) |
| The warning also as a notification, once per recording; the line still shows when notifications are not allowed | `MacRecorderSilenceNotificationTests.oncePerRecording`, `.notBeforeALook`, `.notWhileSwitchPending`, `.automaticSwitchPostsNothing`, `.offerNamedInBody`, `.resetsForNextRecording`, `.inPersonNever`; `MacRecorderTextTests` gains `silenceNotificationTexts`; `RecorderMicrophoneFollowTests.silenceNotificationPostedOnce` (app, through `notifySilence`); not-allowed: W5 (device) |
| Other apps' state held in memory only; never stored, logged or shown beyond a mic name | `CallMicrophoneFollowerTests.snapshotTypesAreNotDescribable` (`AudioActivitySnapshot`, `CallMicrophoneFollower` are not `CustomStringConvertible`/`Codable`); `MacRecorderFollowTests.logLinesCarryNoNames` (the recorder's `AppLogger` test sink: only the fixed lines in 5.4 and 5.8 appear, with a count); W8 (Console) |
| How it looks, what it costs, stops with the recording | `CallMicrophoneFollowerTests.needsLookOnlyWhenARuleCanAct`; `MacRecorderFollowTests.foundAtStartWithSoundNeverLooks`, `.inPersonNeverLooks`, `.noLookAfterStop`; W9 (CPU) |
| In-person and iPhone unchanged | `.inPersonNeverLooks`, `MacRecorderSilenceNotificationTests.inPersonNever`; existing suites unchanged; no file under `apps/iOS` or `apps/Shared` changes |
| No new entitlement or dependency | `make check`'s `apple_config.py --check` and `PackageManifestTests` (existing) |
| App test code does not import EarshotCore | `RecorderMicrophoneFollowTests` uses only `@testable import EarshotMac` and the seams in 5.9 |
| `make check` passes; LIVE-CHECKLIST "Step 24w" | The verifier runs it; section 7.3 |

Criteria I added:

- **A switch racing a stop leaves `meeting.json` right.**
  `MacRecorderFollowTests.switchRecordedBeforeStopReturns`: the fake calls
  `nearSourceChanged` and the test then calls `stop()`. `near_device` in
  the final record is the new device.
- **Silence is measured from the switch.**
  `MacRecorderSilenceNotificationTests.warningRearmsAfterSwitch`: after a
  switch, 480 000 more silent frames warn naming the new device, and
  480 000 − 1 do not. `.existingRuleUnchangedWithoutSwitch` is covered by
  the existing `MacRecorderSilenceWarningTests`, which stay green
  unedited.
- **The drop spans batches.**
  `MacRecorderNearSwitchTests.dropSpansBatches`: a gap of -1 600 followed
  by appends of 1 000 and 1 000 writes 400 samples.

### 6.2 Where the logger assertions come from

`MacRecorderHarness` already passes `AppLogger(category:sink:)` a
`MemoryLogSink` (`h.logs`). `logLinesCarryNoNames` asserts that every entry
written during a switch scenario is one of the fixed lines in 5.4 and 5.8,
and that no entry contains a device name or uid used in the fixtures.

### 6.3 Fakes

`FakeMacCaptureInput` (in `Tests/EarshotCoreTests/Fakes/`) gains:

- `scriptActivity(_ snapshots: [AudioActivitySnapshot])`: a queue. Once it
  is empty the fake repeats the last snapshot, or returns `.empty`.
- `var activityReads: Int`.
- `enum SwitchScript { case succeed(gapFrames: Int), fail }`, with
  `scriptSwitch(_:)`. The default is `.succeed(gapFrames: 0)`.
  - On succeed it calls `lastSink?.nearSourceChanged(gapFrames:)` and
    returns true.
  - On fail it returns false without calling the sink.
- `var switchTargets: [String]` (uids).
- `startCapture` returns `microphoneUID: "test-mic"`, settable through
  `microphoneUIDOnStart`.

Snapshot builders (one process with pid, running in/out, and a device uid;
devices with `inputStreamCount: 1`) go in
`Tests/EarshotCoreTests/Support/` as `FollowFixtures.swift`, beside the other
fixtures. Defaults keep every existing test unaffected: no test calls the
new methods unless it means to.

## 7. Verification

### 7.1 Sandbox

```
cd apps/EarshotCore && swift build && swift test --filter 'CallMicrophoneFollowerTests|NearSwitchGapTests|MacRecorderFollowTests|MacRecorderNearSwitchTests|MacRecorderSilenceNotificationTests|MeetingRecordNearSwitchTests|MacRecorderSilenceWarningTests|MacRecorderMicrophoneNoticeTests|MacRecorderTests|CallMicrophoneTests|MacRecorderTextTests'
make check
git diff --stat ab8fceb -- apps/macOS/Support apps/iOS apps/Shared .github bin python tests etc install.sh   # expect nothing
grep -rn "import EarshotCore" apps/macOS/Tests/RecorderMicrophoneFollowTests.swift  # expect nothing
```

Then review by reading:

- **No silent near stretch in `switchMicrophone`.** No path through
  `AudioCapture.switchMicrophone` stops the old near device before the
  cut-over. Every failure path returns false with the old device running.
- **One queue.** `detach`, `nearSourceChanged` and the new samples happen
  on `writerQueue`, in that order.
- **`stop()` takes `controlLock`.**
- **Nothing logs a String.**

### 7.2 CI's macOS job

It compiles the app layer and runs `RecorderMicrophoneFollowTests` and the
existing `RecorderMicrophoneTests` with the synthetic input:

- the moved line;
- the offer button path, with the setting unchanged;
- the notification posted once;
- a failed switch shows "could not switch" and keeps recording.

It proves no real-device behaviour: no CI machine has a microphone or a
call app.

### 7.3 Device checks (`apps/LIVE-CHECKLIST.md`, new "Step 24w" section)

Use a TestFlight Mac build made after step 24w was merged. You need:

- a MacBook with an external display, keyboard and mouse;
- a webcam or USB microphone;
- a call app (FaceTime to the iPhone, or a browser call);
- Console filtered on subsystem `earshot`, with Info messages included.

Delete the meetings these checks make afterwards.

- **W1. Record before joining, lid closed.**
  - **Setup.** Microphone Automatic. Close the lid (clamshell). Close
    every call app. Call, title "Before call", Record.
  - **At Record.** The line reads "No call microphone found; recording
    <built-in microphone>.".
  - **Join.** Join the call with the call app's microphone set to the
    webcam.
  - **Within about 3 s of the call app opening it.** The line reads "The
    recording moved to <webcam>, the microphone the call is using.".
    Console shows "call audio look, other process objects N" with N
    greater than 0, and "call microphone switched, rule appeared".
  - **Stop.** Talk 30 s with the remote side talking too, then Stop.
  - **Afterwards.**
    - In `meeting.json`, `near_device` is the webcam,
      `near_device_at_start` is the built-in microphone, and
      `near_switch_sec` is about the seconds until you joined.
    - The transcript has your words after the switch, labelled as you,
      and the remote side's as REMOTE.
    - `afinfo near_me.flac` and `afinfo far_remote.flac` give durations
      within 0.1 s of each other.
  - **If no move happens and N is 0:** the sandbox hides other apps.
    Report it (see the top of the step plan). Everything else in this
    section then shows only the warning.
- **W2. No back and forth.** Continue W1, or repeat it. After the move,
  set the call app's microphone to the built-in one, talk 20 s, Stop. →
  `near_device` is still the webcam, and no second "moved" line appeared.
- **W3. Automatic, silent microphone.**
  - **Setup.** Lid closed, Automatic. In QuickTime Player, File > New
    Audio Recording, microphone set to the built-in one, recording. Call,
    title "Silent automatic", Record.
  - **At Record.** No "No call microphone found" line (QuickTime holds the
    built-in microphone).
  - **Join.** Join the call on the webcam and talk.
  - **About 30 to 32 s after Record.** The line reads "The recording moved
    to <webcam>, …" (rule silent in Console), and no notification
    appeared.
  - Stop QuickTime without saving.
- **W4. Explicit choice, silent.**
  - **Setup.** In Settings choose the built-in microphone by name. Lid
    closed, a call on the webcam. Call, Record, talk.
  - **About 30 s after Record.** The menu window shows "<built-in> has
    sent no sound for 30 seconds, so your side of the call is not being
    heard. Another app is using <webcam>. earshot is still recording."
    with a "Switch to <webcam>" button. With notifications allowed, one
    notification "Your side of the call is not being heard" says the
    same.
  - **Click Switch.** The line reads "The recording moved to <webcam>,
    …", the warning is gone, and Settings still shows the built-in
    microphone chosen.
  - **Stop.** `near_device` is the webcam. Only one notification appeared
    in the whole recording.
  - Set the Microphone back to Automatic.
- **W5. Notifications off.** In System Settings > Notifications, turn off
  earshot. Repeat W4 to the warning. → The line and the button show, and
  no notification appears. Turn notifications back on.
- **W6. Explicit choice, nothing else in use.** Choose the built-in
  microphone, lid closed, no call app. Call, Record 40 s. → The step 24n
  warning text, with no button. One notification, if allowed.
- **W7. The new microphone disappears.** Do W1 with a USB microphone in
  place of the webcam. After the move, unplug it. → The recording stops
  with "The recording stopped because the microphone stopped sending
  audio. …", as before 24w, and what was recorded is saved.
- **W8. Console.** Over W1 to W7, the earshot lines show:
  - no app name, bundle ID or process number;
  - microphone lines only of these forms:
    - "call microphone found", "none-found" or "several";
    - "call audio look, other process objects <n>";
    - "call microphone switched, rule <appeared|silent|offered>";
    - "call microphone switch failed, rule …";
    - "microphone switched".
- **W9. Cost.** Do W1 up to Record but do not join for 2 minutes, with
  Activity Monitor open on earshot. → earshot's CPU while waiting is
  within about 1 percentage point of an In person recording of the same
  length.
- **W10. In person unchanged.** Lid closed, a call on the webcam, In
  person, Record 45 s. → No line, no warning, no switch, and the near
  fields are null.

Also reword step 24n's **N3** so that it matches the new behaviour: "→
'No call microphone found; recording <your input>.' under the time. Now
start the call on the webcam. → Within about 3 s the line becomes 'The
recording moved to <webcam>, …' (step 24w); `near_device` is the webcam.
If no line appeared at Record, report it: something on the Mac holds the
default input all the time." N7 stays true as written: the webcam found at
Start keeps sound, so it is not moved.

## 8. Deviations

- **The notification has no action button.** The one action is the "Switch
  to" button in the menu window. The notification body says where to find
  it. A notification action needs a category, a delegate response path
  into the recorder model, and on macOS it sits behind "Options" on a
  banner, so it is not one action anyway. The brief asks for one action,
  and the menu window gives it.
- **Automatic posts no notification when it fixes the silence itself.**
  The notification waits for one look (5.6). The brief's "once per
  recording" holds. A notification saying "not being heard" one second
  before earshot fixes it would mislead.
- **The silence warning can come back after a switch,** naming the new
  microphone. The brief is silent on this. The goal ("told when their
  side is not being heard") favours it. It never switches again.
- **Step 24n's DESIGN text and LIVE-CHECKLIST N3** ("the device is fixed
  at Start", "earshot did not follow") are replaced, because this step's
  brief reverses them.
- **`MacCaptureInput` and `MacCaptureSink` gain required members.** All
  conformers are updated: `MacAudioInput`, `SyntheticCaptureInput`,
  `FakeMacCaptureInput` and `MacRecorder`. No default implementation is
  given, so a conformer cannot silently skip the switch.
- **One new log line carries a count** ("other process objects"). It
  exists to settle the sandbox question.

## 9. Out of scope

- **Step 24t's end-of-call prompt.** `AudioActivitySnapshot` and
  `MacCaptureInput.audioActivity()` are shaped so it can read who is
  playing or capturing, but nothing here watches for a call ending.
- **Following an Automatic recording that found a microphone and is not
  silent.** Step 24n's N7 behaviour is kept.
- **More than one switch per recording,** and switching back.
- **A fallback signal for a sandbox that hides other processes.** This is
  the operator's call after W1.
- **The Capture Spike window** (`.flacFiles` output): `switchMicrophone`
  returns false there.
- **In-person recordings and the iPhone.**

## Orchestrator notes (2026-12-09)

On the question at the top of this plan (can the sandboxed app see other
apps using a microphone, step 24n's check N2):

- The operator reported on 2026-12-07, after running the Mac build with
  step 24n on their own Mac: "Auto detection is working correctly on the mac
  app now". That is the sandboxed app picking a call app's microphone at
  Start, so the reading works there. N2 is still formally unticked in
  `apps/LIVE-CHECKLIST.md`.
- So the step is built as planned, as the planner recommends. Keep the
  count-only log line and device check W1; they confirm it on every Mac the
  app runs on. The weaker per-device signal is not built.
- The operator's instruction for this step was "go fix the wrong mic
  selection issue" (2026-12-08). Nothing in this plan changes an operator
  decision.

## Orchestrator additions (2026-12-09)

- `MacRecorderSilenceNotificationTests.gapZerosDoNotCountAsSilenceOfTheNewMicrophone`
  now sits 1 000 frames short of the warning, switches with a 5 s gap, and
  expects no warning until 30 s of silence after the gap. It fails if the
  gap's zeros count as silence.
- LIVE-CHECKLIST W8 also allows "microphone switch failed to start",
  "microphone switch timed out" and "record write failed after switch".
- App tests no longer depend on the poll loop's own follow tick (every 2 s):
  a test model sets `followTicksEnabled = false` (DEBUG), so every follow in
  `RecorderMicrophoneFollowTests` comes from `followForTesting()`. The loop
  still polls; the production path is unchanged.
