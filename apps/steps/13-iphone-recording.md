# Step 13: iPhone recording

No operator decision blocks this step. The operator is away, so open
questions were decided by taking the recommended option; they are listed
under "Orchestrator decisions (dark mode, 2026-11-30)" at the end. What the
operator should know:

- **No new entitlement.** `EarshotiOS.entitlements` stays an empty dict.
  Background audio is `UIBackgroundModes` = `["audio"]` in
  `apps/iOS/Support/Info.plist`, which is not an entitlement.
- **The recording is captured as WAV and encoded to FLAC when it stops.** A
  WAV whose header is kept current after every write is the only format this
  plan could make provably valid after a kill (and test on Linux). The
  archive format stays FLAC (`far_remote.flac`); a kill is finished into FLAC
  at the next launch.
- **The iPhone privacy manifest gains the disk-space reason `E174.1`**,
  because the recorder checks free space before and during a recording.
- **Resuming after a phone call in the background may not be allowed by
  iOS.** Developer reports (section 2.3) say reactivating the audio session
  from the background after a call fails with `!int`. The plan retries each
  time the app becomes active, so the recording resumes into the same meeting
  at the latest when the phone is unlocked and earshot is opened. Device
  check R3 records which case the operator's phone is in.

`apps/DESIGN.md` changes are listed in section 8.

## 1. Outcome

The iPhone's main screen records a room. It has a title field, the elapsed
recorded time, an input level meter, and Record, Pause/Resume and Stop, with a
list of the recordings below. Recording keeps going with the screen locked.
A phone call pauses the recording; it resumes into the same meeting when the
call ends. If the app is killed, the audio captured up to then is a valid
file, and at the next launch the meeting is finished and listed.

- **EarshotCore** gains the whole recorder except the audio APIs, tested on
  Linux: `WAVRecordingWriter` (a crash-safe 16 kHz mono 16-bit WAV writer and
  its repair), `MeetingRecorder` (the state machine: start, pause, resume,
  stop, interruptions, input changes, storage checks, the meeting folder and
  `meeting.json`), `RecordingFinisher` (WAV to FLAC, idempotent, and recovery
  of killed recordings at launch), `RecordingStorage`, the user-facing texts,
  `MicrophoneGate`, `RecordingTimeText`, `PhoneMeetingsLocation`, plus small
  additive helpers (`MeetingRecord.setFiles`, `LevelAccumulator.add(pcm16:)`).
- **iOS app** gains `AudioEngineInput` (AVAudioSession, AVAudioEngine input
  tap, AVAudioConverter to 16 kHz mono Int16), `AudioSessionEvents` (the
  notifications forwarded to the recorder), `FLACFileEncoder` (WAV to FLAC
  through ExtAudioFile), `RecorderModel` (the `@Observable` model) and the
  views, the Info.plist keys and the privacy manifest entry.
- **Shared** gains `ChannelFileWriter` and `AudioFileReader`, moved
  unchanged from `macOS/App/Capture` so both apps can use them.
- `apps/LIVE-CHECKLIST.md` gains a step 13 section (R1 to R8).

## 2. Findings

### 2.1 The repository as it is

- `MeetingFolder.create(in:startedAt:title:timeZone:)` creates the parent and
  a new, never reused folder with collision suffixes. `MeetingRecord.newRecording`
  writes the CLI's fields in order; `setEnded` and `setTitle` exist; there is
  no setter for `files` (this step adds `setFiles`). `AtomicFile.write` and
  `AtomicFile.temporaryURL` are the write pattern.
- `MeetingAudio.find` and `MeetingLibrary` already treat `far_remote.wav` as
  meeting audio, `.wav` before `.flac`. So a WAV left by a kill makes the
  folder a meeting in every reader, including the CLI's `meetings.py`.
- `LibraryPending.isStillRecording` treats a folder with no `ended_at` and
  audio modified in the last 600 s as still recording, and takes a
  `recording` set from the app. `AudioHeader.durationSeconds` reads a WAV's
  `data` size, and treats a declared size larger than the file as "to the
  end".
- `ChannelFileWriter` (step 18, `macOS/App/Capture`) writes 16 kHz mono FLAC
  with ExtAudioFile, converting from any client rate; CI's Mac job proved it
  (`ChannelFileWriterTests`, length within 64 frames after 48 to 16 kHz).
  It imports `AudioToolbox`, `CoreAudio` and `Foundation`; everything it uses
  (`ExtAudioFile*`, `AudioStreamBasicDescription`, `kAudioFormatFLAC`,
  `kAppleLosslessFormatFlag_16BitSourceData`, `kAudioFileFLACType`,
  `AudioFormatGetProperty`, `noErr`) comes from AudioToolbox and
  CoreAudioTypes. `AudioFileReader` imports AudioToolbox and AVFAudio only.
- The CLI (`bin/earshot`) records `far_remote.wav` as `pcm_s16le` with
  ffmpeg, writes `meeting.json` only at the end, uses `duration_sec` =
  wall-clock seconds, and `stop_reason` from `manual|silence|max-duration|
  interrupted|recorder-exited`. `python/` never reads `stop_reason` from
  `meeting.json` (grep), so a new value is harmless.
- `apps/ci/apple_config.py` refuses `info:`, `entitlements:` and capability
  keys in `project.yml`, so plist keys go in `iOS/Support/Info.plist`
  (`INFOPLIST_FILE`, merged with `GENERATE_INFOPLIST_FILE`). The iOS
  entitlement allowlist is empty and stays so.
- The iOS test host launches the real app (`EarshotiOSApp`), so anything
  `RecorderModel.live()` does at init runs in CI. It must not touch
  AVAudioSession or ask for the microphone at init.
- App test code cannot import EarshotCore (step 10). Fakes that conform to
  EarshotCore protocols live in app sources under `#if DEBUG` (step 12).

### 2.2 Probes compiled here (Swift 6.0.3, Linux, Swift 6 mode)

Scratch package (tools 6.0) under the session scratchpad:

- `open(path, O_CREAT | O_EXCL | O_WRONLY, 0o644)` is reachable with
  `import Foundation` alone; a second open fails with `errno == EEXIST`.
- `FileHandle(forUpdating:)`, `seek(toOffset:)`, `seekToEnd()`,
  `write(contentsOf:)`, `truncate(atOffset:)`, `synchronize()` and `offset()`
  all work. A 44-byte header, 16000 Int16 samples, a torn trailing byte,
  sizes rewritten at offsets 4 and 40, then truncation of the torn byte,
  gave a file Python's `wave` module reads as 1 channel, 16000 Hz, 2 bytes,
  16000 frames.
- `URLResourceKey.volumeAvailableCapacityForImportantUsageKey` **does not
  exist** in Foundation on Linux (compile error). Free space is therefore an
  injected `() -> Int64?` in EarshotCore and read in the app layer.
- `PropertyListSerialization.propertyList(from:options:format:)` parses the
  repo's XML `Info.plist` on Linux, so a Core test can check the iOS plist
  and privacy manifest in the sandbox.
- **Dead end:** building the header as one `[UInt8]` expression of many `+`
  terms fails with "unable to type-check this expression in reasonable
  time". Build it with successive `append(contentsOf:)`.
- `FileManager.setAttributes([.modificationDate: date])` and reading it back
  work on Linux (used by the recovery test for `ended_at`).
- No `ffprobe`, `flac` or `sox` in the sandbox: FLAC cannot be produced or
  checked here. Core tests use a fake encoder; CI's iOS simulator proves the
  real one.

### 2.3 Apple documentation (developer.apple.com DocC JSON, fetched today)

- **Interruptions** ("Handling audio interruptions",
  `AVAudioSession.interruptionNotification`): posted on the main thread;
  `.began` means the session is no longer active; `.ended` carries
  `AVAudioSessionInterruptionOptionKey`, and `.shouldResume` "serves as a
  hint that it's appropriate for your app to resume ... without waiting for
  user input". There is no guarantee an `.ended` follows a `.began`. Since
  iOS 10 a suspended app's session is deactivated and it gets a delayed
  `.began` with `AVAudioSessionInterruptionWasSuspendedKey` when it runs
  again. `InterruptionReason` has `default`, `builtInMicMuted`,
  `routeDisconnected` (iOS 17), `appWasSuspended` (deprecated).
- **iOS 27 adds lifecycle notifications** (`didBecomeInactiveNotification`,
  `resumptionRecommendationNotification`) and deprecates
  `interruptionNotification` "in later releases". The deployment target is
  iOS 26 (decision 7) and CI may build with the iOS 26 SDK, which lacks the
  new names. **Use the legacy notification only**; do not reference the
  iOS 27 names, even under `#available`, or the iOS 26 SDK build fails.
  Deprecation warnings follow the deployment target, so none appear.
- **Resuming in the background.** Apple's forums (thread 813278, January
  2026; thread 120038) report that after a phone call interrupts a
  background recording, `.ended` arrives but `setActive(true)` fails with
  `!int` (560557684) until the app comes to the foreground. No Apple answer.
  `setActive(_:options:)` documents that activating `playAndRecord` while
  another app hosts a call fails with `AVAudioSessionErrorInsufficientPriority`.
  Planned: try at `.ended`, and retry on every `didBecomeActive`.
- **`setPrefersNoInterruptionsFromSystemAlerts(_:)`** (iOS 14.5): with the
  banner call style, an incoming call does not interrupt the session until
  the user accepts it. No effect with the full-screen style. Set it to true.
- **`AVAudioRecorder` dead end.** Forum thread 781778 (2025): after
  `pause()` for an interruption and `record()` on `.ended`, the file held
  only the audio after the interruption. Not used.
- **AVAudioEngine.** `AVAudioInputNode`: "When rendering from an audio
  device, the input node doesn't support format conversion", so the tap uses
  the input's own format and conversion is a separate `AVAudioConverter`
  (`convert(to:error:withInputFrom:)`, `downmix`).
  `AVAudioEngineConfigurationChange`: when the input or output hardware's
  channel count or sample rate changes, the engine stops, uninitializes and
  posts this on an internal queue; do not deallocate the engine in the
  handler. `installTap`'s block may run on any thread.
- **Route changes** (`routeChangeNotification`) are posted on a secondary
  thread with a reason and the previous route. A change that alters the input
  format also stops the engine (above); the plan acts on the engine
  notification and does not need the route notification.
- **`mediaServicesWereResetNotification`**: reinitialize audio objects and
  the session; "shouldn't restart ... recording ... until initiated by user
  action".
- **Categories.** `.playAndRecord`: continues with the screen locked when
  `UIBackgroundModes` has `audio`; nonmixable by default. `.record` silences
  virtually all output; Apple recommends `.playAndRecord` instead.
  `setPreferredInput(_:)` must be called after setting the category and
  activating the session; the port must come from `availableInputs`.
  `.allowBluetoothHFP` (the iOS 26 name) is not used, so a Bluetooth headset
  never becomes the room mic.
- **Permission.** `AVAudioApplication.requestRecordPermission()` (async) and
  `AVAudioApplication.shared.recordPermission` (iOS 17). Without
  `NSMicrophoneUsageDescription` the app exits on mic access; without
  permission it records zeros. `UIApplication.openSettingsURLString` opens
  the app's page in Settings.
- **FLAC.** `kAudioFormatFLAC`: iOS 11.0+. `ExtAudioFileCreateWithURL`:
  iOS 2.1+. `AVAudioFile.length`: frame count, may be costly the first time.
- **Background time.** `beginBackgroundTask(withName:expirationHandler:)`:
  call it before the work, balance each with `endBackgroundTask`, or the
  system kills the app.
- **Free space.** `volumeAvailableCapacityForImportantUsage` (iOS 11). It is
  a required-reason API in the disk space category. Apple's reason table did
  not render from the DocC JSON; two secondary sources (Microsoft's .NET MAUI
  privacy manifest guide and a 2025 article) give
  `NSPrivacyAccessedAPICategoryDiskSpace` with `E174.1` (checking for
  sufficient space before writing files) as the fitting reason. A wrong
  reason would show as ITMS-91053 at TestFlight upload (step 17).

### 2.4 Why WAV while recording (the "survives a kill" design)

Options considered against "what was captured up to that point is a valid
file":

1. **FLAC written live with ExtAudioFile** (as the Mac spike does). Apple
   documents nothing about the file after a crash: the STREAMINFO total and
   any seek data are finalized on dispose, and the G3 run's optional
   force-quit item was not reported. Not checkable here or in CI. Rejected.
2. **AVAudioRecorder.** Loses pre-interruption audio (2.3). Rejected.
3. **Segments** (close a FLAC every N seconds). Loses up to N seconds and
   needs a FLAC concatenation step to produce one `far_remote.flac`.
4. **WAV with the header kept current, then FLAC.** PCM appends are
   independent of what follows; after every write the header states the
   bytes written, so a kill leaves a file valid up to the last completed
   write (a process kill keeps every completed `write(2)`; only power loss
   needs `fsync`, done every 10 s of audio). A repair at the next launch
   sets the exact sizes and drops a torn half sample. All of it is pure
   Swift, tested on Linux. WAV is a format every earshot reader already
   accepts. Chosen. Cost: 115 MB per hour while recording, and an encode
   pass at stop.

## 3. Files

### EarshotCore (sandbox-tested)

| File | Purpose |
|---|---|
| `Sources/EarshotCore/WAVRecording.swift` | New. `WAVRecording` (format constants, header, repair), `WAVRecordingWriter`, `WAVRecordingError`. |
| `Sources/EarshotCore/MeetingRecorder.swift` | New. `RecordingInput`, `MeetingRecorder`, `RecordingStatus`, `RecordingStopResult`. |
| `Sources/EarshotCore/RecordingTypes.swift` | New. `RecordingPhase`, `RecordingPhaseName`, `RecordingStopReason`, `RecordingNotice`, `RecordingStartError`, `MicrophonePermission`, `MicrophoneGate`, `RecordingStorage`, `RecordingTimeText`, `PhoneMeetingsLocation`. |
| `Sources/EarshotCore/RecordingFinisher.swift` | New. `FLACEncoding`, `RecordingFinisher`, `RecordingFinishOutcome`, `RecoveredRecording`. |
| `Sources/EarshotCore/MeetingRecord.swift` | Add `setFiles(_:)` (additive). |
| `Sources/EarshotCore/AudioLevel.swift` | Add `LevelAccumulator.add(pcm16:)` (additive). |
| `Tests/EarshotCoreTests/Fakes/FakeRecordingInput.swift` | New fake. |
| `Tests/EarshotCoreTests/Fakes/FakeFLACEncoder.swift` | New fake. |
| `Tests/EarshotCoreTests/Support/RecorderHarness.swift` | New: builds a recorder on a temp root with the fakes, `FakeClock`, a `MemoryLogSink`, a scripted free-space value and a protector that records calls; Int16 sine helper. |
| `Tests/EarshotCoreTests/WAVRecordingWriterTests.swift` | New. |
| `Tests/EarshotCoreTests/MeetingRecorderTests.swift` | New. |
| `Tests/EarshotCoreTests/MeetingRecorderInterruptionTests.swift` | New. |
| `Tests/EarshotCoreTests/RecordingFinisherTests.swift` | New. |
| `Tests/EarshotCoreTests/RecordingTypesTests.swift` | New (texts, gate, storage levels, time text, location, `setFiles`, `add(pcm16:)`). |
| `Tests/EarshotCoreTests/IOSAppConfigTests.swift` | New: reads `apps/iOS/Support/Info.plist`, `apps/iOS/App/PrivacyInfo.xcprivacy`, `apps/iOS/Support/EarshotiOS.entitlements`. |

### Shared (CI compiles)

| File | Purpose |
|---|---|
| `Shared/Sources/Audio/ChannelFileWriter.swift` | `git mv` from `macOS/App/Capture/`. Only change: wrap `import CoreAudio` in `#if os(macOS)`. |
| `Shared/Sources/Audio/AudioFileReader.swift` | `git mv` from `macOS/App/Capture/`, unchanged. |
| `Shared/Sources/RootView.swift` | iOS `ReadyView` shows `PhoneHomeView` instead of `PlaceholderView`. |

### iOS app (CI compiles)

| File | Purpose |
|---|---|
| `iOS/App/Recording/AudioEngineInput.swift` | `RecordingInput` over AVAudioSession, AVAudioEngine and AVAudioConverter. |
| `iOS/App/Recording/AudioSessionEvents.swift` | Observes interruption, engine configuration change, media services reset and did-become-active; forwards on the main actor. |
| `iOS/App/Recording/FLACFileEncoder.swift` | `FLACEncoding` with `AVAudioFile` reading and `ChannelFileWriter`. |
| `iOS/App/Recording/RecorderModel.swift` | `@MainActor @Observable` model: permission, start, pause, resume, stop, finishing in a background task, recovery at launch, list rows. |
| `iOS/App/Recording/PhoneHomeView.swift` | The record panel and the recordings list. |
| `iOS/App/Recording/RecordingDebugSupport.swift` | `#if DEBUG`: `TestRecordingInput` (conforms to `RecordingInput`, delivers a synthetic sine on demand), `RecorderModel.forTesting(...)`, `deliverForTesting(seconds:)`. |
| `iOS/App/EarshotiOSApp.swift` | Holds `@State var recorder = RecorderModel.live()`; `.environment(recorder)`. |
| `iOS/Support/Info.plist` | Add `NSMicrophoneUsageDescription`, `UIBackgroundModes` = `["audio"]`. |
| `iOS/App/PrivacyInfo.xcprivacy` | Add the `NSPrivacyAccessedAPICategoryDiskSpace` entry, reasons `["E174.1"]`. |
| `iOS/Tests/RecordingInfoPlistTests.swift` | New. |
| `iOS/Tests/FLACFileEncoderTests.swift` | New. |
| `iOS/Tests/RecorderModelTests.swift` | New. |

### Docs

| File | Purpose |
|---|---|
| `apps/LIVE-CHECKLIST.md` | New section "Step 13: iPhone recording" with R1 to R8 (section 7), after the step 12 section. |
| `apps/DESIGN.md` | Already edited by this plan (section 8). |

Nothing under `bin/`, `python/`, `tests/`, `etc/`, `.github/`, `project.yml`,
the entitlements files or `apps/ci/` changes.

## 4. Interfaces

### 4.1 `WAVRecording.swift`

```swift
public enum WAVRecording {
    public static let sampleRate = 16_000
    public static let channelCount = 1
    public static let bitsPerSample = 16
    public static let headerSize = 44
    /// Largest even data size whose RIFF size (data + 36) fits in UInt32: 4_294_967_258.
    public static let maxDataBytes: Int64 = 4_294_967_258

    /// The 44-byte header: "RIFF", LE32(36 + dataBytes), "WAVE", "fmt ", LE32(16),
    /// LE16(1) PCM, LE16(1) channel, LE32(16000), LE32(32000) byte rate,
    /// LE16(2) block align, LE16(16) bits, "data", LE32(dataBytes).
    public static func header(dataBytes: UInt32) -> Data

    /// Makes a WAV this module wrote valid for its bytes on disk: drops a trailing
    /// odd byte, cuts data beyond maxDataBytes, writes both sizes, synchronizes.
    /// Returns the frame count. Throws .notARecording when the file is shorter than
    /// 44 bytes or its header differs from header(dataBytes:) outside bytes 4..<8
    /// and 40..<44 (so a CLI WAV, 48 kHz or with extra chunks, is never touched).
    public static func repair(_ url: URL) throws -> Int64
}

public enum WAVRecordingError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyExists          // creating found a file
    case notARecording          // repair: not this module's layout
    case full                   // an append would pass maxDataBytes
    case closed                 // append after close
    case io(String)             // the operation's name only ("create", "write", "header", "sync", "close", "truncate")
}

/// Not thread-safe: MeetingRecorder uses it under its lock.
public final class WAVRecordingWriter {
    /// Creates the file with O_CREAT|O_EXCL (never overwrites) and writes header(dataBytes: 0).
    public init(creating url: URL, maxDataBytes: Int64 = WAVRecording.maxDataBytes,
                syncEveryFrames: Int64 = 160_000) throws
    public private(set) var frameCount: Int64
    /// Appends little-endian samples at the end, then rewrites the sizes at offsets 4
    /// and 40 to match, then synchronizes when syncEveryFrames frames passed since the
    /// last sync. Empty input does nothing. Throws .full (writing nothing) when
    /// (frameCount + samples.count) * 2 > maxDataBytes.
    public func append(_ samples: [Int16]) throws
    /// Final sizes, synchronize, close. Idempotent.
    public func close() throws
}
```

### 4.2 `RecordingTypes.swift`

```swift
public enum RecordingPhase: Sendable, Equatable {
    case idle
    case recording
    case paused                          // by the user
    case interrupted(autoResume: Bool)   // by the system
    public var name: RecordingPhaseName
}
public enum RecordingPhaseName: String, Sendable, CaseIterable { case idle, recording, paused, interrupted }

public enum RecordingStopReason: String, Sendable, CaseIterable {
    case manual
    case interrupted                     // recovered after the app was killed
    case lowStorage = "low-storage"
    case recorderExited = "recorder-exited"
}

public enum RecordingNotice: String, Sendable, CaseIterable {
    case waitingForInterruption, tapResumeAfterInterruption, couldNotResume, storageLow,
         stoppedLowStorage, stoppedRecorderFailed, recoveredAfterClose
    public var message: String
}

public enum RecordingStartError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyRecording, microphoneDenied, notEnoughSpace, couldNotStartMicrophone, couldNotCreateFolder
    public var message: String
    public var description: String { message }
}

public enum MicrophonePermission: String, Sendable, CaseIterable { case undetermined, denied, granted }
public enum MicrophoneGate: Sendable, Equatable {
    case ask, refuse, proceed
    public static func decide(_ permission: MicrophonePermission) -> MicrophoneGate
}

public enum RecordingStorage {
    public static let minimumBytesToStart: Int64 = 200_000_000
    public static let lowBelowBytes: Int64 = 200_000_000
    public static let stopBelowBytes: Int64 = 50_000_000
    public static let checkEveryFrames: Int64 = 160_000      // 10 s of audio
    public enum Level: Sendable, Equatable { case ok, low, critical }
    /// nil (unknown) is ok; < stopBelowBytes critical; < lowBelowBytes low.
    public static func level(availableBytes: Int64?) -> Level
    /// nil is allowed.
    public static func canStart(availableBytes: Int64?) -> Bool
}

public enum RecordingTimeText {
    /// Whole seconds, floored; "M:SS" under an hour, "H:MM:SS" from one hour.
    /// Negative and non-finite give "0:00".
    public static func elapsed(_ seconds: Double) -> String
}

public enum PhoneMeetingsLocation {
    public static let folderName = "Meetings"
    /// applicationSupport/Meetings
    public static func root(applicationSupport: URL) -> URL
}
```

Texts (exact; no em-dashes):

| Case | Text |
|---|---|
| `waitingForInterruption` | Recording is paused while another app uses the microphone. It continues when that ends. |
| `tapResumeAfterInterruption` | Recording is paused because another app used the microphone. Tap Resume to continue. |
| `couldNotResume` | earshot could not restart the microphone. It tries again when you open earshot, or tap Resume. |
| `storageLow` | Storage is almost full. earshot stops the recording before it runs out. |
| `stoppedLowStorage` | The recording stopped because storage is almost full. What was recorded is saved. |
| `stoppedRecorderFailed` | The recording stopped because the microphone or the file failed. What was recorded is saved. |
| `recoveredAfterClose` | A recording that was cut short when earshot closed has been saved. |
| `alreadyRecording` | A recording is already running. |
| `microphoneDenied` | earshot is not allowed to use the microphone. Tap Open Settings and turn on Microphone. |
| `notEnoughSpace` | There is not enough free space to record. Free at least 200 MB and try again. |
| `couldNotStartMicrophone` | earshot could not start the microphone. If a call is active, end it and try again. |
| `couldNotCreateFolder` | earshot could not create the meeting folder. |

`MicrophoneGate.decide`: undetermined → `.ask`, denied → `.refuse`,
granted → `.proceed`.

### 4.3 `MeetingRecorder.swift`

```swift
/// The audio source. The app's implementation delivers 16 kHz mono Int16 to
/// MeetingRecorder.append from its own serial queue.
public protocol RecordingInput: AnyObject, Sendable {
    /// For meeting.json far_device; read after startCapture succeeds.
    var deviceName: String { get }
    /// Configures and activates audio and starts delivering. Throws when it cannot.
    func startCapture() throws
    /// Stops delivering. Idempotent. Keeps the audio session.
    func stopCapture()
    /// Once per recording, after its last stopCapture: releases the audio session.
    func endCapture()
}

public struct RecordingStatus: Sendable, Equatable {
    public let phase: RecordingPhase
    public let frames: Int64
    public var elapsedSeconds: Double { Double(frames) / 16_000 }
    public let folderName: String?
    public let notice: RecordingNotice?
}

public enum RecordingStopResult: Sendable, Equatable {
    case saved(folder: MeetingFolder, frames: Int64, reason: RecordingStopReason)
    case discarded        // zero frames: the folder was removed
    case notRecording
}

/// Control methods (start ... mediaServicesReset) must be called from one thread
/// (the app's main actor). append, status and takeLevel may be called from any
/// thread. Input methods and onStopRequest are called outside the lock.
public final class MeetingRecorder: @unchecked Sendable {
    public static let profile = "iphone"
    public static let wavFileName = "far_remote.wav"

    public init(root: URL, input: any RecordingInput, clock: any Clock, timeZone: TimeZone,
                availableBytes: @escaping @Sendable () -> Int64?,
                protectFolder: @escaping @Sendable (URL) throws -> Void,
                logger: AppLogger,
                maxDataBytes: Int64 = WAVRecording.maxDataBytes,
                onStopRequest: @escaping @Sendable (RecordingStopReason) -> Void)

    /// Throws RecordingStartError. Returns the new folder.
    public func start(title: String) throws -> MeetingFolder
    public func pause()
    public func resume()
    public func setTitle(_ title: String)
    public func stop() -> RecordingStopResult
    public func interruptionBegan()
    public func interruptionEnded(shouldResume: Bool)
    public func appBecameActive()
    public func inputConfigurationChanged()
    public func mediaServicesReset()

    public func append(_ samples: [Int16])
    public func status() -> RecordingStatus
    /// Level since the last call (LevelAccumulator.take()); silent when nothing came.
    public func takeLevel() -> AudioLevel
}
```

### 4.4 `RecordingFinisher.swift`

```swift
public protocol FLACEncoding: Sendable {
    /// Encodes a 16 kHz mono 16-bit WAV into a new 16 kHz mono FLAC at `destination`
    /// (which does not exist yet). Returns the FLAC's frame count read back from the
    /// written file.
    func encodeFLAC(from wav: URL, to destination: URL) throws -> Int64
}

public enum RecordingFinishOutcome: Sendable, Equatable {
    case encoded(frames: Int64)
    case keptWAV(KeptWAVReason)
    case discarded           // no audio: folder removed
    case alreadyFinished     // no marker
    public enum KeptWAVReason: String, Sendable, CaseIterable { case encodeFailed, lengthMismatch, notARecording }
}

public struct RecoveredRecording: Sendable, Equatable {
    public let folderName: String
    /// nil: an I/O error left it for the next launch (marker kept).
    public let outcome: RecordingFinishOutcome?
    /// True when this run set ended_at (stop_reason "interrupted").
    public let wasCutShort: Bool
}

public enum RecordingFinisher {
    public static let markerFileName = ".earshot-recording"
    public static let flacFileName = "far_remote.flac"
    public static let temporaryFLACPrefix = ".far_remote.flac.tmp-"
    public static let frameTolerance: Int64 = 1_600

    public static func isUnfinished(_ folder: MeetingFolder) -> Bool   // marker is a file
    /// "<prefix><UUID>.flac" in the folder.
    public static func temporaryFLACURL(in folder: MeetingFolder) -> URL
    /// Section 5.5. Throws only I/O errors that leave the marker in place.
    public static func finish(_ folder: MeetingFolder, encoder: any FLACEncoding,
                              timeZone: TimeZone) throws -> RecordingFinishOutcome
    /// finish() for every non-hidden direct subfolder of root holding the marker,
    /// except `excluding` (a folder name). In name order.
    public static func recover(in root: URL, excluding: String?, encoder: any FLACEncoding,
                               timeZone: TimeZone) -> [RecoveredRecording]
}
```

### 4.5 Additive helpers

```swift
extension MeetingRecord {
    /// files = {"far_remote", "near_me", "monitor_stereo"} in that order (nil as null);
    /// the "files" key keeps its position.
    public mutating func setFiles(_ files: Files)
}
extension LevelAccumulator {
    /// Each sample as Float(sample) / 32768.
    public mutating func add(pcm16 samples: [Int16])
}
```

### 4.6 iOS app layer (names the tests use; Foundation-typed)

```swift
@MainActor @Observable final class RecorderModel {
    var titleText: String
    private(set) var phaseName: String          // RecordingPhaseName raw value
    private(set) var elapsedText: String        // RecordingTimeText
    private(set) var levelFraction: Double      // AudioLevel.meterFraction(rmsDB)
    private(set) var noticeText: String?
    private(set) var startErrorText: String?
    private(set) var microphoneDenied: Bool
    private(set) var isFinishing: Bool
    private(set) var rows: [RecordingRow]       // struct RecordingRow: Identifiable { id, title, dateText, durationText, statusText }
    var canStart: Bool; var canPause: Bool; var canResume: Bool; var canStop: Bool

    func startTapped() async
    func pauseTapped()
    func resumeTapped()
    func stopTapped() async        // returns after finishing (encode) completes
    func refreshList() async
    static func live() -> RecorderModel
}
#if DEBUG
extension RecorderModel {
    /// Fake input (sine), real FLACFileEncoder, DeviceFileProtection, the given root.
    /// permission: "granted" | "denied" | "undetermined" (MicrophonePermission raw values).
    static func forTesting(root: URL, freeBytes: Int64?, permission: String) -> RecorderModel
    func deliverForTesting(seconds: Double)
    var meetingsRootForTesting: URL { get }
}
#endif

final class FLACFileEncoder: FLACEncoding { init() }   // Sendable (no state)
```

Info.plist additions (exact):

```xml
<key>NSMicrophoneUsageDescription</key>
<string>earshot records the room through the microphone so your meeting can be transcribed.</string>
<key>UIBackgroundModes</key>
<array>
	<string>audio</string>
</array>
```

Privacy manifest entry added to `NSPrivacyAccessedAPITypes` (iOS only):
`NSPrivacyAccessedAPIType` = `NSPrivacyAccessedAPICategoryDiskSpace`,
`NSPrivacyAccessedAPITypeReasons` = `["E174.1"]`.

DEBUG launch overrides (operator check R5 only). Under `#if DEBUG`,
`RecorderModel.live()` wraps the free-space reader: when
`UserDefaults.standard.object(forKey: "earshot.debug.free-bytes") as? Int`
is set (launch argument `-earshot.debug.free-bytes 150000000`), every check
reports that number; when `"earshot.debug.free-bytes-after-start"` is set,
every check after a recording's start check reports that number instead.
Release builds never read either key.

## 5. Behaviour and edge cases

### 5.1 Start (`MeetingRecorder.start(title:)`)

In this order, under the lock except where noted:

1. Phase must be `.idle`, else throw `.alreadyRecording`.
2. `RecordingStorage.canStart(availableBytes())` else throw
   `.notEnoughSpace`. Nothing is created.
3. `now = clock.now()`. `MeetingFolder.create(in: root, startedAt: now,
   title: title, timeZone:)`; failure → `.couldNotCreateFolder`.
4. `protectFolder(folder.url)` before any file exists in the folder.
5. Write the marker `.earshot-recording` with `AtomicFile.write` (empty
   data).
6. `WAVRecordingWriter(creating: folder/far_remote.wav, maxDataBytes:)`.
7. Phase `.recording` (so appends are taken), frames 0, notice nil.
8. Outside the lock: `input.startCapture()`. On throw: back under the lock,
   close the writer, phase `.idle`; outside, `input.endCapture()`; remove the
   folder; throw `.couldNotStartMicrophone`.
9. Write `meeting.json`: `MeetingRecord.newRecording(title:, mode: .inPerson,
   profile: "iphone", farDevice: input.deviceName, nearDevice: nil,
   sampleRate: 16000, farChannels: 1, nearChannels: nil, startedAt: now,
   endedAt: nil, durationSeconds: nil, stopReason: nil, files:
   Files(farRemote: "far_remote.wav"), timeZone:)`. On failure: stop and
   end capture, close, remove the folder, throw `.couldNotCreateFolder`.
   The record is kept in memory for stop.

Any failure in steps 4 to 6 removes the folder and throws
`.couldNotCreateFolder`. Microphone permission is checked by the app before
`start` (5.8); the recorder never asks.

### 5.2 Phases

| From | Event | To | Input calls | Notice after |
|---|---|---|---|---|
| recording | `pause()` | paused | stopCapture | nil |
| paused | `resume()` | recording; on throw paused | startCapture | nil; on throw `couldNotResume` |
| recording | `interruptionBegan()` | interrupted(autoResume: true) | stopCapture | `waitingForInterruption` |
| paused | `interruptionBegan()` | paused | none | unchanged |
| interrupted(true) | `interruptionEnded(shouldResume: true)` | recording; on throw interrupted(true) | startCapture | nil; on throw `couldNotResume` |
| interrupted(true) | `interruptionEnded(shouldResume: false)` | interrupted(false) | none | `tapResumeAfterInterruption` |
| interrupted(false) | `interruptionEnded(_)` | unchanged | none | unchanged |
| interrupted(any) | `resume()` | recording; on throw unchanged | startCapture | nil; on throw `couldNotResume` |
| interrupted(true) | `appBecameActive()` | recording; on throw unchanged | startCapture | nil; on throw `couldNotResume` |
| interrupted(false), recording, paused, idle | `appBecameActive()` | unchanged | none | unchanged |
| interrupted(any) | `pause()` | paused | none | nil |
| recording | `inputConfigurationChanged()` | recording; on throw interrupted(true) | stopCapture, then startCapture | nil; on throw `couldNotResume` |
| other | `inputConfigurationChanged()` | unchanged | none | unchanged |
| recording, interrupted(any) | `mediaServicesReset()` | interrupted(false) | stopCapture | `tapResumeAfterInterruption` |
| paused, idle | `mediaServicesReset()` | unchanged | none | unchanged |
| idle | `pause`, `resume`, `interruption*`, `setTitle` | idle | none | nil |

- `append` is taken only in `.recording`; otherwise the samples are dropped
  (the few milliseconds queued when a pause lands are not kept).
- In `.recording` the notice is `storageLow` while the last storage check
  said low, else nil.
- Elapsed time is `frames / 16000`: recorded audio only. It does not move
  while paused or interrupted and needs no clock.
- Every phase change is logged with `RecordingPhaseName` and frame counts
  only, never the title or a path.

### 5.3 Append, storage and failures

`append(_ samples:)`, under the lock, in `.recording` only:

1. `writer.append(samples)`. A throw (`.full` or I/O) sets the pending stop
   reason `recorderExited`, marks the writer failed (later appends are
   dropped) and requests a stop (below).
2. Feed `LevelAccumulator.add(pcm16:)`.
3. Count frames since the last storage check; at `checkEveryFrames` or more,
   call `availableBytes()` and reset the count. `critical` sets the pending
   stop reason `lowStorage` and requests a stop; `low` sets the storage-low
   flag; `ok` clears it.

A stop request calls `onStopRequest(reason)` once per recording, outside the
lock. The app answers by calling `stop()` on the main actor. `stop()` uses
the pending reason if there is one, else `manual`.

### 5.4 Stop (`MeetingRecorder.stop()`)

1. Idle → `.notRecording`.
2. Outside the lock: `input.stopCapture()`, then `input.endCapture()`.
3. Phase `.idle`. Close the writer (a close error is logged; the finisher
   repairs).
4. Zero frames → remove the folder → `.discarded`.
5. Record: `setTitle(current title)` when `setTitle` changed it,
   `setEnded(at: clock.now(), durationSeconds: Int(frames / 16000), stopReason:
   reason.rawValue, timeZone:)`, `writeRecord` (a failure is logged; the
   finisher then ends the record as `interrupted`).
6. → `.saved(folder:, frames:, reason:)`. The marker stays; the app runs
   `RecordingFinisher.finish` next.

The folder name keeps the title given at start; a title edited during the
recording reaches `meeting.json` only (renaming is step 15).

### 5.5 Finish and recovery (`RecordingFinisher.finish`)

Every branch is safe to repeat after a kill at any point:

1. No marker → `.alreadyFinished`.
2. Delete any file in the folder whose name starts with
   `.far_remote.flac.tmp-` (a killed encode).
3. No `far_remote.wav`:
   - with `far_remote.flac` (killed after the WAV was deleted): set
     `files.far_remote` to `far_remote.flac` if the record is readable and
     says otherwise, remove the marker → `.encoded(frames:)` with frames from
     the record's `duration_sec * 16000` (or 0 when unknown).
   - without it → remove the folder → `.discarded`.
4. `frames = WAVRecording.repair(wav)`. `.notARecording` → remove the
   marker, leave everything else → `.keptWAV(.notARecording)`. Zero frames →
   remove the folder → `.discarded`.
5. Record: readable and not ended → `setEnded(at: <wav modification date>,
   durationSeconds: Int(frames / 16000), stopReason: "interrupted")`, write;
   this run is then `wasCutShort`. Missing → write
   `newRecording(title: nil, mode: .inPerson, profile: "iphone", farDevice:
   "", ..., startedAt: <folder name's date in timeZone, else the wav's
   modification date>, endedAt: <wav modification date>, durationSeconds:,
   stopReason: "interrupted", files: Files(farRemote: "far_remote.wav"))`.
   Unreadable → leave it untouched (never overwrite what cannot be parsed).
6. `tmp = temporaryFLACURL(in:)`; `encoded = try encoder.encodeFLAC(from:
   wav, to: tmp)`. A throw → delete `tmp`, remove the marker →
   `.keptWAV(.encodeFailed)` (the WAV stays the meeting's audio).
7. `abs(encoded - frames) > frameTolerance` → delete `tmp`, remove the
   marker → `.keptWAV(.lengthMismatch)`.
8. `rename(tmp, far_remote.flac)` (replaces a FLAC from an earlier run).
9. Readable record → `setFiles(Files(farRemote: "far_remote.flac", nearMe:
   nil, monitorStereo: nil))`, write.
10. Delete `far_remote.wav`.
11. Delete the marker, last → `.encoded(frames: frames)`.

An I/O error in steps 3 to 11 other than those named throws, leaving the
marker, so the next launch tries again.

`recover(in:excluding:...)` runs `finish` for each marked folder (in name
order, hidden names skipped, `excluding` skipped) and catches each throw into
`outcome: nil`. A folder without the marker (a CLI recording with
`far_remote.wav`, an imported meeting) is never touched.

### 5.6 The app's audio input (`AudioEngineInput`)

- `startCapture()`: `AVAudioSession.sharedInstance()`:
  `setCategory(.playAndRecord, mode: .default, options: [])`,
  `setPrefersNoInterruptionsFromSystemAlerts(true)`, `setActive(true)`, then
  `setPreferredInput` to the first `availableInputs` port whose `portType`
  is `.builtInMic` (if any). Then build the graph fresh: remove any old tap,
  `let format = engine.inputNode.outputFormat(forBus: 0)`; a format with
  sample rate 0 or no channels throws. Make `AVAudioConverter(from: format,
  to: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000,
  channels: 1, interleaved: true))` with `downmix = true`. Install a tap on
  bus 0 with `bufferSize: 4096` and `format` (the input's own format). Then
  `engine.prepare()` and `engine.start()`. If `start()` throws because the
  graph has no output, touch `engine.mainMixerNode` once before `prepare()`
  (the input is never connected to it, so nothing is monitored).
- Tap block (any thread): convert the buffer with
  `convert(to:error:withInputFrom:)`, output capacity
  `ceil(frameLength * 16000 / inputRate) + 64`, the input block returning the
  buffer once and then `.noDataNow`. Copy `int16ChannelData[0]` into an
  `[Int16]` and `async` it to a private serial queue that calls
  `recorder.append`. The tap block never takes the recorder's lock, so
  `engine.stop()` cannot deadlock against it.
- `stopCapture()`: remove the tap, `engine.stop()`. Idempotent.
- `endCapture()`: `setActive(false, options: .notifyOthersOnDeactivation)`,
  errors ignored (logged by status code).
- `deviceName`: `currentRoute.inputs.first?.portName ?? "iPhone"`.
- The recorder reference is set after both exist (`attach(_ recorder:)`,
  held weakly).

### 5.7 Notifications (`AudioSessionEvents`)

Registered once in `RecorderModel.live()` (no AVAudioSession call at init):

- `AVAudioSession.interruptionNotification` (main thread): `.began` →
  `recorder.interruptionBegan()` (also when `wasSuspended` is true);
  `.ended` → `recorder.interruptionEnded(shouldResume: options.contains(.shouldResume))`.
  Log the type, the reason raw value and the option, as integers.
- `.AVAudioEngineConfigurationChange` (internal queue): hop to the main
  actor, then `recorder.inputConfigurationChanged()`. Never release the
  engine in the handler.
- `AVAudioSession.mediaServicesWereResetNotification`: on the main actor,
  `recorder.mediaServicesReset()`, and the input rebuilds its engine on the
  next `startCapture`.
- `UIApplication.didBecomeActiveNotification`: `recorder.appBecameActive()`.

### 5.8 `RecorderModel`

- **Start.** `MicrophoneGate.decide(AVAudioApplication.shared.recordPermission
  mapped)`: `.ask` → `await AVAudioApplication.requestRecordPermission()`,
  then decide again; `.refuse` → `microphoneDenied = true`, `startErrorText =
  RecordingStartError.microphoneDenied.message`, nothing else; `.proceed` →
  `recorder.start(title: titleText)` on the main actor (it only creates a
  folder and starts the engine); a thrown `RecordingStartError` sets
  `startErrorText` to its `message`. A successful start clears
  `startErrorText` and `microphoneDenied`.
- **The view** shows the denied text with an "Open Settings" button that
  opens `URL(string: UIApplication.openSettingsURLString)`.
- **While recording**, a main-actor `Task` updates `elapsedText`,
  `levelFraction` (`AudioLevel.meterFraction(level.rmsDB)`), `phaseName`
  and `noticeText` from `status()` and `takeLevel()` every 0.2 s, and skips
  the update while the app is in the background. It ends when the phase is
  idle.
- **Stop.** `stopTapped()`: `recorder.stop()`; `.saved` → `isFinishing =
  true`, `beginBackgroundTask(withName: "earshot finish recording")`, run
  `RecordingFinisher.finish` in `Task.detached`, end the background task
  (also from the expiration handler, which does nothing else; an expired
  encode continues when the app runs again or is redone at the next
  launch), `isFinishing = false`, `refreshList()`. A stop reason
  `lowStorage` or `recorderExited` sets `noticeText` to `stoppedLowStorage`
  or `stoppedRecorderFailed`. `onStopRequest` hops to the main actor and
  calls `stopTapped()`.
- **Launch.** `live()` creates `<Application Support>/Meetings` (with
  intermediate folders), calls `DeviceFileProtection.protectFolder` on it,
  then in a background task runs `RecordingFinisher.recover(in: root,
  excluding: nil, ...)` detached, and refreshes the list. Any
  `wasCutShort` → `noticeText = recoveredAfterClose.message`.
- **List.** `MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone:
  .current).scan()` entries, newest first: title (else the folder name),
  `startedAt` formatted with `Date.FormatStyle` (date and time, abbreviated),
  `RecordingTimeText.elapsed(durationSeconds ?? 0)`, status "Recording" for
  the active folder, "Saving" for a folder `RecordingFinisher.isUnfinished`
  says so, else "". Step 15 replaces this list.
- **Title** edits during a recording call `recorder.setTitle`.
- **Model lifetime.** The model lives in `EarshotiOSApp` and is passed by
  `.environment`, so a route change (for example a later 401 sending the
  app to the token screen) does not end a recording.
- **Logging** uses `AppLogger.app("recording")` with enums and numbers only.

### 5.9 Privacy

- The meetings root and every meeting folder are excluded from backup and
  protected until first unlock before any file is written in them (5.1 step
  4; launch). Files made later take the folder's class (step 11's device
  test). The WAV, written while the phone is locked, is in a class-C folder,
  which allows writes after first unlock.
- `meeting.json`'s `far_device` holds the input's port name (for example
  "iPhone Microphone"); it stays on the device like everything else.
- No log line carries a title, a folder name, a path, a device name or
  samples.

## 6. Tests

Core tests: Swift Testing, temp directories from `RepoFiles.temporaryDirectory()`,
removed at the end; no sockets, no sleeps, time from `FakeClock` (UTC time
zone in tests). New fakes in `Tests/EarshotCoreTests/Fakes`:

- `FakeRecordingInput` (`final class`, `@unchecked Sendable`, NSLock):
  `deviceName` ("Test Microphone"), counters `starts`, `stops`, `ends`, an
  ordered `calls: [String]`, and `failNextStarts(_ n: Int)` (each scripted
  start throws a test error).
- `FakeFLACEncoder` (`final class`, `@unchecked Sendable`): mode
  `.matchWAV` (writes `"fLaC"` plus the WAV's data bytes to the destination
  and returns the WAV's frame count from its header), `.fail`,
  `.returnFrames(Int64)`; records `(source, destination)` per call.

`RecorderHarness` (Support) builds `MeetingRecorder` on a temp root with
these fakes, `FakeClock`, `TimeZone(identifier: "UTC")`, a `MemoryLogSink`,
a settable free-space value (default 10 GB), a protector that records each
URL with the file names present at the time of the call, and collects
`onStopRequest` reasons. `sine(seconds:)` gives Int16 samples at 16 kHz,
amplitude 16384.

App tests: Swift Testing, `iOS/Tests`, `@MainActor`, `.serialized`,
`@testable import EarshotiOS`, no `import EarshotCore`.

### 6.1 Brief criteria

| Criterion | Tests |
|---|---|
| Record, pause and stop, with a title field, elapsed time and an input level | Core `MeetingRecorderTests.startCreatesInPersonMeeting`, `pauseAndResumeRestartCapture` (pause → `stops == 1`, phase paused, appends dropped; resume → `starts == 2`, recording), `elapsedCountsRecordedAudioOnly` (1 s, pause, 1 s delivered while paused, resume, 1 s → `elapsedSeconds == 2`, WAV data 64000 bytes), `titleEditedDuringRecordingIsSaved` (start "Weekly sync", `setTitle("Weekly sync notes")`, stop → `meeting.json` title "Weekly sync notes", folder name still `..._weekly-sync`), `levelFollowsInput` (half-scale sine → `takeLevel().peakDB` within 0.1 of -6.02; next take silent), `stopWritesEndedRecord` (3 s, clock advanced 5 s → `ended_at` = start + 5 s, `duration_sec` 3, `stop_reason` "manual"; `stops == 1`, `ends == 1`); `RecordingTypesTests.elapsedText` (0 → "0:00", 59.9 → "0:59", 61 → "1:01", 3599 → "59:59", 3600 → "1:00:00", 7322 → "2:02:02", -1 and NaN → "0:00"). App `RecorderModelTests.recordsInPersonMeetingAsFLAC` (below). The view's title field, elapsed text, meter and buttons: read by the verifier in `PhoneHomeView.swift`. |
| 16 kHz mono FLAC to `far_remote.flac` in a new meeting folder in the app container, with `meeting.json` (mode `in-person`) | Core `startCreatesInPersonMeeting` (folder `2026-11-28_090000_weekly-sync` under the root; `meeting.json` equals, key by key in the CLI's order: title "Weekly sync", profile "iphone", mode "in-person", far_device "Test Microphone", near_device null, sample_rate 16000, far_channels "1", near_channels null, started_at "2026-11-28T09:00:00+0000", ended_at null, duration_sec null, stop_reason null, files {far_remote "far_remote.wav", near_me null, monitor_stereo null}; marker and `far_remote.wav` exist), `startTwiceInOneSecondMakesNewFolder` (`..._weekly-sync-2`); `WAVRecordingWriterTests.headerIsPinned` (`header(dataBytes: 0)` and `header(dataBytes: 32000)` equal literal 44-byte arrays); `RecordingFinisherTests.finishEncodesAndRemovesWAV` (`.encoded(frames: 48000)`; `far_remote.flac` holds the fake's bytes; no WAV, no marker, no temp file; `files.far_remote` "far_remote.flac"; every other field and its order unchanged); `RecordingTypesTests.phoneMeetingsRoot`. App `FLACFileEncoderTests.encodesWAVTo16kMonoFLAC` (a hand-built 1.5 s 440 Hz WAV → `AudioFileReader`: format "flac", 16000 Hz, 1 channel, length within 1600 of 24000, returned frames within 1600 of 24000, RMS within 1 dB of the source; the measured difference is printed in the expectation message) and `RecorderModelTests.recordsInPersonMeetingAsFLAC` (`forTesting(root: temp, freeBytes: 10 GB, permission: "granted")`, title "Weekly sync", start, `deliverForTesting(seconds: 2)`, stop → one folder ending `_weekly-sync`; `meeting.json` via `JSONSerialization`: mode "in-person", stop_reason "manual", duration_sec 2, files.far_remote "far_remote.flac"; `far_remote.flac` reads as flac, 16000 Hz, 1 channel, length within 1600 of 32000; no `far_remote.wav`, no `.earshot-recording`). |
| Recording continues in the background with the phone locked (audio background mode) | Core `IOSAppConfigTests.backgroundModesIsAudioOnly` (`UIBackgroundModes == ["audio"]`), `entitlementsStayEmpty` (the iOS entitlements plist is an empty dict). App `RecordingInfoPlistTests.backgroundAudioModeOnly` (bundle's `UIBackgroundModes == ["audio"]`). Device R2. |
| An interruption pauses, and recording resumes into the same meeting when it ends | Core `MeetingRecorderInterruptionTests.interruptionPausesAndResumesSameMeeting` (1 s, began → interrupted(autoResume: true), `stops == 1`, notice `waitingForInterruption`, 1 s delivered and dropped, ended(shouldResume: true) → recording, `starts == 2`, 1 s; stop → one folder, `duration_sec` 2, WAV 2 s), `endedWithoutResumeHintWaitsForResume` (→ interrupted(false), `tapResumeAfterInterruption`, `starts == 1`; `appBecameActive` changes nothing; `resume()` → recording), `failedRestartRetriesWhenActive` (`failNextStarts(1)`, ended(true) → interrupted(true) with `couldNotResume`; `appBecameActive` → recording, `starts == 3`), `interruptionWhilePausedStaysPaused`, `pauseDuringInterruptionStopsAutoResume` (interrupted(true), `pause()`, ended(true) → paused, `starts == 1`), `inputChangeRestartsCapture` (recording → `calls` ends with stop, start; still recording; with a failing start → interrupted(true), `couldNotResume`), `inputChangeWhenPausedDoesNothing`, `mediaServicesResetWaitsForResume` (→ interrupted(false); ended(true) changes nothing), `controlsWhenIdleDoNothing` (every control on idle: no input calls; `stop()` → `.notRecording`). Device R3. |
| A recording survives the app being killed: what was captured is a valid file and the meeting appears in the list | Core `WAVRecordingWriterTests.headerTracksEveryAppend` (after each of 5 appends of 1600 frames, bytes 4..<8 and 40..<44 match the file size, and `AudioHeader.durationSeconds` equals frames / 16000), `repairFixesStaleHeaderAndTornSample` (writer with 16000 frames; 3201 raw bytes appended behind it → `repair` returns 17600, file size 35244, sizes match), `repairRefusesForeignFiles` (48 kHz WAV, a WAV with a LIST chunk, "fLaC" bytes, 10 bytes → `.notARecording`, files unchanged), `createRefusesExistingFile`, `appendAfterCloseThrows`, `closeIsIdempotent`; `RecordingFinisherTests.killedRecordingIsValidBeforeRecovery` (recorder started, 2.5 s appended, never stopped: `AudioHeader.durationSeconds(of: wav) == 2.5`; `MeetingLibrary` scan of the root lists the folder with title "Weekly sync"), `recoverFinishesKilledRecording` (same, plus 3 torn bytes and the WAV's modification date set to start + 40 s → one `RecoveredRecording` with `.encoded(frames: 40001)` (see the note below the table), `wasCutShort` true; `meeting.json` ended_at start + 40 s, duration_sec 2, stop_reason "interrupted", files.far_remote "far_remote.flac"; scan lists it with `hasEnded`, its audio is `far_remote.flac`, and `LibraryPending.select` includes it), `recoverAfterKillDuringFinish` (parameterized over the states: marker + ended record + WAV + stale `.far_remote.flac.tmp-X.flac`; marker + WAV + FLAC; marker + FLAC only; marker + no audio; marker + header-only WAV → outcomes `.encoded`, `.encoded`, `.encoded`, `.discarded`, `.discarded`; afterwards no marker, no temp file, no WAV where encoded, folder gone where discarded), `recoverWithoutRecordWritesOne`, `finishTwiceIsAlreadyFinished`. Device R4. |
| The meeting folder is excluded from backup and protected until first unlock | Core `MeetingRecorderTests.protectsFolderBeforeWritingFiles` (the protector saw the folder URL with no files in it, once). App `RecorderModelTests.recordsInPersonMeetingAsFLAC` also checks `DeviceFileProtection.isExcludedFromBackup` on the meeting folder and on the root; `recordingFolderIsProtectedUntilFirstUnlock` (disabled in the simulator with step 11's reason: `protection(of:)` is `.completeUntilFirstUserAuthentication` for the folder and for `far_remote.flac` and `meeting.json`). Device R6. |
| The microphone permission prompt has a plain usage string; denial shows how to enable it | Core `IOSAppConfigTests.microphoneUsageIsPlain` (non-empty, contains "microphone", no em-dash), `RecordingTypesTests.microphoneGate` (all three), `deniedMessageSaysHowToEnable` (contains "Open Settings" and "Microphone"). App `RecordingInfoPlistTests.microphoneUsageIsPlain`, `RecorderModelTests.deniedMicrophoneShowsSettingsHint` (`permission: "denied"` → after `startTapped()`, `microphoneDenied`, `startErrorText` contains "Open Settings", the root holds no meeting folder). The Open Settings button: read in `PhoneHomeView.swift`. Device R1. |
| Checklist items: a 2-hour locked recording, an interrupting call, low storage | `apps/LIVE-CHECKLIST.md` section "Step 13: iPhone recording" holds R1 to R8 as written in section 7 (grep). |

Note on `recoverFinishesKilledRecording`: 2.5 s is 40000 frames; the 3
torn bytes add one whole frame and a torn byte, so the repaired count is
40001 and the expected outcome is `.encoded(frames: 40001)`.

### 6.2 Criteria added by this plan

| Criterion | Tests |
|---|---|
| Low storage refuses a start, warns, and stops with the audio kept | Core `MeetingRecorderTests.startRefusedWhenStorageLow` (150 MB → `.notEnoughSpace`, root empty, no input call; nil free space → starts), `lowStorageWarnsThenRequestsStop` (300 MB: 10 s → notice nil; 150 MB: next 10 s → `storageLow`; 40 MB: next 10 s → `onStopRequest` called once with `lowStorage`, more audio does not call it again; `stop()` → `.saved(... reason: .lowStorage)`, `stop_reason` "low-storage"), `fileLimitRequestsStop` (`maxDataBytes: 32000`, 1.5 s delivered in 0.5 s chunks → one `recorderExited` request, WAV 32000 data bytes, `stop()` reason `recorderExited`); `RecordingTypesTests.storageLevels` (nil, 200 MB, 199,999,999, 50 MB, 49,999,999). |
| A failed start or a recording with no audio leaves nothing behind | Core `MeetingRecorderTests.startFailureLeavesNoFolder` (`failNextStarts(1)` → `.couldNotStartMicrophone`, root empty, `ends == 1`, phase idle, a second start works), `stopWithNoAudioDiscardsFolder` (→ `.discarded`, root empty), `startWhileRecordingIsRefused`. |
| Encoding failure keeps the audio | Core `RecordingFinisherTests.encodeFailureKeepsWAV` (`.fail` → `.keptWAV(.encodeFailed)`, WAV kept, no temp, no marker, `files.far_remote` "far_remote.wav"), `lengthMismatchKeepsWAV` (`.returnFrames(frames - 1601)` → `.lengthMismatch`; `frames - 1600` → `.encoded`). |
| Recovery touches only this app's unfinished folders | Core `RecordingFinisherTests.recoverLeavesUnmarkedFolders` (a CLI-style folder with `far_remote.wav` and an ended `meeting.json`, a hidden folder with the marker, and an `excluding` folder with the marker: all byte-for-byte unchanged, encoder never called), `unreadableRecordIsLeftAlone` (`meeting.json` "not json" → encoded, `meeting.json` bytes unchanged). |
| No title, path or device name in a log line | Core `MeetingRecorderTests.logsCarryNoContent` (a full start, interruption, resume, stop: every `MemoryLogSink` entry lacks "Weekly", "weekly-sync", the root path and "Test Microphone"). |
| User-facing texts are plain | Core `RecordingTypesTests.messagesArePlainAndDistinct` (every `RecordingNotice` and `RecordingStartError` message non-empty, distinct, no em-dash, matches section 4.2's table). |
| Disk space use is declared | Core `IOSAppConfigTests.privacyManifestDeclaresDiskSpace` (exactly one `NSPrivacyAccessedAPICategoryDiskSpace` entry with reasons `["E174.1"]`; the file-timestamp and user-defaults entries unchanged). App `RecordingInfoPlistTests.manifestDeclaresDiskSpace` (the bundled manifest, same check). |
| The helpers behave | Core `RecordingTypesTests.setFilesKeepsPosition` (record with an extra trailing key: `files` stays in place, the extra key stays last), `pcm16LevelScale` (`Int16.max` → peak within 0.001 dB of 0; `Int16.min` → 0 dB; zeros → silent). |

`make check` passes with every existing test unchanged.
`ChannelFileWriterTests` and `CaptureAnalysisTests` (Mac) still pass after the
move, unchanged.

## 7. Verification

In the sandbox (repo root):

```sh
make check
swift test --package-path apps/EarshotCore --filter 'WAVRecordingWriterTests|MeetingRecorderTests|MeetingRecorderInterruptionTests|RecordingFinisherTests|RecordingTypesTests|IOSAppConfigTests'
python3 -I apps/ci/apple_config.py --check
grep -rn "import EarshotCore" apps/Shared/Tests apps/iOS/Tests apps/macOS/Tests      # expect nothing
git diff --stat origin/apps -- .github apps/project.yml apps/ci apps/*/Support/*.entitlements bin python tests etc install.sh   # expect nothing
git diff -M --stat origin/apps -- apps/macOS apps/Shared/Sources/Audio               # two renames, ChannelFileWriter's import change only
grep -rn "didBecomeInactiveNotification\|resumptionRecommendation\|AVAudioRecorder" apps/iOS apps/Shared   # expect nothing
grep -rn "volumeAvailableCapacity" apps/EarshotCore                                   # expect nothing (app layer only)
grep -rn "earshot.debug.free-bytes" apps/iOS                                         # both keys only inside #if DEBUG
grep -n "Step 13: iPhone recording" apps/LIVE-CHECKLIST.md
```

The verifier also reads `AudioEngineInput`, `AudioSessionEvents`,
`FLACFileEncoder`, `RecorderModel` and `PhoneHomeView` against sections 4.6,
5.6 to 5.9, since only CI compiles them: the tap never calls the recorder
synchronously, every `beginBackgroundTask` is balanced, `live()` makes no
AVAudioSession call, the meetings root is protected before recovery, and no
log line interpolates a String.

CI's macOS job (`make check-apple`) proves: both apps compile with the moved
audio files; on the iOS simulator `RecordingInfoPlistTests`,
`FLACFileEncoderTests` and `RecorderModelTests` pass (FLAC encoding through
ExtAudioFile works on iOS, the end-to-end record-stop-finish path writes
`far_remote.flac` into an excluded folder), with
`recordingFolderIsProtectedUntilFirstUnlock` skipped; the Mac tests,
including `ChannelFileWriterTests`, pass unchanged; the Release iOS build
excludes the DEBUG support. No host action.

Device checks for the operator (the verifier lists them as UNVERIFIED). The
implementer adds them verbatim to `apps/LIVE-CHECKLIST.md` as a new section
"## Step 13: iPhone recording" after the step 12 section:

- [ ] R1, permission. Install fresh, finish setup, tap Record. → the
      microphone prompt shows "earshot records the room through the
      microphone so your meeting can be transcribed." Tap Don't Allow. →
      "earshot is not allowed to use the microphone. Tap Open Settings and
      turn on Microphone." with Open Settings; it opens earshot's page in
      Settings. Turn Microphone on, return, tap Record. → recording starts.
- [ ] R2, 2 hours locked. Type a title, tap Record, lock the phone, leave it
      for 2 hours in a room with talk (a podcast on another device is fine).
      Unlock, open earshot. → still recording, elapsed about 2:00:00, the
      meter moves. Tap Stop. → "Saving" briefly, then the row shows the
      title, the date and about 2:00:00. In Xcode, Window > Devices and
      Simulators > earshot > Download Container; in the container's
      `Library/Application Support/Meetings/<folder>` run `afinfo
      far_remote.flac`. → flac, 1 ch, 16000 Hz, about 7200 s; no
      `far_remote.wav` or `.earshot-recording`; `meeting.json` has mode
      `in-person` and stop_reason `manual`.
- [ ] R3, an interrupting call. Record, lock the phone, call it from another
      phone, answer, talk 30 s, hang up, wait 30 s, unlock and open earshot.
      → one meeting; report whether the recording resumed by itself after
      the call (elapsed grew while locked) or only when earshot was opened
      (iOS may refuse a background restart). Repeat with earshot open on
      screen. → it resumes on its own when the call ends. With "Incoming
      calls: Banner" set, a declined call does not pause the recording.
- [ ] R4, killed. Record for 1 minute, swipe earshot away in the app
      switcher, reopen. → "A recording that was cut short when earshot
      closed has been saved." and the meeting is listed with about 1:00.
      Download the container. → `far_remote.flac` reads with `afinfo`;
      `meeting.json` stop_reason `interrupted`.
- [ ] R5, low storage. Run from Xcode (Debug) with the launch argument
      `-earshot.debug.free-bytes 150000000` and tap Record. → "There is not
      enough free space to record. Free at least 200 MB and try again." and
      no new row. Run again with only
      `-earshot.debug.free-bytes-after-start 40000000`, tap Record and talk.
      → within about 10 s the recording stops with "The recording stopped
      because storage is almost full. What was recorded is saved." and the
      meeting is listed with its audio.
- [ ] R6, file protection. Run the EarshotiOS tests (Cmd-U) on the phone. →
      `recordingFolderIsProtectedUntilFirstUnlock` runs (not skipped) and
      passes.
- [ ] R7, input changes. While recording, plug in and remove wired
      headphones, and connect and disconnect AirPods. → the recording keeps
      going (at most a short gap); the room mic is still used (talk near the
      phone, not the headset).
- [ ] R8, pause. Record 30 s, Pause for 30 s (elapsed stops), Resume for
      30 s, Stop. → one meeting of about 1:00, and `afplay far_remote.flac`
      (after Download Container) has no paused part.

## 8. Deviations

- **The capture file is WAV, encoded to FLAC at stop.** The brief says audio
  "is written as 16 kHz mono FLAC to `far_remote.flac`". The finished
  meeting has exactly that; while recording (and after a kill until the
  next launch) the audio is `far_remote.wav`, because the kill criterion
  needs a file valid at every moment (section 2.4).
- **Resume after a call is retried on becoming active** when iOS refuses a
  background restart (section 2.3). The brief's "resumes into the same
  meeting" holds, possibly only once earshot is opened.
- **New `stop_reason` value `low-storage`**, and `duration_sec` is recorded
  audio time on the iPhone (the CLI's is wall time; it has no pause).
- **`ChannelFileWriter` and `AudioFileReader` move to `Shared/Sources/Audio`**
  (Mac code touched only by the move and one `#if os(macOS)`), so the
  iPhone uses the FLAC writer CI already proved.
- **A minimal recordings list** on the iPhone's main screen, so "the meeting
  appears in the list" is visible before step 15 builds the library.
- **The iPhone privacy manifest gains `NSPrivacyAccessedAPICategoryDiskSpace`
  (`E174.1`).**
- **The low-storage check is tested on a device through a DEBUG-only launch
  argument**, not by filling the phone.
- **`apps/DESIGN.md`** (agent contracts only; section 2 untouched):
  - 4.2: the `.earshot-recording` row in the file table; "Writes are
    atomic" notes that recorded audio is streamed.
  - 4.3: "Pinned by step 13": the capture file and its finishing order,
    `meeting.json` on the iPhone (fields, `duration_sec`, stop reasons),
    where meetings live, empty recordings, interruptions.

## 9. Out of scope

- Uploading on stop, job state, the transcript, notifications: step 14.
  Step 14 must not upload a folder for which `RecordingFinisher.isUnfinished`
  is true, and must run after launch recovery.
- The full library (search, rename, delete, summaries, status per job):
  step 15. Sharing and audio retention: step 16.
- A Live Activity or lock-screen controls; a recording indicator beyond
  iOS's own microphone indicator.
- Choosing the input (always the built-in mic), Bluetooth or USB mics.
- Recording into a context folder (`business/`, `personal/`) on the iPhone.
- The Mac recorder (step 19), which can reuse `WAVRecordingWriter` and
  `RecordingFinisher` if it wants the same crash safety.
- The detector follow-ups from step 18's G3 result (step 19).

## Orchestrator decisions (dark mode, 2026-11-30)

The operator asked for the recommended option on each open question.

1. **Crash safety: WAV with a live header, FLAC at stop or next launch**
   (section 2.4), over live FLAC, segments or AVAudioRecorder.
2. **Interruption policy:** auto-resume on `.ended` with `.shouldResume`;
   without it, or after a media services reset, wait for Resume; a refused
   restart is retried on every `didBecomeActive`. `setPrefersNoInterruptionsFromSystemAlerts(true)`.
3. **Legacy `interruptionNotification` only**, because the deployment target
   is iOS 26 and the iOS 27 lifecycle notifications may not exist in CI's SDK.
4. **Elapsed time and `duration_sec` are recorded audio**, pauses excluded.
5. **Stop reasons:** `manual`, `interrupted` (recovered after a kill),
   `low-storage` (new), `recorder-exited`.
6. **Storage thresholds:** refuse to start below 200 MB free, warn below
   200 MB, stop below 50 MB, checked every 10 s of audio.
7. **Audio session:** `.playAndRecord`, mode `.default`, no Bluetooth
   option, built-in mic preferred.
8. **Meetings live in `<Application Support>/Meetings`**, no context folders;
   the root and each folder are excluded from backup and protected.
9. **A minimal recordings list** on the main screen until step 15.
10. **Move `ChannelFileWriter` and `AudioFileReader` to Shared** rather than
    duplicate them.
11. **Privacy manifest declares disk space (`E174.1`).**
12. **A failed encode keeps `far_remote.wav`** as the meeting's audio; it is
    not retried.
13. **A recording with no audio is removed.**
14. **The title can be edited while recording**; it reaches `meeting.json`,
    and the folder name keeps the title from the start.
15. **A DEBUG-only launch argument fakes free space** for device check R5.
16. **No new entitlement.**

- **(Orchestrator, after verification.)** Accepted on the first verify
  round. Carried forward to step 14, not fixed here:
  - A kill in the microseconds between creating `far_remote.wav` and
    writing its 44-byte header leaves an empty WAV and no `meeting.json`
    that the library lists. Step 14 must not upload it; treating a WAV under
    44 bytes as discardable at recovery is the cleaner fix.
  - `RecordingFinisher.swift:121` falls back to `Date()` when the WAV's
    modification date cannot be read; route it through the injected clock.
  - No test pins the order of the finishing steps (the verifier confirmed it
    by a kill at every stage).
  - Older EarshotCore suites leave `earshot-test-*` folders in `/tmp`; a
    later step should make them clean up.

