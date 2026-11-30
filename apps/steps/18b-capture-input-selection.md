# Step 18b: Capture spike: input selection

No operator decision is needed to build this step, and **`apps/ci/ci.yml` does
not change** (no host action). `apps/DESIGN.md` does not change.

One thing to flag: the brief's expected result for the AirPods run ("alignment
was not measured") is not what the step 18 analysis prints for a call without
pings. With both files present it always measures, and a run without pings
fails with "found N pings on both channels, need at least 3", or with offset
problems if a video onset happens to pair with a speech onset. This plan adds a
**"Pings played" toggle** (Call mode, on by default). Switched off, the analysis
skips the alignment probe, so the report's only problem is exactly "alignment
was not measured", as the brief says. See Deviations.

## 1. Outcome

The Capture Spike window has an input picker, labelled "Near input" in Call
mode and "Room input" in In-person mode. It lists the Mac's current input
devices, starts on the system default input, and updates when devices are
added or removed, through a Core Audio listener. The chosen device is passed to
`AudioCapture` by UID. The capture no longer reads the default input. At Start
the UID is looked up again in a fresh device list. If it is gone, Start refuses
with a plain message naming the device, and nothing is recorded. Far stays the
global process tap. The window shows the current default output device for
information and keeps it current.

The report's header names the input device and the output device. In Combined
mode it also names the device whose clock drives the aggregate, read back from
the aggregate's main sub-device. The rules (which devices are listed, the
initial choice, keeping a vanished choice, the Start check, the clock name and
the report lines) are in EarshotCore with tests. The app layer adds three Core
Audio reads and one listener. The step 18 section of `apps/LIVE-CHECKLIST.md`
is updated, and it gains a short AirPods run.

## 2. Findings

### 2.1 Core Audio properties used (checked 2026-11-30)

Apple's DocC pages for these constants
(`developer.apple.com/tutorials/data/documentation/coreaudio/<name>.json`,
fetched) carry only the Swift declaration, with no prose. Each one exists as
`var <name>: AudioObjectPropertySelector { get }` on macOS:
`kAudioHardwarePropertyDevices`, `kAudioHardwarePropertyDefaultInputDevice`,
`kAudioHardwarePropertyDefaultOutputDevice`, `kAudioDevicePropertyStreams`,
`kAudioAggregateDevicePropertyMainSubDevice`,
`kAudioAggregateDevicePropertyClockDevice` and
`kAudioHardwarePropertyTranslateUIDToDevice`. I took the semantics from the
header comments in `CoreAudio.framework/Headers/AudioHardware.h` (macOS 11.3
SDK copy at `github.com/phracker/MacOSX-SDKs`, read 2026-11-30). In that SDK
the main sub-device property is still named `...MasterSubDevice` (`'amst'`).
The current SDK renames it `...MainSubDevice`, the name the existing code
already uses for the creation key.

- `kAudioHardwarePropertyDevices` ('dev#', on the system object): "An array of
  the AudioObjectIDs that represent all the devices currently available to the
  system." It is the list the picker is built from. The existing
  `CoreAudioHAL.getArray` reads it unchanged.
- `kAudioHardwarePropertyDefaultInputDevice` / `...DefaultOutputDevice`:
  "The AudioObjectID of the default input/output AudioDevice." These are
  already read by `CoreAudioHAL.defaultInputDevice()` / `defaultOutputDevice()`.
- `kAudioDevicePropertyStreams` in `kAudioObjectPropertyScopeInput`: the
  device's input streams. Step 18 already reads it, in
  `CoreAudioHAL.inputStreamFormats`. A device with zero input streams is not an
  input. This avoids parsing the variable-length `AudioBufferList` of
  `kAudioDevicePropertyStreamConfiguration`.
- `kAudioAggregateDevicePropertyMainSubDevice`: "A CFString that contains the
  UID for the AudioDevice that is currently serving as the master time base of
  the aggregate device. The caller is responsible for releasing the returned
  CFObject." This is the property that answers "which device's clock drives
  the aggregate". It reads with the existing `CoreAudioHAL.getString`, which
  uses `takeRetainedValue()`, matching "caller releases".
- `kAudioAggregateDevicePropertyClockDevice` names an *AudioClockDevice*, which
  overrides the main device only when one is set. We never set one, so it is
  **not read** (dead end: it would come back empty and mislead).
- `kAudioHardwarePropertyTranslateUIDToDevice` returns `kAudioObjectUnknown`
  rather than an error for an unknown UID. It needs the UID passed as a
  qualifier. **Not used.** Start resolves the UID by scanning the fresh device
  list instead, which is the same code the picker uses and can be tested in
  Core.
- `kAudioAggregateDeviceIsPrivateKey`: "a value of 1 means that the
  AudioAggregateDevice is private to the process that created it." It is
  private, not invisible: the app's **own** capture aggregate shows up in its
  own `kAudioHardwarePropertyDevices` list while it exists. It has input
  streams (the tap, and the mic in Combined), so it would show in the picker
  during a recording and fire a list change at Start and Stop. The plan gives
  the aggregate a recognisable UID prefix (`earshot-capture-`) and the Core
  filter drops it.
- `CATapDescription.deviceUID` (DocC, macOS 12): "An optional deviceUID that
  will have a value if this tap only taps a specific hardware device". The
  spike's tap is global (`monoGlobalTapButExcludeProcesses`), so Far does not
  depend on the output device. The output device is information only, as the
  brief says.
- Listeners: `AudioObjectAddPropertyListenerBlock(objectID, &address, queue,
  block)` and `AudioObjectRemovePropertyListenerBlock` with the same block and
  queue. Step 18's `DeviceIO` already uses this pair, and CI compiled it. The
  block type is `AudioObjectPropertyListenerBlock`, that is
  `(UInt32, UnsafePointer<AudioObjectPropertyAddress>) -> Void`.

### 2.2 Swift 6.0 on Linux (probe)

I compiled a scratch package (tools 6.0, Swift 6.0.3, Swift Testing) with the
Core shapes planned here, and it passed:
- a `Sendable, Equatable, Identifiable` struct with a `UInt32` object ID;
- sorting by `(name.lowercased(), uid)` tuples, which is deterministic and
  locale-free (`"alpha" < "Alpha"` by UID tiebreak);
- a function with `throws(InputSelectionError)` (typed throws), checked with
  `#expect(throws: InputSelectionError.notConnected(name: "USB")) { ... }`.

### 2.3 The code as it is (step 18)

- `AudioCapture.build` reads `CoreAudioHAL.defaultInputDevice()` and throws
  `noDefaultInputDevice`. That is the only place the capture picks the mic.
- `CaptureSpikeModel` puts `mic` and `output` into the report header. Then
  `AudioCapture.makeDiagnostics` writes the same names again as `diag mic` and
  `diag output device`, so the devices appear twice.
- `SystemAudioTap` names the aggregate UID `UUID().uuidString`.
- `CaptureAnalysis.analyze` runs `AlignmentProbe.measure` whenever a call has
  both files. A call without pings therefore never reports "alignment was not
  measured" (see the top of this plan).
- Mac tests call `CaptureAnalysis.analyze` with labelled arguments. A new
  parameter with a default value keeps them compiling unchanged.

### 2.4 What could not be checked here

Nothing that needs macOS: whether the picker updates when a USB device is
plugged in, the AirPods input in Combined clocking (a Bluetooth device as the
aggregate's main sub-device may fail or run at 16 or 24 kHz), what the main
sub-device read returns, and how the built-in mic appears with the lid closed
(listed but silent, or absent). These are planned from the header
documentation above. CI's macOS job is the first compile, and G3 answers the
rest.

## 3. Files

Create:

| Path | Purpose |
|---|---|
| `apps/EarshotCore/Sources/EarshotCore/CaptureDevices.swift` | `AudioDeviceInfo`, `InputDeviceChoice`, `InputDeviceEntry`, `InputSelectionError`, `CaptureDevices` (4.1). |
| `apps/EarshotCore/Tests/EarshotCoreTests/CaptureDevicesTests.swift` | Section 6.1. |
| `apps/macOS/App/Capture/AudioDeviceObserver.swift` | Listens for device list and default device changes, calls back on the main actor (4.2). |

Change:

| Path | Change |
|---|---|
| `apps/macOS/App/Capture/CoreAudioHAL.swift` | Add `allDevices()`, `mainSubDeviceUID(_:)` (4.2). |
| `apps/macOS/App/Capture/SystemAudioTap.swift` | Aggregate UID becomes `InputDeviceChoice.ownAggregateUIDPrefix + UUID().uuidString`; add `import EarshotCore`. Nothing else. |
| `apps/macOS/App/Capture/AudioCapture.swift` | Configuration carries the input; resolve it at Start; read the clock; `Output.devices`; drop the `mic` and `output device` diagnostic lines; drop `noDefaultInputDevice` (4.2, 5.3). |
| `apps/macOS/App/Capture/CaptureAnalysis.swift` | Add `measureAlignment: Bool = true` (4.3). |
| `apps/macOS/App/CaptureSpike/CaptureSpikeModel.swift` | Device list, selection, observer, "pings played", header from `Output.devices` (4.4). |
| `apps/macOS/App/CaptureSpike/CaptureSpikeView.swift` | Input picker, output line, "Pings played" toggle (4.4). |
| `apps/macOS/Tests/CaptureAnalysisTests.swift` | Add one test, `alignmentCanBeSkipped` (6.2). Existing tests unchanged. |
| `apps/LIVE-CHECKLIST.md` | Step 18 section edits (7.3). |

Do not change: `apps/project.yml` (folders are listed, new files are picked
up), `apps/ci/`, entitlements, `Info.plist`, `DeviceIO.swift`,
`ChannelFileWriter.swift`, `AudioFileReader.swift`, `TestTonePlayer.swift`,
every other EarshotCore file and test, `.github/`, `bin/`, `python/`,
`tests/`, `etc/`, `install.sh`, the iOS app, `apps/Shared`.

## 4. Interfaces

### 4.1 EarshotCore (`CaptureDevices.swift`, Foundation only)

```swift
/// One Core Audio device, as plain values the app reads from the HAL.
public struct AudioDeviceInfo: Sendable, Equatable, Identifiable {
    public let objectID: UInt32          // AudioObjectID; only valid while connected
    public let uid: String               // kAudioDevicePropertyDeviceUID; stable
    public let name: String              // kAudioObjectPropertyName
    public let inputStreamCount: Int     // kAudioDevicePropertyStreams, input scope
    public var id: String { uid }
    public init(objectID: UInt32, uid: String, name: String, inputStreamCount: Int)
}

/// One row of the input picker.
public struct InputDeviceEntry: Sendable, Equatable, Identifiable {
    public let uid: String
    public let label: String             // "USB Camera", "USB Camera (system default)", "AirPods (not connected)"
    public let isConnected: Bool
    public var id: String { uid }
    public init(uid: String, label: String, isConnected: Bool)
}

public enum InputSelectionError: Error, Equatable, CustomStringConvertible {
    case noneSelected
    case notConnected(name: String)
    public var description: String { get }   // 5.2, exact text
}

public enum InputDeviceChoice {
    /// The UID prefix of earshot's own capture aggregate. Never listed.
    public static let ownAggregateUIDPrefix = "earshot-capture-"
    /// Devices with inputStreamCount > 0 whose uid does not start with the prefix,
    /// first occurrence of each uid kept, sorted by (name.lowercased(), uid).
    public static func pickable(_ devices: [AudioDeviceInfo]) -> [AudioDeviceInfo]
    /// defaultUID when it is pickable; else the first pickable uid; else nil.
    public static func initialSelection(pickable: [AudioDeviceInfo], defaultUID: String?) -> String?
    /// A non-nil current selection is kept as is, even when it is no longer
    /// pickable. nil becomes initialSelection(...).
    public static func reconcile(current: String?, pickable: [AudioDeviceInfo], defaultUID: String?) -> String?
    /// One entry per pickable device, in pickable order; " (system default)" appended
    /// to the default's label. When `selection` is non-nil and not pickable, one more
    /// entry at the end: "<lastKnownName ?? "Unknown device"> (not connected)",
    /// isConnected false.
    public static func entries(pickable: [AudioDeviceInfo], selection: String?, defaultUID: String?,
                               lastKnownName: String?) -> [InputDeviceEntry]
    /// The Start check, against a list read just now. Returns the device with that
    /// uid if it is in pickable(devices). uid nil -> noneSelected; otherwise
    /// notConnected(name: name ?? "the chosen input").
    public static func resolve(uid: String?, name: String?,
                               in devices: [AudioDeviceInfo]) throws(InputSelectionError) -> AudioDeviceInfo
}

/// The devices a recording actually used, for the report.
public struct CaptureDevices: Sendable, Equatable {
    public var input: String             // device name
    public var output: String            // default output name at Start, or "none"
    public var clock: String?            // Combined only: see clockName
    public init(input: String, output: String, clock: String?)
    /// Name for the aggregate's main sub-device UID. nil -> "not reported";
    /// a uid found in `devices` -> that device's name (the own aggregate is never
    /// matched); otherwise "a device not in the device list". Never returns the UID.
    public static func clockName(mainSubDeviceUID: String?, devices: [AudioDeviceInfo]) -> String
    /// Report header lines, in this order:
    /// call: "near input", "output", then "aggregate clock" when clocking == .combined;
    /// in-person: "room input", "output". clock nil in combined -> "not reported".
    public func lines(mode: CaptureMode, clocking: CaptureClocking) -> [CaptureSpikeReport.Line]
}
```

`CaptureSpikeReport` itself does not change. The device lines go into its
`header`.

### 4.2 Mac capture (module `EarshotMac`)

`CoreAudioHAL` additions:

```swift
/// Every device in kAudioHardwarePropertyDevices, in HAL order. A device whose UID
/// cannot be read is skipped. Name falls back to "Unknown device", input stream
/// count to 0. [] if the list cannot be read.
static func allDevices() -> [AudioDeviceInfo]
/// kAudioAggregateDevicePropertyMainSubDevice on an aggregate, via getString; nil on failure.
static func mainSubDeviceUID(_ aggregate: AudioObjectID) -> String?
```

`allDevices` builds each entry from `deviceUID(_:)`, `deviceName(_:)` and
`getArray(device, kAudioDevicePropertyStreams, scope:
kAudioObjectPropertyScopeInput, zero: AudioStreamID(0), ...)`.count, with
`objectID: UInt32(device)`. `AudioObjectID` is `UInt32`, so the conversion is
exact.

`AudioDeviceObserver` (new):

```swift
/// Calls `onChange` on the main actor when the device list, the default input or
/// the default output changes. Nothing else.
@MainActor
final class AudioDeviceObserver {
    init(onChange: @escaping @MainActor @Sendable () -> Void)
    /// Removes the three listeners. Safe to call twice.
    func invalidate()
}
```

The observer registers one `AudioObjectPropertyListenerBlock` on
`AudioObjectID(kAudioObjectSystemObject)`, on `DispatchQueue.main`, for each of
`kAudioHardwarePropertyDevices`, `kAudioHardwarePropertyDefaultInputDevice`
and `kAudioHardwarePropertyDefaultOutputDevice`, using
`CoreAudioHAL.address(_:)`. The block body is
`Task { @MainActor in onChange() }`. It keeps the block and the queue, and
removes each registration with the same three values in `invalidate()`. A
registration whose add call fails is not kept and is logged with its status.
There is no `deinit` work: the model calls `invalidate()`.

`AudioCapture` changes:

```swift
struct Configuration: Sendable {
    var mode: CaptureMode
    var clocking: CaptureClocking        // ignored for .inPerson
    var inputUID: String?                // the picker's selection
    var inputName: String?               // for the refusal message only
}
struct Output: Sendable {
    let folder: URL
    let files: [MeetingChannel: URL]
    let referenceNanos: UInt64
    let devices: CaptureDevices          // new
    let diagnostics: [CaptureSpikeReport.Line]
}
```

`AudioCaptureError` loses `noDefaultInputDevice`. `InputSelectionError` is
thrown as is from `start` (see 5.3).

### 4.3 `CaptureAnalysis`

```swift
static func analyze(folder: URL, isCall: Bool, clocking: String?,
                    toneIntervals: [ClosedRange<Double>],
                    header: [(String, String)],
                    diagnostics: [(String, String)],
                    measureAlignment: Bool = true) throws -> CaptureAnalysisResult
```

The alignment probe runs only when `isCall && measureAlignment` and both
files were read. Nothing else changes.

### 4.4 Model and view

`CaptureSpikeModel` gains (and loses `inputName`):

```swift
private(set) var inputEntries: [InputDeviceEntry] = []
var selectedInputUID: String?            // bound to the picker
private(set) var outputName = "none"
var pingsPlayed = true                   // Call mode only
@ObservationIgnored private var devices: [AudioDeviceInfo] = []      // last allDevices()
@ObservationIgnored private var defaultInputUID: String?
@ObservationIgnored private var lastKnownInputNames: [String: String] = [:]  // uid -> name
@ObservationIgnored private var observer: AudioDeviceObserver?
var selectedInputName: String? { get }   // lastKnownInputNames[selectedInputUID]
```

- `appear()`: `tone.prepare()`, create the observer (`onChange: { [weak self]
  in self?.refreshDevices() }`) if it is nil, then `refreshDevices()`.
- `disappear()`: as now, plus `observer?.invalidate(); observer = nil`.
- `refreshDevices()`: `devices = CoreAudioHAL.allDevices()`,
  `defaultInputUID = CoreAudioHAL.defaultInputDevice().flatMap { try?
  CoreAudioHAL.deviceUID($0) }`, `let pickable =
  InputDeviceChoice.pickable(devices)`, and record each pickable `uid ->
  name` in `lastKnownInputNames`. Then `selectedInputUID =
  InputDeviceChoice.reconcile(...)`, `inputEntries =
  InputDeviceChoice.entries(..., lastKnownName: selectedInputName)`, and
  `outputName` from the default output (or "none"). The microphone permission
  text stays as now.
- `start()`: the configuration gets `inputUID: selectedInputUID, inputName:
  selectedInputName`. The model does no device check of its own: the refusal
  comes from `AudioCapture.start` (5.3). After a refusal, call
  `refreshDevices()`.
- `stop()`: the header is built inside the detached task after
  `capture.stop()`: `[("app", ...), ("macOS", ...)] +
  output.devices.lines(mode:clocking:).map { ($0.key, $0.value) }`. Pass
  `measureAlignment: !isCall || pingsPlayed` (captured at Stop) to `analyze`.
- `describe(_:)` handles `InputSelectionError` (its `description`).

`CaptureSpikeView`:

- After Mode and Clocking: `Picker(model.mode == .call ? "Near input" :
  "Room input", selection: bindable.selectedInputUID)`, with a `ForEach` over
  `model.inputEntries` and `Text(entry.label).tag(Optional(entry.uid))`. The
  tag must be `String?` to match the selection. It uses the default menu
  style and `.disabled(!model.canChangeSettings)`. When `inputEntries` is
  empty, show "No input devices" instead of the picker.
- The `devices` section shows `Output: <outputName> (information only; Far
  records all system audio)` and the microphone permission. The
  "Microphone:" line goes, because the picker replaces it.
- In Call mode, `Toggle("Pings played (measure alignment)", isOn:
  bindable.pingsPlayed)`, disabled unless `canChangeSettings`.

## 5. Behaviour and edge cases

### 5.1 The list

- Listed: devices with at least one input stream, except earshot's own
  aggregate, matched by UID prefix. Duplicate UIDs are listed once. The order
  is by lowercased name, then UID, so it is stable whatever order the HAL
  gives.
- Not filtered: user-made aggregates, virtual devices and the built-in mic
  with the lid closed. The operator chooses. If the chosen device records
  silence, the report's "is silent" problem says so.
- The list refreshes on any of the three notifications, including at Start
  and Stop when the private aggregate comes and goes. The filter hides it, so
  the picker does not flicker to show it.

### 5.2 The selection

- The first time the list has devices, the selection is the system default
  input. If the default is not listable, it is the first device listed, and
  nil if there are none.
- A non-nil selection is **never changed automatically**: not when the default
  input changes, and not when the chosen device disappears. A vanished choice
  stays selected and shows as "<name> (not connected)" at the end of the list.
  When it comes back, it is a normal entry again and stays selected.
- The "(system default)" marker follows the current default.
- Error texts, exact, with no em-dashes:
  - `noneSelected`: "Choose an input device, then press Start."
  - `notConnected(name:)`: "The input \"<name>\" is not connected. Connect it
    or choose another input, then press Start. Nothing was recorded."

### 5.3 Start (`AudioCapture.build`)

1. Microphone authorization check, as now.
2. `let devices = CoreAudioHAL.allDevices()` is read now, not taken from the
   model. Then `let input = try InputDeviceChoice.resolve(uid:
   configuration.inputUID, name: configuration.inputName, in: devices)`. This
   happens before any tap, aggregate, IO proc or file exists, and it throws
   `InputSelectionError` unchanged. `micDevice =
   AudioObjectID(input.objectID)`, `micUID = input.uid`, and `session.micName
   = input.name`.
3. The rest is unchanged: the mic sub-device, the separate mic `DeviceIO` and
   the in-person `DeviceIO` all use `micDevice` and `micUID`.
4. Combined only, right after `SystemAudioTap` is created: `session.clockName
   = CaptureDevices.clockName(mainSubDeviceUID:
   CoreAudioHAL.mainSubDeviceUID(tap.aggregateID), devices: devices)`.
   Failing to read it is not an error.
5. If the device disappears between step 2 and IO start, the existing errors
   apply (`ioProcCreationFailed`, `deviceStartFailed`, or in Combined
   `unexpectedBufferLayout`, because the aggregate then has fewer than `m + 1`
   streams). Nothing ever falls back to another device. The capture never
   calls `defaultInputDevice()` again. The model still uses it, only for the
   initial selection and the marker.

### 5.4 Report

- The header, in order: `app`, `macOS`, then `near input` (or `room input`),
  `output`, and `aggregate clock` (Combined only). Example of a Combined call:

  ```
  earshot capture spike
  app: 0.1.0 (1)
  macOS: Version 26.1 (Build 25B78)
  near input: USB Camera
  output: External Headphones
  aggregate clock: USB Camera
  mode: call
  clocking: combined
  ...
  ```

- The diagnostics lose `mic` and `output device`, which are now in the header.
  The other diagnostic lines and their order are unchanged.
- No UID is ever printed or logged. Bluetooth UIDs contain the hardware
  address. Device names can contain a person's name, and the checklist already
  says to replace it with "Alex".
- `output` is the default output read at Start, as before.

### 5.5 Things not to do

- Do not read the default input in `AudioCapture`.
- Do not pick another device when the chosen one is missing, and do not clear
  the selection.
- Do not read `kAudioAggregateDevicePropertyClockDevice` and do not use
  `TranslateUIDToDevice` (2.1).
- Do not add a Far picker, and do not set `CATapDescription.deviceUID`.
- No Core Audio call in any test. No listener registered at app launch: only
  while the window is open.
- No settings key: the selection is not persisted (out of scope).

## 6. Tests

### 6.1 EarshotCore (`CaptureDevicesTests.swift`, sandbox)

There are no fakes, because everything is plain values. A local helper
`dev(_ uid:, _ name:, inputs: Int = 1, id: UInt32 = 0)` builds
`AudioDeviceInfo`.

| Criterion | Tests |
|---|---|
| The picker lists the current input devices | `pickableKeepsOnlyDevicesWithInputs`, `pickableHidesOwnAggregate` (uid `earshot-capture-...` with 2 inputs is dropped; a user aggregate "Aggregate Device" is kept), `pickableSortsByNameThenUID` (`"Zed"`, `"alpha"`/uid b, `"Alpha"`/uid a gives a, b, Zed), `pickableDropsDuplicateUIDs` |
| Defaults to the system default input | `initialSelectionIsDefault`, `initialSelectionFallsBackToFirstWhenDefaultNotListable`, `initialSelectionNilWhenNoInputs` |
| Follows devices added or removed, without changing the choice | `reconcileKeepsCurrentWhenDeviceVanishes`, `reconcileKeepsCurrentWhenDefaultChanges`, `reconcileFillsNilWhenDevicesAppear`, `entriesMarkSystemDefault`, `entriesAppendMissingSelectionAsNotConnected` (label "USB Camera (not connected)", isConnected false, last), `entriesMissingSelectionWithoutNameSaysUnknownDevice`, `entriesReturningDeviceIsNormalAgain` |
| Start refuses when the chosen device is gone | `resolveReturnsDeviceWithCurrentObjectID` (same uid, new objectID 77, returns 77), `resolveMissingDeviceThrowsNotConnectedWithName`, `resolveDeviceWithoutInputsThrowsNotConnected`, `resolveOwnAggregateUIDThrowsNotConnected`, `resolveNilThrowsNoneSelected`, `resolveWithoutNameSaysTheChosenInput` |
| The refusal is plain | `selectionErrorTextsAreExact` (both texts of 5.2, no em-dash) |
| The report names input, output and Combined's clock | `callCombinedLines` (`near input`, `output`, `aggregate clock`), `callSeparateHasNoClockLine`, `inPersonSaysRoomInput`, `combinedWithoutClockSaysNotReported`, `clockNameFindsDeviceName`, `clockNameNilIsNotReported`, `clockNameUnknownUIDIsNotPrinted` (result has no UID text), `clockNameNeverMatchesOwnAggregate`, `deviceLinesRenderInHeaderOrder` (a `CaptureSpikeReport` with `app`, `macOS` + `lines(...)` renders those lines right after the title, before `mode:`) |

`SourceImportsTests` and `TokenSecrecyTests` already cover the new file.

### 6.2 Mac test target (CI)

| Criterion | Test |
|---|---|
| The AirPods run's expected report ("alignment was not measured") | `CaptureAnalysisTests.alignmentCanBeSkipped`: write the aligned synthetic call (40 ms), `analyze(..., measureAlignment: false)`. Expect `problems == ["alignment was not measured"]`, `offsetsMs` empty, and the report contains `problem: alignment was not measured`. |
| Existing analysis is unchanged | The existing `CaptureAnalysisTests` stay unedited and green (default `measureAlignment: true`). |

### 6.3 Read-only criteria (the verifier reads the code)

- The capture takes the input as a parameter: `AudioCapture.swift` has no
  `defaultInputDevice` call, and `Configuration` has `inputUID`.
- Far has no picker. `SystemAudioTap` sets no `deviceUID`.
- The observer is created in `appear()` and invalidated in `disappear()`.

### 6.4 Device-only (G3, the operator)

The picker following a USB plug and unplug, the refusal after unplugging,
AirPods as an input, and the clock line. These are in 7.3.

## 7. Verification

### 7.1 In the sandbox

```
make check
swift test --package-path apps/EarshotCore --filter CaptureDevicesTests
grep -n "import " apps/EarshotCore/Sources/EarshotCore/CaptureDevices.swift
grep -n "defaultInputDevice\|noDefaultInputDevice" apps/macOS/App/Capture/AudioCapture.swift
grep -rn "ClockDevice\|TranslateUIDToDevice\|deviceUID =" apps/macOS/App
grep -rn "$(printf '\xe2\x80\x94')" apps/macOS apps/EarshotCore/Sources apps/LIVE-CHECKLIST.md
git diff --stat apps/
```

Expected: `make check` passes. The new Core file imports only Foundation. The
two greps over `AudioCapture.swift` and `apps/macOS/App` find nothing (the
model's `defaultInputDevice` use is in `CaptureSpikeModel.swift`, which is
allowed). There is no em-dash. The diff touches only the files in section 3.
The verifier also reads the model and view against 4.4 and 5.2, and
`AudioCapture.build` against 5.3.

### 7.2 CI's macOS job (`make check-apple`, unchanged)

It proves that the app compiles in Swift 6 mode with the new listener code, the
`String?` picker tags and the new `analyze` parameter, and that
`alignmentCanBeSkipped` and the existing Mac tests pass. It proves no device
behaviour.

### 7.3 Operator: edits to the step 18 section of `apps/LIVE-CHECKLIST.md`

Apply exactly these edits. Leave the rest of the section, including the
verifier's item at its end, unchanged.

1. The intro paragraph becomes:

```markdown
One sitting of about 30 minutes, on your Mac with macOS 26, in a quiet room.
Record from the selected input, and play through speakers the mic can hear
(not headphones), except in the AirPods run. Each item is an action and the
expected result.
```

2. The second Setup item becomes:

```markdown
- [ ] Choose Debug > Capture Spike (Option-Command-R). → A "Capture Spike"
      window shows a Near input picker set to your system default input, and
      the output device.
- [ ] Open the Near input picker, then plug in or unplug a USB audio device
      (or connect AirPods). → The list gains or loses it within a few
      seconds, without changing your choice.
- [ ] Choose a device in the picker, unplug it, and press Start. → Start
      refuses with "The input ... is not connected", and nothing records.
      Plug it back in.
```

3. The first "Call, combined" item becomes:

```markdown
- [ ] Mode Call, Clocking Combined, Near input your USB webcam mic, Pings
      played on. Press Start. Allow the microphone prompt, then the system
      audio recording prompt (answer within a minute). → The state reads
      Recording and the time counts up.
```

4. The "In-person" item becomes:

```markdown
- [ ] Mode In-person, Room input your USB webcam mic, Start, talk for 20
      seconds, Stop. → RESULT: PASS, the report's "room input" line names
      that mic, and the folder holds only `far_remote.flac`, with your voice.
```

5. Insert this block after the "In-person" block and before "Long run":

```markdown
AirPods (no pings)
- [ ] Connect AirPods as the output. Mode Call, Clocking Combined, Near
      input AirPods, Pings played off. Start, play a video for 20 seconds,
      pause it, talk for 10 seconds, Stop. → The only problem line is
      "alignment was not measured" (expected for this run only). "near
      input" and "aggregate clock" name the AirPods, and "output" names
      them too. `afplay near_me.flac` has only your voice, and
      `afplay far_remote.flac` has the video. If Start fails or Near is
      silent, repeat with Clocking Separate and report both.
```

6. Add one sentence to the end of the "Report back" paragraph:

```markdown
Every report's header names the input, the output and, for Combined, the
aggregate clock; check that they are the devices you chose.
```

The "Passing G3" sentence is unchanged. The AirPods run is information for
step 19, not a pass condition. The verifier lists every item in 7.3 as
UNVERIFIED.

## 8. Deviations

- **"Pings played" toggle and `measureAlignment`.** The brief expects
  "alignment was not measured" for the AirPods run. The step 18 analysis would
  instead report missing or chance-paired pings. The toggle makes the brief's
  expected result exact, and a Mac test pins it. It defaults to on, so the
  other G3 runs are unchanged.
- **Device names moved from diagnostics to the header.** `diag mic` and `diag
  output device` are removed, and the header's `mic` and `output` keys become
  `near input` or `room input`, `output` and `aggregate clock`. The device now
  appears once, under the name the brief uses. This changes step 18 plan 5.6's
  diagnostics list.
- **Aggregate UID prefix `earshot-capture-`.** The private aggregate is
  visible to its own process (2.1), so the picker needs a way to hide it.
- **`AudioCaptureError.noDefaultInputDevice` removed.** The capture no longer
  has a default input. Its replacement is `InputSelectionError`.
- **The checklist section's wording** follows the brief's intent, not its
  exact phrase. The brief's phrase "the selected input, and speakers the mic
  can hear (not headphones)" is in the intro.

## 9. Out of scope

- Remembering the chosen input between window openings or launches (a settings
  key for step 19).
- Following a device change during a recording. A device unplugged
  mid-recording is not detected. Step 19 handles it.
- A Far device picker, or tapping one output device.
- Showing the transport type (USB, Bluetooth) or the sample rate in the
  picker.
- The meeting.json `near_device` and `far_device` fields (step 19).
