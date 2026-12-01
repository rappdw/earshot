# Step 18: Mac capture spike

No operator decision is needed to build this step, and **`apps/ci/ci.yml` does
not change** (no host action). Two things to flag:

- **New Mac entitlement: `com.apple.security.device.microphone`.** Apple's
  current App Sandbox pages map "Hardware > Audio Input" to this key. The key
  step 10 chose, `com.apple.security.device.audio-input`, is listed under
  Hardened Runtime. Both are kept, and the allowlist in
  `apps/ci/apple_config.py` gains the new key (section 2.3, section 8).
- **If G3 fails for both capture strategies built here,** the fallback is a
  ScreenCaptureKit spike (step 18a). If that also fails sandboxed, the only
  ways left change an operator decision (section 2, items 6 or 9 of the
  design), and the operator must choose. Section 5.9 lists the options.

`apps/DESIGN.md` section 8 gains one bullet recording the capture API choice
(section 8 below).

## 1. Outcome

The Mac app has a capture component, `AudioCapture`, with one interface:
start (call or in-person), stop, and the output files. A call records the
default microphone to `near_me.flac`, and all system audio except the app's
own output to `far_remote.flac`. An in-person recording writes only
`far_remote.flac`, from the mic. Files are 16 kHz mono FLAC.

System audio comes from a **Core Audio process tap**: a private, mono, global
tap that excludes the app's own process, read through a private aggregate
device. The spike builds two ways of clocking the two call channels, so that
one G3 sitting answers both questions:

- **combined** (preferred): one aggregate device holds the mic as its main
  sub-device and the tap (drift compensated). One IO callback delivers both
  channels for the same frames, so they are aligned by construction.
- **separate** (fallback): the tap alone in an aggregate device (the pattern
  Chromium ships), and the mic read on its own device. Both are placed on a
  common host-time reference.

A debug window, **Debug > Capture Spike**, starts and stops the component and
shows live levels for both channels. It also plays a test tone from the app,
to check that the app's own audio is excluded. After Stop it reads the files
back and checks format, loudness, alignment (from pings the operator plays with
`afplay`) and tone exclusion. Then it shows a plain-text report with
`RESULT: PASS` or `RESULT: FAIL`, which the operator copies back.

Everything that can be decided without Apple APIs is in EarshotCore with
tests: the channel layout, levels, downmix, gap filling, start alignment, ping
onset detection, alignment and exclusion verdicts, and the report. The Mac test
target proves the FLAC writer and the read-back analysis in CI. The Mac
`Info.plist` gains the two usage strings. `apps/LIVE-CHECKLIST.md` gains the G3
procedure (section 7.3, verbatim).

## 2. Findings

### 2.1 Core Audio process taps (Apple docs, fetched as DocC JSON, and Apple's sample)

- The article "Capturing system audio with Core Audio taps" (macOS 26.0 /
  Xcode 26 sample, fetched 2026-11-30) works like this. You create a tap with
  `AudioHardwareCreateProcessTap(CATapDescription, &AudioObjectID)` (macOS
  14.2+) and destroy it with `AudioHardwareDestroyProcessTap`. You then use
  the tap as an input of an aggregate device made with
  `AudioHardwareCreateAggregateDevice(CFDictionary, &id)`. **"To capture audio
  with a tap, you need to include the `NSAudioCaptureUsageDescription` key in
  your Info.plist ... The first time you start recording from an aggregate
  device that contains a tap, the system prompts you to grant the app system
  audio recording permission."** `NSAudioCaptureUsageDescription` is macOS
  14.2+.
- **Apple's sample is sandboxed.** I downloaded it
  (`docs-assets.developer.apple.com/published/02fe64305fe7/CapturingSystemAudioWithCoreAudioTaps.zip`)
  and read its entitlements: `app-sandbox`, `device.audio-input`,
  `files.user-selected.read-write` and `assets.music.read-write` (it saves to
  ~/Music). It needs no tap-specific entitlement. Its Info.plist has
  `NSAudioCaptureUsageDescription`, and its build settings have
  `INFOPLIST_KEY_NSMicrophoneUsageDescription`. It also enables Hardened
  Runtime, which we do not (step 10). Hardened Runtime is not needed for
  TestFlight or the Mac App Store.
- `CATapDescription` initializers include
  `init(monoGlobalTapButExcludeProcesses: [AudioObjectID])` (macOS 14.0). Its
  properties include `processes: [AudioObjectID]`, `isPrivate`, `isMono`,
  `isExclusive`, `muteBehavior` (`CATapMuteBehavior`, default `.unmuted`),
  `name`, `uuid`, `deviceUID`, `stream`, and since macOS 26 `bundleIDs` and
  `isProcessRestoreEnabled`. The process list holds **Core Audio process
  object IDs, not PIDs**.
- Apple's sample IO proc is Objective-C++ "because Swift doesn't have the
  real-time safety required." This project is Swift only, with no bridging
  header. The spike accepts a short copy and one allocation per callback on
  the IO thread (section 5.4), and counts overloads. Step 19 may move to a
  preallocated ring buffer.
- `AudioDeviceCreateIOProcIDWithBlock(&procID, device, queue, block)`: with a
  `nil` queue the block runs directly on the IO thread. With a queue, "all
  IOBlocks are dispatched synchronously," so a queue does not take the work
  off the real-time path. Use `nil`.
- `AudioConvertHostTimeToNanos(UInt64) -> UInt64` exists (macOS 10.0+).
- The aggregate composition keys used below are all documented constants:
  `kAudioAggregateDeviceNameKey`, `...UIDKey`, `...IsPrivateKey`,
  `...TapAutoStartKey`, `...MainSubDeviceKey`, `...SubDeviceListKey`,
  `...TapListKey`, `kAudioSubDeviceUIDKey`,
  `kAudioSubDeviceDriftCompensationKey`, `kAudioSubTapUIDKey` and
  `kAudioSubTapDriftCompensationKey`. Their pages carry declarations only, no
  prose.

### 2.2 Chromium's shipping tap code (read from chromium.googlesource.com, `media/audio/mac/catap_audio_input_stream.mm`)

This is the most reliable public reference for a production tap. What we take
from it:

- Tap: `initStereoGlobalTapButExcludeProcesses:` with the process objects
  whose `kAudioProcessPropertyPID` equals `getpid()`. They find these by
  walking `kAudioHardwarePropertyProcessObjectList`. Then `setPrivate:YES`,
  and a tap UID of `description.UUID.UUIDString`.
- Aggregate: `{name, uid: UUID, TapList: [{SubTapUID, SubTapDriftCompensation:
  YES}], TapAutoStart: NO, IsPrivate: YES}`, with no sub-devices. They then
  set the aggregate's nominal sample rate and buffer size.
- **The permission prompt blocks.** "If this is the first time we're calling
  AudioDeviceCreateIOProcID(), this will trigger the macOS permission dialog.
  If the user doesn't respond to the dialog, this call will time out in 60
  seconds. When this happens all interactions with CoreAudio will fail until
  the audio process is restarted." So capture setup never runs on the main
  thread and never runs in tests.
- **Permission probe.** After the IO proc is created, they get
  `kAudioTapPropertyDescription` and set it back. A failure means the
  system-audio permission is missing. Without the permission a tap delivers
  silence, not an error.
- On macOS 14, taps did not handle sample-rate mismatches. That is fixed in
  15 and later, which does not matter for macOS 26.

### 2.3 Entitlements and usage strings (developer.apple.com)

- "Configuring the macOS App Sandbox" (Xcode docs): **Hardware > Audio Input
  maps to `com.apple.security.device.microphone`.** The App Sandbox topic page
  lists `com.apple.security.device.microphone` under Hardware. The page for
  `com.apple.security.device.audio-input` says to "enable the Hardened Runtime
  capability ... under Resource Access, select Audio Input". Apple's own
  sandboxed tap sample still uses `audio-input`. Plan: **add
  `com.apple.security.device.microphone` and keep `audio-input`**, so the
  mic works whichever key the sandbox checks. Both need no provisioning
  profile, so CI's ad-hoc signed Release build still signs.
- No entitlement exists or is needed for taps (Apple's sample) or for
  ScreenCaptureKit.
- `NSMicrophoneUsageDescription` is required on macOS 10.14+ for mic access.
  `NSAudioCaptureUsageDescription` is required for taps. Step 10 found that
  Xcode documents `INFOPLIST_KEY_NSMicrophoneUsageDescription` but not
  `INFOPLIST_KEY_NSAudioCaptureUsageDescription`. Both go into the tracked
  partial `apps/macOS/Support/Info.plist`, which step 10 proved is merged.

### 2.4 Known problems reported on Apple's forums

- Thread 825780 (macOS 26.5 beta, **MacBook Air M2**, the operator's
  hardware class): after several minutes a tap sometimes delivers all-zero
  buffers while audio is audible. Only a full teardown and rebuild of the tap
  and the aggregate recovered it. Nobody has answered. **So G3 includes a
  15-minute run**, and the capture tracks runs of exact zeros on the far
  channel (section 5.6).
- Thread 798941: `kAudioAggregateDevicePropertyTapList` belongs to the
  aggregate device. Apple's article snippet reads it from the tap ID, which is
  wrong. Dead end avoided: this plan sets taps and sub-devices only through
  the creation dictionary and never edits the lists afterwards.
- I found no public confirmation that one aggregate can hold a real input
  sub-device and a tap together. That is why the spike builds both clockings
  (section 1).

### 2.5 ScreenCaptureKit (the fallback, not built here)

`SCStreamConfiguration.capturesAudio` (macOS 13), `excludesCurrentProcessAudio`
(13), `captureMicrophone` and `microphoneCaptureDeviceID` (15), and
`SCStreamOutputType.microphone` (15) are all documented. One stream can
deliver system audio and the mic, both as `CMSampleBuffer`s timed on the host
clock. It needs no entitlement, but it does need the Screen Recording privacy
permission, a heavier request than "system audio only". It also needs a
display in its content filter. It is the fallback if taps fail in the sandbox
(section 5.9).

### 2.6 Writing FLAC

- `kAudioFormatFLAC` (macOS 10.13+) "uses flags to indicate the bit depth of
  the source material". The flag constants are `kAppleLosslessFormatFlag_*`,
  for example `kAppleLosslessFormatFlag_16BitSourceData`. `kAudioFileFLACType`
  exists.
- `AVAudioFile(forWriting:settings:...)` infers the file type from the
  extension and refers to `AVAudioRecorder.settings` for the keys. No
  documented FLAC example was found, and a forum thread reports FLAC settings
  that "stopped working". **Dead end avoided:** use
  `ExtAudioFileCreateWithURL(url, kAudioFileFLACType, &flacASBD, nil,
  kAudioFileFlags_EraseFile, &file)` with an explicit ASBD (section 4.3).
  Then set `kExtAudioFileProperty_ClientDataFormat` to Float32 mono **at the
  device rate**, so ExtAudioFile does the 48 kHz to 16 kHz conversion itself.
  The Mac test target proves it in CI (section 6.2). There is no separate
  `AVAudioConverter`.
- Reading back uses `AVAudioFile(forReading:commonFormat:.pcmFormatFloat32,
  interleaved:false)`.

### 2.7 Swift 6.0 on Linux

I compiled and ran a scratch package (tools 6.0, Swift 6 mode, Swift 6.0.3) to
confirm that what the EarshotCore pieces need is there. `log10` on `Float`
and `Double` is available through Foundation, `.rounded()` and
`.rounded(.toNearestOrEven)` behave as expected, and slicing
`withUnsafeBufferPointer` works. Nothing else in the Core part goes beyond
what EarshotCore already uses.

### 2.8 The CLI reference

`bin/earshot` records the two channels as two independent `ffmpeg` processes
with no alignment at all. The project accepted "tens of ms" of drift. Bleed
removal (`harmonize_channels` in `python/transcribe.py`,
`tests/fixtures/harmonize.json`) matches near and far segments by **50%
time overlap** of segments that last seconds. So the alignment tolerance in
section 5.7 (offsets from -50 to +150 ms, no more than 40 ms drift) is far
inside what the merge needs.

### 2.9 What could not be checked here

Nothing that needs macOS could run in this sandbox: the Core Audio calls, the
aggregate layout (whether mic buffers come before tap buffers), the permission
prompts, whether a mic sub-device and a tap can share one aggregate, FLAC
encoding, and the SwiftUI screen. Those are planned from Apple's
documentation, Apple's sample and Chromium. CI's macOS job compiles them and
runs the FLAC and analysis tests. G3 answers the rest.

## 3. Files

Create (EarshotCore, Foundation only, flat in `Sources/EarshotCore/`):

| Path | Purpose |
|---|---|
| `CaptureLayout.swift` | `CaptureMode`, `CaptureClocking`, `CaptureSource`, `CaptureTrack`, `CaptureLayout` (4.1). |
| `AudioLevel.swift` | `AudioLevel`, `LevelAccumulator`, `SilenceRunTracker` (4.1). |
| `CaptureStream.swift` | `Downmix`, `CaptureTimeline`, `StartAlignment`, `LeadingAdjustment` (4.1). |
| `AlignmentProbe.swift` | Onset detection, `AlignmentReport`, `ExclusionCheck` (4.1). |
| `CaptureSpikeReport.swift` | The report, its checks and its text (4.1). |

Create (EarshotCore tests, `Tests/EarshotCoreTests/`):

| Path | Purpose |
|---|---|
| `Support/SyntheticAudio.swift` | Sine, ping bursts, seeded noise, delay (6.1). |
| `CaptureLayoutTests.swift`, `AudioLevelTests.swift`, `CaptureStreamTests.swift`, `AlignmentProbeTests.swift`, `CaptureSpikeReportTests.swift` | Section 6.1. |

Create (Mac app, `apps/macOS/App/`):

| Path | Purpose |
|---|---|
| `Capture/CoreAudioHAL.swift` | Thin property helpers: default devices, UID, name, rate, input streams, own process objects (4.2). |
| `Capture/SystemAudioTap.swift` | Tap and aggregate lifecycle for both clockings, permission probe (4.2). |
| `Capture/DeviceIO.swift` | One IO proc on one device, plus an overload counter (4.2). |
| `Capture/ChannelFileWriter.swift` | ExtAudioFile FLAC writer (4.3). |
| `Capture/AudioCapture.swift` | The capture component (4.2). |
| `Capture/AudioFileReader.swift` | Reads a FLAC back into mono Float samples (4.3). |
| `Capture/CaptureAnalysis.swift` | Reads files back and builds the Core report (4.3). |
| `CaptureSpike/TestTonePlayer.swift` | AVAudioEngine sine for the exclusion check (4.4). |
| `CaptureSpike/CaptureSpikeModel.swift` | `@MainActor @Observable` state for the window (4.4). |
| `CaptureSpike/CaptureSpikeView.swift` | The debug window (4.4). |

Create (Mac tests, `apps/macOS/Tests/`):

| Path | Purpose |
|---|---|
| `ChannelFileWriterTests.swift` | FLAC 16 kHz mono round trip, resampling (6.2). |
| `CaptureAnalysisTests.swift` | Synthetic aligned and misaligned calls through write, read and analysis (6.2). |
| `CaptureInfoPlistTests.swift` | Usage strings are in the built bundle (6.2). |
| `SyntheticSignal.swift` | Test-only sine and ping generators (the Mac tests may not import EarshotCore). |

Change:

| Path | Change |
|---|---|
| `apps/macOS/App/EarshotMacApp.swift` | Add the `Capture Spike` window and a `Debug` menu command that opens it (4.4). |
| `apps/macOS/Support/Info.plist` | Add `NSMicrophoneUsageDescription` and `NSAudioCaptureUsageDescription` (4.5). |
| `apps/macOS/Support/EarshotMac.entitlements` | Add `com.apple.security.device.microphone` (4.5). |
| `apps/ci/apple_config.py` | Add `com.apple.security.device.microphone` to `ALLOWED_ENTITLEMENTS["macOS"]`. Nothing else. |
| `apps/LIVE-CHECKLIST.md` | Add the section in 7.3, verbatim. |
| `apps/DESIGN.md` | Section 8 bullet (already made by this plan). |

Do not change: `apps/project.yml` (the new folders under `macOS/App` and
`macOS/Tests` are picked up because the targets list folders), `apps/ci/ci.yml`,
`apps/ci/check-apple.sh`, `apps/ci/test_apple_config.py` (its fixture builds
the Mac entitlements from the allowlist, so it follows), `.github/`, `bin/`,
`python/`, `tests/`, `etc/`, `install.sh`, the iOS app, `apps/Shared`.

## 4. Interfaces

### 4.1 EarshotCore

All types are `public`, `Sendable`, and value types unless stated. Doc
comments state the rules in section 5.

```swift
// CaptureLayout.swift
public enum CaptureMode: String, Sendable, CaseIterable {
    case call
    case inPerson = "in-person"
    public var meetingMode: MeetingMode { get }        // .call / .inPerson
}
public enum CaptureClocking: String, Sendable, CaseIterable {
    case combined, separate
}
public enum CaptureSource: String, Sendable { case microphone, systemAudio }
public struct CaptureTrack: Sendable, Equatable {
    public let channel: MeetingChannel
    public let source: CaptureSource
    public var fileName: String { get }                // "<channel.audioBaseName>.flac"
}
public enum CaptureLayout {
    public static let sampleRate = 16_000
    public static let fileExtension = "flac"
    /// call: [near/microphone, far/systemAudio]; in-person: [far/microphone].
    public static func tracks(for mode: CaptureMode) -> [CaptureTrack]
}
```

```swift
// AudioLevel.swift
public struct AudioLevel: Sendable, Equatable {
    public static let floorDB: Double = -100
    public var rmsDB: Double
    public var peakDB: Double
    public init(rmsDB: Double, peakDB: Double)
    public static let silent: AudioLevel               // floor, floor
    /// 20*log10(amplitude), clamped below at floorDB; 0 or non-finite -> floorDB.
    public static func dB(amplitude: Double) -> Double
    /// RMS and peak over `samples`; non-finite samples count as 0; empty -> silent.
    public static func measure(_ samples: [Float]) -> AudioLevel
    /// Position of `dB` on a meter spanning `rangeDB`...0 dB, clamped to 0...1.
    public static func meterFraction(_ dB: Double, rangeDB: Double = -60) -> Double
}
public struct LevelAccumulator: Sendable {
    public init()
    public mutating func add(_ samples: [Float])
    /// Level over everything added since the last take (silent if nothing), then resets.
    public mutating func take() -> AudioLevel
}
public struct SilenceRunTracker: Sendable {
    public init(sampleRate: Double, reportRunsLongerThan seconds: Double = 2)
    public mutating func add(_ samples: [Float])
    public var longestRunSeconds: Double { get }       // longest run of samples exactly 0.0
    public var longRunCount: Int { get }               // completed or current runs > threshold
}
```

```swift
// CaptureStream.swift
public enum Downmix {
    /// Mean of each frame's channels. 1 channel -> input unchanged; a trailing partial
    /// frame is dropped; channelCount < 1 -> [].
    public static func mono(interleaved: [Float], channelCount: Int) -> [Float]
    /// Element-wise mean of mono signals, length = shortest; [] -> [].
    public static func average(_ signals: [[Float]]) -> [Float]
}
public struct CaptureTimeline: Sendable {
    public struct Placement: Sendable, Equatable {
        public let zerosBefore: Int
        public let dropFromStart: Int
    }
    public init(maxFillFrames: Int)
    public mutating func place(sampleTime: Double, frameCount: Int) -> Placement
    public private(set) var gapCount: Int
    public private(set) var filledFrames: Int
    public private(set) var droppedFrames: Int
    public private(set) var discontinuityCount: Int
}
public enum StartAlignment {
    /// round((firstSampleNanos - referenceNanos) / 1e9 * sampleRate), signed:
    /// positive = zeros to put before, negative = frames to drop.
    public static func leadingFrames(firstSampleNanos: UInt64, referenceNanos: UInt64,
                                     sampleRate: Double) -> Int
}
public struct LeadingAdjustment: Sendable {
    public init(frames: Int)                           // signed, as leadingFrames returns
    /// First call with frames > 0 prepends that many zeros; frames < 0 drops that many
    /// samples across as many calls as it takes; afterwards passes through.
    public mutating func apply(_ samples: [Float]) -> [Float]
}
```

```swift
// AlignmentProbe.swift
public struct AlignmentTolerance: Sendable, Equatable {
    public var minOffsetMs: Double = -50
    public var maxOffsetMs: Double = 150
    public var maxSpreadMs: Double = 40
    public var maxDurationDifferenceSeconds: Double = 0.1
    public var minPairs: Int = 3
    public static let standard = AlignmentTolerance()
}
public struct OnsetPair: Sendable, Equatable {
    public let farSeconds: Double
    public let nearSeconds: Double
    public var offsetMs: Double { get }                // (near - far) * 1000
}
public struct AlignmentReport: Sendable, Equatable {
    public let farOnsets: [Double]                     // seconds
    public let nearOnsets: [Double]
    public let pairs: [OnsetPair]
    public let unpairedFar: Int
    public let nearDurationSeconds: Double
    public let farDurationSeconds: Double
    public let spreadMs: Double?                       // max - min offset, nil when no pairs
    public let problems: [String]
    public var passed: Bool { get }                    // problems.isEmpty
}
public enum AlignmentProbe {
    public static let windowSeconds = 0.010
    public static let quietLeadSeconds = 0.300
    public static let refractorySeconds = 1.0
    public static let pairWindow: ClosedRange<Double> = -0.1...0.3   // near - far, seconds
    /// Onset sample indexes, ascending.
    public static func onsets(in samples: [Float], sampleRate: Int) -> [Int]
    public static func measure(near: [Float], far: [Float], sampleRate: Int,
                               tolerance: AlignmentTolerance = .standard) -> AlignmentReport
}
public struct ExclusionReport: Sendable, Equatable {
    public let testedSeconds: Double
    public let farRmsDB: Double
    public let nearRmsDB: Double?
    public let problems: [String]
    public var passed: Bool { get }
}
public enum ExclusionCheck {
    public static let maxFarRmsDB: Double = -50
    public static let trimSeconds = 0.2
    public static let minTestedSeconds = 1.0
    public static func measure(far: [Float], near: [Float]?, sampleRate: Int,
                               toneIntervals: [ClosedRange<Double>]) -> ExclusionReport
}
```

```swift
// CaptureSpikeReport.swift
public struct CaptureSpikeReport: Sendable, Equatable {
    public struct FileSummary: Sendable, Equatable {
        public var fileName: String
        public var sampleRate: Double
        public var channelCount: Int
        public var formatName: String                  // "flac", or a 4-char code otherwise
        public var frames: Int
        public var level: AudioLevel                   // over the whole file
        public var durationSeconds: Double { get }     // frames / sampleRate (0 if rate is 0)
    }
    public struct Line: Sendable, Equatable { public var key: String; public var value: String }

    public var mode: CaptureMode
    public var clocking: CaptureClocking?              // nil for in-person
    public var header: [Line]                          // app version, macOS version, devices
    public var files: [FileSummary]
    public var missingFiles: [String]
    public var alignment: AlignmentReport?             // calls only
    public var exclusion: ExclusionReport?             // when a tone was played
    public var diagnostics: [Line]

    public static let minFilePeakDB: Double = -40
    public var problems: [String] { get }              // section 5.8
    public var passed: Bool { get }
    public func render() -> String                     // section 5.8
}
```

### 4.2 Mac capture (app layer, module `EarshotMac`)

```swift
// AudioCapture.swift
final class AudioCapture: @unchecked Sendable {
    struct Configuration: Sendable {
        var mode: CaptureMode
        var clocking: CaptureClocking                  // ignored for .inPerson
    }
    struct Output: Sendable {
        let folder: URL
        let files: [MeetingChannel: URL]               // per CaptureLayout.tracks(for:)
        let referenceNanos: UInt64                     // host-time ns of "time 0" of the files
        let diagnostics: [CaptureSpikeReport.Line]
    }
    init(configuration: Configuration)
    /// Blocking: may wait up to ~60 s on a system permission prompt. Never call on the
    /// main thread. Writes into `folder`, which must exist.
    func start(writingTo folder: URL) throws
    /// Blocking: stops IO, flushes and closes the files, destroys the aggregate and tap.
    func stop() throws -> Output
    /// Thread-safe. Level per channel since the last call (LevelAccumulator.take()).
    func takeLevels() -> [MeetingChannel: AudioLevel]
    /// Thread-safe. Combined clocking only: level per aggregate input buffer index.
    func takeBufferLevels() -> [AudioLevel]
    /// Thread-safe. Host-time ns of time 0, nil before start.
    var referenceNanos: UInt64? { get }
}

enum AudioCaptureError: Error, Equatable, CustomStringConvertible {
    case alreadyRunning, notRunning
    case microphoneNotAuthorized
    case noDefaultInputDevice, noDefaultOutputDevice
    case tapCreationFailed(OSStatus)
    case aggregateCreationFailed(OSStatus)
    case systemAudioNotAuthorized                      // the permission probe failed
    case ioProcCreationFailed(OSStatus)
    case deviceStartFailed(OSStatus)
    case unsupportedStreamFormat(String)               // e.g. "buffer 1: 24-bit integer"
    case unexpectedBufferLayout(String)                // e.g. "mic 1 stream + tap 1 != 3 buffers"
    case fileCreationFailed(String, OSStatus)
    // description: one plain sentence for the debug screen, no em-dashes.
}
```

`CoreAudioHAL` is an `enum` of static helpers that wrap
`AudioObjectGetPropertyData` and `AudioObjectSetPropertyData`. Each returns a
Swift value or throws an `OSStatus`-carrying error:
`defaultInputDevice()`, `defaultOutputDevice()`, `deviceUID(_:)`,
`deviceName(_:)`, `nominalSampleRate(_:)`, `inputStreamFormats(_:) ->
[AudioStreamBasicDescription]` (kAudioDevicePropertyStreams in input scope,
then kAudioStreamPropertyVirtualFormat for each), `ownProcessObjects() ->
[AudioObjectID]` (walk `kAudioHardwarePropertyProcessObjectList`, keep the
objects whose `kAudioProcessPropertyPID == getpid()`), and
`hostNanosNow()` (`AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())`).
Read CFString properties through `Unmanaged<CFString>?` with
`takeRetainedValue()`.

`SystemAudioTap` (final class) owns one tap and one aggregate:

```swift
final class SystemAudioTap {
    enum Layout { case withMicrophone(uid: String), tapOnly }
    init(layout: Layout, excluding processObjects: [AudioObjectID]) throws
    let aggregateID: AudioObjectID
    let tapID: AudioObjectID
    /// get kAudioTapPropertyDescription, set it back; false = no system-audio permission.
    func probePermission() -> Bool
    func destroy()                 // aggregate first, then tap; idempotent
}
```

`DeviceIO` (final class) creates one IO proc block on one device. It
registers a `kAudioDeviceProcessorOverload` listener that counts overloads,
and starts and stops the device:

```swift
final class DeviceIO {
    typealias Handler = (_ input: UnsafePointer<AudioBufferList>, _ time: AudioTimeStamp) -> Void
    init(device: AudioObjectID, handler: @escaping Handler) throws   // creates the IO proc; may block on a prompt
    func start() throws
    func stop()                    // AudioDeviceStop, AudioDeviceDestroyIOProcID, remove listener; idempotent
    var overloadCount: Int { get } // thread-safe
}
```

### 4.3 Files

`ChannelFileWriter` (final class, not thread-safe; used only on the capture's
writer queue):

```swift
final class ChannelFileWriter {
    init(url: URL, inputSampleRate: Double) throws
    func append(_ samples: [Float]) throws        // mono, at inputSampleRate
    func finish() throws                          // ExtAudioFileDispose; idempotent
}
```

- File format: `AudioStreamBasicDescription(mSampleRate: 16000, mFormatID:
  kAudioFormatFLAC, mFormatFlags: kAppleLosslessFormatFlag_16BitSourceData,
  mBytesPerPacket: 0, mFramesPerPacket: 0, mBytesPerFrame: 0,
  mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)`. Complete it with
  `AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, ...)` before
  `ExtAudioFileCreateWithURL(url, kAudioFileFLACType, &asbd, nil,
  AudioFileFlags.eraseFile.rawValue, &ref)`.
- Client format, set with `kExtAudioFileProperty_ClientDataFormat`: linear
  PCM, `kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked`, 32 bits, 1
  channel, `mSampleRate = inputSampleRate`, 4 bytes per frame and per packet,
  1 frame per packet.
- `append` wraps the samples in a one-buffer `AudioBufferList` and calls
  `ExtAudioFileWrite` (synchronous).
- If the CI test shows `ExtAudioFileCreateWithURL` rejecting the flag, retry
  with `mFormatFlags: 0`. Record which one worked in the PR description.

`AudioFileReader`:

```swift
enum AudioFileReader {
    struct Contents {
        let sampleRate: Double
        let channelCount: Int
        let formatName: String          // "flac" when mFormatID == kAudioFormatFLAC, else the 4-char code
        let samples: [Float]            // channel 0, at the file's rate
    }
    static func read(_ url: URL) throws -> Contents
}
```

`CaptureAnalysis`, the only place that builds a `CaptureSpikeReport` from
files. The Mac tests call it with plain types, because they cannot import
EarshotCore:

```swift
struct CaptureAnalysisResult {
    let passed: Bool
    let problems: [String]
    let offsetsMs: [Double]
    let reportText: String
}
enum CaptureAnalysis {
    static func analyze(folder: URL, isCall: Bool, clocking: String?,
                        toneIntervals: [ClosedRange<Double>],
                        header: [(String, String)],
                        diagnostics: [(String, String)]) throws -> CaptureAnalysisResult
}
```

It reads each expected track's file with `AudioFileReader`. A missing file
goes into `missingFiles`. It builds a `FileSummary` for each file (level from
`AudioLevel.measure`). For a call with both files present, it runs
`AlignmentProbe.measure` at `CaptureLayout.sampleRate`, using the near and
far samples. When `toneIntervals` is non-empty, it runs `ExclusionCheck`.
It returns `render()`, `problems`, and the pairs' offsets.

### 4.4 Debug window

- `EarshotMacApp` keeps its `Window("earshot", id: "library")`. It adds
  `Window("Capture Spike", id: "capture-spike") { CaptureSpikeView() }` and
  `.commands { CommandMenu("Debug") { OpenCaptureSpikeButton() } }`.
  `OpenCaptureSpikeButton` is a small `View` that uses
  `@Environment(\.openWindow)`, labelled "Capture Spike…" with the shortcut
  Option-Command-R. Nothing in capture runs at launch.
- `CaptureSpikeModel` (`@MainActor @Observable final class`) holds the
  `mode` (default `.call`), the `clocking` (default `.combined`), and `state`
  (`idle`, `starting`, `recording(since: Date)`, `stopping`,
  `finished(CaptureAnalysisResult, folder: URL)`, `failed(String)`). It also
  holds the near and far `AudioLevel`, the per-buffer levels (combined only),
  the device names (default input and output, read on appear), the mic
  permission (from `AVCaptureDevice.authorizationStatus(for: .audio)`), the
  tone state, and `toneIntervals`.
- **Start:** request mic access (`AVCaptureDevice.requestAccess(for:
  .audio)`) if it is not determined, and fail with a plain message if it is
  denied. Create the folder with
  `MeetingFolder.create(in: <Application Support>/CaptureSpike, startedAt:
  Date(), title: "spike", timeZone: .current)`. `<Application Support>` is
  `FileManager.default.urls(for: .applicationSupportDirectory, in:
  .userDomainMask)[0]`, which is inside the app container because the app is
  sandboxed. Set `state = .starting` and show "Starting. macOS may ask for
  permission; answer within a minute." Run `capture.start` on a detached task.
  While recording, poll `takeLevels()` and `takeBufferLevels()` about 10
  times a second from a `.task` loop.
- **Stop:** run `capture.stop()` on a detached task, then `CaptureAnalysis`
  (also off the main actor), then set `finished`.
- **Test tone toggle** (enabled while recording): on toggle on, record
  `t0 = (hostNanosNow() - referenceNanos) / 1e9`. On toggle off, append
  `t0...t1`. Stop also closes an open interval.
- **View**, top to bottom:
  - pickers for Mode and Clocking (Clocking hidden for in-person, both
    disabled unless idle or finished or failed);
  - device names and mic permission;
  - Start and Stop buttons and the elapsed time;
  - two meters labelled "Near (mic)" and "Far (system audio)", or one meter
    "Far (room mic)" for in-person. Each is a bar from
    `AudioLevel.meterFraction` plus the RMS in dBFS;
  - in combined mode, a small "Aggregate buffers" list: "#0 −23 dBFS",
    "#1 −80 dBFS";
  - the "Play test tone" toggle;
  - after Stop, the report in a scrollable monospaced `Text` with
    `.textSelection(.enabled)`, a large PASS or FAIL label, and the buttons
    "Copy report" (`NSPasteboard.general`) and "Show in Finder"
    (`NSWorkspace.shared.activateFileViewerSelecting([folder])`).
  - Errors appear as their `description` text.
- `TestTonePlayer` (final class): an `AVAudioEngine` with an
  `AVAudioSourceNode` connected to the main mixer. The node renders a 440 Hz
  sine at amplitude 0.25 (-12 dBFS) when on and zeros when off. The flag is
  an atomic or locked Bool read in the render block. `prepare()` starts the
  engine (outputting zeros). The model calls it when the window appears, so
  the app's process object exists before any tap is made (section 5.3).
  `stop()` runs when the window disappears.

### 4.5 Plists

`apps/macOS/Support/Info.plist` becomes these three keys:

```
ITSAppUsesNonExemptEncryption  false
NSMicrophoneUsageDescription   "earshot records your microphone so what you say in a meeting can be transcribed."
NSAudioCaptureUsageDescription "earshot records the call audio playing on this Mac so the other side of a meeting can be transcribed."
```

`apps/macOS/Support/EarshotMac.entitlements`: the four existing keys plus
`com.apple.security.device.microphone`, all `<true/>`.

## 5. Behaviour and edge cases

### 5.1 Tracks

`CaptureLayout.tracks(for:)` is the single source of which files a recording
makes. A call makes `near_me.flac` (mic) and `far_remote.flac` (system audio).
An in-person recording makes only `far_remote.flac`, from the mic, as the CLI
does (in-person far is "the whole room"). Order: near first, then far.

### 5.2 Setup order (AudioCapture.start)

1. Fail `alreadyRunning` if started. Read the default input device and its
   UID (`noDefaultInputDevice` if missing). Read the default output device
   and its name for diagnostics only.
2. **In-person:** create a `DeviceIO` on the mic device, then go to step 6.
3. **Call:** `ownProcessObjects()`. Build
   `CATapDescription(monoGlobalTapButExcludeProcesses: own)` and set
   `isPrivate = true`, `muteBehavior = .unmuted` and `name = "earshot"`.
   `AudioHardwareCreateProcessTap`. The tap UID is the
   `kAudioTapPropertyUID` value, or `description.uuid.uuidString` if that
   read fails.
4. Aggregate composition, as a `[String: Any]` bridged to `CFDictionary`:
   - always: `NameKey: "earshot capture"`, `UIDKey: UUID().uuidString`,
     `IsPrivateKey: true`, `TapAutoStartKey: false`,
     `TapListKey: [[SubTapUIDKey: tapUID, SubTapDriftCompensationKey: true]]`;
   - combined adds `MainSubDeviceKey: micUID` and
     `SubDeviceListKey: [[SubDeviceUIDKey: micUID, SubDeviceDriftCompensationKey: false]]`.
5. Create the `DeviceIO` on the aggregate. In separate clocking, also create
   one on the mic device. This is where the system prompt may appear and
   block. Then `probePermission()`: false means tear down and throw
   `systemAudioNotAuthorized`.
6. Read the input stream formats of each device that has a `DeviceIO`. Every
   stream must be linear PCM, float, 32-bit. Anything else is
   `unsupportedStreamFormat`. **Combined:** the mic's input stream count `m`
   comes from the mic device. The aggregate must have `m + 1` input streams,
   or the result is `unexpectedBufferLayout`. Buffers `0..<m` are near and
   buffer `m` is far (section 5.5). Each `DeviceIO`'s writer rate is that
   device's `nominalSampleRate`.
7. Create one `ChannelFileWriter` per track, at its source's device rate.
8. `referenceNanos = hostNanosNow()`, then start the device(s). In
   separate clocking, start the tap aggregate first, then the mic.
9. On any failure after step 3, undo in reverse (stop IO, finish and delete
   the partial files, destroy the aggregate, then the tap) before throwing.

### 5.3 Excluding the app's own audio

The tap excludes the process objects whose PID is the app's. A process object
exists only once the process has used the HAL. `TestTonePlayer.prepare()`
starts an output engine when the debug window opens, so the object exists
before Start. The diagnostics record `excluded process objects: N`. If N is 0,
the spike still records, and the exclusion check (5.7) shows whether the tone
leaked. Step 19 must keep the app registered (or use the macOS 26
`bundleIDs` exclusion, which G3 does not test) before making a tap.

### 5.4 The IO callback

The callback runs on the HAL IO thread (`nil` queue). It copies each input
buffer's Float32 samples into a `[Float]` (`mDataByteSize / 4` values,
`mNumberChannels` interleaved). It takes `mSampleTime` and `mHostTime` from
the input timestamp. It zeroes any output buffers, then dispatches one
`async` block to the capture's serial writer queue. It never locks, logs,
writes files or touches UI. All other state (timelines, accumulators,
writers, trackers) lives on the writer queue. Levels are published under an
`OSAllocatedUnfairLock`, which `takeLevels()` also takes. Logging (`os.Logger`)
carries counts, statuses and device names only, never samples.

### 5.5 Writer queue, per callback

- **Timeline.** One `CaptureTimeline` per `DeviceIO` (one in combined), with
  `maxFillFrames = 5 * deviceRate`. `place(sampleTime:frameCount:)` gives
  `zerosBefore` and `dropFromStart`. The rules:
  - The first buffer sets the origin and gives (0, 0).
  - `diff = sampleTime - expected`, where expected is the previous
    `sampleTime + frameCount`.
  - A non-finite `diff`, or `|diff| < 1`, gives (0, 0).
  - `diff >= 1` gives `zeros = Int(diff.rounded())` and counts a gap. Above
    `maxFillFrames`, zeros become `maxFillFrames` and a discontinuity is also
    counted.
  - `diff <= -1` gives `drop = min(Int((-diff).rounded()), frameCount)`.
  - Expected becomes `sampleTime + frameCount` in every case.

  The same placement applies to every channel the callback carries, so
  combined channels stay frame-locked.
- **Mono.** For each channel, `Downmix.mono(interleaved:channelCount:)` per
  buffer, then `Downmix.average` over that channel's buffers.
- **Separate clocking only:** each channel has a `LeadingAdjustment` made on
  its first buffer from `StartAlignment.leadingFrames(firstSampleNanos:
  AudioConvertHostTimeToNanos(mHostTime), referenceNanos:, sampleRate:)`.
  Both channels are thereby placed on the same time 0. Clock drift between the
  two devices is not corrected. G3 measures it.
- **Then:** feed the channel's `LevelAccumulator`, feed the far channel's
  `SilenceRunTracker` (calls only), and `append` to the writer. In combined
  mode, also keep one `LevelAccumulator` per aggregate buffer for the "buffers"
  display.
- A writer error is kept: the first one is reported by `stop()` in the
  diagnostics as `write error`. Later buffers for that channel are dropped.

### 5.6 Stop and diagnostics

`stop()` stops the device(s) (separate: mic first, then the aggregate) and
destroys the IO procs. It drains the writer queue (`sync {}`), finishes the
writers, then destroys the aggregate and the tap. Throws `notRunning` if not
started. `Output.diagnostics` is, in this order: `clocking`, `mic`, `output
device`, `device rate near`, `device rate far`, `aggregate input buffers`
(channel counts, e.g. `1, 1`), `excluded process objects`, `overloads`,
`gaps filled`, `frames filled`, `frames dropped`, `discontinuities`, `far
longest exact-zero run s`, `far exact-zero runs over 2 s`, `start lead near
ms`, `start lead far ms` (separate only), `write error` (when present).

### 5.7 Alignment and exclusion verdicts

- **Onsets** (`AlignmentProbe.onsets`). Windows are 10 ms, non-overlapping
  (`w = sampleRate / 100` samples). Each window's dB is
  `10*log10(mean square)`, floored at -100.
  - `floor` is the 10th percentile of the window dBs (sorted ascending, index
    `count / 10`). `threshold = max(floor + 20, -50)`.
  - Window `i` is an onset when `dB[i] >= threshold`, every one of the
    previous 30 windows that exist is `< threshold` (see Orchestrator additions), and `i` is at least
    100 windows after the previous onset.
  - The onset sample is the first `n` in `max(0, (i-1)w) ..< (i+1)w` with
    `|x[n]| >= 10^(threshold/20)`, or else `i*w`.
  - Fewer than 2 windows gives `[]`.
- **Pairing.** For each far onset `f` (seconds, ascending), the first unused
  near onset `n` with `n - f` in `pairWindow` (-0.1...0.3 s) pairs with it.
  Otherwise it counts as unpaired.
- **Problems**, in this order, each one plain sentence:
  - fewer than `minPairs` pairs: "found N pings on both channels, need at
    least 3";
  - each pair whose offset is outside `minOffsetMs...maxOffsetMs`;
  - `spreadMs > maxSpreadMs`;
  - `|nearDuration - farDuration| > maxDurationDifferenceSeconds`.
- **Why this tolerance.** The near channel hears a ping through the speakers
  and the mic, so it lags the tap by output latency, air and input latency
  (typically 10 to 60 ms). A constant lag is harmless. What matters is that it
  stays within about 150 ms and does not drift. Bleed removal matches segments
  by 50% overlap of segments that last seconds (2.8).
- **Exclusion.** Each tone interval is trimmed by 0.2 s at both ends and
  clamped to the far file's length. Empty intervals are dropped. If less than
  1.0 s remains, the problem is "the test tone was not played for at least 1
  s". Otherwise `farRmsDB` is the RMS over the far samples in the intervals,
  and it must be `< -50` ("far channel heard the app's own test tone at X
  dBFS"). `nearRmsDB` (same intervals) is for information only; with
  headphones the mic does not hear the tone.

### 5.8 The report

`problems` is, in order:
- each missing file ("near_me.flac is missing");
- for each file, a sample rate other than 16000, a channel count other than
  1, a format other than `flac`, and `level.peakDB < -40` ("far_remote.flac
  is silent (peak X dBFS)");
- for a call, `alignment == nil` ("alignment was not measured") or its
  problems;
- the exclusion problems when `exclusion` is present.

`render()` is plain text, one item per line. Numbers use
`String(format: "%.1f")`. There are no em-dashes and no sample data:

```
earshot capture spike
<header key>: <value>                (each header line)
mode: call
clocking: combined                   (omitted for in-person)
file near_me.flac: 16000 Hz, 1 ch, flac, 62.3 s, peak -12.0 dBFS, rms -38.2 dBFS
missing: <name>                      (each missing file)
alignment: 5 pings paired, 0 unpaired, offsets ms 23.1 24.0 23.6 23.9 24.2, spread 1.1 ms
exclusion: 4.6 s of test tone, far -100.0 dBFS, near -31.9 dBFS
<diagnostic key>: <value>            (each diagnostic line, prefixed "diag ")
RESULT: PASS                         (or RESULT: FAIL, then one "problem: ..." line each)
```

When `nearRmsDB` is nil, the exclusion line omits `near`. Without a spread,
the alignment line says `offsets ms none`. Header lines from the model:
`app` (`AppInfo.version()`), `macOS`
(`ProcessInfo.processInfo.operatingSystemVersionString`), `mic`, `output`.

### 5.9 If G3 fails

| G3 outcome | Next step |
|---|---|
| combined passes | Step 19 builds on combined. |
| combined fails (layout error, swapped channels, no mic in aggregate), separate passes | Step 19 builds on separate, adding drift handling if G3 showed spread over 10 ms in 15 minutes. |
| a tap is created but far is always silent, or the probe reports no permission even after allowing it in System Settings | Step 18a: a ScreenCaptureKit spike (2.5) with the same `AudioCapture` interface and debug window. |
| the long run shows far zero-runs while audio played | Step 19 adds a watchdog that rebuilds the tap and aggregate (2.4), and the checklist keeps the long run. |
| ScreenCaptureKit also fails sandboxed | **Operator decision.** (a) Ship the Mac app outside the sandbox with Developer ID and notarization instead of TestFlight (changes decision 6); or (b) keep BlackHole for system audio (changes decision 9). I would recommend (a). |

### 5.10 Things not to do

- No capture call in any test, and none at app launch. The permission prompt
  can block for 60 s and break Core Audio until relaunch (2.2).
- No Core Audio setup on the main actor.
- Do not edit an aggregate's tap or sub-device lists after creation (2.4).
- Do not import EarshotCore in Mac test files (step 10). Mac tests use only
  `CaptureAnalysis`, `ChannelFileWriter`, `AudioFileReader`, Foundation,
  AVFAudio and AudioToolbox.
- No network code, no analytics, no logs of audio content.
- Output stays in the app container. Nothing is written to the meetings
  folder (step 19).

## 6. Tests

Swift Testing everywhere. No sockets, no sleeps, no randomness without a
fixed seed.

### 6.1 EarshotCore (sandbox, `make check`)

`Support/SyntheticAudio.swift` provides:
- `sine(freq:amp:seconds:rate:)`;
- `pings(at: [Double], seconds:rate:amp:)`: 20 ms bursts of 2 kHz at `amp`,
  silence elsewhere;
- `noise(amp:count:seed:)`: an LCG with uniform values in `-amp...amp`;
- `delayed(_:by seconds:rate:)`: prepend zeros, keep the length;
- `mixed(_:_:)`.

| Criterion | Tests |
|---|---|
| Call records mic to `near_me.flac` and system audio to `far_remote.flac`; in-person mic to `far_remote.flac` only; 16 kHz | `CaptureLayoutTests`: `callTracksAreNearMicAndFarSystem`, `inPersonIsFarMicOnly`, `sampleRateIs16k`, `fileNamesUseMeetingChannelBaseNames`, `modeMapsToMeetingMode`, `rawValuesAreStable` |
| Debug screen levels are right | `AudioLevelTests`: `silenceIsFloor`, `fullScaleSineIsMinus3dB` (rms -3.01±0.05, peak 0±0.01), `halfScaleSineIsMinus9dB`, `nonFiniteSamplesCountAsZero`, `meterFractionClampsAndScales` (-100→0, -60→0, -30→0.5, 0→1, +3→1), `accumulatorAveragesSinceLastTakeAndResets`, `accumulatorKeepsMaxPeak`, `takeWithNothingAddedIsSilent` |
| Far zero-runs are counted (2.4) | `AudioLevelTests`: `silenceRunFindsLongestExactZeroRun`, `tinyNonZeroBreaksARun`, `runsLongerThanThresholdAreCounted`, `runSpanningCallsIsJoined` |
| Channels become mono | `CaptureStreamTests`: `downmixMonoIsUnchanged`, `downmixAveragesStereo`, `downmixDropsPartialFrame`, `downmixZeroChannelsIsEmpty`, `averageUsesShortestLength` |
| Sample alignment survives skipped IO cycles | `CaptureStreamTests`: `timelineFirstBufferNeedsNothing`, `timelineContiguousNeedsNothing`, `timelineSubFrameJitterIgnored`, `timelineGapIsZeroFilled`, `timelineOverlapDropsFromStart`, `timelineDropIsCappedAtFrameCount`, `timelineHugeGapIsCappedAsDiscontinuity`, `timelineNonFiniteTimeIsContiguous` |
| Separate clocking puts both channels on one time 0 | `CaptureStreamTests`: `leadingFramesPositiveAfterReference`, `leadingFramesNegativeBeforeReference`, `leadingFramesRounds`, `adjustmentPrependsZerosOnce`, `adjustmentDropsAcrossCalls`, `adjustmentZeroPassesThrough` |
| Sample-aligned within the tolerance the plan sets | `AlignmentProbeTests`: `onsetsFindEachPingWithin1ms`, `sustainedToneIsOneOnset`, `onsetsFoundOverNoiseFloor` (noise -50 dB, pings -10 dB), `refractorySuppressesDoubles`, `tooShortSignalHasNoOnsets`, `constantLagPasses` (30 ms → offsets 30±1, passed), `lagOutOfRangeFails` (200 ms), `negativeLagBeyondLimitFails` (-80 ms), `driftFails` (0 to 60 ms across 5 pings), `tooFewPingsFails`, `durationMismatchFails`, `nearOutsidePairWindowIsUnpaired` |
| Excluding the app's own output is checked | `AlignmentProbeTests`: `exclusionPassesWhenFarSilentDuringTone`, `exclusionFailsWhenToneOnFar`, `exclusionNeedsOneSecond`, `exclusionTrimsAndClampsIntervals`, `exclusionNearIsInformationOnly` |
| The report tells pass or fail plainly | `CaptureSpikeReportTests`: `passingCallRendersResultPass` (checks every line kind in order), `wrongRateChannelsOrFormatFail`, `silentFileFails`, `missingNearFailsACall`, `inPersonNeedsOnlyFar`, `callWithoutAlignmentFails`, `exclusionProblemsAreIncluded`, `renderHasNoEmDash` |

Existing `SourceImportsTests` and `TokenSecrecyTests` keep covering the new
files (Foundation only, no token).

### 6.2 Mac test target (CI `apple` job)

| Criterion | Tests |
|---|---|
| Both files are 16 kHz mono FLAC | `ChannelFileWriterTests.writesFLAC16kMono`: 1 s of a 1 kHz sine at 48 kHz, amplitude 0.5, appended in 480-frame chunks. Read back: rate 16000, 1 channel, `formatName == "flac"`, frames 16000±64. |
| Resampling keeps the signal | `ChannelFileWriterTests.resamplesWithoutDistortion`: the middle 0.5 s has RMS within 0.5 dB of -9.03 dBFS and 1000±10 zero crossings. |
| Read-back analysis detects alignment | `CaptureAnalysisTests.alignedCallPasses` writes near and far at 48 kHz with five pings 2 s apart, near delayed 40 ms, through `ChannelFileWriter`. `analyze(isCall: true)`: passed, five offsets each 40±2 ms. `CaptureAnalysisTests.misalignedCallFails` (near 250 ms late): not passed, and a problem names the offset. `CaptureAnalysisTests.inPersonNeedsOnlyFar`. `CaptureAnalysisTests.missingFileIsReported`. |
| Usage strings for the chosen API | `CaptureInfoPlistTests.microphoneUsageDescriptionIsSet`, `CaptureInfoPlistTests.audioCaptureUsageDescriptionIsSet`: non-empty `String`s in `Bundle.main`, without "—". |
| The app builds sandboxed with the entitlements it needs | Existing CI step: the ad-hoc signed Release build's entitlements equal the tracked file (now five keys) and include the sandbox. |

Existing tests stay unchanged and green, including `test_apple_config.py`'s
`test_repository_tree_passes`, which checks the real tree against the
extended allowlist.

### 6.3 Device-only criteria (G3, the operator)

Recording system audio and the mic sandboxed, excluding the app's own output,
real alignment, the permission prompts, the long-run zero buffers, and
whether combined clocking works. These are in section 7.3.

## 7. Verification

### 7.1 In the sandbox

```
make check
swift test --package-path apps/EarshotCore --filter 'CaptureLayoutTests|AudioLevelTests|CaptureStreamTests|AlignmentProbeTests|CaptureSpikeReportTests'
python3 -I apps/ci/apple_config.py --check
python3 -I -c "import plistlib;d=plistlib.load(open('apps/macOS/Support/EarshotMac.entitlements','rb'));print(sorted(d))"
python3 -I -c "import plistlib;print(plistlib.load(open('apps/macOS/Support/Info.plist','rb')))"
grep -rn "import " apps/EarshotCore/Sources/EarshotCore/{CaptureLayout,AudioLevel,CaptureStream,AlignmentProbe,CaptureSpikeReport}.swift
grep -rn "EarshotCore" apps/macOS/Tests
grep -rn "URLSession\|http" apps/macOS/App
grep -rn "—" apps/macOS apps/EarshotCore/Sources apps/LIVE-CHECKLIST.md
```

Expected: `make check` passes. The entitlements are exactly the five keys.
The Info.plist has the three keys. Core files import only Foundation. Mac
tests do not import EarshotCore. There is no network code under
`apps/macOS/App`, and no em-dash in new prose.

The verifier also reads `AudioCapture.swift` and checks it against sections
5.2 to 5.6. In particular: no capture at launch, no Core Audio setup on the
main actor, teardown in reverse on every failure path, nothing in the IO
callback beyond copy and dispatch, and no log line with sample data.

### 7.2 CI's macOS job (`make check-apple`, unchanged script)

It proves that both apps compile with the new code in Swift 6 mode. It runs
the Mac tests in 6.2, so FLAC writing, resampling and the analysis work on
macOS 26. It proves that the Release build signs ad hoc with the five
entitlements and the sandbox, and that the privacy manifests are still
bundled. It does not prove any capture.

### 7.3 Operator: G3 section for `apps/LIVE-CHECKLIST.md` (add verbatim, as a new section after step 10's)

```markdown
## Step 18: Mac capture spike (gate G3)

One sitting of about 30 minutes, on your Mac with macOS 26, using the
built-in speakers (not headphones) in a quiet room. Each item is an action
and the expected result.

Setup
- [ ] Do the step 10 setup if you have not (`apps/local.xcconfig`), then run
      `make apple-project`, open `apps/Earshot.xcodeproj`, pick the
      EarshotMac scheme and My Mac, and press Cmd-R. → The earshot window
      opens.
- [ ] Choose Debug > Capture Spike (Option-Command-R). → A "Capture Spike"
      window shows your mic and output device.

Call, combined
- [ ] Mode Call, Clocking Combined, press Start. Allow the microphone prompt,
      then the system audio recording prompt (answer within a minute). → The
      state reads Recording and the time counts up.
- [ ] Play a video with speech in Safari for 20 seconds. → The Far meter
      moves with the video.
- [ ] Pause the video and talk for 10 seconds. → The Near meter moves and
      Far stays at the bottom.
- [ ] Switch on Play test tone for 5 seconds, then off. → You hear a tone;
      Far stays at the bottom.
- [ ] Stay quiet and run in Terminal:
      `for i in 1 2 3 4 5; do afplay /System/Library/Sounds/Ping.aiff; sleep 3; done`
      (if that file is missing, use any file from `ls /System/Library/Sounds`).
      → Both meters jump at each ping.
- [ ] Press Stop. → The window shows RESULT: PASS.
- [ ] Press Show in Finder, then in Terminal in that folder run
      `afinfo near_me.flac far_remote.flac`, `afplay near_me.flac` and
      `afplay far_remote.flac`. → Both are "flac", 1 ch, 16000 Hz. Near
      has your voice. Far has the video and the pings, but not your voice and
      not the test tone.

Call, separate
- [ ] Repeat the Call items with Clocking Separate. → RESULT: PASS.

In-person
- [ ] Mode In-person, Start, talk for 20 seconds, Stop. → RESULT: PASS, and
      the folder holds only `far_remote.flac`, with your voice.

Long run
- [ ] Mode Call with the clocking that passed (Combined if both did). Start,
      play 15 minutes of a podcast or video, pause it, run the ping loop
      again, Stop. → RESULT: PASS, and "diag far exact-zero runs over 2 s"
      is 0.

Optional, for step 19
- [ ] Start a call recording, play audio for 30 seconds, then force-quit the
      app (Option-Command-Esc). Run `afinfo` on both files in the newest
      folder under Show in Finder's parent. → Note whether they read.

Passing G3: the in-person items pass, the long run passes, and the Call
items pass for at least one clocking.

Report back, pass or fail: press Copy report after each run and paste every
report into your reply. Replace any personal name in a device name with
"Alex". Say which item failed and what you saw, with a screenshot of any
macOS prompt or error. Also give the System Settings > Privacy & Security
state for Microphone and for Screen & System Audio Recording (the "System
Audio Recording Only" list), and the result of the optional item.
```

The verifier lists every item of 7.3 as UNVERIFIED. They are the G3 gate,
which only the operator flips.

## 8. Deviations

- **Entitlement added:** `com.apple.security.device.microphone`, with the
  allowlist in `apps/ci/apple_config.py`. Apple's App Sandbox docs name it
  as the sandbox mic key. Step 10's `audio-input` is the Hardened Runtime key,
  and it is kept because Apple's own sandboxed tap sample uses it. The
  operator should know the Mac app now asks for both.
- **Two clockings instead of one capture path.** The brief asks for one
  component and one chosen API. The API is one (process taps), and the
  interface is one. The clocking is a configuration value, because nobody
  publicly confirms that a mic and a tap can share one aggregate. One G3
  sitting then settles it without a second round trip. Step 19 deletes the
  losing path.
- **"Sample-aligned" is defined by measurement, not by equal sample
  indexes.** The near channel hears through air and hardware latency. The
  plan's tolerance (5.7) is a lag from -50 to +150 ms that varies by no more
  than 40 ms, plus durations within 0.1 s. That is chosen against the bleed
  merge's 50% overlap rule.
- **In-person writes one file**, not two. The brief's "two output files" is
  the call case, and design 4.2 and the CLI make in-person a single
  `far_remote` file.
- **The debug window reads its own files back and judges them** (PASS or
  FAIL with a copyable report), so the operator's result is unambiguous. This
  adds EarshotCore analysis code the brief did not ask for.
- **`apps/DESIGN.md` section 8** gains a bullet recording the capture API
  choice as an agent decision that G3 confirms or replaces.

## 9. Out of scope

- The menu-bar recorder, titles, contexts, `meeting.json`, writing into the
  meetings folder and the bookmark (step 19).
- Choosing the mic in settings. The spike uses the system default input.
- Following device changes during a recording (default output switch,
  AirPods connecting, sample-rate change), and rebuilding a stalled tap. The
  spike only counts these in diagnostics.
- Crash and quit safety of the FLAC files (step 19; the optional G3 item
  gathers data).
- A real-time-safe ring buffer in the IO callback.
- ScreenCaptureKit (step 18a, only if G3 calls for it).
- Removing or hiding the debug window for release (step 19 or 23).

## Orchestrator additions

Approved after CI's first macOS run failed `CaptureAnalysisTests`:

- `apps/ci/check-apple.sh` runs each `xcodebuild test` with a result bundle and,
  on failure, prints the failed tests' messages (`xcresulttool get test-results
  tests`). The script's checks are otherwise unchanged.
- `CaptureAnalysisTests` expectations print the measured offsets, problems and
  the report text.

Fix for that failure (recorded here, not an interface change): section 5.7
required the 30 windows before an onset to be below `threshold - 10`. A
resampler rings about 10 dB above that just before a burst (reproduced on Linux
with a windowed-sinc 3:1 resampler: ringing at -57 dB against a threshold of
-50), so no ping was found and both call tests had zero pairs. The rule is now
"below the threshold". The alignment tolerances in 5.7 are unchanged.
`AlignmentProbeTests.ringingBeforeAPingDoesNotHideIt` covers it. Also,
`CoreAudioHAL.get` passes its value through `withUnsafeMutableBytes` to remove a
compiler warning.

Also approved (round 3 verifier):

- `LIVE-CHECKLIST.md` has one more step 18 item, starting "(Also from step 18's
  verifier.)". It covers closing the Capture Spike window mid-recording and a
  possible over-release in `SystemAudioTap.probePermission`.
- `AlignmentProbeTests.loudNoiseRaisesTheThreshold` pins the `floor + 20 dB`
  rule, since the -50 dB noise test sits below the fixed -50 dB limit.
- `check-apple.sh` prints "(no failure message; possible crash)" for a failed
  test that has no failure message.


Also approved (round 4 verifier): three tests in `AlignmentProbeTests` pin onset
rules that had none. Each was checked against its mutant.

- `steadySoundJustOverThresholdIsOneOnset`: fails if the quiet check is loosened
  to `threshold + 10`.
- `quietLeadIs300ms`: fails if the quiet lead is cut to one window.
- `onsetsOffTheWindowGridAreWithin1ms`: pings at 1.0037 s and similar; fails if
  the onset sample is replaced by the window start.

## Operator answers (2026-11-30)

- **Step accepted after round 5 (option A).** The operator accepted the step
  with CI as the final check. The round 5 verifier found the CI fix real, and
  the gate green. It also found that these mutants of the onset detector's
  tuning constants survive every test. They are a follow-up for step 19,
  when the detector stops being spike-only:
  - quiet lead `quietWindows` 16 (160 ms) or 60 (600 ms) instead of 30;
  - refractory `refractoryWindows` 60 (0.6 s) or 150 (1.5 s) instead of 100;
  - threshold `max(floor + 10, -50)` or `max(floor + 30, -50)` instead of +20;
  - the 10th-percentile floor replaced by `dBs.min()!`;
  - the sample search starting at `i * w` instead of `(i - 1) * w`;
  - the amplitude threshold `pow(10, (threshold + 20) / 20)`;
  - `windowSeconds = 0.020` instead of 0.010;
  - `windowCount >= 1` instead of 2.
  Suggested boundary tests: pings 0.29 s and 0.31 s after a quiet lead;
  doubles 0.95 s and 1.05 s apart; noise where floor+10, +20 and +30
  differ; a file with under 10% quiet windows; a ping beginning in the last
  samples of a window; a slowly ramping ping.
- **Watch at G3:** the looser quiet rule makes speech onsets easier to
  detect, so speech heard on both channels could push the spread past 40 ms
  (a false FAIL, never a false PASS). The report shows the offsets.

## G3 result (2026-11-30)

The operator ran the G3 checklist on a MacBook Air with macOS 27.2.1
(build 26B131), lid open and closed, with the built-in microphone and a
Logitech HD Pro Webcam C920, playing through the built-in speakers. The
operator flipped G3 to `done` on 2026-11-30.

| Check | Result |
|---|---|
| System audio capture in the sandbox, Separate clocking | Pass. Far holds the video and pings; no overloads, gaps, drops or discontinuities. |
| Alignment, Separate | Pass. Real pings 46 to 77 ms (mic behind system audio), spread 25 to 30 ms. |
| 15-minute run, Separate | Pass. 987.8 s and 987.9 s files; real pings 46.3 ms at the start and 46.2 to 46.6 ms at the end (about 0.3 ms drift). `silencedetect` (-90 dB, 2 s) finds silence only in the first 33.5 s and the last 37.4 s, all of it the operator's own pauses and ping gaps: the tap never dropped out. |
| In-person | Pass. Only `far_remote.flac`, from the room mic. |
| App's own output excluded from Far | Pass. 6.5 s of test tone: Near -18.8 dBFS, Far -100.0 dBFS, 1 excluded process object. |
| Combined clocking | **Fail on macOS 27.** With the mic and the tap in one aggregate (built-in mic or C920 as clock), the tap delivers exact zeros for the whole run. |
| System Audio Recording permission | Granted; listed under "System Audio Recording Only". |

**For step 19**
- Use Separate clocking. Delete the Combined path and its picker option.
- Detector fixes, besides the eight surviving tuning-constant mutants above:
  - An onset in the first 300 ms of a file is not a ping. Today the
    start of a file counts as quiet, so audio already playing at Start
    pairs as a ping at 0.0 s.
  - Measure alignment only around the ping loops, not across the whole
    recording. In the 15-minute run, 104 onsets from the played content
    paired with offsets from -28 to 235 ms and failed the report,
    while the 10 real pings agreed within 1 ms.
  - Skip the test-tone check in in-person mode (there is no tap, so the
    room mic always hears it), and do not fail on a tone under 1 s there.
- Most reports said RESULT: FAIL for the reasons above although the
  capture was sound; read the `diag` lines and the real pings, not only
  the RESULT line, until these fixes land.
