# Step 19: Mac recorder

No operator decision is needed, **no entitlement, Info.plist key or privacy
manifest entry is added**, and `apps/ci/ci.yml` does not change (no host
action). Open questions were settled with the recommended option; they are
listed under "Orchestrator decisions (dark mode, 2026-12-01)" at the end.
Three of them change how the brief reads, so the reviewer should see them
first:

- **A recording is made in the app container and moved into the meetings
  folder when it is finished** (decision 1). The live recording is never in
  the meetings folder, which makes the lost-bookmark case and crash recovery
  one path, and removes the need for a "currently recording" set (2.4).
- **A folder moved on the same volume is followed, not "lost"** (decision 6).
  The security-scoped bookmark tracks the move, so the recording lands in the
  folder at its new place. Deleted (including moved to the Trash), renamed
  away to another volume or unreadable folders are lost and send the user to
  choose again.
- **Of the step 18 detector fixes, two are made here** (onsets in the first
  300 ms; no tone check in-person). "Measure alignment only around the ping
  loops" and the eight tuning-constant mutants are not done (decision 9),
  because the recorder does not use the detector: it stays a diagnostic in
  the Debug window, and the operator's condition for the mutant work ("when
  the detector stops being spike-only") is not met.

`apps/DESIGN.md` changed (section 8 of this plan lists each change).

## 1. Outcome

The Mac app has a menu-bar item. Idle, it shows a waveform symbol; while a
recording starts or runs it shows a filled record symbol and the elapsed time,
whether or not its menu is open. Its menu (a small window) has a title field,
a Call / In person choice, a context choice (Business, Personal, Meetings
folder) that defaults from settings, the microphone that will be used, and
Record / Stop. It also has Open earshot, Settings and Quit.

A recording is captured with step 18's engine, now Separate clocking only:
the chosen microphone on its own device and, for a call, all system audio
from the process tap, placed on one time 0. Each channel is resampled to
16 kHz mono 16-bit and written to a live-header WAV (step 13's
`WAVRecordingWriter`) in
`<Application Support>/Recordings/<business|personal|root>/<folder>` inside
the app container, with the `.earshot-recording` marker and a `meeting.json`
in the CLI's field order. Stop (or Quit, or the Mac going to sleep) ends the
capture, writes `ended_at`, `duration_sec` and `stop_reason`, encodes each WAV
to FLAC, and moves the finished folder into the meetings folder through the
security-scoped bookmark: `near_me.flac` and `far_remote.flac` for a call,
`far_remote.flac` alone in person. A crash leaves valid WAVs that the next
launch finishes and moves in, where `LibraryPending` lists them.

If the microphone (or the tap) stops delivering audio for 5 s, or the
microphone reports itself gone, the recording stops and is saved with
`recorder-exited` and a plain notice. The microphone is chosen in Settings,
defaults to the system input, and is remembered. If the meetings folder is
gone when a recording is to be delivered, the recording stays in the
container, the library window switches to the folder chooser, and the
recording is delivered as soon as a folder is chosen.

The decisions are in EarshotCore with Linux tests: the recorder state
machine, the two-channel finisher, delivery and leftover clean-up, the
microphone choice and its preference, the menu-bar appearance, the form
defaults, messages, the Trash rule and the routing rule. The app layer adds
the menu, the capture wiring, the resampler, the Settings picker, quit and
sleep handling. The Combined clocking is deleted, the Capture Spike window
stops its capture when it closes, and the spike's detector gets two fixes.

## 2. Findings

### 2.1 Apple documentation (DocC JSON from developer.apple.com, fetched 2026-12-01)

- `MenuBarExtra` (SwiftUI, macOS 13): "A scene that renders itself as a
  persistent control in the system menu bar." Initializers include
  `init(content:label:)` and `init(isInserted:content:label:)`, so the label
  is any `View` (an `Image` plus a `Text` with the elapsed time). The
  `.window` style ("displays a popover-like window from the menu bar icon
  that contains standard controls"), set with
  `.menuBarExtraStyle(.window)`, is what lets the menu hold a `TextField`
  and pickers; the default menu style does not. A menu-bar-only app is
  terminated when the user removes the extra; ours also has a window, and
  `LSUIElement` is not set (the Dock icon stays).
- `Window` (SwiftUI): "If your app uses a single window as its primary
  scene, the app quits when the window closes." Today the app's primary
  scene is `Window("earshot", id: "library")`. **So closing the library
  window could quit the app in the middle of a recording.** The plan adds an
  app delegate whose `applicationShouldTerminateAfterLastWindowClosed(_:)`
  returns `false` ("control returns to the main event loop and the
  application is not terminated"). Whether SwiftUI's single-window rule goes
  through that delegate method is not documented; device check M7 checks it,
  and quitting is safe anyway (below).
- `NSApplicationDelegate.applicationShouldTerminate(_:)`: "called after the
  application's Quit menu item has been selected, or after the
  `terminate(_:)` method has been called ... you might delay termination to
  finish processing some critical data but then terminate the application as
  soon as you are done by calling `reply(toApplicationShouldTerminate:)`".
  Returning `.terminateLater` and replying `true` after saving is the
  documented pattern.
- `SettingsLink` (SwiftUI, macOS 14): "A view that opens the Settings scene
  defined by an app." Used in the menu.
- `kAudioDevicePropertyDeviceIsAlive` exists on macOS
  (`var kAudioDevicePropertyDeviceIsAlive: AudioObjectPropertySelector`); the
  DocC page has the declaration only. Step 18b's reading of the HAL header
  applies: a `UInt32` that is 0 when the device is gone. Listeners use
  `AudioObjectAddPropertyListenerBlock`, which step 18's `DeviceIO` and step
  18b's `AudioDeviceObserver` already compile.
- `AVAudioConverter.convert(to:error:withInputFrom:)` "attempts to fill the
  buffer to its capacity. On return, the buffer's length indicates the number
  of sample frames the framework successfully converts." Step 13's iOS
  `TapConverter` already uses it (one buffer per call, `.noDataNow` after it)
  from a 48 kHz float input to 16 kHz Int16, and CI's
  `RecorderModelTests.recordsInPersonMeetingAsFLAC` proved the lengths.
  `AVAudioConverterInputStatus.endOfStream` drains the tail at stop.

### 2.2 Probes compiled here (Swift 6.0.3, Linux, Swift 6 mode)

A scratch package under the session scratchpad:

- `FileManager.moveItem(at:to:)` of a directory into a hidden name, then
  into its final name, works. **`moveItem` onto an existing directory
  throws** `CocoaError` 516 (`fileWriteFileExists`), so it is a no-clobber
  rename and the collision loop can rely on it. **`rename(2)` onto an empty
  existing directory succeeds and replaces it**, so delivery must not use
  `rename(2)` for the final step.
- `URL(fileURLWithPath: "/private/var/x").standardizedFileURL.path` stays
  `/private/var/x` on Linux. On Darwin `standardizedFileURL` removes a
  leading `/private` from `/private/var` and `/private/tmp` paths (Foundation's
  path standardization), so a path built one way and a `LibraryEntry.id`
  built another can differ by platform. This is why the plan keeps the live
  recording out of the scanned tree instead of passing a path set (2.4).
- `URL.pathComponents` splits `/home/u/.Trash/meetings` into
  `["/", "home", "u", ".Trash", "meetings"]`, which the Trash rule uses.

### 2.3 The code as it is

- `AudioCapture` (macOS/App/Capture) has two clockings. Combined uses
  `SystemAudioTap.Layout.withMicrophone`, `takeBufferLevels`, per-buffer
  accumulators and `CoreAudioHAL.mainSubDeviceUID`; Separate uses
  `Layout.tapOnly`, two `DeviceIO`s, and a `LeadingAdjustment` per channel
  from host time. It writes FLAC through `ChannelFileWriter` (now in
  `Shared/Sources/Audio`), resolves the input with
  `InputDeviceChoice.resolve` against a fresh device list, and reports
  diagnostics. Nothing stops it when the spike window closes
  (`CaptureSpikeModel.disappear()` only stops the tone and the observer).
- `MeetingRecorder`, `RecordingFinisher` (EarshotCore) are the iPhone's:
  one channel, `far_remote.wav`, profile `iphone`, mode in-person, pause and
  interruptions. `WAVRecordingWriter`, `WAVRecording.repair`, `FLACEncoding`,
  `RecordingStopReason`, `RecordingTimeText`, `MicrophoneGate` are reusable
  as they are. `FLACFileEncoder` (the ExtAudioFile encoder that implements
  `FLACEncoding`) is in `iOS/App/Recording`.
- `MeetingFolder.create(in:startedAt:title:timeZone:)` names and creates a
  folder; `MeetingFolderName.withCollisionSuffix(_:)` gives `-2` or `_2`;
  `MeetingsRoot.folder(for:)` gives `business/` and `personal/`.
- `MeetingsFolderAccess.restore()` resolves the bookmark and holds access;
  `AppRouting.launch` sends a missing or unresolvable folder to the chooser;
  `AppModel.chooseMeetingsFolder()` stores a new bookmark and calls
  `launch()`.
- `EarshotSettings.defaultContext` is `MeetingContext?` (nil is the meetings
  folder itself); the Settings picker already offers "Meetings folder
  itself".
- `PreferenceKey.all` is pinned to three keys by
  `EarshotSettingsTests` and is the iPhone's migration list, so a Mac-only
  key stays out of it.
- `apps/ci/apple_config.py` refuses direct logging calls (`print(`,
  `Logger(` and the like), and the words it scans config files for (the
  Apple cloud service names) in any `.plist`, `.yml` or `.entitlements`.
  The Mac privacy manifest already declares file timestamps (`C617.1`,
  `3B52.1`); this step reads modification dates only, and reads no free-disk
  space, so the manifest does not change.
- The app's test bundle cannot import EarshotCore (step 10). Fakes that
  conform to an EarshotCore protocol live in app sources under `#if DEBUG`.

### 2.4 Where the live recording lives (and the "currently recording" set)

Two shapes were considered:

1. **Record straight into `<meetings>/<context>/<folder>`**, as the CLI does,
   with the container only as a fallback when the folder is unavailable at
   Start. The library and `LibraryPending` then need the set of folders the
   app is recording into (step 06's `recording:` parameter), keyed exactly as
   `LibraryEntry.id` (`standardizedFileURL.path`), which differs between a
   URL from the bookmark and one from `FileManager` on Darwin (`/var` against
   `/private/var`, 2.2). A folder moved or deleted mid-recording leaves open
   file handles writing into a place the app can no longer name, and
   recovery must scan both the container and the archive.
2. **Record in the container, deliver when finished.** One recovery place,
   always writable; the meetings folder only ever receives finished meetings,
   and atomically (hidden name, then rename). The lost-bookmark case is the
   normal path with "not now" as an outcome, which is what the brief asks
   ("with the recording kept in the app container until then").

Chosen: 2. Costs: after a crash the recording reaches the archive at the next
launch, not before (the CLI's `pending` would not see it meanwhile); the
folder name is final only after delivery (a collision there, rare, gets
`-2`); a meetings folder on another volume costs a copy at stop. The app
passes an empty `recording` set to `LibraryPending`; later steps must not
build one from paths.

### 2.5 CLI reference (`bin/earshot rec`)

`meeting.json` is written at the end with `profile`, `mode`, `far_device`
(the BlackHole device; the room mic in person), `near_device`,
`sample_rate`, channel counts as strings, `started_at` just before capture,
`ended_at`, wall-clock `duration_sec`, `stop_reason` from
`manual|silence|max-duration|interrupted|recorder-exited`, and `files`.
`interrupted` is the CLI's reason for INT or TERM; `recorder-exited` is "a
capture device disconnected or the audio setup changed". `python/` never
reads `stop_reason`. The folder is `${OUT_ROOT}/${STAMP}_${SLUG}` where
`OUT_ROOT` is the context root.

### 2.6 What could not be checked here

Anything that needs macOS: the menu-bar extra and its label updating while
closed, whether closing the library window quits the app, the quit delay,
the sleep notification, the HAL "is alive" listener on a real unplug, how
fast a stalled device is noticed, the security-scoped move into the meetings
folder, a bookmark to a folder in the Trash, and AVAudioConverter at 44.1 kHz
and 24 kHz inputs. These are planned from the documentation above and from
code CI has already compiled (steps 13, 18, 18b). CI's macOS job compiles the
app and runs the resampler and wiring tests; the operator checks the rest
(section 7.3).

## 3. Files

### EarshotCore (sandbox-tested), `Sources/EarshotCore/`

Create:

| Path | Purpose |
|---|---|
| `MacRecorder.swift` | `MacCaptureSink`, `MacCaptureInput`, `MacCaptureDevices`, `MacRecordingRequest`, `MacRecorderPhase`, `MacRecordingStatus`, `MacRecordingStopResult`, `MacRecorder` (4.1). |
| `MacRecordingFinisher.swift` | `MacChannelOutcome`, `MacFinishOutcome`, `MacRecoveredRecording`, `MacRecordingFinisher` (4.2). |
| `RecordingDelivery.swift` | `RecordingDestination`, `MacRecordingStaging`, `StagedRecording`, `DeliveryOutcome`, `DeliveryReport`, `RecordingDelivery` (4.3). |
| `MicrophoneChoice.swift` | `MicrophoneChoice`, `MicrophoneEntry` (4.4). |
| `MacRecorderText.swift` | `MacRecordingStartError`, `MacRecordingNotice`, `RecorderActivity`, `MenuBarAppearance`, `RecorderForm` (4.5). |

Change:

| Path | Change |
|---|---|
| `CaptureLayout.swift` | Delete `CaptureClocking`. Add `CaptureLayout.recordingFileExtension` and `CaptureTrack.recordingFileName` (4.6). |
| `CaptureDevices.swift` | `CaptureDevices` loses `clock`; delete `clockName`; `lines(mode:clocking:)` becomes `lines(mode:)` (4.6). |
| `CaptureSpikeReport.swift` | Delete `clocking` (property, init parameter, report line). Add `checksExclusion(mode:toneIntervals:)` (4.6). |
| `AlignmentProbe.swift` | A window is an onset only when a full quiet lead fits before it in the file (5.9). |
| `PreferenceStore.swift` | `PreferenceKey.microphone`; `StoredConfiguration.microphone(in:)` (4.4). `PreferenceKey.all` unchanged. |
| `MeetingsFolderLocation.swift` | `MeetingsFolderLocation.isInTrash(_:)` (4.6). |
| `AppRouting.swift` | `AppRouting.afterMeetingsFolderLost(_:)` (4.6). |

### EarshotCore tests, `Tests/EarshotCoreTests/`

Create: `MacRecorderTests.swift`, `MacRecorderStallTests.swift`,
`MacRecordingFinisherTests.swift`, `RecordingDeliveryTests.swift`,
`MicrophoneChoiceTests.swift`, `MacRecorderTextTests.swift`,
`Fakes/FakeMacCaptureInput.swift`, `Support/MacRecorderHarness.swift`.

Change (only these, each named in section 6.3): `AlignmentProbeTests.swift`
(three tests added, `quietLeadIs300ms` edited), `CaptureLayoutTests.swift`,
`CaptureDevicesTests.swift`, `CaptureSpikeReportTests.swift` (Combined
removal), `MeetingsFolderLocationTests.swift` and `AppRoutingTests.swift`
(tests added only).

### Shared (CI compiles)

| Path | Change |
|---|---|
| `Shared/Sources/Audio/FLACFileEncoder.swift` | Moved unchanged (`git mv`) from `iOS/App/Recording/FLACFileEncoder.swift`, so the Mac uses the same encoder. |
| `Shared/Sources/AppModel.swift` | macOS only: `meetingsFolderLost()` and the `onMeetingsFolderAvailable` hook called at the end of `launch()` (4.7). |
| `Shared/Sources/MeetingsFolderAccess.swift` | `restore()`: a bookmark that resolves into a Trash folder is `.failed`, with no access started (4.7). |
| `Shared/Sources/SettingsView.swift` | macOS only: a "Recording" section holding `MicrophoneSettingsSection` (4.8). |

### Mac app (CI compiles), `apps/macOS/App/`

Create:

| Path | Purpose |
|---|---|
| `MacAppDelegate.swift` | Owns `AppModel` and `MacRecorderModel`; launch, quit, last-window rule (4.8). |
| `Recorder/MacRecorderModel.swift` | `@MainActor @Observable` state and actions behind the menu (4.8). |
| `Recorder/RecorderMenuView.swift` | The menu window content and the menu-bar label view (4.8). |
| `Recorder/MacAudioInput.swift` | `MacCaptureInput` over `AudioCapture` (4.8). |
| `Recorder/MicrophoneSettingsSection.swift` | The Settings microphone picker and its small model (4.8). |
| `Recorder/RecorderDebugSupport.swift` | `#if DEBUG`: `SyntheticCaptureInput` and `MacRecorderModel.forTesting` with Foundation-typed seams (4.9). |
| `Capture/PCM16Resampler.swift` | AVAudioConverter, Float32 mono at the device rate to 16 kHz mono Int16 (4.8). |
| `Capture/CaptureChannelOutput.swift` | The per-channel output protocol, `ChannelFileWriter`'s conformance, `RecorderChannelOutput` (4.8). |
| `Capture/InputLossWatch.swift` | The "is alive" and device-list listeners for the microphone (4.8). |

Change:

| Path | Change |
|---|---|
| `EarshotMacApp.swift` | `@NSApplicationDelegateAdaptor`; models from the delegate; add the `MenuBarExtra` scene (4.8). |
| `Capture/AudioCapture.swift` | Separate only; `Configuration` takes `MicrophoneChoice`, an `Output` (FLAC files or a sink) and an input-loss callback; `stop()` flushes outputs (4.8, 5.7). |
| `Capture/SystemAudioTap.swift` | Delete `Layout`; `init(excluding:)` builds the tap-only aggregate. |
| `Capture/CoreAudioHAL.swift` | Delete `mainSubDeviceUID(_:)`. |
| `Capture/CaptureAnalysis.swift` | Delete the `clocking` parameter; check exclusion only when `CaptureSpikeReport.checksExclusion` says so. |
| `CaptureSpike/CaptureSpikeModel.swift` | Delete clocking and buffer levels; pass `.device(uid:name:)` or `.systemDefault`; stop the capture when the window closes (5.10). |
| `CaptureSpike/CaptureSpikeView.swift` | Delete the Clocking picker and the buffer list; hide "Play test tone" in in-person mode. |

### Mac tests (CI), `apps/macOS/Tests/`

Create: `PCM16ResamplerTests.swift`, `RecorderWiringTests.swift`.
Change: `CaptureAnalysisTests.swift` (delete the `clocking:` argument at its
two call sites; nothing else).

### Docs

| Path | Change |
|---|---|
| `apps/LIVE-CHECKLIST.md` | The step 19 items of 7.3 added to "## Mac (gate G5)"; one note line at the top of the step 18 section (7.3). |
| `apps/DESIGN.md` | Already changed by this plan (section 8). |

Do not change: `apps/project.yml` (folders are listed, so new files are
picked up), entitlements, `Info.plist`, privacy manifests, `apps/ci/`,
`.github/`, `bin/`, `python/`, `tests/`, `etc/`, `install.sh`, the iOS app
apart from the `FLACFileEncoder.swift` move, `MeetingRecorder`,
`RecordingFinisher`, `LibraryPending`.

## 4. Interfaces

All Core types are `public` and `Sendable`; value types unless stated.

### 4.1 `MacRecorder.swift`

```swift
/// Where captured audio goes. MacRecorder conforms.
public protocol MacCaptureSink: AnyObject, Sendable {
    /// 16 kHz mono Int16 for one channel. Called from the capture's serial queue.
    func append(_ samples: [Int16], channel: MeetingChannel)
    /// The capture saw `source` disappear (HAL "is alive" or device list).
    func inputLost(_ source: CaptureSource)
}

public struct MacCaptureDevices: Sendable, Equatable {
    public var microphone: String          // the resolved microphone's name
    public init(microphone: String)
}

/// The app's capture. Tests use FakeMacCaptureInput; the app MacAudioInput.
public protocol MacCaptureInput: AnyObject, Sendable {
    /// Blocking: resolves `microphone` against the devices now connected, builds the
    /// tap for a call, and starts delivering every track of `mode` to `sink`. May wait
    /// about 60 s on a system permission prompt. Throws MacRecordingStartError.
    func startCapture(mode: CaptureMode, microphone: MicrophoneChoice,
                      sink: any MacCaptureSink) throws -> MacCaptureDevices
    /// Stops the devices and delivers what is still buffered (resampler tail).
    /// When it returns, no more `append` calls come. Idempotent.
    func stopCapture()
}

public struct MacRecordingRequest: Sendable, Equatable {
    public var mode: CaptureMode
    public var title: String
    public var destination: RecordingDestination
    public var microphone: MicrophoneChoice
    public init(mode: CaptureMode, title: String, destination: RecordingDestination,
                microphone: MicrophoneChoice)
}

public enum MacRecorderPhase: String, Sendable, CaseIterable { case idle, starting, recording }

public struct MacRecordingStatus: Sendable, Equatable {
    public let phase: MacRecorderPhase
    /// The longest channel's frames.
    public let frames: Int64
    public let folderName: String?
    public let mode: CaptureMode?
    public var elapsedSeconds: Double { get }          // frames / 16000
}

public enum MacRecordingStopResult: Sendable, Equatable {
    case saved(folder: MeetingFolder, frames: Int64, reason: RecordingStopReason,
               notice: MacRecordingNotice?)
    case discarded                                     // no channel had audio: folder removed
    case notRecording
}

/// Control methods (start, stop) are called one at a time by the app model;
/// start and stop block and run off the main actor. append, inputLost,
/// checkInputs and status may be called from any thread. Input methods and
/// onStopRequest are called outside the lock.
public final class MacRecorder: MacCaptureSink, @unchecked Sendable {
    public static let profile = "mac"
    public static let systemAudioDeviceName = "System audio"
    public static let stallSeconds: TimeInterval = 5

    public init(staging: MacRecordingStaging, input: any MacCaptureInput, clock: any Clock,
                timeZone: TimeZone, logger: AppLogger,
                maxDataBytes: Int64 = WAVRecording.maxDataBytes,
                onStopRequest: @escaping @Sendable (RecordingStopReason, MacRecordingNotice) -> Void)

    public func start(_ request: MacRecordingRequest) throws(MacRecordingStartError) -> MeetingFolder
    public func stop(reason: RecordingStopReason = .manual,
                     notice: MacRecordingNotice? = nil) -> MacRecordingStopResult
    public func append(_ samples: [Int16], channel: MeetingChannel)
    public func inputLost(_ source: CaptureSource)
    /// The stall watchdog; the app calls it about once a second while recording.
    public func checkInputs()
    public func status() -> MacRecordingStatus
}
```

### 4.2 `MacRecordingFinisher.swift`

```swift
public enum MacChannelOutcome: Sendable, Equatable {
    case encoded(frames: Int64)
    /// The FLAC already existed and the WAV was gone (killed after the rename).
    case alreadyEncoded
    case keptWAV(RecordingFinishOutcome.KeptWAVReason)
}

public enum MacFinishOutcome: Sendable, Equatable {
    case finished([MeetingChannel: MacChannelOutcome])
    case discarded                 // a channel of the mode had no audio: folder removed
    case alreadyFinished           // no marker
}

public struct MacRecoveredRecording: Sendable, Equatable {
    public let destination: RecordingDestination
    public let folderName: String
    public let outcome: MacFinishOutcome?        // nil: an I/O error kept the marker
    public let wasCutShort: Bool                 // this run set ended_at
}

public enum MacRecordingFinisher {
    /// ".<base>.flac.tmp-" for each channel.
    public static func temporaryPrefix(_ channel: MeetingChannel) -> String
    /// `now` is the end time when no WAV modification date can be read.
    public static func finish(_ folder: MeetingFolder, encoder: any FLACEncoding,
                              timeZone: TimeZone, now: Date) throws -> MacFinishOutcome
    /// finish() for every non-hidden folder holding the marker under each of the
    /// staging's three destination folders, in (destination order, name) order.
    public static func recover(in staging: MacRecordingStaging, encoder: any FLACEncoding,
                               timeZone: TimeZone, now: Date) -> [MacRecoveredRecording]
}
```

Reuses `RecordingFinisher.markerFileName`, `RecordingFinisher.frameTolerance`,
`RecordingFinisher.isUnfinished(_:)`, `WAVRecording.repair` and
`FLACEncoding`.

### 4.3 `RecordingDelivery.swift`

```swift
public enum RecordingDestination: Sendable, Hashable, CaseIterable {
    case meetingsFolder
    case context(MeetingContext)
    public static var allCases: [RecordingDestination]   // [.context(.business), .context(.personal), .meetingsFolder]
    public init(_ context: MeetingContext?)               // nil -> .meetingsFolder
    public var context: MeetingContext? { get }
    /// "business", "personal", "root"
    public var stagingFolderName: String { get }
    public init?(stagingFolderName: String)
}

public struct MacRecordingStaging: Sendable, Hashable {
    public static let folderName = "Recordings"
    public let url: URL
    public init(url: URL)
    public init(applicationSupport: URL)                  // applicationSupport/Recordings
    public func parent(for destination: RecordingDestination) -> URL
    /// Non-hidden directories under the three destination folders, in allCases order then name.
    public func recordings() -> [StagedRecording]
}

public struct StagedRecording: Sendable, Equatable {
    public let destination: RecordingDestination
    public let folder: MeetingFolder
    public var isFinished: Bool { get }                   // !RecordingFinisher.isUnfinished(folder)
}

public enum DeliveryOutcome: Sendable, Equatable {
    case delivered(MeetingFolder)
    case folderUnavailable          // root missing or not a directory, or the parent cannot be made
    case failed                     // the move failed for another reason; stays staged
}

public struct DeliveryReport: Sendable, Equatable {
    public let delivered: [MeetingFolder]
    public let folderUnavailable: Bool
    public let failedCount: Int
    /// Finished recordings still in staging after the pass.
    public let waitingCount: Int
}

public enum RecordingDelivery {
    public static let incomingPrefix = ".earshot-incoming-"
    public static func deliver(_ staged: StagedRecording, to root: MeetingsRoot) -> DeliveryOutcome
    /// cleanUpIncoming, then deliver every finished staged recording in order.
    /// After the first folderUnavailable nothing more is tried.
    public static func deliverAll(from staging: MacRecordingStaging, to root: MeetingsRoot?) -> DeliveryReport
    /// Removes or completes `.earshot-incoming-*` folders in root, business/, personal/.
    public static func cleanUpIncoming(in root: MeetingsRoot, staging: MacRecordingStaging)
}
```

`deliverAll(from:to: nil)` (the app has no usable folder) delivers nothing and
reports `folderUnavailable` true when any finished recording is waiting.

### 4.4 `MicrophoneChoice.swift` and the preference

```swift
public enum MicrophoneChoice: Sendable, Equatable {
    case systemDefault
    case device(uid: String, name: String)

    /// Absent, unparseable, or a uid that is empty -> .systemDefault.
    public static func load(from preferences: any PreferenceStore) -> MicrophoneChoice
    /// .systemDefault removes the key; .device writes the JSON object, keys sorted.
    public func save(to preferences: any PreferenceStore)
    /// .systemDefault: the default input when it is pickable, else .noMicrophone.
    /// .device: InputDeviceChoice.resolve; notConnected -> .microphoneNotConnected(name:).
    public func resolve(in devices: [AudioDeviceInfo],
                        defaultUID: String?) throws(MacRecordingStartError) -> AudioDeviceInfo
    /// The picker rows: system default first, then each pickable device, then
    /// the chosen device when it is not connected.
    public static func entries(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                               defaultUID: String?) -> [MicrophoneEntry]
    /// One line for the menu: "System default (USB Camera)", "USB Camera",
    /// "USB Camera (not connected)", "System default (none)".
    public static func summary(devices: [AudioDeviceInfo], choice: MicrophoneChoice,
                               defaultUID: String?) -> String
}

public struct MicrophoneEntry: Sendable, Equatable, Identifiable {
    public static let systemDefaultID = ""
    public let id: String            // systemDefaultID, or the device uid
    public let label: String
    public let choice: MicrophoneChoice
    public let isConnected: Bool
}
```

`PreferenceKey.microphone = "earshot.microphone"` (Data). File format:
`{"name":"USB Camera","uid":"AppleUSBAudioEngine:..."}` written with
`JSONEncoder` `.sortedKeys`. `StoredConfiguration.microphone(in:)` returns
`MicrophoneChoice.load(from:)`. Entry labels: `System default (<name of the
default input>)` or `System default (none)`; a pickable device is its name;
a missing chosen device is `<name> (not connected)`.

### 4.5 `MacRecorderText.swift`

```swift
public enum MacRecordingStartError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyRecording, microphoneDenied, noMicrophone
    case microphoneNotConnected(name: String)
    case systemAudioDenied
    case couldNotStartCapture(status: Int32)
    case couldNotCreateFolder
    public var message: String { get }
    public var description: String { get }   // message
}

public enum MacRecordingNotice: String, Sendable, CaseIterable {
    case microphoneStopped, systemAudioStopped, fileFailed, macWentToSleep,
         waitingForMeetingsFolder, deliveryFailed, recoveredAfterClose
    public var message: String { get }
}

public enum RecorderActivity: Sendable, Equatable {
    case idle, starting, recording(elapsedSeconds: Double), saving
}

public struct MenuBarAppearance: Sendable, Equatable {
    public let symbolName: String
    public let text: String?              // shown next to the symbol
    public let accessibilityLabel: String
    public let isRecording: Bool
    public static func of(_ activity: RecorderActivity) -> MenuBarAppearance
}

public struct RecorderForm: Sendable, Equatable {
    public var title: String
    public var mode: CaptureMode
    public private(set) var destination: RecordingDestination
    public private(set) var destinationEdited: Bool
    public static func initial(settings: EarshotSettings) -> RecorderForm   // "", .call, settings default
    public mutating func choose(_ destination: RecordingDestination)        // sets edited
    /// An unedited destination follows the settings; an edited one is kept.
    public mutating func refresh(settings: EarshotSettings)
    /// After a recording: title "", destination from settings, edited false; mode kept.
    public mutating func reset(settings: EarshotSettings)
}
```

Exact texts (no em-dash anywhere; tests pin each):

| Value | Text |
|---|---|
| `alreadyRecording` | A recording is already running. |
| `microphoneDenied` | earshot is not allowed to use the microphone. Allow it in System Settings, Privacy and Security, Microphone. |
| `noMicrophone` | There is no microphone to record from. Connect one, or choose one in earshot's Settings. |
| `microphoneNotConnected(name:)` | The microphone "NAME" is not connected. Connect it, or choose another one in earshot's Settings. Nothing was recorded. |
| `systemAudioDenied` | earshot is not allowed to record system audio. Allow it in System Settings, Privacy and Security, Screen and System Audio Recording, then try again. |
| `couldNotStartCapture(status:)` | earshot could not start recording (status N). |
| `couldNotCreateFolder` | earshot could not create the recording folder. |
| `microphoneStopped` | The recording stopped because the microphone stopped sending audio. It may have been disconnected. What was recorded is saved. |
| `systemAudioStopped` | The recording stopped because system audio stopped arriving. What was recorded is saved. |
| `fileFailed` | The recording stopped because its file could not be written. What was recorded is saved. |
| `macWentToSleep` | The recording stopped because the Mac went to sleep. What was recorded is saved. |
| `waitingForMeetingsFolder` | earshot cannot find the meetings folder. Your recording is kept in earshot until you choose the folder again. |
| `deliveryFailed` | earshot could not move a recording into the meetings folder. It tries again the next time a recording stops or earshot starts. |
| `recoveredAfterClose` | A recording that was cut short when earshot closed has been saved. |

`MenuBarAppearance.of`:

| Activity | symbolName | text | accessibilityLabel | isRecording |
|---|---|---|---|---|
| `.idle` | `waveform` | nil | `earshot` | false |
| `.starting` | `record.circle` | `Starting` | `earshot, starting a recording` | true |
| `.recording(s)` | `record.circle.fill` | `RecordingTimeText.elapsed(s)` | `earshot, recording, <elapsed>` | true |
| `.saving` | `waveform` | `Saving` | `earshot, saving a recording` | false |

### 4.6 Changes to existing Core types

```swift
// CaptureLayout.swift
public enum CaptureLayout {
    public static let sampleRate = 16_000
    public static let fileExtension = "flac"
    public static let recordingFileExtension = "wav"            // new
    public static func tracks(for mode: CaptureMode) -> [CaptureTrack]
}
extension CaptureTrack { public var recordingFileName: String { get } }   // "<base>.wav"
// CaptureClocking: deleted.

// CaptureDevices.swift
public struct CaptureDevices: Sendable, Equatable {
    public var input: String
    public var output: String
    public init(input: String, output: String)
    public func lines(mode: CaptureMode) -> [CaptureSpikeReport.Line]   // near/room input, output
}
// CaptureDevices.clockName: deleted.

// CaptureSpikeReport.swift
public init(mode: CaptureMode, header: [Line] = [], files: [FileSummary] = [],
            missingFiles: [String] = [], alignment: AlignmentReport? = nil,
            exclusion: ExclusionReport? = nil, diagnostics: [Line] = [])
/// The tone check applies to calls with at least one tone interval. In person
/// there is no tap, so the room mic always hears the tone.
public static func checksExclusion(mode: CaptureMode, toneIntervals: [ClosedRange<Double>]) -> Bool

// MeetingsFolderLocation.swift
/// True when a path component is exactly ".Trash" or ".Trashes".
public static func isInTrash(_ url: URL) -> Bool

// AppRouting.swift
/// A setup route is returned unchanged; anything else becomes
/// .chooseMeetingsFolder(notice: .meetingsFolderUnavailable).
public static func afterMeetingsFolderLost(_ current: AppRoute) -> AppRoute
```

### 4.7 Shared changes

- `AppModel` (macOS only, `#if os(macOS)`):
  `@ObservationIgnored var onMeetingsFolderAvailable: (@MainActor () -> Void)?`,
  called at the end of `launch()` when the folder status is `.available`;
  `func meetingsFolderLost()` sets `route = AppRouting.afterMeetingsFolderLost(route)`.
- `MeetingsFolderAccess.restore()`: after resolving, when
  `MeetingsFolderLocation.isInTrash(url)` the resolution is `.failed`,
  `startAccessingSecurityScopedResource` is not called and the bookmark is
  not refreshed. Also add `func usableRoot() -> URL?`: `restore()`, then
  `current` when the status is `.available` and `current` is an existing
  directory, else nil.

### 4.8 Mac app layer

```swift
// MacAppDelegate.swift
@MainActor final class MacAppDelegate: NSObject, NSApplicationDelegate {
    let app: AppModel                    // AppModel(services: .live())
    let recorder: MacRecorderModel       // MacRecorderModel.live(app:)
    func applicationDidFinishLaunching(_ notification: Notification)   // Task { await app.launch(); await recorder.launch() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool   // false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply
}
```

`applicationShouldTerminate`: `recorder.isIdle` (idle, not saving, not
recovering) → `.terminateNow`. Otherwise `.terminateLater`, then
`Task { await recorder.prepareForQuit(); sender.reply(toApplicationShouldTerminate: true) }`.

```swift
// EarshotMacApp.swift
@main struct EarshotMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    var body: some Scene {
        Window("earshot", id: "library") { RootView(model: delegate.app) ... }   // as today
            .commands { CommandMenu("Debug") { OpenCaptureSpikeButton() } }
        Window("Capture Spike", id: "capture-spike") { CaptureSpikeView() }
        MenuBarExtra {
            RecorderMenuView(recorder: delegate.recorder, app: delegate.app)
        } label: {
            RecorderMenuBarLabel(recorder: delegate.recorder)
        }
        .menuBarExtraStyle(.window)
        Settings { SettingsView(model: delegate.app.makeSettingsModel(), app: delegate.app) ... }
    }
}
```

```swift
// Recorder/MacRecorderModel.swift
@MainActor @Observable final class MacRecorderModel {
    var form: RecorderForm
    private(set) var activity: RecorderActivity = .idle
    private(set) var appearance: MenuBarAppearance          // MenuBarAppearance.of(activity)
    private(set) var startErrorText: String?
    private(set) var noticeText: String?
    private(set) var waitingCount = 0                       // finished recordings still staged
    private(set) var isRecovering = true
    private(set) var microphoneSummary = ""
    var isIdle: Bool { get }          // activity == .idle && !isRecovering
    var canStart: Bool { get }        // isIdle
    var canStop: Bool { get }         // activity is .recording

    static func live(app: AppModel) -> MacRecorderModel
    func launch() async               // recovery (detached), then deliverPass(); sets isRecovering false
    func menuOpened()                 // form.refresh(settings:), microphoneSummary
    func startTapped() async
    func stopTapped(reason: RecordingStopReason = .manual, notice: MacRecordingNotice? = nil) async
    func deliverPass() async
    func prepareForQuit() async
}
```

`live(app:)`: staging `MacRecordingStaging(applicationSupport:
FileManager.default.urls(for: .applicationSupportDirectory, in:
.userDomainMask)[0])` (inside the container, sandboxed); input
`MacAudioInput()`; recorder `MacRecorder(..., clock: SystemClock(), timeZone:
.current, logger: AppLogger.app("recording"), onStopRequest: relay)`; encoder
`FLACFileEncoder()`; folder provider `{ app.services.meetingsFolder.usableRoot() }`;
preferences `app.services.preferences`; `app.onMeetingsFolderAvailable =
{ [weak model] in Task { await model?.deliverPass() } }`; an observer of
`NSWorkspace.shared.notificationCenter`'s `willSleepNotification` that calls
`stopTapped(reason: .interrupted, notice: .macWentToSleep)`. The stop relay
(a small `@unchecked Sendable` class holding the model weakly, as iOS's
`StopRelay`) hops to the main actor and calls `stopTapped(reason:notice:)`.

```swift
// Recorder/RecorderMenuView.swift
struct RecorderMenuView: View        // menu window content, 5.6
struct RecorderMenuBarLabel: View    // Image(systemName: appearance.symbolName) + Text(appearance.text)
```

```swift
// Recorder/MacAudioInput.swift
final class MacAudioInput: MacCaptureInput, @unchecked Sendable {
    func startCapture(mode: CaptureMode, microphone: MicrophoneChoice,
                      sink: any MacCaptureSink) throws -> MacCaptureDevices
    func stopCapture()
}
```

It builds `AudioCapture(configuration: .init(mode:, microphone:, output:
.sink(sink), onInputLost: { sink.inputLost($0) }))`, calls `start()`, and maps
errors (5.7). `stopCapture()` calls `capture.stop()` (ignoring its output
except to log the far zero-run count and overloads as integers) and drops the
capture.

```swift
// Capture/AudioCapture.swift (changed)
struct Configuration: Sendable {
    enum Output: Sendable {
        case flacFiles(folder: URL)            // the spike
        case sink(any MacCaptureSink)          // the recorder
    }
    var mode: CaptureMode
    var microphone: MicrophoneChoice
    var output: Output
    var onInputLost: (@Sendable (CaptureSource) -> Void)?
}
init(configuration: Configuration)
func start() throws          // blocking; never on the main actor
func stop() throws -> Output // Output.files empty for .sink
func takeLevels() -> [MeetingChannel: AudioLevel]
var referenceNanos: UInt64? { get }
// deleted: takeBufferLevels, Configuration.clocking/inputUID/inputName, start(writingTo:)
```

```swift
// Capture/CaptureChannelOutput.swift
protocol CaptureChannelOutput: AnyObject {
    func append(_ samples: [Float]) throws      // mono, at the device rate
    func finish() throws                        // flush and close; idempotent
}
extension ChannelFileWriter: CaptureChannelOutput {}
final class RecorderChannelOutput: CaptureChannelOutput {
    init(channel: MeetingChannel, inputRate: Double, sink: any MacCaptureSink) throws
}

// Capture/PCM16Resampler.swift
final class PCM16Resampler {
    init(inputRate: Double) throws              // Float32 mono non-interleaved -> Int16 mono 16 kHz
    func convert(_ samples: [Float]) -> [Int16]
    func flush() -> [Int16]                     // end of stream; then convert returns []
}

// Capture/InputLossWatch.swift
final class InputLossWatch: @unchecked Sendable {
    init(device: AudioObjectID, uid: String, onLost: @escaping @Sendable () -> Void)
    func invalidate()                           // idempotent
}
```

```swift
// Recorder/MicrophoneSettingsSection.swift
struct MicrophoneSettingsSection: View        // Picker("Microphone") over MicrophoneEntry rows
@MainActor @Observable final class MicrophoneSettingsModel {
    init(preferences: any PreferenceStore)
    private(set) var entries: [MicrophoneEntry]
    var selectionID: String { get set }        // writes MicrophoneChoice.save at once
    func appear()                              // read devices, start AudioDeviceObserver
    func disappear()                           // invalidate the observer
}
```

`SettingsView` gains, under `#if os(macOS)`, `Section("Recording") {
MicrophoneSettingsSection(preferences: app.services.preferences) }` before
the meetings-folder section. Shared and macOS/App are one module on the Mac,
so the type is visible there; iOS never compiles the line.

### 4.9 Debug support for the Mac tests (`#if DEBUG`)

`SyntheticCaptureInput: MacCaptureInput` keeps the sink and, per track, a
`RecorderChannelOutput` at 48 kHz. `startCapture` throws a scripted
`MacRecordingStartError` when one is set, else returns
`MacCaptureDevices(microphone: "Test Microphone")`. `push(seconds:)` sends a
48 kHz sine (near 300 Hz, far 1 kHz, amplitude 0.5) for each track through
its output; `stopCapture()` finishes the outputs.

`MacRecorderModel.forTesting(staging: URL, meetingsRoot: URL?,
defaultContext: String?) -> MacRecorderModel` builds the model with that
input, a real `FLACFileEncoder`, an in-memory preference store, a folder
provider returning `meetingsRoot` (changeable with
`setMeetingsRootForTesting(_ url: URL?)`), and no sleep observer. Seams,
Foundation-typed: `setFormForTesting(mode: String, title: String, context:
String?)`, `pushForTesting(seconds: Double)`, `abandonForTesting()` (drops
the recorder and its input without stopping, as a crash would),
`activityName: String` (`idle`, `starting`, `recording`, `saving`).

## 5. Behaviour and edge cases

### 5.1 Start (`MacRecorder.start`)

1. Not idle → `.alreadyRecording`. Set phase `.starting`.
2. `now = clock.now()`. `MeetingFolder.create(in: staging.parent(for:
   destination), startedAt: now, title: title, timeZone:)`; failure →
   `.couldNotCreateFolder`, phase idle.
3. Write the marker (`AtomicFile.write(Data(), ...)`), then one
   `WAVRecordingWriter(creating: <folder>/<track.recordingFileName>,
   maxDataBytes:)` per track of `CaptureLayout.tracks(for: mode)`. Failure →
   close writers, remove the folder, `.couldNotCreateFolder`.
4. Phase `.recording` (appends are accepted from here), then
   `input.startCapture(mode:microphone:sink: self)`. A
   `MacRecordingStartError` passes through; any other error becomes
   `.couldNotStartCapture(status: 0)`. On failure: close writers, remove the
   folder, phase idle. Nothing is left.
5. Write `meeting.json` with `MeetingRecord.newRecording` (fields in 5.3,
   `started_at` = `now` from step 2, so it matches the folder name). Failure:
   `input.stopCapture()`, close, remove, `.couldNotCreateFolder`.
6. `captureStartedAt = clock.now()` (after the possible permission prompt),
   the stall baseline. Return the folder.

### 5.2 Audio, stalls, losses

- `append`: under the lock; ignored unless phase is `.recording`, the
  channel has a writer and no write failed. `writer.append`; on error mark
  failed and request a stop `(.recorderExited, .fileFailed)`. Record
  `frames[channel]` and `lastAudio[channel] = clock.now()`. Empty input does
  nothing (and does not refresh `lastAudio`).
- `checkInputs`: only while `.recording` with a baseline. For each track,
  `last = lastAudio[channel] ?? captureStartedAt`; when
  `now - last >= stallSeconds` request a stop with `.recorderExited` and
  `.microphoneStopped` (track source `.microphone`) or `.systemAudioStopped`
  (`.systemAudio`). In person the far track's source is the microphone.
- `inputLost(source)`: request a stop `(.recorderExited, notice for source)`.
- A stop request is recorded once: the first reason and notice win, and
  `onStopRequest` is called only for the first, outside the lock.

### 5.3 Stop and `meeting.json`

`stop(reason:notice:)`: idle → `.notRecording`. Otherwise
`input.stopCapture()` (outside the lock; it delivers the resampler tails),
then take and reset the state, close the writers (a close error is logged;
the finisher repairs). If every track has 0 frames, remove the folder →
`.discarded`. Else update the record: `setEnded(at: clock.now(),
durationSeconds: Int(maxFrames / 16000), stopReason: (pending ?? reason).rawValue)`;
a write error is logged (the finisher ends the record). Return
`.saved(folder, maxFrames, pending reason ?? reason, pending notice ?? notice)`.

`meeting.json` at start, in the CLI's order:

| Field | Call | In person |
|---|---|---|
| `title` | the title | the title |
| `profile` | `mac` | `mac` |
| `mode` | `call` | `in-person` |
| `far_device` | `System audio` | microphone name |
| `near_device` | microphone name | null |
| `sample_rate` | 16000 | 16000 |
| `far_channels`, `near_channels` | `"1"`, `"1"` | `"1"`, null |
| `started_at` | start (local offset) | start |
| `ended_at`, `duration_sec`, `stop_reason` | null | null |
| `files` | `far_remote.wav`, `near_me.wav`, null | `far_remote.wav`, null, null |

### 5.4 Finishing (`MacRecordingFinisher.finish`)

1. No marker → `.alreadyFinished`.
2. Remove every entry whose name starts with `temporaryPrefix(.near)` or
   `temporaryPrefix(.far)`.
3. Expected channels: the record's mode (`in-person` → [far]; `call` →
   [near, far]); without a readable record, the channels that have a WAV or
   a FLAC. For each expected channel: a WAV under 44 bytes is deleted; a WAV
   is repaired (modification date read first) to its frame count;
   `.notARecording` keeps it (`keptWAV(.notARecording)`, counts as audio);
   a FLAC with no WAV is `alreadyEncoded`.
4. If any expected channel has neither frames > 0, a kept WAV, nor a FLAC,
   or no channel is expected, remove the folder → `.discarded`.
5. Record: readable without `ended_at` → `setEnded(at: newest WAV date ??
   now, durationSeconds: Int(max frames / 16000), stopReason:
   "interrupted")`, cut short. Absent → write a new Mac record (mode `call`
   when near has audio, else `in-person`; `far_device` and `near_device`
   empty or null as the mode gives; `started_at` from the folder name, else
   the end time), cut short. Unreadable → never overwritten.
6. For each channel with a repaired WAV of frames > 0: encode to
   `<folder>/<temporaryPrefix>UUID.flac`; an encode error or
   `|encoded - frames| > 1600` keeps the WAV (`keptWAV(.encodeFailed)` or
   `(.lengthMismatch)`) and removes the temp; else rename to `<base>.flac`
   (an error throws, marker kept).
7. If the record is readable, `setFiles`: `far_remote` is the far channel's
   final file (`.flac`, or `.wav` when kept), `near_me` the near channel's
   (null in person), `monitor_stereo` null.
8. Delete the WAVs that were encoded; remove the marker last.

Every step can be repeated, so a kill anywhere is finished by the next run.
`recover` reports `wasCutShort` when step 5 set `ended_at`.

### 5.5 Delivery

`deliver(staged, root)`:

1. `root.url` must be an existing directory, else `.folderUnavailable`.
2. Parent: `root.folder(for: context)` or `root.url`; create it with
   intermediates; failure → `.folderUnavailable`.
3. `hidden = parent/.earshot-incoming-<name>`. If it exists, remove it.
   `moveItem(staged → hidden)`; failure → `.failed` (the staged folder is
   unchanged).
4. For `n` in 1...99: the name is the staged name (n = 1) or
   `MeetingFolderName(parsing:)` of it `.withCollisionSuffix(n)` (a name that
   does not parse gets `-n` appended). `moveItem(hidden → parent/name)`;
   success → `.delivered`; `fileWriteFileExists` → next n; any other error →
   `.failed` (the hidden folder is completed by the next clean-up). All
   taken → `.failed`.

`cleanUpIncoming(root, staging)`: in `root`, `business/` and `personal/`,
each directory named `.earshot-incoming-<name>`: when
`staging.parent(for: matching destination)/<name>` exists, the copy was
interrupted, so remove the hidden folder; otherwise rename it into place with
step 4's loop. The matching destination is `.meetingsFolder` for `root`,
`.context(c)` for the context folders.

Unfinished staged recordings (with the marker) are never delivered.

### 5.6 The app model and the menu

- **Launch** (`MacAppDelegate.applicationDidFinishLaunching`): `app.launch()`
  then `recorder.launch()`: `MacRecordingFinisher.recover` on a detached
  task with `FLACFileEncoder` and `SystemClock().now()`; any `wasCutShort` →
  notice `recoveredAfterClose`; then `deliverPass()`; `isRecovering = false`.
  Record is disabled until then. Nothing in capture runs at launch.
- **Menu window**, top to bottom: while idle, a `TextField("Title")`, a
  segmented `Picker` (Call, In person) bound to `form.mode`, a `Picker`
  "Save to" (Business, Personal, Meetings folder) whose setter calls
  `form.choose`, the line "Microphone: <summary>", and Record. While
  starting: "Starting. macOS may ask for permission; answer within a
  minute." While recording: the mode, the title (or "Untitled"), the elapsed
  time, and Stop. While saving: "Saving" with a progress indicator. Then the
  start error or notice text, and when `waitingCount > 0` and the folder is
  unavailable, a "Choose Meetings Folder…" button that opens the library
  window (`openWindow(id: "library")`), where the chooser is shown. Footer:
  Open earshot (`openWindow(id: "library")`), `SettingsLink` "Settings…",
  Quit earshot (`NSApp.terminate(nil)`). `.onAppear` calls `menuOpened()`.
- **Label**: `RecorderMenuBarLabel` shows `Image(systemName:
  appearance.symbolName)` and, when `appearance.text` is non-nil,
  `Text(text)` with `.monospacedDigit()`, plus
  `.accessibilityLabel(appearance.accessibilityLabel)`. It reads only model
  state, so it updates while the menu is closed.
- **Record** (`startTapped`): clear notice and error; microphone permission
  with Core's `MicrophoneGate` over `AVCaptureDevice.authorizationStatus(for:
  .audio)` (ask with `requestAccess` when undetermined; refuse →
  `microphoneDenied` text). `activity = .starting`. Run
  `recorder.start(request)` on a detached task (request from the form and
  `MicrophoneChoice.load`). Failure → `startErrorText = error.message`,
  idle. Success → start the poll task.
- **Poll** (a `Task` on the main actor, while not idle): every 0.5 s refresh
  `activity` from `recorder.status()`; every second call
  `recorder.checkInputs()` on the same loop. `Task.sleep` lives only here,
  in the app layer.
- **Stop** (`stopTapped`): only when recording; `activity = .saving`; on a
  detached task `recorder.stop(reason:notice:)` then, for `.saved`,
  `MacRecordingFinisher.finish(folder, ...)`; then `deliverPass()`;
  `form.reset(settings:)`; `noticeText` = the result's notice message, if
  any; idle.
- **Delivery pass** (`deliverPass`): `root = folderProvider()` (re-resolves
  the bookmark); `RecordingDelivery.deliverAll(from: staging, to: root.map(MeetingsRoot.init))`
  on a detached task; `waitingCount = report.waitingCount`. When
  `folderUnavailable` → `app.meetingsFolderLost()` and notice
  `waitingForMeetingsFolder`; when `failedCount > 0` → notice
  `deliveryFailed`; when everything waiting was delivered and the notice is
  `waitingForMeetingsFolder`, clear it. Runs after each stop, after launch
  recovery, and when `AppModel` calls `onMeetingsFolderAvailable` (every
  successful `launch()`, which includes a new folder being chosen).
- **Quit** (`prepareForQuit`): starting → await the start task, then stop;
  recording → `stopTapped(reason: .interrupted)` (which finishes and
  delivers); saving → await the running stop task. The delegate replies
  `true` after it returns. If the system kills the app first, launch
  recovery finishes the job.
- **Sleep**: `willSleepNotification` while recording →
  `stopTapped(reason: .interrupted, notice: .macWentToSleep)`.

### 5.7 Capture (`AudioCapture`, Separate only)

- Start (blocking, never on the main actor): microphone authorized, else
  `microphoneNotAuthorized`. `CoreAudioHAL.allDevices()`, default input UID;
  `configuration.microphone.resolve(in:defaultUID:)` (errors are already
  `MacRecordingStartError`). Call: own process objects, `SystemAudioTap(excluding:)`,
  `DeviceIO` on the aggregate, then on the mic, permission probe; in person:
  `DeviceIO` on the mic. Validate formats, read rates, create one output per
  track (`ChannelFileWriter` for `.flacFiles`, `RecorderChannelOutput` for
  `.sink`), set the reference time, start the tap aggregate then the mic,
  then register an `InputLossWatch` on the mic that calls `onInputLost(.microphone)`
  once. Failure after creation undoes in reverse, as today.
- Processing per callback: unchanged timeline, downmix and levels; the
  `LeadingAdjustment` applies to every call (both channels on one time 0),
  never in person; then `output.append`. A write error is kept as today and
  later buffers for that channel are dropped.
- Stop: invalidate the watch, stop the mic, then the aggregate, drain the
  writer queue, `finish()` every output (the resampler's tail reaches the
  sink here, before `stop()` returns), destroy the aggregate and the tap.
- Error mapping in `MacAudioInput` (`AudioCaptureError` → start error):
  `microphoneNotAuthorized` → `microphoneDenied`; `systemAudioNotAuthorized` →
  `systemAudioDenied`; `tapCreationFailed(s)`, `aggregateCreationFailed(s)`,
  `ioProcCreationFailed(s)`, `deviceStartFailed(s)` →
  `couldNotStartCapture(status: s)`; any other → `couldNotStartCapture(status: 0)`.
- `PCM16Resampler`: input `AVAudioFormat(commonFormat: .pcmFormatFloat32,
  sampleRate: inputRate, channels: 1, interleaved: false)`, output
  `.pcmFormatInt16`, 16000, 1 channel, interleaved. `convert` wraps the
  samples in an `AVAudioPCMBuffer` and gives it once (a one-shot holder
  class, because the input block may not capture a `var`), answering
  `.noDataNow` after it; output capacity `ceil(n * 16000 / inputRate) + 64`.
  `flush` answers `.endOfStream` and loops until a call returns 0 frames.
  Used only on the capture's writer queue.
- The IO thread still only copies and dispatches (step 18's rule).

### 5.8 Settings microphone

The picker lists `MicrophoneChoice.entries`. The row for the stored choice is
selected; choosing a row saves at once. The list follows devices being added
and removed while Settings is open (`AudioDeviceObserver`, invalidated on
disappear). A chosen device that is unplugged stays selected as
"<name> (not connected)"; Record then refuses with its message. The menu's
microphone line uses `MicrophoneChoice.summary`, read when the menu opens.

### 5.9 Detector fixes (Capture Spike only)

- `AlignmentProbe.onsets`: window `i` can be an onset only when
  `i >= quietWindows` (a full 300 ms of the file lies before it and is
  quiet). Audio already playing at Start, and any ping in the first 300 ms,
  is not an onset. Everything else is unchanged.
- `CaptureAnalysis` runs `ExclusionCheck` only when
  `CaptureSpikeReport.checksExclusion(mode:toneIntervals:)` is true, and the
  spike view hides "Play test tone" in person.

### 5.10 Capture Spike window

`CaptureSpikeModel.disappear()` also stops the capture: recording → `stop()`
(the report is built but nobody sees it; files stay); starting → set a flag
that `runStart` checks after `capture.start` returns, and then stops at once.
The model and view lose Clocking, buffer levels and their UI. The device
header uses `output.devices.lines(mode:)`.

### 5.11 Things not to do

- No capture at launch, in a test, or on the main actor.
- No path set passed to `LibraryPending`; no comparison of paths built two
  ways (2.2).
- No `rename(2)` for the final delivery step (it replaces an empty
  directory, 2.2).
- No logging except `AppLogger`; never a title, folder name, path, device
  name or sample in a log line (integers and `CaseIterable` enums only).
- No new entitlement, Info.plist key, privacy manifest entry or
  `project.yml` change. No plist or yml text containing the Apple cloud
  service names that `apple_config.py` scans for.
- Swift traps from earlier steps: no `try` inside `#require(...)` or
  `#expect(...)` (bind first, then check); no string interpolation in a test
  trait's comment; no captured `var` in a `@Sendable` closure (use a `let`
  or a holder class); no `@MainActor static let` closure that awaits a
  nonisolated async function; app tests wait on the awaited model methods,
  never sleep and never poll for state.

## 6. Tests

Core: Swift Testing, temp directories from `RepoFiles.temporaryDirectory()`
removed at the end, `FakeClock` with `TimeZone(identifier: "UTC")`, no
sockets, no sleeps.

New fakes and support:

- `Fakes/FakeMacCaptureInput.swift` (`final class`, `@unchecked Sendable`,
  NSLock): `microphoneName` ("Test Microphone"), `starts`, `stops`, the last
  `mode` and `microphone`, `failNextStart(with: MacRecordingStartError)`,
  `advanceClockOnStart(by:)` (the harness's clock moves during
  `startCapture`, as a permission prompt would), and the `sink` it was given.
- `Support/MacRecorderHarness.swift`: a `MacRecorder` on a temp staging with
  the fake input, `FakeFLACEncoder` (existing), `FakeClock`, a
  `MemoryLogSink`, settable `maxDataBytes`, and the collected
  `(reason, notice)` stop requests. Helpers: `push(seconds:channel:)` (Int16
  sine at 16 kHz through `recorder.append`), `stagedFolder(_:)`,
  `record(at:)`, and `meetingsRoot` (a second temp folder).

### 6.1 Brief criteria

| Criterion | Tests |
|---|---|
| A menu-bar item shows idle or recording with elapsed time; its menu starts a call or in-person recording with a title field and a context choice defaulting from settings, and stops it | Core `MacRecorderTextTests.idleAppearanceIsWaveformWithoutText`, `recordingAppearanceShowsElapsed` (`.recording(61)` → `record.circle.fill`, "1:01", label "earshot, recording, 1:01"), `startingAndSavingAppearances`; `MacRecorderTextTests.formStartsFromSettingsContext` (business, personal, nil → `.context(.business)`, `.context(.personal)`, `.meetingsFolder`; title "", mode `.call`), `untouchedFormFollowsSettings` (settings change → refresh takes it), `chosenContextIsKept` (after `choose`, refresh keeps it), `resetClearsTitleAndChoice` (mode kept). Core `MacRecorderTests.startCreatesCallRecording`, `startCreatesInPersonRecording`, `stopWritesEndedRecord`. Mac `RecorderWiringTests.callRecordingLandsInContextFolder`. The menu and label views: read by the verifier in `RecorderMenuView.swift` against 5.6. |
| While recording, the item is visibly different, and stays so | Core `MacRecorderTextTests.recordingDiffersFromIdle` (symbol, text and `isRecording` all differ between `.idle` and `.recording(0)`; `.starting` also differs from idle). The label reads only model state and the poll loop runs while not idle: verifier reads `RecorderMenuBarLabel` and the poll task. Device M2. |
| Stop writes the meeting folder under the chosen context root through the bookmark: `near_me.flac` and `far_remote.flac` for a call, `far_remote.flac` alone in person, `meeting.json` with the CLI's fields (stop reason `manual`) | Core `MacRecorderTests.startCreatesCallRecording` (folder `Recordings/business/2026-11-28_090000_weekly-sync`; marker, `near_me.wav`, `far_remote.wav`; `meeting.json` key by key in order as 5.3, `near_device` "Test Microphone"), `startCreatesInPersonRecording` (only `far_remote.wav`; `far_device` "Test Microphone", near fields null), `stopWritesEndedRecord` (1 s near and 3 s far, clock +5 s → `ended_at` start + 5 s, `duration_sec` 3, `stop_reason` "manual", `stops == 1`, result `.saved` with reason `.manual`); `MacRecordingFinisherTests.finishEncodesBothChannels` (`.finished([.near: .encoded(16000), .far: .encoded(48000)])`; both FLACs hold the fake's bytes; no WAV, temp or marker; `files` {far_remote "far_remote.flac", near_me "near_me.flac", monitor_stereo null}; every other key unchanged and in order), `finishInPersonEncodesFarOnly`; `RecordingDeliveryTests.deliversIntoContextFolder` (→ `<root>/business/<name>` created, staged folder gone, no `.earshot-incoming-*` left), `deliversToMeetingsFolderItself`, `deliveryCreatesMissingContextFolder`. Mac `RecorderWiringTests.callRecordingLandsInContextFolder` (`forTesting`, call, "Weekly sync", business; push 2 s; stop → `<root>/business/<…>_weekly-sync/` holds `near_me.flac` and `far_remote.flac` that `AudioFileReader` reads as flac, 16000 Hz, 1 ch, 32000 ± 1600 frames; `meeting.json` via `JSONSerialization`: mode "call", profile "mac", stop_reason "manual", files.near_me "near_me.flac"; staging empty), `inPersonRecordingHasFarOnly` (personal; only `far_remote.flac`; `files.near_me` null). Device M3, M4. |
| Quitting or a crash during recording leaves valid audio files and a meeting the pending backlog finds | Core `MacRecorderTests.killedRecordingHasValidWAVs` (2.5 s pushed on both channels, never stopped: `AudioHeader.durationSeconds` of each WAV is 2.5), `MacRecordingFinisherTests.recoverFinishesKilledRecording` (plus 3 torn bytes on far and both WAV dates set to start + 40 s → one `MacRecoveredRecording`, `.finished` with near `.encoded(40000)` and far `.encoded(40001)`, `wasCutShort`; `ended_at` start + 40 s, `duration_sec` 2, `stop_reason` "interrupted"), `recoverAfterKillDuringFinish` (parameterized: near FLAC + near WAV + far WAV; near FLAC only + far WAV; both FLACs + marker; stale temp files of both channels → `.finished`, no marker, temp or encoded WAV left; a header-only far WAV with near audio → `.discarded`; marker only → `.discarded`), `recoveredRecordingIsPending` (kill, `recover`, `deliverAll` into the meetings root, `MeetingLibrary` scan, `LibraryPending.select(..., recording: [])` lists it with mode `.call` and audio `near_me.flac` and `far_remote.flac`); `MacRecorderTests.stopReasonIsPassedThrough` (`stop(reason: .interrupted)` → "interrupted"). Mac `RecorderWiringTests.quitSavesAndDelivers` (recording, `prepareForQuit()` → delivered, `stop_reason` "interrupted", FLACs read), `relaunchRecoversAbandonedRecording` (push 2 s, `abandonForTesting()`, a new `forTesting` model on the same staging and root, `launch()` → delivered folder with `stop_reason` "interrupted" and readable FLACs). Device M5, M6, M7. |
| The microphone can be chosen in settings and defaults to the system input | Core `MicrophoneChoiceTests.absentKeyIsSystemDefault`, `saveAndLoadRoundTrip` (stored bytes are exactly `{"name":"USB Camera","uid":"usb-1"}`), `savingSystemDefaultRemovesKey`, `unparseableOrEmptyUIDIsSystemDefault`, `systemDefaultResolvesToDefaultInput`, `systemDefaultWithoutInputIsNoMicrophone`, `chosenDeviceResolves`, `missingChosenDeviceRefusesByName` (→ `.microphoneNotConnected(name: "USB Camera")`), `ownAggregateIsNeverChosen`, `entriesPutSystemDefaultFirst` (labels "System default (Built-in Microphone)", then devices by name), `entriesShowMissingChoice` ("USB Camera (not connected)", last, `isConnected` false), `summaryLines` (each of the four forms), `keyIsMacOnly` (`PreferenceKey.microphone == "earshot.microphone"` and not in `PreferenceKey.all`); `MacRecorderTests.startPassesMicrophoneChoice` (the fake saw the request's choice) and `startRefusalLeavesNothing` (fake throws `.microphoneNotConnected` → same error, staging has no meeting folder, phase idle; a second start works). The Settings picker: read by the verifier in `MicrophoneSettingsSection.swift`. Device M8. |
| A lost bookmark is detected and sends the user to choose the folder again, the recording kept in the app container until then | Core `RecordingDeliveryTests.missingRootIsFolderUnavailable` (root deleted → `.folderUnavailable`; staged folder byte-for-byte intact), `deliverAllWithoutRootKeepsRecordings` (`to: nil` → `folderUnavailable` true, `waitingCount` 1), `rootThatIsAFileIsUnavailable`, `unfinishedRecordingIsNotDelivered`; `MeetingsFolderLocationTests.trashIsNotAMeetingsFolder` (`/Users/alex/.Trash/meetings` and `/Volumes/X/.Trashes/501/meetings` true; `/Users/alex/Notes/meetings` and a folder named `Trash` false); `AppRoutingTests.lostFolderSendsToChooser` (`.ready` and `.loading` → `.chooseMeetingsFolder(notice: .meetingsFolderUnavailable)`; a `.chooseMeetingsFolder(.meetingsFolderMissing)` route becomes `.meetingsFolderUnavailable`), `lostFolderKeepsSetupRoutes` (`.setup(...)` unchanged). Mac `RecorderWiringTests.lostFolderKeepsRecordingInStaging` (meetings root nil; record, stop → staging holds the finished folder with both FLACs, `waitingCount == 1`, notice is the "cannot find the meetings folder" text) and `chosenFolderDeliversWaitingRecording` (then `setMeetingsRootForTesting(temp)`, `deliverPass()` → delivered, `waitingCount == 0`, notice cleared). Device M9, M10. |

### 6.2 Criteria added by this plan

| Criterion | Tests |
|---|---|
| An unplugged or stalled input stops the recording and keeps what was recorded | Core `MacRecorderStallTests.microphoneStallStopsCall` (both channels at t0; +4.9 s with far only → `checkInputs()` requests nothing; +5.0 s → exactly one request `(.recorderExited, .microphoneStopped)`; another check → still one), `systemAudioStallStopsCall` (`.systemAudioStopped`), `inPersonStallIsTheMicrophone` (far channel silent 5 s → `.microphoneStopped`), `baselineIsWhenCaptureStarted` (fake advances the clock 40 s during `startCapture`; `checkInputs()` right after start → nothing), `inputLostRequestsStop` (`inputLost(.microphone)` → one request; `stop()` → `stop_reason` "recorder-exited", result notice `.microphoneStopped`), `firstRequestWins` (`inputLost` then `stop(reason: .interrupted)` → "recorder-exited"), `writeFailureRequestsStop` (`maxDataBytes: 32000`, 1.5 s pushed → one `(.recorderExited, .fileFailed)`), `checksDoNothingWhenIdle`. Device M11. |
| A failed or empty recording leaves nothing behind | Core `MacRecorderTests.stopWithNoAudioDiscards` (→ `.discarded`, staging parent empty), `startWhileRecordingIsRefused`, `appendsWhenIdleAreDropped`; `MacRecordingFinisherTests.channelWithoutAudioDiscards` (call with near 1 s and far 0 frames → `.discarded`, folder gone). |
| Encoding failure keeps that channel's audio | Core `MacRecordingFinisherTests.encodeFailureKeepsWAVs` (`.fail` → both `keptWAV(.encodeFailed)`, WAVs kept, `files` name the WAVs, no marker, no temp), `lengthMismatchKeepsWAV` (`.returnFrames(frames - 1601)` → `.lengthMismatch`; `frames - 1600` → `.encoded`), `finishTwiceIsAlreadyFinished`, `unreadableRecordIsLeftAlone` (bytes unchanged), `recordMissingIsWritten` (mode from the channels present). |
| Recovery touches only this app's unfinished staged folders | Core `MacRecordingFinisherTests.recoverWalksOnlyStagingFolders` (a finished staged folder, a hidden marked folder, and a marked folder directly in `Recordings/` (not under a destination folder) are unchanged; encoder never called for them). |
| Delivery never shows a half-written meeting and never overwrites one | Core `RecordingDeliveryTests.collisionGetsNextFreeName` (existing `<name>` → `<name>-2`; without a slug `_2`), `leftoverIncomingWithSourceIsRemoved` (hidden copy + staged source → hidden removed, then source delivered), `leftoverIncomingWithoutSourceIsCompleted` (→ renamed to `<name>`, or `-2` when taken), `deliveryOrderIsStable` (two waiting → delivered in destination then name order), `stopsAfterFolderUnavailable`. |
| Audio reaches the files at 16 kHz with its level | Mac `PCM16ResamplerTests.converts48kTo16k` (1 s of 1 kHz at 0.5, 480-frame chunks, then `flush` → 16000 ± 64 samples, middle 0.5 s RMS within 0.5 dB of -9.03 dBFS of full scale, 1000 ± 10 zero crossings per second), `converts44100To16k` (same checks, 441-frame chunks), `flushDeliversTheTail` (sum of `convert` outputs alone is short of 16000 by at least 1 frame or equal; with `flush` it reaches 16000 ± 64; a second `flush` returns []). |
| Logs carry no content | Core `MacRecorderTests.logsCarryNoContent` (a start, stall stop and finish: no entry contains "Weekly", "weekly-sync", the staging path or "Test Microphone"). |
| User-facing texts are plain and exact | Core `MacRecorderTextTests.startErrorTextsAreExact`, `noticeTextsAreExact` (each equals 4.5's table; non-empty, distinct, no em-dash). |
| Combined is gone; Separate is the only capture | Read by the verifier: no `combined`, `CaptureClocking`, `withMicrophone`, `takeBufferLevels` or `mainSubDeviceUID` anywhere (grep in 7.1). The edited tests in 6.3. |
| Detector: no onset in the first 300 ms; no tone check in person | Core `AlignmentProbeTests.audioPlayingAtStartIsNotAPing` (a 440 Hz tone from 0 to 0.5 s, then pings at 1, 3, 5 s → exactly the three pings), `pingAt290msIsNotAnOnset` (→ []), `pingAt310msIsAnOnset` (→ one onset within 1 ms of 0.31 s); `CaptureSpikeReportTests.exclusionIsCheckedForCallsOnly` (`.inPerson` with a 0...5 interval → false; `.call` with [] → false; `.call` with an interval → true). |
| Closing the Capture Spike window stops its capture | Read by the verifier in `CaptureSpikeModel.disappear()`. Device M12. |

### 6.3 Existing tests edited (named here, nothing else changes)

- `AlignmentProbeTests.quietLeadIs300ms`: expects `found == []`. The tone
  that starts at 0 s used to count as an onset at 0 s, which is exactly what
  the operator asked to remove; the ping at 1.2 s with only 150 ms of quiet
  is still refused, so the test still kills the "quiet lead of one window"
  mutant.
- `CaptureLayoutTests.rawValuesAreStable`: the `CaptureClocking` line is
  removed.
- `CaptureDevicesTests`: `CaptureDevices(input:output:)` without `clock`;
  `callCombinedLines` and `callSeparateHasNoClockLine` become one test
  `callLines` (keys `near input`, `output`; values the two names);
  `inPersonSaysRoomInput` calls `lines(mode: .inPerson)`;
  `combinedWithoutClockSaysNotReported`, `clockNameFindsDeviceName`,
  `clockNameNilIsNotReported`, `clockNameUnknownUIDIsNotPrinted` and
  `clockNameNeverMatchesOwnAggregate` are deleted with `clockName`;
  `deviceLinesRenderInHeaderOrder` expects the six lines without
  `aggregate clock`.
- `CaptureSpikeReportTests`: `goodCall()` and `inPersonNeedsOnlyFar` build
  the report without `clocking`; the expected rendering of
  `passingCallRendersResultPass` loses the `clocking: combined` line.
- Mac `CaptureAnalysisTests`: the `clocking:` argument is removed from its
  two `CaptureAnalysis.analyze` calls.

`SourceImportsTests` and `TokenSecrecyTests` cover the new Core files as they
are. Every other existing test is unchanged and passes.

### 6.4 App tests

`apps/macOS/Tests`, Swift Testing, `@MainActor`, `.serialized`,
`@testable import EarshotMac`, no `import EarshotCore`. Temp folders are
removed in `defer`. `RecorderWiringTests` uses only the `forTesting` seams
(4.9) and awaits `startTapped()`, `stopTapped()`, `deliverPass()`,
`prepareForQuit()` and `launch()`, each of which returns after its work is
done. `PCM16ResamplerTests` uses `SyntheticSignal` (existing).

## 7. Verification

### 7.1 In the sandbox (repo root)

```sh
make check
swift test --package-path apps/EarshotCore --filter 'MacRecorderTests|MacRecorderStallTests|MacRecordingFinisherTests|RecordingDeliveryTests|MicrophoneChoiceTests|MacRecorderTextTests|AlignmentProbeTests|CaptureSpikeReportTests|CaptureDevicesTests|CaptureLayoutTests|MeetingsFolderLocationTests|AppRoutingTests'
python3 -I apps/ci/apple_config.py --check
grep -rn "import EarshotCore" apps/Shared/Tests apps/iOS/Tests apps/macOS/Tests        # expect nothing
grep -rni "combined\|CaptureClocking\|withMicrophone\|takeBufferLevels\|mainSubDeviceUID\|clockName" apps/macOS apps/EarshotCore/Sources apps/EarshotCore/Tests   # expect nothing, comments included
git diff --stat origin/apps -- .github apps/project.yml apps/ci apps/*/Support bin python tests etc install.sh apps/macOS/App/PrivacyInfo.xcprivacy apps/iOS/App/PrivacyInfo.xcprivacy   # expect nothing
git diff -M --stat origin/apps -- apps/iOS                                              # only the FLACFileEncoder.swift rename, 100% similar
git diff origin/apps -- apps/EarshotCore/Sources/EarshotCore/MeetingRecorder.swift apps/EarshotCore/Sources/EarshotCore/RecordingFinisher.swift apps/EarshotCore/Sources/EarshotCore/LibraryPending.swift   # expect nothing
grep -rn "recording:" apps/macOS/App                                                    # no LibraryPending call with a non-empty set
grep -n "—" apps/EarshotCore/Sources/EarshotCore/MacRecorderText.swift apps/LIVE-CHECKLIST.md   # expect nothing (use a literal em-dash)
grep -n "Step 19" apps/LIVE-CHECKLIST.md
```

The verifier also reads, since only CI compiles them: `MacRecorderModel`
against 5.6 (Record disabled until recovery; capture start and stop and the
finisher off the main actor; every stop path finishes and delivers; quit and
sleep pass `interrupted`); `RecorderMenuView` and `RecorderMenuBarLabel`
against 5.6; `AudioCapture` against 5.7 (no Combined, the IO block only
copies and dispatches, outputs are finished before the tap is destroyed, the
watch is invalidated first); `MacAppDelegate` against 4.8; `MeetingsFolderAccess`
against 4.7; and that every log line interpolates only integers, doubles,
booleans or `CaseIterable` enums.

### 7.2 CI's macOS job (`make check-apple`, unchanged script)

It proves both apps compile with the menu-bar scene, the delegate, the
changed capture and the moved encoder in Swift 6 mode; that
`PCM16ResamplerTests` pass on macOS 26 (AVAudioConverter from 48 kHz and
44.1 kHz float to 16 kHz Int16 keeps length and level); that
`RecorderWiringTests` pass (the record, stop, encode, deliver path with real
WAV and FLAC files, the lost-folder path, quit and relaunch recovery); that
`CaptureAnalysisTests`, `ChannelFileWriterTests` and the iOS tests (with the
moved encoder) still pass; and that the Release build signs with the same
five entitlements. It proves no real capture, no menu-bar rendering and no
bookmark behaviour.

### 7.3 Operator checks (the verifier lists each as UNVERIFIED)

The implementer adds these verbatim to `apps/LIVE-CHECKLIST.md`, at the end
of "## Mac (gate G5)", and adds this line under the step 18 section's bold
note: "Step 19 removed Combined clocking; the Clocking items above are
history and the Capture Spike now records with Separate only."

```markdown
- [ ] M1 (Step 19.) Build and run EarshotMac from Xcode on your Mac (your
      team, Debug). → A waveform symbol appears in the menu bar. Click it.
      → A small window with Title, Call / In person, Save to (set to your
      Settings default context), "Microphone: System default (...)", Record,
      Open earshot, Settings… and Quit earshot.
- [ ] M2 (Step 19.) Choose Call, type "Weekly sync", Save to Business,
      press Record, allow the microphone and system audio prompts if asked.
      → The menu-bar item shows a filled record symbol and a time counting
      up. Click elsewhere so the menu closes, switch to another app and wait
      a minute. → The item still shows the record symbol and the time keeps
      counting.
- [ ] M3 (Step 19.) While recording, play a video with speech in Safari for
      20 seconds through speakers, then talk for 10 seconds. Open the menu,
      press Stop. → "Saving" briefly, then idle. In Finder,
      `~/Notes/meetings/business/` (or your meetings folder) has a new
      `<date>_weekly-sync` folder with `near_me.flac`, `far_remote.flac` and
      `meeting.json`. In Terminal there: `afinfo near_me.flac
      far_remote.flac` → both flac, 1 ch, 16000 Hz, the same length within a
      second; `afplay near_me.flac` has your voice, `afplay
      far_remote.flac` has the video and not your voice; `cat meeting.json`
      → mode "call", profile "mac", far_device "System audio", near_device
      your microphone, stop_reason "manual".
- [ ] M4 (Step 19.) In person, Save to Personal, record 20 seconds of
      talk, Stop. → `personal/<date>` (or `<date>_<slug>`) holds only
      `far_remote.flac` and `meeting.json` with mode "in-person".
- [ ] M5 (Step 19.) Start a call recording, play audio for 30 seconds, then
      Quit earshot from the menu. → The app quits within a few seconds. The
      new folder in the meetings folder has both FLACs; `meeting.json` has
      stop_reason "interrupted".
- [ ] M6 (Step 19.) Start a call recording, play audio for 30 seconds, then
      force-quit earshot (Option-Command-Esc). → Nothing new appears in the
      meetings folder yet. Relaunch earshot. → Within a few seconds the
      folder appears with both FLACs (about 30 s), stop_reason
      "interrupted", and the menu says "A recording that was cut short when
      earshot closed has been saved." With the command-line tool, `earshot
      pending` lists it.
- [ ] M7 (Step 19.) Start a recording, then close the library window (the
      "earshot" window). → The menu-bar item keeps recording and counting.
      If the app quits instead, report it (the recording should still be
      saved, with stop_reason "interrupted").
- [ ] M8 (Step 19.) Cmd-, (Settings) → a Recording section with a
      Microphone picker set to "System default (...)", listing your inputs.
      Plug in a USB mic. → it appears while Settings is open. Choose it,
      quit and relaunch earshot. → still chosen; the menu says "Microphone:
      <its name>". Unplug it and press Record. → "The microphone "<name>" is
      not connected. Connect it, or choose another one in earshot's
      Settings. Nothing was recorded." and no new folder.
- [ ] M9 (Step 19.) Start a recording, then in Finder move your meetings
      folder to another place on the same disk (for example the Desktop),
      then Stop. → The recording appears in the folder at its new place,
      and Settings shows the new path.
- [ ] M10 (Step 19.) Start a recording, then move the meetings folder to
      the Trash and empty it, then Stop. → The menu says "earshot cannot find
      the meetings folder. Your recording is kept in earshot until you
      choose the folder again." with "Choose Meetings Folder…"; the library
      window shows the folder chooser. Choose (or create) a folder. → The
      recording appears in it under its context folder, and the notice goes
      away. Put your real meetings folder back and choose it again in
      Settings.
- [ ] M11 (Step 19.) Choose your USB mic in Settings, start a call
      recording, talk for 20 seconds, then unplug the mic. → Within about 5
      seconds the menu-bar item goes back to idle and the menu says "The
      recording stopped because the microphone stopped sending audio. It may
      have been disconnected. What was recorded is saved."; the folder holds
      the 20 seconds with stop_reason "recorder-exited". Repeat with AirPods
      as the microphone, putting them back in their case. → the same.
- [ ] M12 (Step 19.) Debug > Capture Spike, Call, Start, then close the
      Capture Spike window. → Within a second the macOS microphone indicator
      (orange dot) goes away. The spike window no longer has a Clocking
      picker, and in In-person mode no "Play test tone" switch.
- [ ] M13 (Step 19.) Start a recording and put the Mac to sleep (Apple menu
      > Sleep), wake it. → The recording was saved with stop_reason
      "interrupted" and the menu says it stopped because the Mac went to
      sleep.
```

## 8. Deviations

- **The live recording is kept in the app container and moved into the
  meetings folder when it is finished** (2.4). The brief's "Stop writes the
  meeting folder under the chosen context root through the security-scoped
  bookmark" holds at Stop; until then the meeting is not in the archive. After
  a crash it reaches the archive at the next launch.
- **A folder moved on the same volume is followed, not treated as lost.**
  The brief says "folder moved or deleted". A security-scoped bookmark
  follows a move, and delivering into the moved folder loses nothing.
  Deleted folders, folders moved into the Trash, and folders the bookmark
  cannot resolve are lost.
- **Quit saves the recording with `stop_reason` `interrupted`**, as the CLI
  marks INT and TERM, and the Mac going to sleep also stops and saves the
  recording. Neither was in the brief.
- **An input that stops delivering for 5 s, or reports itself gone, stops
  the recording** with `recorder-exited` (the CLI's reason for a recorder
  that exits). The recording is not continued on another device.
- **A recording in which a channel has no audio at all is removed.** With the
  5 s watchdog this can only be a recording of a few seconds.
- **Combined clocking is deleted, with Core's `CaptureClocking`,
  `CaptureDevices.clock` and `clockName`, and the tests that covered only
  them** (6.3). The operator asked for its removal.
- **Two detector fixes only** (5.9); the ping-loop window and the mutant
  tests are not done (decision 9).
- **`FLACFileEncoder.swift` moves to `Shared/Sources/Audio`** unchanged, so
  the Mac uses the encoder CI already proved on iOS.
- **`apps/DESIGN.md`** (agent contracts only; section 2 untouched):
  - 4.2: the `.earshot-recording` row covers the Mac's staging folder and
    says it is never in the Mac meetings folder.
  - 4.3: "Pinned by step 19 (Mac recording)": staging, capture files,
    `meeting.json` on the Mac, stop reasons, finishing, delivery.
  - 4.5: the Trash rule and re-resolving the bookmark before each delivery
    (in step 12's meetings-folder bullet); the `earshot.microphone` key.
  - 8: the capture bullet records Separate clocking and the removal of
    Combined.

## 9. Out of scope

- Transcription after stop, statuses in the menu, notifications (step 20).
- The library window's content, Reveal in Finder, "Copy recording pointer"
  (step 21). The pending view (step 22).
- Level meters in the menu, a silent-far-channel warning, pause, editing the
  title during a recording, auto-stop of any kind (dropped by decision 11).
- Continuing a call on the far channel alone, or switching to another
  microphone, when the microphone is lost.
- Storage checks on the Mac (a write failure stops the recording with what
  was written).
- Guarding against the Capture Spike and the recorder running at the same
  time; hiding the Debug menu in Release builds (step 23).
- The ping-loop alignment window and the tuning-constant mutant tests for the
  spike's detector (decision 9).
- Cleaning up `InputSelectionError` and `InputDeviceChoice.resolve`'s
  spike-era messages (still used through `MicrophoneChoice.resolve`).

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option. No
entitlement was added.

1. **Record in the app container, deliver when finished** (2.4), over
   recording straight into the meetings folder. One recovery place, atomic
   arrival, no "currently recording" path set.
2. **Crash safety as on the iPhone:** one live-header WAV per channel, FLAC
   at stop, at quit or at the next launch.
3. **Quit stops, finishes and delivers with `stop_reason` `interrupted`**,
   delaying termination (`.terminateLater`) until saved; no confirmation
   dialog. The last window closing does not quit.
4. **An input lost or silent-of-callbacks for 5 s stops and saves** with
   `recorder-exited` and a plain notice, rather than continuing with one
   channel or switching devices.
5. **The Mac going to sleep stops and saves** (`interrupted`).
6. **A moved folder is followed; deleted, trashed or unresolvable is lost.**
   Lost sends the library window to the chooser and keeps the recording
   staged; choosing a folder delivers it.
7. **The microphone is chosen in Settings (applied at once), defaults to the
   system input read at each Start, and is stored under
   `earshot.microphone`** outside `PreferenceKey.all`. A chosen device that
   is missing refuses the recording.
8. **Delete Combined** everywhere, including Core's clocking vocabulary and
   its tests.
9. **Detector fixes:** onsets in the first 300 ms and the in-person tone
   check are fixed here (small, Core-tested, and they caused false FAILs on
   most G3 runs). The ping-loop window and the eight mutants are left: the
   recorder does not use the detector, it stays a Debug diagnostic, and the
   operator tied the mutant work to the detector leaving the spike.
10. **Stop the spike's capture when its window closes.**
11. **`far_device` is "System audio"** for a call; `profile` is `mac`;
    `duration_sec` is the longest channel's recorded audio.
12. **Menu style `.window`**, the Dock icon stays, the library window opens
    at launch as today.

## Orchestrator additions

Added after the verifier passed the step. Blocking.

1. **Delivery never deletes the source before the meeting is complete in its
   final place.** The verifier found a data-loss window when the meetings
   folder is on another volume: `moveItem` copies, then deletes the source,
   and a kill during the deletion left a complete hidden copy and a partly
   deleted source, which cleanup resolved by deleting the complete copy.
   `RecordingDelivery` now copies into `.earshot-incoming-<name>`, checks the
   copy (same file set and sizes), renames it with `moveItem` (which refuses an
   existing destination) and only then removes the source, on one volume and
   across volumes alike. Cleanup: a hidden copy with its source present is
   removed and delivered again; a hidden copy without a source is kept and
   counted in `DeliveryReport.orphanedCount`. `deliver` and `deliverAll` take a
   `copy` closure (and `deliver` an `afterRename` closure) so a test can inject
   a short copy or look between the rename and the removal.

   **Round 2 (the marker rule).** Round 1 inferred "delivered" from a final
   folder with the same files and sizes; the verifier showed that an unrelated
   folder with the same name, file names and sizes could cause a waiting
   recording to be deleted. The placed folder is now identified, never inferred:
   after the copy is checked and the first free name chosen, `deliver` writes
   `.earshot-delivering` ("<destination>\n<final name>", atomically) into the
   staged source, then renames. Cleanup removes a staged source as delivered
   only when its marker names a final folder of the same destination, that
   folder exists, has no `.earshot-incoming` prefix and holds every source file
   (the marker aside) with the same size and identical bytes. No marker: never
   delivered. A marker naming a missing or different folder is removed and the
   recording is delivered again. The source is removed files first, marker
   last, so a kill mid-removal still leaves a marker; a staged folder with
   nothing left but a marker is dropped. A stale marker is removed before a
   copy, so none reaches the meeting. Tests:
   `killAfterPartialCopyDeliversTheSourceOnce`,
   `killAfterFullCopyBeforeRenameDeliversOnce`,
   `killAfterTheMarkerBeforeTheRenameDeliversOnce`,
   `killAfterRenameBeforeSourceRemovalRemovesTheSource`,
   `killWhileTheSourceIsBeingRemovedFinishesTheRemoval`,
   `aSimilarUnrelatedFolderIsNotTheDeliveredOne`,
   `aSimilarUnrelatedFolderWithASuffixIsNotTheDeliveredOne`,
   `aMarkerNamingADifferentFolderKeepsTheSource`,
   `aMarkerNamingAFolderWithDifferentSizesKeepsTheSource`,
   `theMarkerNamesTheFinalFolderBeforeTheSourceGoes`,
   `aSizeMismatchKeepsTheSourceAndFailsDelivery`. DESIGN 4.3 updated.
   Mutants: no byte comparison fails the different-folder test; names-only
   sizes fails the size-mismatch test; the old inference (no marker check and
   no byte comparison) fails the unrelated-folder test; no marker written
   fails the marker test. With the byte comparison kept, dropping only the
   marker check is still caught only by the destination test, because the bytes
   protect the recording; both guards are kept on purpose.
2. **Both notices show; an unfinished copy is said once.**
   `MacRecorderModel.noticeText` joins the event notice
   (why the recording stopped, or that one was recovered) and the delivery
   notice (waiting for the folder, or a failed move), one per line. A hidden
   `.earshot-incoming-*` folder without a source shows its own plain notice
   (`unfinishedCopyKept`) once per run and is only logged after that; it no
   longer shows "tries again" forever.
3. `AudioDeviceObserver`'s doc comment names the Settings picker; the
   checklist note says "items below".

### Orchestrator addition 2 (after round 3)

The verifier's kill fuzzing (860 iterations, one volume and across volumes) found
no violations and two narrow data-loss paths. Approved and fixed:

1. **A delivery pass during Record.** `MacRecorder.start` used to create the
   staged folder and then its `.earshot-recording` marker; a delivery pass in
   between saw an empty, unmarked folder and removed or delivered it. A staged
   folder now appears only once marked: `start` makes `.new-<uuid>` in the
   destination folder, writes the marker inside it, then renames it to its
   real name (first free name, refusing an existing one). Staging listings
   skip hidden names, so delivery, cleanup and recovery never see it. Recovery
   removes a hidden `.new-*` folder that holds nothing but a marker (or its
   temporary file); one with anything else is left. `MacRecorder` takes an
   optional `onStartStep` closure (hidden folder created, marker written,
   renamed) so a test can run a delivery pass at each point.
   Tests: `aDeliveryPassAtEachPointOfStartLeavesTheRecordingAlone`,
   `aHiddenFolderFromAKilledStartIsRemovedAtRecovery`. Mutants: a visible
   (unprefixed) folder and the marker written after the rename fail the first;
   keeping stale `.new-*` folders fails the second.
2. **A symlink in place of the final folder.** The folder a marker names must
   be a real directory (lstat-style type, not a link), must not be the same
   object as the source (device and inode, or the same resolved path), and each
   compared file must be a regular file, not a link. Tests:
   `aSymlinkInPlaceOfTheFinalFolderKeepsTheSource` (link back to the source),
   `aSymlinkToAnIdenticalFolderIsNotAFinalFolder`,
   `aSymlinkedFileInTheFinalFolderKeepsTheSource`. Mutants: following links
   fails the identical-folder test; following links with no identity check
   fails the self-link test. The regular-file check and the identity check each
   overlap another guard (a link's size differs from its target's; the
   real-directory check refuses a link), so removing only one of them is not
   observable; both stay.
3. **Marker temporary files.** A kill during the marker write leaves
   `..earshot-delivering.tmp-*` in the source. They are removed before a copy
   and at cleanup, and excluded from the listings used to check and compare.
   Tests: `deliverAloneKeepsAMarkerTemporaryFileOutOfTheMeeting`,
   `aMarkerTemporaryFileDoesNotReachTheMeeting`,
   `cleanUpRemovesAMarkerTemporaryFile`,
   `aMarkerTemporaryFileDoesNotStopTheSourceFromMatching`.

### Orchestrator addition 3: round 5 tests (no behaviour change)

Round 4's kill fuzzing found no violations; two test gaps remained.

1. **`removeSource` order.** The source is removed files first, marker last,
   but a hand-built half-removed state did not drive the code. The function is
   now `RecordingDelivery.removeStagedSource(_:step:)`; `step` is called with
   each item before it is removed, and returning false stops there, as a kill
   would. Test `aKillAtAnyPointOfTheSourceRemovalLeavesTheAudioOnce(stopAfter:)`
   (stop after 0 to 4 items) asserts the marker is present while any other file
   remains, then that cleanup plus a delivery pass leave the audio exactly
   once, with no `-2`. Mutant: removing the marker first fails it.
2. **`MacRecorder.start` free name.** Test
   `aSecondStartWithTheSameNameTakesTheNextFreeName`: on a fixed clock, a
   second start with the same title while the first recording is stopped and
   still staged gets `<name>-2`, and the first recording's WAV and
   `meeting.json` are byte for byte unchanged. Mutants: a loop of `1...1` and
   removing the existing target before `moveItem` both fail it.

## Orchestrator decisions after verification (dark mode, 2026-12-01)

- Round 1 passed but surfaced a cross-volume delivery kill window; rounds 2
  to 4 replaced it with copy, check, marker, rename, then remove the source,
  closed a Record-versus-delivery race and a symlinked final folder, and
  were verified by about 10,000 rounds of SIGKILL fuzzing with no audio lost
  or duplicated. Round 4 failed only on two missing tests; the round limit
  was reached, and the orchestrator allowed a narrow fifth round that added
  them (no behaviour change), confirmed by a focused check.
- Follow-ups, not fixed here: discarding a marked recording can briefly
  look finished to a concurrent delivery pass and leave an empty meeting
  folder (no audio lost); two app instances delivering at once could
  duplicate a recording.

### Orchestrator addition 4: CI fix, Darwin copyItem needs an existing parent

CI's macOS job failed four `RecordingDeliveryTests`
(`aMarkerForAnotherDestinationNamesNothing`,
`aMarkerNamingAnIncomingFolderIsNeverDelivered`,
`killAfterFullCopyBeforeRenameDeliversOnce`,
`killAfterTheMarkerBeforeTheRenameDeliversOnce`) with Cocoa error 4 naming the
source: Apple's `FileManager.copyItem` needs the destination's parent to
exist, and swift-corelibs on Linux does not. The tests copied into
`<root>/business/...` without creating `business`. Fix: each now creates the
parent first. Every other `copyItem`, `moveItem` and `createSymbolicLink` in
the new suites already had its parent. Production code was checked and is
unchanged: `RecordingDelivery.deliver` creates the destination parent before
copying into it and renaming within it (`deliveryCreatesMissingContextFolder`
runs with the parent absent and would fail on Darwin otherwise);
`MacRecorder.createStagedFolder` creates the destination folder before making
the hidden folder and renames inside it (every start test begins with no
staging folder); `MacRecordingFinisher` only removes and renames files within
an existing folder.
