# Step 24n: Mac call microphone

No operator decision is needed. No new entitlement, Info.plist key or
permission prompt is needed (2.3). No decision in `apps/DESIGN.md` section 2
changes. The step is planned as briefed, with one risk only a device can
settle: whether a sandboxed earshot sees other processes' input use (2.3,
2.4). If it does not, the step still behaves safely. Every Call-mode Record
then shows "No call microphone found; recording …" and records the system
default. LIVE-CHECKLIST item N2 catches this on the first try.

The shapes that matter most:

- **`MicrophoneChoice.automatic`** is a new case. It is the default: an
  absent `earshot.microphone` now means Automatic. "System default" is now
  stored as `{"choice":"system-default"}`. A named device is stored as
  before.
- **The mechanism is Core Audio's process objects** (macOS 14.2 and later; the
  apps need macOS 26). At Start of a Call-mode recording with Automatic,
  earshot walks `kAudioHardwarePropertyProcessObjectList`. It keeps the
  processes whose `kAudioProcessPropertyPID` is not its own and whose
  `kAudioProcessPropertyIsRunningInput` is 1, and reads each one's
  `kAudioProcessPropertyDevices` in **input scope**. A device that is not in
  the device list (a call app's private voice-processing aggregate) is
  unwrapped through `kAudioAggregateDevicePropertyActiveSubDeviceList`.
- **The choice is made in EarshotCore** (`CallMicrophone`,
  `MicrophoneChoice.resolveAtStart`) from a plain-value snapshot, so it is
  tested on Linux. The app layer only reads the HAL into that snapshot.
- **The rule for several inputs:** first, a device used by a process that is
  also playing audio (a call both listens and plays). Then a device that is
  not the system default input. Then name order.
- **One line on the recording screen** when no input was in use ("No call
  microphone found; recording X.") or when more than one was ("More than one
  microphone is in use; recording X.").
- **Nothing about other processes leaves memory.** No bundle ID is read at
  all. PIDs are compared and dropped. Logs carry an outcome word and a count
  only, and `LogMessage` cannot carry a String anyway.
- **The silence warning** was added to the brief by the operator on
  2026-12-06. In Call mode, `MacRecorder` keeps the running peak of the near
  channel's 16 kHz Int16 samples. After 30 s of near audio (480 000
  frames), the warning is on while that peak is still at or below
  **-70.0 dBFS**. That is earmark's silence-skip level (contract section
  14), measured on the same samples earmark decodes, so the warning is on
  exactly when earmark would skip the near channel. In Int16 terms, every
  sample's magnitude is at most 10. The warning clears for good as soon as
  one louder sample arrives. It never stops or switches the recording. It
  is decided in EarshotCore and tested there.

## 1. Outcome

The Mac app's Microphone setting has a new first row, "Automatic (the call's
microphone)". It is the setting for a new install and for anyone who never
chose a microphone. With Automatic, pressing Record in Call mode picks the
input device another app is using for input at that moment. That is
normally the call app's microphone, so a call on a webcam's microphone
records the webcam. The chosen device is the near channel and `near_device`
in `meeting.json`. If no other app is using an input, earshot records the
system default input. If more than one input is in use, earshot picks one by
the rule above. In both cases the recording screen shows one line naming the
device. The device is fixed at Start. In person, Automatic records the
system default input. In every Call-mode recording, whatever the
microphone setting, the recording screen warns while recording continues
if the microphone has given no sound above -70 dBFS in its first 30
seconds (a closed MacBook lid, a muted or dead microphone). The warning
names the device. It clears as soon as sound arrives. "System default" and a named device behave exactly as
before. `apps/DESIGN.md` (4.3, 4.5) and `apps/LIVE-CHECKLIST.md` (existing
Mac items reworded, a new "Step 24n" section) describe it. The iPhone is
unchanged.

## 2. Findings

### 2.1 The code as it is (read)

- `apps/EarshotCore/Sources/EarshotCore/MicrophoneChoice.swift`: the enum
  has `.systemDefault` and `.device(uid:name:)`. `load` returns
  `.systemDefault` when the key is absent, when the value does not decode, or
  when the uid is empty. `save(.systemDefault)` removes the key.
  `resolve(in:defaultUID:)` turns a choice into an `AudioDeviceInfo` or throws
  `.noMicrophone` / `.microphoneNotConnected(name:)`.
  `entries(devices:choice:defaultUID:)` makes the Settings rows (system
  default first). `summary(devices:choice:defaultUID:)` makes the menu's
  "Microphone:" line.
- `CaptureDevices.swift`: `AudioDeviceInfo(objectID:uid:name:inputStreamCount:)`.
  `InputDeviceChoice.pickable` keeps devices with input streams, drops
  earshot's own aggregate (`earshot-capture-` prefix), removes duplicates and
  sorts by lowercased name, then uid.
- `MacRecorder.swift`: `start(_:)` calls
  `input.startCapture(mode:microphone:sink:)`, which returns
  `MacCaptureDevices(microphone:)`. It writes `near_device` (call) or
  `far_device` (in person) from `devices.microphone`. `status()` returns
  `MacRecordingStatus(phase:frames:folderName:mode:)`. `State()` is reset on
  stop.
- App layer. `MacAudioInput.startCapture` builds an `AudioCapture`.
  `AudioCapture.build()` (off the main actor) checks the microphone
  permission. It then reads `CoreAudioHAL.allDevices()` and the default
  input's UID and calls `configuration.microphone.resolve(in:defaultUID:)`,
  all before any tap, aggregate or file exists. For a call, it later calls
  `CoreAudioHAL.ownProcessObjects()`, which already walks
  `kAudioHardwarePropertyProcessObjectList` and reads
  `kAudioProcessPropertyPID` in the sandboxed app. Gate G3 and step 19
  shipped this. `MacRecorderModel.performStart` loads the choice from
  preferences into the `MacRecordingRequest`. `menuOpened()` sets
  `microphoneSummary`. `MicrophoneSettingsModel` / `MicrophoneSettingsSection`
  is the Settings picker; its `selectionID` switch is exhaustive over
  `MicrophoneChoice`. `CaptureSpikeModel` builds `.device` or
  `.systemDefault` only.
- `RecorderMenuView`'s `.recording` content shows mode and destination,
  title, elapsed time and Stop. The notice line goes there.
- `RecorderDebugSupport.swift` (DEBUG) has `SyntheticCaptureInput`, which
  returns `MacCaptureDevices(microphone: "Test Microphone")`, and the
  `forTesting` seams. App tests use `@testable import EarshotMac` only.
- `AppLogger`'s `LogMessage` takes only literals, integers, doubles, booleans
  and String-backed `CaseIterable` enums, so a device or app name cannot
  reach a log line by construction.
- Existing tests that pin the old default.
  `MicrophoneChoiceTests.absentKeyIsSystemDefault` and
  `MicrophoneChoiceTests.savingSystemDefaultRemovesKey` contradict the brief
  and must change (section 8). `unparseableOrEmptyUIDIsSystemDefault`,
  `entries*`, `summaryLines` and the `resolve` tests stay valid under this
  plan as written. The plan keeps them valid on purpose. `MemoryPreferences`
  (test fake) returns `nil` from `data(forKey:)` for a String value.

### 2.2 Mechanism chosen, and why not the others

Two mechanisms were considered, as the brief suggests.

1. **`kAudioDevicePropertyDeviceIsRunningSomewhere`** (per device). This was
   rejected for three reasons:
   - It is device-wide, not scoped to input. A USB headset or AirPods
     playing the call's audio reads "running" even when the call's
     microphone is the webcam.
   - It cannot leave out earshot's own process.
   - It cannot tell a call from a background listener.

   The write-up by Mac Note Taker (sources, 2.6) says the same: it "only
   reports that something is capturing, not what".
2. **Process objects** (`kAudioHardwarePropertyProcessObjectList`, then per
   process `kAudioProcessPropertyPID`, `kAudioProcessPropertyIsRunningInput`,
   `kAudioProcessPropertyIsRunningOutput`, and `kAudioProcessPropertyDevices`
   with `kAudioObjectPropertyScopeInput`). **Chosen.** It gives the
   following:
   - per-process input state, so earshot's own PID is left out exactly
   - the devices in input scope
   - whether the same process is playing audio, which is the call signal
     used in the rule

   Three other designs use it for this purpose: Mac Note Taker; gob.lin PR
   #39, "Record the call's own mic in meetings"; Hex `src/microphone_activity.rs`.

`AVCaptureDevice.isInUseByAnotherApplication` was also looked at. Apple's
page says only "whether another app is using the device", with no scope and
no per-process detail. It has the same weaknesses as (1), so it was not
used.

### 2.3 Permissions and entitlements

- Reading process objects needs no TCC permission. Mac Note Taker states it
  ("No Accessibility permission, no private API"). Taps and their "System
  Audio Recording" permission are a separate API. earshot already reads
  `kAudioHardwarePropertyProcessObjectList` and `kAudioProcessPropertyPID`
  from its sandboxed build without a prompt (`CoreAudioHAL.ownProcessObjects`,
  gate G3). The new reads go to the same daemon (coreaudiod) over the same
  path.
- No entitlement is added. `apps/macOS/Support/EarshotMac.entitlements` and
  `Info.plist` are not touched. The reads happen only in Call mode, inside
  `AudioCapture.build()`, after the microphone permission check. Call mode
  asks for System Audio Recording in the same Start anyway, so even in the
  worst case the user sees no new prompt.
- **Not checkable here:** whether a **sandboxed** process sees other
  processes' objects and their device lists. Every report found comes from
  apps that are not sandboxed or do not say. If the sandbox hides them, every
  Automatic call start finds nothing. It then records the system default and
  says "No call microphone found; recording …", which is visible and safe.
  LIVE-CHECKLIST N2 tests exactly this. If N2 fails that way, the step
  merges anyway (the fallback is today's behaviour plus a line) and the
  operator decides on a follow-up.

### 2.4 Pitfalls found in other projects' reports (the rule handles each)

- **Output devices reported in input scope.** Hex issue #2682: a call app
  (WhatsApp) listed the MacBook speakers among its input devices. Hex
  recorded the speakers, and the maintainer confirmed it. Apple forum thread
  748257 says that after a mid-call microphone switch, input scope returned
  the output device. **Rule:** only devices in `InputDeviceChoice.pickable`
  are candidates (input streams > 0, in the current device list, not
  earshot's own aggregate). This cannot catch a duplex device (AirPods)
  wrongly reported after a switch. The notice names the device, and the
  operator sees it.
- **Private voice-processing aggregates.** gob.lin PR #39: "A private
  voice-processing aggregate isn't in the device list, so the first listed
  mic inside it stands in"; "A visible aggregate the call uses opens as
  itself." **Rule:** a reported device whose UID is pickable is used as
  itself. Otherwise its active sub-devices are tried in listed order: first
  the pickable ones with **no output streams** (a pure microphone), then any
  pickable one. A voice-processing aggregate that pairs a webcam microphone
  with AirPods output must give the webcam, not the AirPods. Whether another
  process's private aggregate can be read from earshot's process at all is
  unknown (it is "private to the process that created it"). If it cannot,
  that process contributes nothing, and the fallback with its notice applies.
- **Background listeners.** Sapphire issue #176: the `historicalaudiod`
  daemon reported `IsRunningInput` 1 the whole time, with an empty bundle
  ID. Siri and dictation can hold an input too. **Rule:** a device used by a
  process that is also running output (a call plays the remote side) ranks
  first. Then a device that is not the system default input (background
  listeners use the default). earshot never reads bundle IDs, so it cannot
  and does not filter by name. Residual risk: if such a daemon reports the
  default input, "Record before the call starts" records the default
  **without** the "No call microphone found" line, because one input is in
  use. LIVE-CHECKLIST N3 says what to report if that happens. A follow-up
  could then count only processes that also play audio. This plan does not
  do that, because the brief asks for "the input device that another process
  is using".
- **The Swift overlay `AudioHardwareProcess.devices`** (macOS 15 and later)
  is documented as "devices currently used by the process **for output**"
  and takes no scope. **Do not use it.** Use the C property
  `kAudioProcessPropertyDevices` through `CoreAudioHAL.getArray` with
  `scope: kAudioObjectPropertyScopeInput`. Forum thread 748257 shows input
  scope returning the input device (correct until a mid-call switch).
- **Listener storms** (Mac Note Taker: 9+ device-listener events per second).
  Not relevant: earshot reads once, at Start, and adds no listener.

### 2.5 Checked in this sandbox

- `swift --version`: Swift 6.0.3. A probe compiled with `swiftc -swift-version 6`
  confirmed the planned Core shape. That shape is a
  `throws(MacRecordingStartError)` method that takes a non-escaping
  `() -> [AudioProcessInputUse]` closure, called only on the Automatic and
  Call path. Typed throws narrowed to the enum, and a test can capture a
  local `var called` inside the non-escaping closure. A memberwise `init`
  with a defaulted trailing `outputStreamCount: Int = 0` keeps existing call
  sites compiling.
- Apple's documentation pages (fetched as `.md` / JSON):
  - `kAudioProcessPropertyDevices`, `kAudioProcessPropertyIsRunningInput`,
    `kAudioProcessPropertyIsRunningOutput`, `kAudioProcessPropertyPID`,
    `kAudioHardwarePropertyProcessObjectList`,
    `kAudioAggregateDevicePropertyActiveSubDeviceList` and
    `kAudioDevicePropertyDeviceIsRunningSomewhere` exist as
    `AudioObjectPropertySelector` constants for macOS. Their pages carry no
    prose.
  - `AudioHardwareProcess` (Swift, macOS 15) documents `isRunningInput`
    ("running IO and there is at least one active input stream"),
    `isRunningOutput`, `pid`, and `devices` ("for output").
  - The value types (UInt32 for the two booleans, `pid_t` for the PID,
    `AudioObjectID` arrays for the device lists) are as in the 14.2 header.
    They match how `CoreAudioHAL.ownProcessObjects` already reads the PID.
    The exact header text could not be fetched; CI's compiler is the check.
- Not checkable here (needs a Mac, a call app and a webcam): every
  behaviour in 2.3 and 2.4. The plan is built from the sources above and
  from the existing, device-proven `ownProcessObjects` read.

### 2.6 The silence level (silence warning)

- **earmark's rule** (`apps/contract/api-v1.md` section 14, read): "the
  server measures each channel's peak level over its first 300 s as decoded
  for transcription (16 kHz mono), in dBFS rounded to one decimal. A channel
  whose peak is at or below **-70.0 dBFS** is skipped, but only when the
  other channel's peak is above that."
- **Which samples.** earshot's near samples reach `MacRecorder.append` as
  the 16 kHz mono Int16 values written to `near_me.wav` and then losslessly
  to `near_me.flac`. Measuring there is measuring what earmark decodes.
- **What the level means in Int16.** peak dBFS = 20·log10(m / 32768),
  where m is the largest sample magnitude. m = 10 gives -70.30 (rounds to
  -70.3, silent). m = 11 gives -69.47 (sound). So "at or below -70.0 dBFS
  after rounding to one decimal" is exactly "m ≤ 10". No Int16 value lands
  between -70.05 and -70.0, so rounding cannot move the boundary. The plan
  still computes it the way earmark does, through `AudioLevel.dB` and
  rounding, and pins the boundary with tests at 10 and 11.
- **Why peak and not RMS.** Only the peak matches earmark. A working
  microphone's noise floor in a quiet room, with breath and small sounds
  over 30 s, peaks well above -70 dBFS. A closed MacBook lid disconnects the
  built-in microphone in hardware on current MacBooks, and a muted input
  gives zeros. Both give m = 0. False warnings should therefore be rare.
  This was not measured here; N10 and the item 26 rewording check it on the
  device.
- **Pitfall.** `abs(Int16.min)` traps. Use `Int(sample).magnitude` (or
  widen to `Int32` first).
- **Why 30 s of frames, not wall time.** The window counts near frames
  actually written. A near channel that delivers nothing is already stopped
  by the 5 s stall watchdog (`MacRecorder.checkInputs`). Counting frames
  keeps the test free of clocks.
- **Where the decision lives.** `MacRecorder.append` already takes the
  recorder's lock per batch and updates `frames[channel]`. Tracking one
  running maximum there is cheap. `status()`, which the menu polls every
  0.5 s, carries the result. No capture or HAL code is involved, so the
  warning works for any microphone choice and is fully tested on Linux.

### 2.7 Sources

- Apple: `developer.apple.com/documentation/coreaudio/audiohardwareprocess`,
  `.../kaudioprocesspropertydevices`, `.../kaudioprocesspropertyisrunninginput`,
  `.../avfoundation/avcapturedevice/isinusebyanotherapplication`.
- Apple Developer Forums thread 748257, "Issue with kAudioProcessPropertyDevices property".
- macnotetaker.com/blog/which-app-is-using-mic-coreaudio-process-objects.
- github.com/gobdotlink/gob.lin/pull/39.
- github.com/anomalyco/hex/issues/2682.
- github.com/cshariq/Sapphire/issues/176.

## 3. Files

EarshotCore (sandbox-tested):

| File | Change |
|---|---|
| `apps/EarshotCore/Sources/EarshotCore/MicrophoneChoice.swift` | `.automatic` case; new load and save rules; `resolveAtStart`; `settingsEntries`; `summary(…, mode:)`; `MicrophoneEntry.automaticID`; `resolve(in:defaultUID:)` treats `.automatic` as the system default. |
| `apps/EarshotCore/Sources/EarshotCore/CallMicrophone.swift` (new) | `AudioProcessInputUse`, `ReportedAudioDevice`, `CallMicrophoneNotice`, `MicrophoneResolution`, `CallMicrophone.inUse(…)`. |
| `apps/EarshotCore/Sources/EarshotCore/CaptureDevices.swift` | `AudioDeviceInfo.outputStreamCount` (defaulted init parameter). |
| `apps/EarshotCore/Sources/EarshotCore/MacRecorder.swift` | `MacCaptureDevices.microphoneNotice`; `State.microphoneNotice`; `MacRecordingStatus.microphoneNotice`; the silence warning (`State.nearPeakMagnitude`, `State.microphoneName`, `MacRecordingStatus.silenceWarning`, constants). |
| `apps/EarshotCore/Sources/EarshotCore/MacRecorderText.swift` | `MacRecordingWarning` with its message. |
| `apps/EarshotCore/Tests/EarshotCoreTests/MacRecorderSilenceWarningTests.swift` (new) | The silence warning through `MacRecorder`. |
| `apps/EarshotCore/Sources/EarshotCore/EarshotSettings.swift` | Doc comment of `PreferenceKey.microphone` (format now includes the system-default marker; absent is Automatic). |
| `apps/EarshotCore/Sources/EarshotCore/PreferenceStore.swift` | Doc comment of `StoredConfiguration.microphone` ("Automatic when nothing is stored"). |
| `apps/EarshotCore/Tests/EarshotCoreTests/MicrophoneChoiceTests.swift` | Two tests replaced (section 8): `absentKeyIsSystemDefault` becomes `absentKeyIsAutomatic`; `savingSystemDefaultRemovesKey` becomes `savingSystemDefaultWritesMarker`. Nothing else in the file changes. |
| `apps/EarshotCore/Tests/EarshotCoreTests/MicrophoneAutomaticTests.swift` (new) | Storage, Settings rows, summary. |
| `apps/EarshotCore/Tests/EarshotCoreTests/CallMicrophoneTests.swift` (new) | The choice rule and `resolveAtStart`. |
| `apps/EarshotCore/Tests/EarshotCoreTests/MacRecorderMicrophoneNoticeTests.swift` (new) | The notice through `MacRecorder`. |
| `apps/EarshotCore/Tests/EarshotCoreTests/Fakes/FakeMacCaptureInput.swift` | A scriptable notice returned by the next `startCapture` (`noticeOnNextStart(_:)`); default nil, so existing tests are unaffected. |

App layer (compiled and tested by CI's macOS job):

| File | Change |
|---|---|
| `apps/macOS/App/Capture/CoreAudioHAL.swift` | `allDevices()` also reads output stream counts; new `processInputUses()`. |
| `apps/macOS/App/Capture/AudioCapture.swift` | `build()` uses `resolveAtStart`; `Session.micNotice`; `var microphoneNotice`; one log line. |
| `apps/macOS/App/Recorder/MacAudioInput.swift` | Returns `MacCaptureDevices(microphone:microphoneNotice:)`. |
| `apps/macOS/App/Recorder/MacRecorderModel.swift` | `microphoneNoticeText`; `silenceWarningText` updated by `pollOnce`; `microphoneSummary` computed from a snapshot and `form.mode`. |
| `apps/macOS/App/Recorder/RecorderMenuView.swift` | The notice line and the silence warning in the `.recording` content. |
| `apps/macOS/App/Recorder/MicrophoneSettingsSection.swift` | `settingsEntries`; `.automatic` in `selectionID`; footnote text. |
| `apps/macOS/App/Recorder/RecorderDebugSupport.swift` | `SyntheticCaptureInput` scripted notice and silent-near push; model seams (5.8). |
| `apps/macOS/Tests/RecorderMicrophoneTests.swift` (new) | App wiring tests for the notice, the silence warning and the summary line. |

Docs:

| File | Change |
|---|---|
| `apps/DESIGN.md` | 4.3 "Capture files" wording; 4.5 "Microphone (Mac, step 19)" replaced by the text in 5.10. |
| `apps/LIVE-CHECKLIST.md` | Mac items 15, 22, 23, 26, 32, 33 and the "Starts with" lines of parts C and E reworded (5.11); new "Step 24n" section (7.3). |

Not touched: anything under `apps/iOS`, `apps/Shared`, `apps/macOS/Support`,
`apps/project.yml`, `apps/ci`, `bin/`, `python/`, `tests/`, `etc/`,
`install.sh`, `.github/`. `CaptureSpikeModel.swift` needs no change: it
never builds `.automatic`, and `AudioCapture` handles every case.

## 4. Interfaces

### 4.1 `CallMicrophone.swift` (new, EarshotCore)

```swift
/// One device a process reports in input scope (kAudioProcessPropertyDevices).
public struct ReportedAudioDevice: Sendable, Equatable {
    /// kAudioDevicePropertyDeviceUID of the reported device.
    public var uid: String
    /// UIDs of kAudioAggregateDevicePropertyActiveSubDeviceList, in order;
    /// [] when the device is not an aggregate or the list cannot be read.
    public var subDeviceUIDs: [String]
    public init(uid: String, subDeviceUIDs: [String] = [])
}

/// What one Core Audio process object says about its input, read at Start.
/// Held in memory for the choice only; never stored, logged or shown.
public struct AudioProcessInputUse: Sendable, Equatable {
    public var pid: Int32
    public var isRunningInput: Bool
    public var isRunningOutput: Bool
    public var inputDevices: [ReportedAudioDevice]
    public init(pid: Int32, isRunningInput: Bool, isRunningOutput: Bool,
                inputDevices: [ReportedAudioDevice])
}

/// The one line the recording screen shows about an Automatic choice.
public enum CallMicrophoneNotice: Sendable, Equatable {
    case noCallMicrophone(deviceName: String)
    case severalInUse(deviceName: String)

    /// "No call microphone found; recording <name>."
    /// "More than one microphone is in use; recording <name>."
    public var message: String { get }
}

/// The microphone a Start resolved to, and the line to show, if any.
public struct MicrophoneResolution: Sendable, Equatable {
    public var device: AudioDeviceInfo
    public var notice: CallMicrophoneNotice?
    public init(device: AudioDeviceInfo, notice: CallMicrophoneNotice?)
}

public enum CallMicrophone {
    /// The pickable input devices that other processes are using for input,
    /// once each, best first (rule in 5.3). [] when none.
    public static func inUse(_ uses: [AudioProcessInputUse], devices: [AudioDeviceInfo],
                             defaultUID: String?, ownPID: Int32) -> [AudioDeviceInfo]
}
```

`ReportedAudioDevice`, `AudioProcessInputUse` and the results must not
conform to `CustomStringConvertible` or `Codable`. Nothing formats them.

### 4.2 `MicrophoneChoice` (changed)

```swift
public enum MicrophoneChoice: Sendable, Equatable {
    /// Call mode: the input another process is using at Start (step 24n).
    /// In person: the system default input. The default when nothing is stored.
    case automatic
    case systemDefault
    case device(uid: String, name: String)

    /// Absent (neither a Data nor a String value under the key): .automatic.
    /// A JSON object with a non-empty "uid": .device. Any other value
    /// (including {"choice":"system-default"}, unparseable data, an empty
    /// uid, or a String): .systemDefault.
    public static func load(from preferences: any PreferenceStore) -> MicrophoneChoice

    /// .automatic removes the key. .systemDefault writes the bytes
    /// {"choice":"system-default"}. .device writes {"name","uid"} as now.
    /// Keys are sorted, and / is not escaped.
    public func save(to preferences: any PreferenceStore)

    /// Unchanged for .systemDefault and .device. .automatic resolves as
    /// .systemDefault (no process information here).
    public func resolve(in devices: [AudioDeviceInfo],
                        defaultUID: String?) throws(MacRecordingStartError) -> AudioDeviceInfo

    /// The Start resolution. `inputUses` is called at most once, and only
    /// when self is .automatic and mode is .call.
    public func resolveAtStart(mode: CaptureMode, devices: [AudioDeviceInfo], defaultUID: String?,
                               ownPID: Int32,
                               inputUses: () -> [AudioProcessInputUse])
        throws(MacRecordingStartError) -> MicrophoneResolution

    /// Unchanged rows (system default, devices, missing choice). For
    /// .automatic there is no "not connected" row.
    public static func entries(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                               defaultUID: String?) -> [MicrophoneEntry]

    /// The Settings picker: the Automatic row, then `entries` without any row
    /// whose id equals MicrophoneEntry.automaticID.
    public static func settingsEntries(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                                       defaultUID: String?) -> [MicrophoneEntry]

    /// As now for .systemDefault and .device (mode ignored). For .automatic:
    /// call: "Automatic (the call's microphone)"; in person: the same text
    /// as .systemDefault ("System default (<name>)" or "System default (none)").
    public static func summary(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                               defaultUID: String?, mode: CaptureMode = .call) -> String
}

public struct MicrophoneEntry {
    public static let systemDefaultID = ""             // unchanged
    public static let automaticID = "earshot-automatic" // new
    public static let automaticLabel = "Automatic (the call's microphone)" // new
    ...
}
```

The private `Stored` struct stays `{name, uid}`. The system-default marker is
written from a second private `Codable` struct `{ choice: String }`, encoded
with `.sortedKeys, .withoutEscapingSlashes`, giving exactly
`{"choice":"system-default"}`. `load` does not need to decode it, because
any present value that is not a valid device is `.systemDefault`.

### 4.3 `AudioDeviceInfo` (changed)

```swift
/// Output streams (kAudioDevicePropertyStreams, output scope). Used only to
/// prefer a pure microphone inside an aggregate.
public let outputStreamCount: Int
public init(objectID: UInt32, uid: String, name: String, inputStreamCount: Int,
            outputStreamCount: Int = 0)
```

### 4.4 `MacRecorder.swift` (changed)

```swift
public struct MacCaptureDevices: Sendable, Equatable {
    public var microphone: String
    /// The Automatic line for the recording screen, nil otherwise.
    public var microphoneNotice: CallMicrophoneNotice?
    public init(microphone: String, microphoneNotice: CallMicrophoneNotice? = nil)
}

public struct MacRecordingStatus: Sendable, Equatable {
    ... existing ...
    /// The notice of the running recording's microphone; nil when idle.
    public let microphoneNotice: CallMicrophoneNotice?
    public init(phase: MacRecorderPhase, frames: Int64, folderName: String?, mode: CaptureMode?,
                microphoneNotice: CallMicrophoneNotice? = nil)
}
```

`MacRecorder.State` gains `var microphoneNotice: CallMicrophoneNotice?`. It
is set in `start` in the same `locked` block that sets `record` and
`captureStartedAt`, from `devices.microphoneNotice`. It is cleared by every
`State()` reset (stop, abandon). `status()` passes it.
`MacCaptureInput.startCapture`'s signature does not change.

The silence warning adds these members:

```swift
// MacRecorderText.swift
/// A warning shown while a recording runs; it never stops the recording.
public enum MacRecordingWarning: Sendable, Equatable {
    case silentMicrophone(deviceName: String)
    public var message: String { get }   // text in 5.12
}

// MacRecorder
public static let silenceWarningSeconds = 30
public static let silenceWarningPeakDBFS = -70.0          // earmark contract section 14

/// True when a near-channel peak of `magnitude` (0...32768) is silent by
/// earmark's rule: AudioLevel.dB(amplitude: m / 32768) rounded to one
/// decimal is <= -70.0 (m == 0 is silent). True for 0...10, false from 11.
public static func isSilentPeak(magnitude: Int) -> Bool

// MacRecordingStatus: new stored property and defaulted init parameter
public let silenceWarning: MacRecordingWarning?
public init(phase:frames:folderName:mode:microphoneNotice: = nil, silenceWarning: MacRecordingWarning? = nil)
```

`State` gains these fields:

- `var nearPeakMagnitude: Int = 0`, the running maximum of
  `Int(sample).magnitude` over every near sample appended
- `var microphoneName: String?`, set from `devices.microphone` in the same
  block as `microphoneNotice`

In `append`, when `channel == .near` and the write succeeded, update
`nearPeakMagnitude` from the batch. Stop scanning batches once it is above
10, because nothing can make it silent again. `status()` computes the
warning as:

```swift
s.phase == .recording && s.mode == .call
  && (s.frames[.near] ?? 0) >= Int64(silenceWarningSeconds * CaptureLayout.sampleRate)
  && isSilentPeak(magnitude: s.nearPeakMagnitude)
  ? .silentMicrophone(deviceName: s.microphoneName ?? "the microphone") : nil
```

### 4.5 `CoreAudioHAL` (app layer)

```swift
/// Every device as now, plus output stream counts (output scope streams).
static func allDevices() -> [AudioDeviceInfo]

/// Each Core Audio process object as a plain value: PID, running input,
/// running output, and (only when running input) the devices it reports in
/// input scope, each with its active sub-device UIDs. A process whose PID
/// cannot be read is skipped. A failed list read gives []. Reads no bundle
/// ID or name.
static func processInputUses() -> [AudioProcessInputUse]
```

How `processInputUses` reads each value:

- The process list comes from
  `getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, zero: AudioObjectID(0), …)`.
- Per process:
  - PID: `get(object, kAudioProcessPropertyPID, initial: pid_t(0), …)`.
  - `isRunningInput`: `(try? get(object, kAudioProcessPropertyIsRunningInput, initial: UInt32(0), …)) == 1`.
  - `isRunningOutput`: the same with `kAudioProcessPropertyIsRunningOutput`.
- When running input, the reported devices come from
  `getArray(object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput, zero: AudioObjectID(0), …)`.
  A failed read gives `[]`.
- For each device ID:
  - Its UID comes from `try? deviceUID(id)`. A device without a UID is
    skipped.
  - Its sub-devices come from
    `(try? getArray(id, kAudioAggregateDevicePropertyActiveSubDeviceList, zero: AudioObjectID(0), …)) ?? []`,
    each mapped through `try? deviceUID`, dropping failures.
- Errors are swallowed per value. This function never throws and never
  logs.

### 4.6 `AudioCapture` (app layer)

`build()` replaces the `resolve(in:defaultUID:)` line with:

```swift
let resolution = try configuration.microphone.resolveAtStart(
    mode: configuration.mode, devices: devices, defaultUID: defaultUID,
    ownPID: Int32(getpid()), inputUses: { CoreAudioHAL.processInputUses() })
let input = resolution.device
```

Then `session.micNotice = resolution.notice`, and a new
`var microphoneNotice: CallMicrophoneNotice?` exposes it the same way as
`microphoneName`. The typed error passes through as now (`MacAudioInput`
maps a `MacRecordingStartError` to itself).

Logging. When the choice is `.automatic` and the mode is `.call`, log one
info line, `"call microphone \(outcome)"`. `outcome` is a new private
`enum CallMicrophoneOutcome: String, CaseIterable { case found, noneFound = "none-found", several }`,
derived from the notice (nil means found). No count of processes, no name,
no UID.

### 4.7 `MacRecorderModel` (app layer)

- `private(set) var microphoneNoticeText: String?` is set to
  `recorder.status().microphoneNotice?.message` right after a successful
  start (`case .success`). It is set to nil at the top of `performStart`
  (next to `startErrorText = nil`) and when `performStop` sets
  `activity = .idle`.
- `microphoneSummary` becomes a computed `String`. `menuOpened()` stores
  `microphoneSnapshot = devices()` (a `MicrophoneDevices`) and
  `microphoneChoice = MicrophoneChoice.load(from: preferences)`, both
  `private(set)` and observed. The summary is
  `MicrophoneChoice.summary(devices:choice:defaultUID:mode: form.mode)`, so
  switching Call and In person in the open menu updates the line. Before the
  first `menuOpened()`, the snapshot is empty and the choice is the loaded
  one.

The silence warning adds these members to the model:

- `private(set) var silenceWarningText: String?`.
- `pollOnce` sets it to `status.silenceWarning?.message` on every tick while
  recording. It is set to nil at the top of `performStart` and when
  `performStop` sets `activity = .idle`.
- `RecorderMenuView`'s `.recording` content shows it under the elapsed time,
  above Stop, as
  `Label(text, systemImage: "exclamationmark.triangle.fill")` in
  `.foregroundStyle(.orange)` with `.fixedSize(horizontal: false, vertical: true)`.
- The menu-bar label is unchanged. The menu window shows the warning when
  opened.

### 4.8 Settings

`MicrophoneSettingsModel.reload()` uses `MicrophoneChoice.settingsEntries`.
`selectionID`'s getter maps `.automatic` to `MicrophoneEntry.automaticID`.
The setter is unchanged: it finds the entry by id and saves its choice. The
footnote becomes (exact text): "Automatic records the microphone the call
app is using when you press Record in Call mode, or the Mac's input if no
app is using one. In person, Automatic and System default record the Mac's
input. System default follows the Mac's input each time you press Record."

### 4.9 Stored values (`earshot.microphone`, Mac `UserDefaults`)

| Stored | Means |
|---|---|
| absent | Automatic |
| `{"choice":"system-default"}` | System default |
| `{"name":"USB Camera","uid":"usb-1"}` | that device |
| anything else | System default (as before) |

An older build reading `{"choice":"system-default"}` falls back to its own
default, which is System default, so a downgrade keeps the user's choice.

## 5. Behaviour and edge cases

### 5.1 When processes are consulted

Processes are consulted only for `.automatic` with `.call`. In-person with
`.automatic` resolves exactly as `.systemDefault` and has no notice.
`.systemDefault` and `.device` ignore processes completely: no read, no
notice, the same errors as now. A test proves that `inputUses` is not
called in those cases.

### 5.2 Which processes count

A process counts when its `pid != ownPID` and `isRunningInput` is true.
earshot's own process never counts, even if it reports a device. Its
capture has not started at that point, and the PID check guards against
anything else (playback, a Capture Spike window).

### 5.3 The rule (`CallMicrophone.inUse`)

1. `pickable = InputDeviceChoice.pickable(devices)`.
2. For each counted process, for each reported device:
   - if its `uid` is in `pickable`, that device;
   - else the first `pickable` sub-device (in `subDeviceUIDs` order) whose
     `outputStreamCount == 0`;
   - else the first `pickable` sub-device;
   - else nothing.

   One device at most per reported device. The device is marked "with
   output" if this process `isRunningOutput`.
3. Merge by uid. A device is "with output" if any process that reported it
   runs output.
4. Sort by:
   1. with output before without;
   2. not `defaultUID` before `defaultUID`;
   3. `name.lowercased()`;
   4. `uid`.

### 5.4 Outcome (`resolveAtStart`, Automatic and Call)

- **No device found.** Resolve as `.systemDefault`: the default, or throw
  `.noMicrophone` as now. The notice is
  `.noCallMicrophone(deviceName: default.name)`.
- **One device found.** That device, no notice.
- **Two or more found.** The first, with
  `.severalInUse(deviceName: first.name)`.

### 5.5 Messages (exact)

- `No call microphone found; recording \(name).`
- `More than one microphone is in use; recording \(name).`

These follow the brief's example with a final period. There is no em dash.
`name` is the device's Core Audio name, as `near_device` gets it.

### 5.6 What is written and when it is kept

- **`near_device`** is the resolved device's name. The code path is
  unchanged (`devices.microphone` comes from `AudioCapture.microphoneName`,
  which comes from `input.name`).
- **No following.** Nothing listens for the call app's changes. A switch
  during the recording keeps the Start device. If the Start device
  disappears, the existing stall and input-loss stop applies (as today for
  any device).
- **The notice is shown only while recording**, under the elapsed time.
  After Stop it is gone; the existing stop notices are unchanged. It is not
  written to `meeting.json` or anywhere else.

### 5.7 Smaller cases and the logging rule

- **The menu's idle line** reads "Microphone: Automatic (the call's
  microphone)" in Call mode and "Microphone: System default (<name>)" in In
  person mode, with Automatic set.
- **Settings rows:**
  1. "Automatic (the call's microphone)" (id `earshot-automatic`)
  2. "System default (<name>)" (id `""`)
  3. the devices
  4. "<name> (not connected)" for a missing named device, as before

  A device whose UID equals `earshot-automatic` is dropped from the rows, so
  ids stay unique.
- **Existing users** whose key is absent (today "System default") become
  Automatic, as the brief requires. Users with a named device keep it.
- **Logging and privacy:** no bundle ID, process name or PID is read
  into, or written to, anything but the in-memory snapshot of one Start.
  `AudioProcessInputUse` is dropped when `build()` returns. The only log
  line is the outcome word.

### 5.8 DEBUG seams (`RecorderDebugSupport.swift`)

String-only, so app tests never name EarshotCore types:

- `SyntheticCaptureInput.noticeOnNextStart(noCallMicrophone: String?)` and
  `noticeOnNextStart(severalInUse: String?)`. These set a private
  `CallMicrophoneNotice?` returned once in the next `MacCaptureDevices`.
- `MacRecorderModel.setNextMicrophoneNoticeForTesting(noCallMicrophone name: String)`
  and `…(severalInUse name: String)` forward to the synthetic input.
- `SyntheticCaptureInput.push(seconds:silentNear:)`. With `silentNear: true`,
  the near track gets zeros and the far track its sine. The existing
  `push(seconds:)` calls it with `false`. `MacRecorderModel.pushForTesting(seconds:silentNear:)`
  forwards to it.
- `MacRecorderModel.pollForTesting()` runs `pollOnce(checkInputs: false)`
  once, so a test does not wait for the 0.5 s poll.
- `MacRecorderModel.setMicrophoneDevicesForTesting(names: [String], defaultIndex: Int?)`
  is optional. Add it only if the `devices` closure of `forTesting` needs to
  return devices: make it read a box, as `meetingsRootBox` does, with input
  stream count 1 and the uid equal to the name. The summary test in 6.4
  works with the existing empty list ("System default (none)"), so prefer
  not adding it.
- The existing `microphoneSummary` and the new `microphoneNoticeText` are
  internal and readable from `@testable` tests.

### 5.9 Order inside `build()`

The process snapshot is taken in the same place as today's resolve: after
the permission check, before any tap, aggregate, IO proc or file exists.
The device list and default UID used for the choice are the ones read in
that same `build()`.

### 5.10 `apps/DESIGN.md` text (the implementer writes it)

- **4.3, "Capture files":** change "a call writes `near_me.wav` (the chosen
  microphone)" to "a call writes `near_me.wav` (the microphone resolved at
  Start, 4.5)".
- **4.5:** replace the "Microphone (Mac, step 19)" bullet with:

  - **Microphone (Mac, steps 19 and 24n).** `earshot.microphone` holds the
    choice. Absent means Automatic; `{"choice":"system-default"}` means the
    system default input; `{"name", "uid"}` means that device. Any other
    value reads as the system default. It is not in `PreferenceKey.all`
    (that list is the iPhone's migration list). The Settings picker
    (Automatic, System default, then each input) writes it at once, like the
    meetings-folder row. The choice is resolved at each Start (EarshotCore's
    `MicrophoneChoice.resolveAtStart`):
    - **A named device** that is not connected refuses the recording with a
      message naming it.
    - **System default** records the default input.
    - **Automatic, in person,** records the default input.
    - **Automatic, in a call:** earshot reads Core Audio's process objects
      once. It reads no bundle IDs or names. Processes other than its own
      that are running input count. For each, earshot takes the devices it
      reports in input scope that are inputs in the device list. A device
      outside the list (a private aggregate) stands for its first active
      sub-device that is an input without outputs, else its first input.
      - With none, earshot records the default input and the recording
        screen says "No call microphone found; recording <name>."
      - With one, earshot records it.
      - With more than one, earshot picks, in order: one used by a process
        that is also playing audio, then one that is not the default input,
        then by name. The screen says "More than one microphone is in use;
        recording <name>."

    The device is fixed at Start. A switch of microphone by the call app
    during the recording is not followed. `near_device` names the device
    recorded. Nothing about other processes is stored, logged or sent (step
    24n).

- **4.3:** after "Capture files", add a new bullet:

  - **Silence warning (Mac, step 24n).** In a call, once the near channel has
    30 s of audio and every near sample so far has a peak at or below
    -70.0 dBFS (earmark's silence-skip level, contract section 14, on the
    same 16 kHz samples: an Int16 magnitude of at most 10), the menu window
    shows "<device> has sent no sound for 30 seconds, so your side of the
    call is not being heard. earshot is still recording. Check the
    microphone (is the Mac's lid closed?), or stop and choose another
    microphone in earshot's Settings." It clears for the rest of the
    recording as soon as one louder sample arrives. It never stops or
    switches the recording, it is not written anywhere, and in-person
    recordings never show it. EarshotCore's `MacRecorder` decides it.

### 5.11 LIVE-CHECKLIST rewording of existing Mac items

The implementer applies these changes. Keep each item's other text and its
"Covers:" line.

- **Item 15:** "Microphone "System default (<your input>)"" becomes
  "Microphone "Automatic (the call's microphone)"".
- **Part C "Starts with":** "microphone System default" becomes
  "microphone Automatic".
- **Item 22:** "Microphone: System default (<your input>)" becomes
  "Microphone: Automatic (the call's microphone)".
- **Item 23:** after "the menu-bar item shows a filled record symbol and a
  counting time", add: "; the menu shows "No call microphone found;
  recording <your input>." under the time (no call is running)".
  `near_device` stays "your microphone".
- **Item 32:** "a Microphone picker set to "System default (<your input>)"
  listing your inputs" becomes "a Microphone picker set to "Automatic (the
  call's microphone)", then "System default (<your input>)" and your
  inputs".
- **Item 26:** "play a video 30 s, Stop" becomes "play a video 45 s; after
  about 30 s the menu window shows "<your input> has sent no sound for 30
  seconds, so your side of the call is not being heard. …" and the time
  keeps counting. Stop". The rest is unchanged. After the input volume is
  restored, the "Quiet call test" adds: "→ no silence warning while it
  records".
- **Item 33:** the last sentence becomes "Set the Microphone back to
  Automatic."
- **Part E "Starts with":** "microphone System default" becomes "microphone
  Automatic".

### 5.12 The silence warning: decisions

- **Message (exact, one paragraph, no em dash).**
  `\(name) has sent no sound for 30 seconds, so your side of the call is not being heard. earshot is still recording. Check the microphone (is the Mac's lid closed?), or stop and choose another microphone in earshot's Settings.`
  `name` is the recorded device's name (`MacCaptureDevices.microphone`),
  the same as `near_device`.
- **Call only.** In-person recordings never warn, whatever the far channel
  carries. The brief says so, and an in-person room can be quiet.
- **Any microphone setting.** The warning applies to Automatic, System
  default and a named device, because the closed lid is silent whichever
  setting chose it.
- **The window is the first 30 s of near audio, then for as long as it
  stays silent.** The warning appears at 480 000 near frames if the running
  peak is still silent. It stays while the peak stays silent: 2 minutes of
  zeros keep it on. It clears at the first louder sample and never comes
  back in that recording. A microphone that works for 10 s and then goes
  dead never warns. That case is out of the brief's scope (section 9), and
  a disconnected device is already stopped by the stall and input-loss
  watch.
- **Never stops or switches** the recording. No call to `onStopRequest`.
  `lastAudio` is updated for zero samples as now, so the stall watchdog
  does not fire on silence.
- **Not stored, and logged without names.** It is not in `meeting.json`.
  `MacRecorder` does not log it, because `status()` stays free of side
  effects. `MacRecorderModel.pollOnce` logs one info line,
  `"near channel silent for 30 s"`, when `silenceWarningText` goes from nil
  to a value, with no name. After the recording, earmark's own
  skip notice ("Your microphone was silent.") tells the rest.
- **Cleared** when the recording stops (`State()` reset) and at the next
  Start.
- **The far channel** is not considered. earmark skips near only when far
  has sound, but when both are silent the user still needs to hear that
  their microphone is dead.
- **Threading.** `nearPeakMagnitude` is read and written only under the
  recorder's lock, as `frames` is. The per-batch scan is O(n) over samples
  the writer already holds. It runs only until the peak exceeds 10, so
  normal recordings stop paying for it within the first batch with sound.

## 6. Tests

Shared fakes stay in `Tests/EarshotCoreTests/Fakes/`
(`MemoryPreferences`, `FakeMacCaptureInput` with the new
`noticeOnNextStart(_:)`, `FakeClock`). The test helpers are local
`private func dev(_ uid:_ name:inputs:outputs:)` and
`private func use(pid:in:out:_ devices:)`. No sockets, no sleeps.

### 6.1 Acceptance criteria to tests

| Brief criterion | Tests |
|---|---|
| Automatic is added, is the default for a new install and for an absent setting; System default and named devices stay | `MicrophoneChoiceTests.absentKeyIsAutomatic`, `MicrophoneChoiceTests.savingSystemDefaultWritesMarker`, `MicrophoneAutomaticTests.savingAutomaticRemovesKey`, `.systemDefaultMarkerRoundTrips`, `.storedConfigurationAbsentIsAutomatic`, `.settingsRowsPutAutomaticFirst`, `.settingsRowsKeepMissingDevice`, `.settingsRowsSelectAutomatic`; unchanged existing `saveAndLoadRoundTrip`, `unparseableOrEmptyUIDIsSystemDefault`, `systemDefaultResolvesToDefaultInput`, `chosenDeviceResolves`, `missingChosenDeviceRefusesByName`, `entries*`, `summaryLines` |
| Automatic and Call record the input another process is using; earshot's own process does not count | `CallMicrophoneTests.otherProcessOnWebcamIsChosen`, `.ownProcessDoesNotCount`, `.processNotRunningInputDoesNotCount`, `.privateAggregateStandsForItsMicrophone`, `.aggregateSubDevicePrefersPureInput`, `.visibleAggregateIsUsedAsItself`, `.outputOnlyDeviceIsIgnored`, `.earshotAggregateIsIgnored` |
| None in use: the system default, plus a one-line notice naming it | `CallMicrophoneTests.noneInUseFallsBackWithNotice`, `.noneInUseAndNoDefaultIsNoMicrophone`, `.unreadableAggregateFallsBack`, `.noticeMessages`; app: `RecorderMicrophoneTests.noticeShowsWhileRecordingAndClearsAfterStop` |
| Several in use: a stated, tested rule; the notice names the choice | `CallMicrophoneTests.playingProcessWinsOverListener`, `.nonDefaultWinsAmongEquals`, `.nameOrderBreaksTies`, `.sameDeviceTwiceIsOneInput`, `.severalInUseNotice`; app: `RecorderMicrophoneTests.severalNoticeShows` |
| The device chosen is `near_device` | `MacRecorderMicrophoneNoticeTests.nearDeviceIsTheResolvedName` (the fake returns a name with Automatic, and `meeting.json`'s `near_device` equals it); existing `RecorderWiringTests.callRecordingLandsInContextFolder` (`near_device` "Test Microphone") |
| In person is unchanged | `CallMicrophoneTests.inPersonAutomaticIsSystemDefault` (closure not called, default device, no notice), `.systemDefaultAndDeviceIgnoreProcesses`; `MicrophoneAutomaticTests.summaryFollowsMode`; app: `RecorderMicrophoneTests.summaryFollowsMode` |
| A switch during the recording is not followed | `MacRecorderMicrophoneNoticeTests.choiceIsReadOnceAtStart` (one `startCapture`, and the notice and `near_device` are the same after more audio); plus by reading: no listener is added (verifier greps). DESIGN text in 5.10 |
| No new entitlement or permission; nothing about other apps stored, logged or sent | Verification greps (7.1): entitlements and Info.plist unchanged, no `kAudioProcessPropertyBundleID` anywhere under `apps/`, the only new log line is the outcome enum; `LogMessage`'s compile-time rule. Device: N8 |
| Silence warning: Call mode, near silent (earmark's -70 dBFS) for the first 30 s gives a warning naming the device and saying the user's side is not heard; it clears when sound arrives; it never stops or switches; in person shows none | `MacRecorderSilenceWarningTests.silentNearFor30sWarns`, `.notBefore30s`, `.thresholdMatchesEarmark`, `.loudestInt16DoesNotTrap`, `.clearsWhenSoundArrivesAndStaysCleared`, `.soundBefore30sNeverWarns`, `.warningNeverStops`, `.inPersonNeverWarns`, `.anyMicrophoneChoiceWarns`, `.clearedAfterStop`, `.warningMessage`; app: `RecorderMicrophoneTests.silenceWarningShowsAndClears`; device: N10 |
| The iPhone is unchanged | `git diff --stat` shows nothing under `apps/iOS` or `apps/Shared` |
| App test code does not import EarshotCore | `RecorderMicrophoneTests.swift` has only `@testable import EarshotMac` (grep) |
| `make check` passes; LIVE-CHECKLIST gains "Step 24n" (including the lid-closed silence check) | 7.1; N10 |

### 6.2 What each EarshotCore test asserts

`MicrophoneChoiceTests` (two replaced tests, section 8):

- `absentKeyIsAutomatic`: `load(MemoryPreferences()) == .automatic`.
- `savingSystemDefaultWritesMarker`: save a device, then save
  `.systemDefault`. The data equals `{"choice":"system-default"}` and loads
  as `.systemDefault`.

`MicrophoneAutomaticTests` (new):

- `savingAutomaticRemovesKey`: after a device was saved, saving
  `.automatic` leaves `data(forKey:) == nil` and `load == .automatic`.
- `systemDefaultMarkerRoundTrips`.
- `storedConfigurationAbsentIsAutomatic`:
  `StoredConfiguration.microphone(in:) == .automatic`.
- `settingsRowsPutAutomaticFirst`, using built-in and USB devices with
  choice `.automatic`:
  - labels are `["Automatic (the call's microphone)", "System default (Built-in Microphone)", "Built-in Microphone", "USB Camera"]`
  - ids are `["earshot-automatic", "", "builtin", "usb-1"]`
  - the first choice is `.automatic`
- `settingsRowsKeepMissingDevice`: with a missing named device, the last
  row is "USB Camera (not connected)".
- `settingsRowsSelectAutomatic`: a device with uid `earshot-automatic` is
  not listed, and ids are unique.
- `summaryFollowsMode`:
  - `.automatic` with `.call` gives "Automatic (the call's microphone)"
  - `.automatic` with `.inPerson` gives "System default (USB Camera)", and
    "System default (none)" with no default
  - `.systemDefault` and `.device` give the same text for both modes

`CallMicrophoneTests` (new; own PID 100; default is "builtin" "Built-in
Microphone"; "usb-1" "USB Camera"):

- `otherProcessOnWebcamIsChosen`: pid 200, in and out, on usb-1. The result
  is USB Camera with notice nil. `inputUses` is called exactly once.
- `ownProcessDoesNotCount`: pid 100 on usb-1 gives Built-in with
  `.noCallMicrophone("Built-in Microphone")`.
- `processNotRunningInputDoesNotCount`.
- `outputOnlyDeviceIsIgnored`: a reported "speakers" device with 0 inputs
  and 2 outputs gives the fallback.
- `earshotAggregateIsIgnored`: a reported `earshot-capture-x` device gives
  the fallback.
- `privateAggregateStandsForItsMicrophone`: reported "vpau-1" (not in the
  device list) with subs ["speakers", "usb-1"] gives USB Camera.
- `aggregateSubDevicePrefersPureInput`: subs ["airpods" (1 in, 2 out),
  "usb-1" (1 in, 0 out)] give usb-1; subs ["airpods"] give AirPods.
- `visibleAggregateIsUsedAsItself`: a pickable aggregate uid with subs gives
  the aggregate.
- `unreadableAggregateFallsBack`: a reported uid not in the list with no
  subs.
- `noneInUseFallsBackWithNotice`.
- `noneInUseAndNoDefaultIsNoMicrophone`: throws `.noMicrophone`.
- `sameDeviceTwiceIsOneInput`: two processes on usb-1 give no notice.
- `playingProcessWinsOverListener`: pid 200 in only on "mic-2" (not
  default), and pid 300 in and out on builtin (default). The result is
  Built-in with `.severalInUse("Built-in Microphone")`. This proves rule 1
  beats rule 2.
- `nonDefaultWinsAmongEquals`: both in and out, on builtin and usb-1. The
  result is USB Camera with the several notice.
- `nameOrderBreaksTies`: two non-default devices, both listen-only, "Zeta"
  and "alpha". The result is alpha.
- `inPersonAutomaticIsSystemDefault`: `inputUses` sets a flag. The flag
  stays false; the result is the default with notice nil.
- `systemDefaultAndDeviceIgnoreProcesses`: the flag stays false for both.
  `.device` missing still throws `.microphoneNotConnected(name:)`.
- `noticeMessages`: the two exact strings of 5.5.
- `inUseRanksAll`: `CallMicrophone.inUse` returns the full ranked list for
  three devices.
- `severalInUseNotice`: the notice is `.severalInUse` with the first
  device's name, and its message is the exact text.

`MacRecorderSilenceWarningTests` (new; `MacRecorderHarness`,
`FakeMacCaptureInput` named "Test Microphone"; audio is fed with
`h.recorder.append(_:channel:)`; `n = 480_000`):

- `silentNearFor30sWarns`: call mode, far 1000s and near 0s, n frames
  each, in 10 ms batches or one batch. `status().silenceWarning ==
  .silentMicrophone(deviceName: "Test Microphone")`.
- `notBefore30s`: near n - 1 frames of 0 gives nil. One more gives the
  warning.
- `thresholdMatchesEarmark`:
  - `isSilentPeak(magnitude:)` is true for 0 and 10, false for 11 and
    32768
  - near n frames of ±10 warns; ±11 does not
  - `silenceWarningPeakDBFS == -70.0`, `silenceWarningSeconds == 30`
- `loudestInt16DoesNotTrap`: a near batch containing `Int16.min` is sound
  (no warning, no crash).
- `clearsWhenSoundArrivesAndStaysCleared`: after the warning, one near
  sample of 500 gives nil. Another n frames of 0 still give nil.
- `soundBefore30sNeverWarns`: one loud sample at frame 100, then zeros to
  2n, gives nil.
- `warningNeverStops`: with the warning on, `checkInputs()` with the fake
  clock advanced 1 s after the last append; `onStopRequest` was not called
  and the phase is `.recording`.
- `inPersonNeverWarns`: in-person, far (the microphone) n frames of 0 gives
  nil.
- `anyMicrophoneChoiceWarns`: the request microphone `.device(…)` and
  `.systemDefault` both warn.
- `clearedAfterStop`: after `stop()`, `status().silenceWarning == nil`. A
  new start with loud near audio does not warn.
- `warningMessage`: the exact text of 5.12 for "MacBook Air Microphone".

`MacRecorderMicrophoneNoticeTests` (new; uses `MacRecorderHarness` and
`FakeMacCaptureInput`):

- `noticeIsInStatusWhileRecording`: the fake scripts
  `.noCallMicrophone("Built-in Microphone")`. Start a call with
  `.automatic`; `status().microphoneNotice` equals it.
  `h.input.microphone == .automatic`.
- `noticeClearsAfterStop`: after stop, `status().microphoneNotice == nil`.
- `nearDeviceIsTheResolvedName`: `meeting.json`'s `near_device` is
  "Test Microphone".
- `choiceIsReadOnceAtStart`: `h.input.starts == 1` after appends and a
  `checkInputs()`, and the notice is unchanged.

### 6.3 Criteria added by this plan

- A downgrade-safe stored value (4.9): covered by
  `savingSystemDefaultWritesMarker` and the unchanged
  `unparseableOrEmptyUIDIsSystemDefault`.
- Output-only devices, earshot's aggregate and private aggregates: the
  tests above.
- The menu line follows the mode while the menu is open:
  `RecorderMicrophoneTests.summaryFollowsMode`.

### 6.4 App tests (`apps/macOS/Tests/RecorderMicrophoneTests.swift`, CI macOS job)

`@MainActor @Suite(.serialized)`. It uses `MacRecorderModel.forTesting`
with temporary folders, as `RecorderWiringTests` does.

- `noticeShowsWhileRecordingAndClearsAfterStop`: call
  `setNextMicrophoneNoticeForTesting(noCallMicrophone: "MacBook Air Microphone")`,
  then `startTapped()`. `microphoneNoticeText` is "No call microphone found;
  recording MacBook Air Microphone.". Then push 1 s and `stopTapped()`;
  `microphoneNoticeText == nil`.
- `severalNoticeShows`: the same with `severalInUse: "USB Camera"`, giving
  "More than one microphone is in use; recording USB Camera.".
- `noNoticeWithoutOne`: a plain start gives nil.
- `silenceWarningShowsAndClears`: a call. `pushForTesting(seconds: 31,
  silentNear: true)`, then `pollForTesting()`. `silenceWarningText` starts
  with "Test Microphone has sent no sound for 30 seconds" and
  `activityName == "recording"`. Then `pushForTesting(seconds: 1)` (sine on
  near) and `pollForTesting()` give nil. Then `stopTapped()`; the recording
  is saved as usual.
- `inPersonSilenceDoesNotWarn`: in-person, 31 s pushed with
  `silentNear: true` (in person there is no near track, so the far sine
  plays), then poll; nil.
- `summaryFollowsMode`: `menuOpened()`, then call `setFormForTesting(mode:
  "call", …)`. `microphoneSummary` is "Automatic (the call's microphone)".
  Then `mode: "in-person"` gives "System default (none)".

## 7. Verification

### 7.1 In the sandbox

```sh
make check
cd apps/EarshotCore && swift test --filter 'CallMicrophoneTests|MicrophoneAutomaticTests|MicrophoneChoiceTests|MacRecorderMicrophoneNoticeTests|MacRecorderSilenceWarningTests'
git diff --stat origin/apps...HEAD -- apps/iOS apps/Shared apps/macOS/Support apps/project.yml .github bin python tests etc install.sh   # expect nothing
grep -rn "kAudioProcessPropertyBundleID\|bundleID" apps/macOS apps/EarshotCore/Sources   # expect nothing
grep -n "import EarshotCore" apps/macOS/Tests/RecorderMicrophoneTests.swift   # expect nothing
grep -rn "logger\.\(info\|error\|debug\)" apps/macOS/App/Capture/AudioCapture.swift   # the only new line is "call microphone \(outcome)"
grep -n "AudioHardwareProcess\|addPropertyListener\|AudioObjectAddPropertyListener" apps/macOS/App/Capture/CoreAudioHAL.swift   # nothing new: no Swift overlay, no listener
grep -n "Step 24n" apps/LIVE-CHECKLIST.md
grep -n "24n" apps/DESIGN.md
```

The verifier also reads the following:

- `CoreAudioHAL.processInputUses` uses `kAudioObjectPropertyScopeInput` for
  `kAudioProcessPropertyDevices`.
- `AudioCapture.build()` calls `resolveAtStart` before `setUpSources`.
- `MicrophoneSettingsSection` handles `.automatic`.
- The menu line and the notice line read as 5.5 and 5.7 say.

### 7.2 CI's macOS job (`make check-apple`)

It proves that the app layer compiles against the macOS 26 SDK:

- the selectors, and their value types (`UInt32`, `pid_t`, `AudioObjectID`)
- the exhaustive switches
- the new DEBUG seams

It also proves that `RecorderMicrophoneTests` and the existing recorder
tests pass. It does not touch real audio devices or other processes.

### 7.3 Operator checks on a Mac (new `apps/LIVE-CHECKLIST.md` section)

The implementer adds this section after "Step 24m", in this form:

```
## Step 24n: Mac call microphone

Run with a TestFlight Mac build made after step 24n was merged. You need the
webcam with a microphone (or a USB microphone), a call app (FaceTime to the
iPhone, or a browser call), and Console open with a filter on subsystem
`earshot` (Action > Include Info Messages). Delete the meetings these make
afterwards.
```

Each item is an action and an expected result:

- **N1.** If you never chose a microphone (or chose System default before
  this build without saving a device), open Settings. → The picker's first
  row is "Automatic (the call's microphone)" and it is selected. The next
  row is "System default (<your input>)", then your inputs. The menu says
  "Microphone: Automatic (the call's microphone)" with Call selected, and
  "Microphone: System default (<your input>)" with In person selected.
- **N2.** Microphone Automatic. Start a call and set the call app's
  microphone to the webcam. While it is connected, Call, title "Webcam
  call", Record. Talk 20 s with the remote side talking too, then Stop. →
  No microphone line under the time while recording. In `meeting.json`,
  `near_device` is the webcam's name. `near_me.flac` has your voice. Console
  shows "call microphone found".
  If instead the line "No call microphone found; recording <your input>."
  appears, the sandbox does not show other apps' input: report it with the
  Console line ("call microphone none-found").
- **N3.** Hang up and close the call app. Record (Call, title "Before
  call"). → "No call microphone found; recording <your input>." under the
  time. Now start the call on the webcam and talk 20 s, then Stop. →
  `near_device` is your input (the system default), not the webcam; earshot
  did not follow. If no line appeared at Record, report it: something on
  the Mac holds the default input all the time.
- **N4.** A call on the webcam, and QuickTime Player > File > New Audio
  Recording with its microphone set to the Mac's built-in microphone,
  recording. Record (Call, title "Two inputs") for 20 s, then Stop. → "More
  than one microphone is in use; recording <webcam name>." under the time,
  and `near_device` is the webcam. Stop QuickTime's recording without saving.
- **N5.** With the call still on the webcam, In person, title "Room
  automatic", Record 20 s, Stop. → No microphone line. `far_device` is your
  system default input, and the near fields are null.
- **N6.** In Settings choose the USB microphone or webcam by name. With a
  call on the other microphone (or none), Call, Record 20 s, Stop. → No
  microphone line, and `near_device` is the chosen device. Unplug it and
  press Record. → The step 19 refusal naming it, as in item 32. Choose
  System default, Record 20 s with the call on the webcam. → No line, and
  `near_device` is the system default. Set it back to Automatic.
- **N7.** Mid-call switch. Automatic, a call on the webcam, Record. After
  10 s, switch the call app to the built-in microphone, talk 10 s, Stop. →
  `near_device` is the webcam. The recording kept going (no stop notice).
- **N8.** In Console, look over the earshot lines from N2 to N7. → No app
  name, bundle ID or process number appears. The only microphone lines are
  "call microphone found", "none-found" or "several".
- **N10.** Silence warning with the lid closed. Connect an external display,
  keyboard and mouse (clamshell), and close the MacBook's lid. In Settings
  choose "MacBook Air Microphone" (or your MacBook's built-in microphone) by
  name. Start a call on any app, Call, title "Lid closed", Record, and talk.
  → About 30 s after Record, the menu window shows "MacBook Air Microphone
  has sent no sound for 30 seconds, so your side of the call is not being
  heard. earshot is still recording. …". The time keeps counting. Open the
  lid and talk. → Within a second or two of your voice reaching the
  microphone, the warning is gone. Stop. → The meeting is saved as usual.
  Repeat with the lid open the whole time and talk from the start. → No
  warning at any time. Set the Microphone back to Automatic.
- **N11.** In person, title "Quiet room", lid closed (or input volume all
  the way down), Record 45 s, Stop. → No silence warning.
- **N9.** Look at System Settings > Privacy & Security after N2. → earshot
  appears only under Microphone and Screen & System Audio Recording, as
  before. No new prompt appeared at any point in N1 to N8.

## 8. Deviations

- **Two existing tests are replaced.**
  `MicrophoneChoiceTests.absentKeyIsSystemDefault` and
  `MicrophoneChoiceTests.savingSystemDefaultRemovesKey` pin the behaviour
  the brief changes: an absent setting is now Automatic, and "System
  default" can no longer be stored as absence. They become
  `absentKeyIsAutomatic` and `savingSystemDefaultWritesMarker`. No other
  existing test is edited. The plan keeps `entries`, `summary`'s existing
  signature and `resolve(in:defaultUID:)` as they are, so their tests still
  hold. The Settings rows come from the new `settingsEntries`, and
  `summary` gains a defaulted `mode`.
- **The DESIGN 4.5 contract changes** (absent now means Automatic, and a
  marker stores System default). The brief requires this, and the operator
  chose it ("go C"). The implementer writes the text in 5.10. This is not a
  section 2 decision.
- **Existing Mac G5 checklist items are reworded** (5.11), as step 24m did
  for its item 25. Without the rewording, items 15, 22, 23, 32 and 33 would
  expect the old default and fail.
- **"More than one input" is counted after merging by device.** Two
  processes on the same microphone are one input, with no notice. The brief
  speaks of inputs, not processes.
- **The notice is shown only while recording**, not kept after Stop or
  written to the meeting. The brief asks for it "on the recording screen".
- **Silence warning details the brief left open.** The plan decides these:
  - the peak rule matches earmark exactly (Int16 magnitude ≤ 10)
  - the window counts near frames, not wall time
  - the warning covers every microphone setting, not only Automatic
  - once sound has arrived it does not return in that recording
  - the far channel is not considered
- **Existing item 26 is reworded** (5.11). A muted microphone in a call now
  shows the warning, and the old text did not expect it.

## 9. Out of scope

- Following a microphone change during the recording (DESIGN says it is not
  followed).
- Telling the call app apart by name or bundle ID, or ignoring named system
  daemons. The plan never reads bundle IDs.
- Any `kAudioDevicePropertyDeviceIsRunningSomewhere` fallback, which can be
  added if N2 shows the sandbox hides other processes.
- Automatic for in-person recordings beyond the system default.
- A silence warning for a microphone that goes dead after it has carried
  sound, for the far (system audio) channel, or in person. Also any
  notification or sound for the warning (the menu window shows it).
- The iPhone, the Capture Spike's own input picker, and the CLI.
