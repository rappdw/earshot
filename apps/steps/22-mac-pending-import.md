# Step 22: Mac pending backlog and bundle import

No operator decision is needed and no section 2 decision changes. The open
questions took the recommended option and are listed under "Orchestrator
decisions (dark mode, 2026-12-01)" at the end. **No entitlement, privacy
manifest, `project.yml` or workflow change; no host action.** Two `Info.plist`
keys are added to the Mac app (allowed by the brief). `apps/DESIGN.md`
changed: new paragraphs in 4.3 (upload conversion) and 4.4 (Mac import), a
rewritten "Which meetings" paragraph in 4.11, and a new section 4.13 (pending
backlog). Section 8 lists them.

The shapes that matter most:

- **Transcribe hands a CLI or iPhone meeting to step 20's `MacTranscriber`**,
  which "takes" it: a new `transcribe(id:)` adds it to an in-memory request
  set and runs a pass with a retry. After a relaunch a taken meeting is
  recognised by an app-written job state (`started_at`), the same rule 4.12
  uses for summaries. Routing is step 20's rule with `mode` from
  `meeting.json` (missing means call): both channels to `/v1/calls`, one
  channel to `/v1/transcriptions` as `ROOM`, `REMOTE` or the user's name.
- **Conversion happens inside the job's submit**, in two new `JobSpec`s that
  wrap the existing ones: the request key still reads the original file (so
  the CLI and the app resume each other), and the upload reads a 16 kHz mono
  FLAC written into the container. The original is never opened for writing.
  The decision (convert or not), the length check and the cleanup are in
  EarshotCore; the AVFoundation converter is a thin Mac class.
- **Opened documents arrive through SwiftUI's `onOpenURL`** on the library
  `Window` scene, with `handlesExternalEvents` so a closed window opens. Drag
  and drop uses `dropDestination`. No `DocumentGroup`, no
  `application(_:open:)`.
- **Import is step 07's `MeetingBundle`**, wrapped by `MacBundleImporter`
  (preview first, then the context, then import with collision handling).

## 1. Outcome

The library sidebar gains a "Pending" item with a count. It lists every
meeting with channel audio and no transcript, as `earshot pending` does, each
with its length and size in MB, call or in person, and its transcription
status. Each row offers Transcribe, Ignore and Delete Recording… (with the
library's confirmation). Transcribe sends a CLI or iPhone meeting to earmark:
a call with both channels to `/v1/calls`, anything else to
`/v1/transcriptions`; `.wav` audio (and any FLAC that is not 16 kHz mono) is
first converted to 16 kHz mono FLAC in the app's container, and the original
file is left untouched. Ignore writes `.earshot-ignore`; a "Show Ignored"
switch lists ignored meetings with Stop Ignoring.

The Mac app declares the `.earshotmeeting` type exactly as the iPhone does and
claims it as Owner. Opening a bundle from Finder, the Dock, AirDrop, or
dropping it on the library window opens a sheet in the library window: an
invalid bundle is explained and nothing is written; a valid one shows its
title and asks where to save it (Business, Personal, Meetings folder). A
collision is explained with "Import as Copy". After import the library shows
the meeting selected. An iPhone recording without a transcript lands in
Pending.

`apps/ci/parse_swift.sh` runs `swiftc` with `TMPDIR` set to its own temporary
folder, removed on exit.

## 2. Findings

### 2.1 The code as it is (read)

- `LibraryPending.select(from:now:includeIgnored:recording:)` gives
  `PendingMeeting` (entry, usable channel audio, `audioBytes`,
  `durationSeconds`, `mode` defaulting to `.call`, `isIgnored`) and
  `hiddenIgnoredCount`. `LibraryEntry.durationSeconds` is `meeting.json`'s
  `duration_sec`, else the longest channel header length (`AudioHeader`), as
  the CLI does with ffprobe. `MeetingFolder.markIgnored()` and
  `clearIgnored()` exist (step 06).
- `MacTranscriber.performPass` skips any entry whose readable record lacks
  `profile == "mac"` before it computes an id, so CLI and iPhone meetings are
  never seen (and their rows never exist). `MacTranscriptionRoute.choose`
  takes a `MeetingRecord` and uses only `record.isInPerson` (`mode ==
  "in-person"`). `TranscriptionJob` and `CallJob` use one URL for both the
  request key and the upload; the multipart file name is the URL's last path
  component (or `TranscriptionOptions.filename`). `JobRunner.run` saves a
  `.submitting` state with `started_at` before it calls `spec.submit`, and an
  error that is not an `EarmarkError` thrown from `submit` leaves `run`
  unchanged (the state stays `.submitting`). `PhoneTranscriber.classify`
  turns an unknown error into `.failed(.couldNotSave)`, which is the wrong
  message for a conversion failure, so the transcriber maps conversion errors
  itself before calling it.
- `sweepStaging` removes only regular files directly in
  `Transcription/Uploads`; a `convert-*` folder would never be removed.
- `reserveForDeletion(id:)` / `endReservation(id:)` (step 21) are the atomic
  "no job runs and none may start" guard. Ignore reuses them.
- `MacMeetingEditor.delete(key:)` holds every delete rule and refusal. The
  pending view's Delete Recording calls the library model's `delete(key:)`.
- `MeetingBundle.inspect(_:)` checks everything and writes nothing;
  `importBundle(_ source:into:context:onCollision:)` re-checks, then copies into
  a hidden `.import-<UUID>` folder in the destination's parent and moves it into
  place. Nothing removes an `.import-*` left by a crash.
- `FLACFileEncoder` refuses anything but 16 kHz mono input.
  `ChannelFileWriter(url:inputSampleRate:)` takes mono Float32 at any rate and
  ExtAudioFile resamples to 16 kHz FLAC (step 19 proved it with 48 kHz input).
- The CLI's WAVs are `pcm_s16le` at `EARSHOT_SAMPLE_RATE` (default 48000)
  with the input's channel count (`bin/earshot` lines 697 to 705, no `-ac`);
  `earshot clean` compresses to FLAC with no `-ac`/`-ar`
  (`python/meetings.py` `compress_wav`). So CLI audio can be 48 kHz stereo in
  either container, and a 2-hour 48 kHz stereo WAV (about 1.4 GB) exceeds
  earmark's default 1024 MiB upload cap (contract line 49) unless converted.
- `python/transcribe.py` `convert_for_upload` converts every channel with
  `ffmpeg -ac 1 -ar 16000 -c:a flac` into a temp file named
  `<channel>.flac` and uploads that; `request_key` hashes the original's
  basename, size and whole-second mtime.
- `bin/earshot` `cmd_pending`: lists `dir`, length (`HH:MM:SS`, `?` when
  unknown) and `MB` (`bytes / 1e6` formatted `.0f`), asks
  transcribe / delete recording / ignore / quit per meeting. Ignore writes an
  empty `.earshot-ignore`; delete asks a second confirmation and `rm -rf`s the
  folder after checking it looks like a meeting. `python/meetings.py`
  `cmd_pending` notes "N ignored meeting(s) hidden (--all to show)".
- The macOS `Info.plist` has no type keys; the iPhone's has the
  `UTExportedTypeDeclarations` entry and `IOSShareTypeTests` pins it.
  `apps/ci/apple_config.py` does not police `Info.plist` keys; the five Mac
  entitlements are unchanged.
- `apps/LIVE-CHECKLIST.md` Mac labels in use: C, D, L, M, O, P, R, S, T. This
  step uses **B** (backlog) and **I** (import).

### 2.2 Apple documentation (DocC JSON from
`developer.apple.com/tutorials/data/documentation/...`, fetched 2026-12-01)

- `NSApplicationDelegate.application(_:open:)`: "AppKit calls this method when
  your app is asked to open one or more URL-based resources ... The list can
  also include URLs for documents for which your app does not have an
  associated NSDocument class. You configure document types ... by adding the
  CFBundleDocumentTypes key". So document opens are URL-open events.
- `Scene.handlesExternalEvents(matching:)`: SwiftUI routes an external URL to
  an open scene that prefers or allows it (view modifier
  `handlesExternalEvents(preferring:allowing:)`), else creates "a new instance
  of the first scene" whose `matching` conditions match the URL's
  `absoluteString`; `"*"` matches anything. `onOpenURL(perform:)` receives
  the URL in the scene SwiftUI routed it to. Together these open the library
  `Window` (a single-instance scene) when it is closed and deliver the URL to
  it.
- "Accessing files from the macOS App Sandbox": the system extends the
  sandbox to items the user chooses in open panels or drags to the app's Dock
  icon, "as if you called startAccessingSecurityScopedResource"; a
  `com.apple.security.files.user-selected.read-write` app needs nothing more.
  Finder opens and drags into a window are the same user-intent grant.

### 2.3 Probes (Swift 6.0.3, Linux, `-swift-version 6`)

- `(Double(bytes) / 1e6).rounded(.toNearestOrEven)`: 2,500,000 gives 2,
  3,500,000 gives 4, 1,499,999 gives 1, 1024 gives 0, matching Python's
  `f"{x:.0f}"` (`2 4 2 1` for 2.5, 3.5, 2.5e6/1e6, 1499999/1e6).
- `PropertyListSerialization` on Linux reads an XML plist holding
  `$(EARSHOT_BUNDLE_ID_PREFIX)` strings verbatim, and `NSDictionary.isEqual`
  compares two parsed dictionaries correctly (used by the plist test).
- `swiftc -parse` leaves one `TemporaryDirectory.*` folder in `$TMPDIR` per
  call (seen in a fresh folder). `TMPDIR` pointing at a folder that does not
  exist makes `swiftc` fail with `couldNotFindTmpDir`, so the script must
  create the folder before exporting it.
- FLAC STREAMINFO (as `AudioHeader.flac` reads it): sample rate is the 20 bits
  from byte 18; channels minus one are bits 3 to 1 of byte 20
  (`((b[20] >> 1) & 0x07) + 1`). WAV `fmt ` body: channels are the
  little-endian UInt16 at offset 2, sample rate the UInt32 at offset 4.

### 2.4 Dead ends

- **`DocumentGroup`**: makes a document window per file and needs a
  `FileDocument`; an import is one action, not an open document.
- **Implementing `application(_:open:)` in `MacAppDelegate` as well as
  `onOpenURL`**: with an `NSApplicationDelegateAdaptor`, the delegate's method
  can take the event before SwiftUI's routing, and then the window is not
  opened. Implement only `onOpenURL`. If device check I4 fails (no sheet when
  the window was closed), the fallback is `application(_:open:)` feeding the
  same queue; that is a follow-up, not this step.
- **Uploading the CLI's WAV as is**: a long 48 kHz stereo recording is over
  earmark's cap, and the brief asks for FLAC.
- **Converting into the meeting folder** (as `earshot clean` does): the brief
  says the original stays untouched, and a new file there would change what
  the CLI and the library see.
- **Using the converted file for the request key**: it is new each time, so
  the key would change at every pass and no job could ever resume.
- **A new `TranscriptionProblem` case for conversion**: not needed; existing
  `.unreadableAudio` and `.couldNotStage` say the right thing, and adding a
  case widens a public enum the iPhone also switches over.

### 2.5 Not checkable here

Everything under `apps/macOS` and `apps/Shared` (CI's macOS job compiles it),
AVFoundation conversion (CI test, then device), Launch Services registration
of the type, Finder/Dock/AirDrop opening, `onOpenURL` routing, drag and drop,
and sandbox access to `~/Downloads` (device checks, section 7.3). Planned from
the Apple pages above and from step 19's proven FLAC writer.

## 3. Files

### EarshotCore, `Sources/EarshotCore/`

| File | Change |
|---|---|
| `UploadConversion.swift` | New. `UploadAudioConverting`, `UploadConversionReport`, `UploadConversionError`, `NoUploadConverter`, `UploadConversion` (decision, prepare, cleanup), `ConvertingTranscriptionJob`, `ConvertingCallJob`. |
| `AudioHeader.swift` | Add `AudioFormatSummary` and `AudioHeader.format(of:)`. `durationSeconds` unchanged. |
| `MacTranscriptionRoute.swift` | Add `choose(folder:isInPerson:userName:)`; the record overload calls it. |
| `MacTranscriber.swift` | Environment gains `converter`; `transcribe(id:)`, `withdraw(id:)`; scope rule for taken meetings; converting specs for them; conversion errors mapped; `convert-*` folders swept. |
| `MacPending.swift` | New. `MacPendingRow`, `MacPendingList`, `MacPendingRowActions`, `MacPendingError`, `MacPendingActions`. |
| `MacBundleImport.swift` | New. `MacBundleImporter`, `MacBundlePreview`, `MacBundleImported`, `MacBundleImportFailure`. |
| `MeetingBundle.swift` | Add `public static let importStagingPrefix = ".import-"` and use it where the literal is today. No behaviour change. |

### EarshotCore tests, `Tests/EarshotCoreTests/`

New files: `UploadConversionTests.swift`, `AudioHeaderFormatTests.swift`,
`MacTranscriberTakeTests.swift`, `MacTranscriberConversionTests.swift`,
`MacPendingRowTests.swift`, `MacPendingActionsTests.swift`,
`MacBundleImporterTests.swift`, `MacBundleTypeTests.swift`,
`Fakes/FakeUploadConverter.swift`, `Support/MacPendingFixtures.swift`
(an `extension MacTranscriberHarness` with builders, below).

One support file is extended, no test is edited:
`Support/MacTranscriberHarness.swift`'s `transcriber(policy:timeZone:)` gains a
last parameter `converter: (any UploadAudioConverting)? = nil` passed to the
environment (nil means the environment's default). Every existing call keeps
compiling and behaving the same.

### Mac app (CI compiles), `apps/macOS/`

| File | Change |
|---|---|
| `Support/Info.plist` | Add `UTExportedTypeDeclarations` (identical to iOS) and `CFBundleDocumentTypes` (4.4). |
| `App/Transcription/UploadAudioConverter.swift` | New. AVFoundation converter; Foundation-typed `convert(source:destination:)` plus the `UploadAudioConverting` conformance. |
| `App/Transcription/MacTranscriptionModel.swift` | `make(...)` gains `converter: any UploadAudioConverting = NoUploadConverter()` (last); `live` passes `UploadAudioConverter()`. New `noteWorkStarted()` (calls `holdActivityWhileBusy`). |
| `App/Library/MacPendingModel.swift` | New. Observable pending list, rows, actions, show-ignored switch. |
| `App/Library/MacPendingView.swift` | New. The pending list and its row buttons and confirmation. |
| `App/Library/MacLibraryModel.swift` | `static let pendingSectionID = "pending"`; `selectSection` accepts it; the section reset in `scanOnce` exempts it; `@ObservationIgnored var onScan: (@MainActor (LibraryScan) -> Void)?` called after each successful scan; `func reveal(key:) async` (below). |
| `App/Library/MacLibraryView.swift` | Sidebar "Pending" row; content shows `MacPendingView` when it is selected and not searching; `dropDestination(for: URL.self)`; the import sheet. |
| `App/Import/MacBundleImportModel.swift` | New. The import queue and stages. |
| `App/Import/BundleImportSheet.swift` | New. The sheet. |
| `App/EarshotMacApp.swift` | `onOpenURL`, both `handlesExternalEvents`, the two new models in the environment. |
| `App/MacAppDelegate.swift` | Owns `pending: MacPendingModel` and `importer: MacBundleImportModel`; wires them. |
| `Tests/UploadAudioConverterTests.swift` | New (CI). |
| `Tests/MacDocumentTypeTests.swift` | New (CI). |

### CI scripts

| File | Change |
|---|---|
| `apps/ci/parse_swift.sh` | Own temporary folder for `TMPDIR` and the file list, removed by the trap. |
| `apps/ci/test_parse_swift.py` | New. Runs the script with a fake `swiftc`. Picked up by `make lint`'s `unittest discover`. |

### Docs

- `apps/LIVE-CHECKLIST.md`: Mac items B1 to B9 and I1 to I8 (section 7.3), under
  the Mac section, after the L items.
- `apps/DESIGN.md`: done by this plan (section 8).

## 4. Interfaces

### 4.1 `AudioHeader.swift`

```swift
public struct AudioFormatSummary: Sendable, Equatable {
    public enum Container: String, Sendable { case flac, wav }
    public let container: Container
    public let sampleRate: Int
    public let channels: Int
}
extension AudioHeader {
    /// From the header only (at most 64 KB read, symlinks followed). FLAC:
    /// STREAMINFO rate and channels (same block checks as durationSeconds).
    /// WAV: the first `fmt ` chunk's channels (UInt16 LE at 2) and rate
    /// (UInt32 LE at 4). nil for anything else, a zero rate or zero channels.
    public static func format(of url: URL) -> AudioFormatSummary?
}
```

### 4.2 `UploadConversion.swift`

```swift
public struct UploadConversionReport: Sendable, Equatable {
    public let sourceFrames: Int64
    public let sourceSampleRate: Double
    public let outputFrames: Int64
    public init(sourceFrames: Int64, sourceSampleRate: Double, outputFrames: Int64)
}

public enum UploadConversionError: Error, Sendable, Equatable, CaseIterable {
    case unreadableSource, couldNotWrite, lengthMismatch, converterMissing
}

public protocol UploadAudioConverting: Sendable {
    /// Reads `source` (any rate, any channel count, WAV or FLAC), mixes to mono,
    /// writes a new 16 kHz mono FLAC at `destination` (absent). Never writes to
    /// `source`. Throws UploadConversionError.unreadableSource or .couldNotWrite.
    func convertForUpload(from source: URL, to destination: URL) throws -> UploadConversionReport
}

/// The default: throws .converterMissing.
public struct NoUploadConverter: UploadAudioConverting { public init() }

public struct PreparedUploadAudio: Sendable, Equatable {
    /// What to upload per channel: the converted file, or the original.
    public let files: [MeetingChannel: URL]
    /// The convert-<UUID> folder; nil when nothing was converted.
    public let folder: URL?
    public func remove()     // removes `folder` when set; never the originals
}

public enum UploadConversion {
    public static let folderPrefix = "convert-"
    public static let frameTolerance: Int64 = RecordingFinisher.frameTolerance  // 1600
    public static let uploadSampleRate = 16_000

    /// False only when AudioHeader.format says flac, 16000 Hz, 1 channel.
    public static func needsConversion(_ url: URL) -> Bool

    /// For each (channel, source) in order: needsConversion → the converter
    /// writes "<channel.rawValue>.flac" into stagingDirectory/convert-<UUID>/
    /// (created only when the first conversion is needed); else the source is
    /// used as is. Each report is checked:
    ///   sourceFrames <= 0 or sourceSampleRate <= 0 → .unreadableSource;
    ///   |outputFrames - round(sourceFrames * 16000 / sourceSampleRate)| > 1600 → .lengthMismatch.
    /// A converter error that is an UploadConversionError is rethrown as is,
    /// any other → .unreadableSource; failing to create the folder → .couldNotWrite.
    /// On any throw the folder is removed first.
    public static func prepare(_ sources: [(MeetingChannel, URL)], converter: any UploadAudioConverting,
                               stagingDirectory: URL) throws -> PreparedUploadAudio

    /// Removes every directory named convert-* directly in stagingDirectory.
    public static func sweepLeftovers(in stagingDirectory: URL)
}

/// A single channel whose original is the request key's file; the upload is
/// the prepared file.
public struct ConvertingTranscriptionJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let audio: URL                // original
    public let channel: MeetingChannel
    public let options: TranscriptionOptions
    public let stagingDirectory: URL
    public let converter: any UploadAudioConverting
    public init(audio:channel:options:stagingDirectory:converter:)
    /// == TranscriptionJob(audio: audio, options: options, stagingDirectory:).requestKey()
    public func requestKey() throws -> String
    /// prepare([(channel, audio)]); defer remove(); submitTranscription(audio: prepared file,
    /// options with filename "<channel>.flac" when converted, else unchanged).
    public func submit(using client: EarmarkClient) async throws -> AcceptedJob
    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript  // client.transcript
    public func failure(for output: EarmarkTranscript) -> JobFailure?   // nil
}

public struct ConvertingCallJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let near: URL, far: URL       // originals
    public let options: CallOptions
    public let stagingDirectory: URL
    public let converter: any UploadAudioConverting
    /// == CallJob(near:far:options:stagingDirectory:).requestKey()
    public func requestKey() throws -> String
    /// try await client.requireCalls() first (nothing converted against an old
    /// server); then prepare([(.near, near), (.far, far)]); defer remove();
    /// submitCall(near: files[.near], far: files[.far], ...).job
    public func submit(using client: EarmarkClient) async throws -> AcceptedJob
    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript  // client.callTranscript
    public func failure(for output: EarmarkTranscript) -> JobFailure?   // nil
}
```

The call's form file names are then `near.flac` and `far.flac` (the convert
folder's names) when converted, the original names otherwise.

### 4.3 `MacTranscriptionRoute.swift`

```swift
public static func choose(folder: MeetingFolder, isInPerson: Bool, userName: String?) -> MacTranscriptionRoute
// the existing choose(folder:record:userName:) returns choose(folder:, isInPerson: record.isInPerson, userName:)
```

### 4.4 `MacTranscriber.swift`

```swift
// MacTranscriberEnvironment: new stored property and last init parameter
public var converter: any UploadAudioConverting      // init default: NoUploadConverter()

// MacTranscriber
/// Takes the meeting: requested.insert(id); held[id] = nil;
/// pendingRetries.insert(id); await runPass().
public func transcribe(id: String) async
/// requested.remove(id). No-op when absent.
public func withdraw(id: String)
/// For tests: whether `id` is taken in this process.
public func isRequested(id: String) -> Bool
```

Private additions: `requested: Set<String>`; `Job` gains `converts: Bool`.

### 4.5 `MacPending.swift`

```swift
public struct MacPendingRow: Sendable, Equatable, Identifiable {
    public let id: String                 // MacMeetingsLocation.key
    public let title: String              // entry.title ?? folder name
    public let context: MeetingContext?
    public let startedAt: Date?
    public let lengthText: String         // RecordingTimeText.elapsed(d) or "Length unknown"
    public let sizeText: String           // MacPendingRow.sizeText(bytes:)
    public let modeText: String           // "Call" or "In person"
    public let isIgnored: Bool

    public static func sizeText(bytes: Int64) -> String   // "<n> MB", n = (bytes/1e6) rounded half to even
    /// "" for nil/.notNeeded; "Ignored" when isIgnored; else status.text(for: .mac).
    public func statusText(transcription: TranscriptionStatus?) -> String
    public func actions(transcription: TranscriptionStatus?) -> MacPendingRowActions
}

public struct MacPendingRowActions: Sendable, Equatable {
    public let transcribe: Bool, ignore: Bool, stopIgnoring: Bool, delete: Bool
}

public struct MacPendingList: Sendable, Equatable {
    public let rows: [MacPendingRow]
    public let hiddenIgnoredCount: Int
    /// rows that are not ignored.
    public var pendingCount: Int
    /// "" when 0; "1 ignored recording hidden." / "N ignored recordings hidden."
    public var hiddenText: String
    /// LibraryPending.select(from: scan.entries, now:, includeIgnored:, recording: []).
    public static func make(from scan: LibraryScan, now: Date, includeIgnored: Bool) -> MacPendingList
    public static let emptyText = "Nothing pending. Every recording with audio has a transcript."
}

public enum MacPendingError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, beingTranscribed, alreadyTranscribed,
         noAudio, ignored, couldNotIgnore, couldNotStopIgnoring
    public var message: String        // section 5.6
}

public struct MacPendingActions: Sendable {
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber)
    /// Refusal or nil, reading only the disk (5.4 order).
    public func transcribeRefusal(key: String) -> MacPendingError?
    public func transcribe(key: String) async throws          // refusal, then transcriber.transcribe(id:)
    public func ignore(key: String) async throws
    public func stopIgnoring(key: String) throws
}
```

### 4.6 `MacBundleImport.swift`

```swift
public struct MacBundlePreview: Sendable, Equatable {
    public let fileName: String           // url.lastPathComponent
    public let folderName: String
    public let title: String              // record title (PythonText.strip, non-empty) else folderName
    public let startedAt: Date?           // record.startedAt else folder name date in timeZone
    public let hasTranscript: Bool        // transcript.json or transcript.md entry
    public let hasNotes: Bool
    public let hasAudio: Bool
}

public struct MacBundleImported: Sendable, Equatable {
    public let key: String                // MacMeetingsLocation.key(folderName:context:)
    public let folderName: String
    public let renamedFrom: String?
}

public enum MacBundleImportFailure: Error, Sendable, Equatable {
    case notABundleFile
    case unreadable
    case invalid(MeetingBundleError)      // never .collision
    case collision(existingName: String)
    case couldNotWrite
    public var message: String            // section 5.8
    public var offersCopy: Bool           // true only for .collision
}

public struct MacBundleImporter: Sendable {
    public init(root: URL, timeZone: TimeZone)
    /// isFileURL and pathExtension lowercased == MeetingBundle.fileExtension.
    public static func isBundleFile(_ url: URL) -> Bool
    /// The destination the sheet starts on: RecordingDestination(settings.defaultContext).
    public static func defaultDestination(_ settings: EarshotSettings) -> RecordingDestination
    /// isBundleFile, open (FileByteSource; throws → .unreadable), MeetingBundle.inspect.
    public func preview(_ url: URL) -> Result<MacBundlePreview, MacBundleImportFailure>
    /// isBundleFile; sweepImportLeftovers(in: root); open (→ .unreadable);
    /// MeetingBundle.importBundle(source, into: MeetingsRoot(url: root),
    ///   context: destination.context, onCollision:).
    public func importBundle(_ url: URL, to destination: RecordingDestination,
                             onCollision: MeetingBundleCollision) -> Result<MacBundleImported, MacBundleImportFailure>
    /// Removes directories named MeetingBundle.importStagingPrefix + "*" directly
    /// in root, root/business, root/personal. Nothing else.
    public static func sweepImportLeftovers(in root: URL)
}
```

### 4.7 Info.plist (Mac), added keys

```xml
<key>UTExportedTypeDeclarations</key>
<array><dict>
  <key>UTTypeIdentifier</key><string>$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle</string>
  <key>UTTypeDescription</key><string>earshot meeting</string>
  <key>UTTypeConformsTo</key><array><string>public.data</string></array>
  <key>UTTypeTagSpecification</key><dict>
    <key>public.filename-extension</key><array><string>earshotmeeting</string></array>
  </dict>
</dict></array>
<key>CFBundleDocumentTypes</key>
<array><dict>
  <key>CFBundleTypeName</key><string>earshot meeting</string>
  <key>CFBundleTypeRole</key><string>Viewer</string>
  <key>LSHandlerRank</key><string>Owner</string>
  <key>LSItemContentTypes</key><array><string>$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle</string></array>
</dict></array>
```

Tab-indented like the existing file. Nothing else changes in it.

### 4.8 App layer

```swift
// UploadAudioConverter.swift (macOS/App/Transcription)
final class UploadAudioConverter: UploadAudioConverting {
    enum Failure: Error, Equatable { case unreadableSource, couldNotWrite }
    /// Foundation-typed seam the CI test drives.
    func convert(source: URL, destination: URL) throws -> (sourceFrames: Int64, sourceRate: Double, outputFrames: Int64)
    func convertForUpload(from source: URL, to destination: URL) throws -> UploadConversionReport  // wraps convert, maps Failure
}
```
`convert`: `AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32,
interleaved: false)` (throw → `.unreadableSource`); `ChannelFileWriter(url:
destination, inputSampleRate: file.fileFormat.sampleRate)` (throw →
`.couldNotWrite`); read 65,536-frame chunks (read error → `.unreadableSource`),
average all channels per frame into one `[Float]`, `append` (error →
`.couldNotWrite`); `finish()`; read the destination back with `AVAudioFile` for
`length` (error → `.couldNotWrite`). Returns `file.length`,
`file.fileFormat.sampleRate`, the read-back length. On any throw the writer is
finished and `destination` removed.

```swift
// MacPendingModel.swift
@MainActor @Observable final class MacPendingModel {
    struct Row: Identifiable, Equatable {   // Foundation types only
        let id: String; let title: String; let dateText: String; let lengthText: String
        let sizeText: String; let modeText: String; let contextName: String?
        let statusText: String; let isFailure: Bool; let isIgnored: Bool
        let canTranscribe: Bool; let canIgnore: Bool; let canStopIgnoring: Bool; let canDelete: Bool
    }
    var showIgnored: Bool { didSet { rebuild() } }
    private(set) var hiddenText: String
    var pendingCount: Int
    var rows: [Row]                          // from the list and transcription.row(id:)?.status
    init(library: MacLibraryModel, transcription: MacTranscriptionModel, support: URL, timeZone: TimeZone)
    func connect()                           // library.onScan = { [weak self] in self?.update($0) }
    func update(_ scan: LibraryScan)
    func transcribe(key: String) async       // MacPendingActions.transcribe; message on refusal; transcription.noteWorkStarted()
    func ignore(key: String) async           // then transcription.runPass(); library.refresh()
    func stopIgnoring(key: String) async     // then transcription.runPass(); library.refresh()
    // Delete Recording calls library.delete(key:)
}

// MacBundleImportModel.swift
@MainActor @Observable final class MacBundleImportModel {
    enum Stage: Equatable {
        case choosing(Preview)               // Preview: fileName, title, dateText, hasTranscript, hasAudio
        case working
        case collision(message: String)
        case failed(message: String)
    }
    private(set) var stage: Stage?
    var destination: String                  // "business", "personal" or "root", preset per file
    init(library: MacLibraryModel, transcription: MacTranscriptionModel, app: AppModel)
    func receive(_ urls: [URL])              // keeps MacBundleImporter.isBundleFile ones, queues, advances if idle
    func start()                             // called by MacLibraryView.task: begin the queue once ready
    func confirm()                           // import with .refuse
    func importAsCopy()                      // import with .keepBoth
    func dismiss()                           // drop the current file, advance
}

// MacLibraryModel
static let pendingSectionID = "pending"
/// refresh(), then await until no refresh task runs, then selectSection(all) and select(key).
func reveal(key: String) async
```

## 5. Behaviour and edge cases

### 5.1 Which meetings the transcriber takes (performPass)

For each scan entry, with `id = MacTranscriptionItem.key(for:)`:

1. `record = try? readRecord()`. `isMac = record?.profile == "mac"`.
2. If `isMac`: unchanged step 20 behaviour (no conversion).
3. Else:
   a. If `LibraryPending.isStillRecording(entry, now: env.clock.now(),
      recording: [])` → skip (not seen).
   b. `route = MacTranscriptionRoute.choose(folder:, isInPerson:
      record?.isInPerson ?? false, userName: settings.userName)`.
   c. Taken when `requested.contains(id)`, or `entry.hasTranscriptionJob` and
      the route's slot holds a saved state with `startedAt != nil`. Otherwise
      skip (not seen) and read nothing else.
   d. Taken: processed exactly as a Mac meeting, with `converts = true`.
4. `requested` loses an id when the pass finds the meeting has
   `transcript.json` and no task runs for it, when the id is not seen in a
   pass, and on `withdraw(id:)`. A failure keeps it (Retry still works).

Consequences to keep: a CLI state without `started_at` (the CLI's own job) is
never resumed by a pass on its own; Transcribe resumes it when its key matches
(same original file, glossary and language), with no second upload. Because
`JobRunner` keeps such a saved state as it is, that job is not recognised
after a relaunch until Transcribe is clicked again. Accepted (section 9).

### 5.2 Jobs and conversion

- `start(...)` builds `ConvertingCallJob` / `ConvertingTranscriptionJob` when
  `converts`, else today's `CallJob` / `TranscriptionJob`. `requestKey(for:)`,
  `spawnFinish` and `makeRunner` for finish use the plain specs: the key is the
  same and finish never submits.
- Conversion runs inside `submit`, after `JobRunner` saved `.submitting` with
  `started_at`. The status is Uploading throughout. A transient upload error
  makes the runner call `submit` again, which converts again: accepted.
- `conclude`, `.failure(error)`: before `PhoneTranscriber.classify`, an
  `UploadConversionError` holds `.failed(.couldNotStage)` for `couldNotWrite`,
  `.failed(.unexpected)` for `converterMissing`, else `.failed(.unreadableAudio)`.
  The state stays `.submitting`; Retry or a relaunch tries again.
- A call to a server without `/v1/calls` throws `CallsUnsupportedError` from
  `requireCalls()` before any conversion: step 20's message, nothing written
  in staging.
- `sweepStaging` (only when `tasks.isEmpty`) also calls
  `UploadConversion.sweepLeftovers(in:)`.
- The transcript is written by step 20's one write path, with the route's
  labels: a CLI call `YOU`/name and `REMOTE`, a CLI or iPhone in-person `ROOM`,
  a far-only call `REMOTE`, a near-only `SpeakerLabel.near(userName:)`. The job
  is deleted on earmark and the 4.8 notification is shown, as for Mac
  meetings. `removeOtherSlots` queues the CLI's `near`/`far` job ids if a call
  was sent instead.
- Nothing is written into the meeting folder except `.earmark.json`,
  `transcript.json`, `transcript.md` (and their hidden temporary files).

### 5.3 Pending rows

- `MacPendingList.make` maps `LibraryPending.select(...).meetings` in order;
  `pendingCount` excludes ignored rows; `hiddenIgnoredCount` passes through.
- `modeText`: `PendingMeeting.mode == .inPerson` → "In person", else "Call".
- `sizeText(bytes:)`: `Int64((Double(bytes) / 1e6).rounded(.toNearestOrEven))`
  then `" MB"`. The bytes are `PendingMeeting.audioBytes` (usable channel
  audio only, as `channel_audio` counts them).
- `actions(transcription:)`, first rule wins:
  1. `isIgnored` → stopIgnoring, delete.
  2. status `.uploading`, `.waiting`, `.transcribing` → nothing.
  3. otherwise (nil, `.notNeeded`, `.failed`, `.waitingForEarmark`, `.done`)
     → transcribe, ignore, delete.
- `statusText`: ignored → "Ignored"; nil or `.notNeeded` → ""; else
  `status.text(for: .mac)`. The model's `isFailure` is `status.canRetry`.

### 5.4 `MacPendingActions` refusals (in this order)

`transcribeRefusal(key:)`: key does not parse or folder missing → `notFound`;
`RecordingFinisher.isUnfinished` → `stillRecording`; entry
(`MeetingLibrary.entry(for:context:)`) nil → `notFound`;
`LibraryPending.isStillRecording(entry, now: clock.now(), recording: [])` →
`stillRecording`; `RecordingDelivery.isDelivering(...)` → `beingDelivered`;
`entry.hasTranscript` → `alreadyTranscribed`; `entry.isIgnored` → `ignored`;
`entry.usableChannelAudio.isEmpty` → `noAudio`.

`ignore(key:)`: `notFound`, `stillRecording` (both checks) as above; then
`transcriber.reserveForDeletion(id:)` false → `beingTranscribed`; then
`await transcriber.withdraw(id:)`, `folder.markIgnored()` (error →
`couldNotIgnore`), and `endReservation(id:)` on every path after a successful
reserve.

`stopIgnoring(key:)`: `notFound`; `clearIgnored()` (error →
`couldNotStopIgnoring`). Not refused while transcribing (there is no job for an
ignored meeting).

### 5.5 Import flow (app model, decisions in Core)

1. `receive(urls)` keeps `MacBundleImporter.isBundleFile` URLs, appends them,
   and advances when nothing is shown.
2. Advance only when the app is ready (`app.screen == .ready`) and the
   meetings folder resolves; otherwise the queue waits; `start()` (from
   `MacLibraryView.task`) advances it. Each file: `preview` on a detached task.
   Failure → `.failed(message)`. Success → `.choosing`, destination preset to
   `defaultDestination(settings)`.
3. Import (`.refuse`) detached. `.collision` → `.collision(message)` with
   "Import as Copy" (`.keepBoth`) and Cancel. Other failures → `.failed`.
   Success → `stage = nil`, `await library.reveal(key:)`,
   `transcription.runPass()`, next file.
4. Each file's access: `let scoped = url.startAccessingSecurityScopedResource()`
   around preview and around import, stopped only when it returned true.
5. One import at a time (the model awaits each). The bundle file is never
   moved or deleted.
6. `.onOpenURL` passes every URL to `receive`; non-file and other-extension
   URLs are ignored there. The drop handler returns true only when at least
   one URL was a bundle.

### 5.6 Pending messages (`MacPendingError.message`)

| Case | Text |
|---|---|
| notFound | This meeting is no longer in the meetings folder. |
| stillRecording | This meeting is still being recorded. Try again when the recording has stopped. |
| beingDelivered | earshot is still moving this recording into the meetings folder. Try again in a moment. |
| beingTranscribed | This meeting is being transcribed. Try again when it is finished. |
| alreadyTranscribed | This meeting already has a transcript. |
| noAudio | This meeting has no recording to transcribe. |
| ignored | This meeting is ignored. Click Stop Ignoring first. |
| couldNotIgnore | earshot could not mark this meeting as ignored. |
| couldNotStopIgnoring | earshot could not stop ignoring this meeting. |

### 5.7 Pending view

Header "Pending" and, under the list, `hiddenText` and a "Show Ignored"
toggle. Empty list: `MacPendingList.emptyText`. Row: title (`Text(verbatim:)`,
"Untitled" when empty), a line `date · length · size · mode · context`, the
status line (red when `isFailure`), then buttons Transcribe, Ignore, Stop
Ignoring, Delete Recording… as the row allows. Delete Recording… opens the
library's confirmation ("Delete “title”?", "The meeting folder, with its
audio, transcript and notes, is removed. This cannot be undone.") and calls
`library.delete(key:)`. Refusals show in an alert with `Text(verbatim:)`.
Selecting a row selects the meeting in the detail column
(`library.select(key)`).

### 5.8 Import messages (`MacBundleImportFailure.message`)

| Case | Text |
|---|---|
| notABundleFile | This is not an earshot meeting file. Only .earshotmeeting files can be imported. |
| unreadable | earshot could not read this file. |
| invalid(e) | "earshot could not import this file: " + e.description + ". Nothing was added to the library." |
| collision(name) | "A meeting named " + name + " is already in the library." |
| couldNotWrite | earshot could not add the meeting to the meetings folder. Nothing was added to the library. |

Mapping in `importBundle`: `MeetingBundleError.collision(existing:)` →
`.collision(existingName: existing.lastPathComponent)`; any other
`MeetingBundleError` → `.invalid`; anything else → `.couldNotWrite`.

The sheet: title "Import “<title>”" (verbatim), the date, "With transcript" or
"No transcript yet", "With audio" or "Without audio", the file name in
secondary text, a "Save to" picker (Business, Personal, Meetings folder), and
Import / Cancel. Collision: the message, "Import as Copy", Cancel. Failure:
the message (verbatim), OK.

### 5.9 Library model changes

- `selectSection(_:)` accepts `pendingSectionID` and stores it.
- `scanOnce`: `if section != Self.pendingSectionID, !sidebar.contains(...)`
  before resetting; call `onScan?(result)` after `rebuildRows()`.
- `rows` for the pending section: `libraryRows` stays as for All (unused by the
  view). Search keeps working whatever the section.
- `reveal(key:)`: `refresh()`; `while let task = refreshTask { await task.value }`;
  `selectSection(MacLibrarySection.all.rawValue)`; `select(key)`.

### 5.10 `parse_swift.sh`

Right after the `command -v swiftc` check and before `swiftc --version`:

```bash
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/tmp"
# swiftc leaves a TemporaryDirectory.* folder in TMPDIR on every call.
export TMPDIR="$work/tmp"
```

`list` becomes `"$work/files"` and the old `list=$(mktemp)` and its trap go.
The header comment gains one sentence saying so. Everything else unchanged.

### 5.11 Things not to do

- No `application(_:open:)`, no `DocumentGroup`, no `NSDocument`, no
  `CFBundleURLTypes`, no new entitlement, no bookmark for opened files.
- No logging of a path, a title, a file name or earmark text: only fixed
  lines through `AppLogger` (for example "a bundle was imported", "a bundle
  was refused", "conversion for upload failed").
- No inner-`try`-less throwing call inside `#require`/`#expect`; no string
  interpolation in trait comments; no raw string whose content holds `"#`
  with a single-`#` delimiter; no captured `var` in `@Sendable` closures; no
  `@MainActor` static let or default-argument closure awaiting a nonisolated
  async function; no API unavailable on macOS; no `resolvingSymlinksInPath`
  for path comparisons (it drops `/private`; use `realpath` as step 21 does);
  create parents before Darwin `copyItem`/`moveItem`; never the iCloud-scan
  word; tests wait for asynchronously recorded state (poll the harness's
  logged state with `settle`/`waitForIdle`, not a sleep).
- `Text(verbatim:)` for every title, file name, message and status line.

## 6. Tests

Fakes and support:

- `Fakes/FakeUploadConverter.swift`: `final class FakeUploadConverter:
  UploadAudioConverting, @unchecked Sendable` with modes `.convert` (reads the
  source, writes `"fLaC-converted:" + source.lastPathComponent` bytes to the
  destination with `.withoutOverwriting`, reports `sourceFrames 48_000`,
  `sourceSampleRate 48_000`, `outputFrames 16_000`), `.fail(UploadConversionError)`,
  `.failOther` (a non-conversion error), `.report(UploadConversionReport)`;
  records `(source, destination)` calls under a lock.
- `Support/MacPendingFixtures.swift` (extension of `MacTranscriberHarness`):
  `cliWavCall(context:title:)` (record `profile` `obsbot`, `mode` `call`,
  `near_me.wav` and `far_remote.wav` of 4096 bytes each with a 44-byte
  48 kHz stereo WAV header), `cliWavInPerson()`, `cliFarOnlyCall()`,
  `cliNearOnly()`, `cliMeetingWithoutRecord()`, `iPhoneFLACMeeting(rate:channels:)`
  (a `far_remote.flac` beginning with a valid STREAMINFO of the given rate and
  channels, padded to 4096 bytes), `wavHeader(rate:channels:)`,
  `flacHeader(rate:channels:frames:)`, `snapshot(_ folder:) -> [String: Data]`
  and `mtimes(_ folder:)`.

### 6.1 Brief criteria

| Criterion | Tests |
|---|---|
| Pending lists untranscribed recordings with length and size | `MacPendingRowTests`: `listsMeetingsWithAudioAndNoTranscript`, `leavesOutTranscribedAndSilentAndStillRecording`, `lengthFromDuration`, `lengthUnknownWithoutDuration`, `sizeIsChannelAudioInMegabytes`, `sizeRoundsHalfToEven` (2,500,000 → "2 MB", 3,500,000 → "4 MB", 1,499,999 → "1 MB"), `titleFallsBackToFolderName`, `modeTextForCallAndInPerson`, `keepsScanOrder`, `pendingCountExcludesIgnored`. App: device B1. |
| Offers Transcribe, Delete recording and Ignore for each | `MacPendingRowTests`: `idleRowOffersTranscribeIgnoreDelete`, `failedRowOffersTranscribeIgnoreDelete`, `waitingForEarmarkRowOffersTranscribeIgnoreDelete`, `busyRowOffersNothing` (uploading, waiting, transcribing each), `ignoredRowOffersStopIgnoringAndDelete`. |
| Transcribe works as `earshot pending` does for CLI and iPhone meetings | `MacTranscriberTakeTests`: `transcribeSendsCLICallToCalls` (POST `/v1/calls`; parts `near`/`far` named `near.flac`/`far.flac` holding the fake's converted bytes; transcript labels `YOU` and `REMOTE`; DELETE sent; notice posted), `transcribeSendsCLIInPersonAsRoom` (POST `/v1/transcriptions`, file `far.flac`, speaker `ROOM`), `farOnlyCallGoesAsRemote`, `nearOnlyGoesAsUserName` (settings name `Alex`), `missingRecordIsRoutedAsCall`, `iPhoneMeetingGoesAsRoom`, `requestKeyReadsTheOriginal` (saved `far` key equals `TranscriptionJob(audio: original far_remote.wav).requestKey()`), `cliJobWithSameKeyIsResumed` (CLI-shaped `far` state without `started_at`, `waiting`, job id; transcribe; first request is `GET /v1/jobs/<id>`, no POST), `cliStateWithoutStartedAtIsLeftAloneByAPass`, `appStateTakesItAfterRelaunch` (app-shaped `far` state `waiting` on a CLI meeting; a new transcriber's plain pass polls it), `stillRecordingCLIMeetingIsNotStarted`, `withdrawnMeetingIsNotStarted`, `doneMeetingLeavesTheRequestSet` (`isRequested` false after the transcript is written), `macMeetingIsUnchanged` (Mac-profile `.wav` meeting: converter never called, file part `far_remote.wav`). |
| Delete recording | `MacPendingActionsTests.deleteRecordingIsTheLibraryDelete` (the folder of a CLI pending meeting is gone via `MacMeetingEditor.delete`, which the model calls) plus step 21's `MacMeetingDeleteTests` (unchanged). App: device B6. |
| Ignore writes `.earshot-ignore` | `MacPendingActionsTests`: `ignoreWritesTheMarker` (empty regular file; the meeting leaves `MacPendingList.make` and `hiddenIgnoredCount` is 1), `ignoreRefusedWhileTranscribing`, `ignoreEndsTheReservationOnSuccess`, `ignoreEndsTheReservationOnFailure` (folder made read-only is not portable, so: marker name pre-created as a directory makes `markIgnored`'s atomic write fail → `couldNotIgnore`, and a later `reserveForDeletion` returns true), `ignoreWithdrawsTheRequest`, `ignoreOfMissingFolderIsNotFound`, `stopIgnoringRemovesTheMarker`, `showIgnoredListsThem` (`includeIgnored: true` → row `isIgnored`, hidden 0). |
| `.wav` converted to 16 kHz mono FLAC without changing the original | `UploadConversionTests`: `wavIsConverted`, `sixteenKMonoFLACIsSentAsIs`, `otherRateFLACIsConverted`, `stereoFLACIsConverted`, `unreadableHeaderIsConverted`, `convertedFilesGoInAConvertFolder`, `lengthWithinToleranceIsAccepted` (1600 off), `lengthMismatchThrowsAndRemovesFolder` (1601 off), `zeroSourceFramesIsUnreadable`, `otherConverterErrorIsUnreadable`, `couldNotWritePassesThrough`, `removeLeavesOriginals`, `sweepRemovesOnlyConvertFolders`. `AudioHeaderFormatTests`: `flacRateAndChannels`, `wavRateAndChannels`, `wavFmtAfterAnotherChunk`, `unknownIsNil`, `zeroChannelsIsNil`. `MacTranscriberConversionTests`: `originalBytesAndMtimeUnchanged` (snapshot and mtimes of the meeting's audio before and after a full transcribe are equal; the folder holds only the old names plus `transcript.json`, `transcript.md`), `uploadedFileIsTheConvertedOne`, `convertFolderGoneAfterUpload`, `convertFolderGoneAfterFailedUpload` (POST answers 413), `leftoverConvertFolderSweptAtIdlePass`, `conversionFailureShowsUnreadableAudio` (no POST), `writeFailureShowsCouldNotStage`, `lengthMismatchShowsUnreadableAudio`, `oldServerConvertsNothing` (whoami 1.1: converter not called, step 20's message). App (CI): `UploadAudioConverterTests`: `stereo48kWAVBecomes16kMonoFLAC` (sine written with `AVAudioFile`, read back with `AudioFileReader`: `flac`, 16000, 1 channel, length within 1600 frames), `mono16kWAVConverts`, `sourceFileIsUnchanged` (bytes and modification date equal after), `garbageSourceIsUnreadable`. |
| The app registers `.earshotmeeting` | `MacBundleTypeTests`: `exportedTypeMatchesTheIPhone` (the parsed `UTExportedTypeDeclarations` arrays of `macOS/Support/Info.plist` and `iOS/Support/Info.plist` are equal as `NSArray`), `documentTypeIsOwnerOfTheBundleType` (one entry; `LSItemContentTypes` `[identifier]`; `LSHandlerRank` `Owner`; `CFBundleTypeRole` `Viewer`; `CFBundleTypeName` `earshot meeting`), `noDocumentClassOrURLTypes` (`NSDocumentClass` absent in the entry; `CFBundleURLTypes` and `UTImportedTypeDeclarations` absent). The existing `IOSShareTypeTests` still pass. App (CI): `MacDocumentTypeTests.builtInfoPlistExpandsTheIdentifier` (the host app's `Bundle.main.infoDictionary` document type's content type ends with `.earshot.meeting-bundle` and does not contain `$(`). |
| Opening asks for the context, imports through step 07's validation, shows the meeting | `MacBundleImporterTests`: `previewShowsTitleDateAndContents`, `previewFallsBackToFolderName`, `importIntoBusinessGivesContextKey`, `importIntoPersonalGivesContextKey`, `importIntoRootGivesBareKey`, `importedMeetingIsListed` (a following scan has the key), `defaultDestinationFollowsSettings` (business, personal, nil → meetingsFolder), `importedIPhoneMeetingIsPendingNotAutoTranscribed` (bundle without transcript: in `MacPendingList`; a transcriber pass sends nothing). App: devices I1, I4, I5. |
| A collision is explained | `MacBundleImporterTests`: `collisionInSameContextIsRefused`, `collisionInAnotherContextIsRefused`, `collisionWritesNothing` (snapshot of the meetings folder unchanged, no `.import-*`), `importAsCopyTakesNextName` (key ends `_weekly-sync-2`, `renamedFrom` set), `collisionMessageNamesTheFolder`, `onlyCollisionOffersCopy`. |
| An invalid bundle is explained and nothing is written | `MacBundleImporterTests`: `damagedBundleIsInvalidAndWritesNothing` (a CRC flipped: preview and import both `.invalid(.crcMismatch)`, snapshot unchanged), `notAZipIsInvalid`, `wrongExtensionIsRefusedUnread` (`.notABundleFile`), `missingFileIsUnreadable`, `invalidMessageWrapsDescription`, `messagesForEveryCase`. |
| Checklist covers an AirDrop from the iPhone | Device I1 and I2, written into `apps/LIVE-CHECKLIST.md`. |

### 6.2 Criteria added by this plan

| Criterion | Tests |
|---|---|
| Pending refusals | `MacPendingActionsTests`: `transcribeRefusedWhenGone`, `transcribeRefusedWhileUnfinished`, `transcribeRefusedWhileCLIRecords`, `transcribeRefusedWhileDelivering`, `transcribeRefusedWithTranscript`, `transcribeRefusedWhenIgnored`, `transcribeRefusedWithoutAudio`, `transcribeStartsTheJob` (a POST follows), `messagesForEveryCase` (table 5.6, `allCases.count == 9`). |
| Hidden ignored note | `MacPendingRowTests`: `hiddenTextSingularAndPlural`, `hiddenTextEmptyWhenNone`. |
| Crash leftovers of imports are removed | `MacBundleImporterTests`: `sweepRemovesImportLeftoversInAllThreeLocations`, `sweepLeavesOtherHiddenFolders` (`.deleting-x`, `.earshot-incoming-x` stay), `importSweepsFirst`. |
| Step 20 scope is otherwise unchanged | The existing `MacTranscriber*Tests` pass unedited (CLI and iPhone meetings untouched without Transcribe). |
| `parse_swift.sh` leaves no temporaries | `apps/ci/test_parse_swift.py`: `test_swiftc_gets_a_private_tmpdir` (a fake `swiftc` first on `PATH` logs `$TMPDIR` and creates `TemporaryDirectory.fake` in it; every logged dir differs from the caller's `TMPDIR` and is under it), `test_temporaries_are_removed` (after the run the caller's `TMPDIR`, a fresh `tempfile.mkdtemp`, is empty and the exit code is 0). The fake answers `--version` with `Swift version 6.0.3`. |

### 6.3 App tests (CI), `apps/macOS/Tests/`

`UploadAudioConverterTests` and `MacDocumentTypeTests` as above. They use
`@testable import EarshotMac` and Foundation types only (the converter's
`convert(source:destination:)` seam), never `EarshotCore`.

## 7. Verification

### 7.1 Sandbox

```
make check
swift test --package-path apps/EarshotCore --filter 'UploadConversionTests|AudioHeaderFormatTests|MacTranscriberTakeTests|MacTranscriberConversionTests|MacPendingRowTests|MacPendingActionsTests|MacBundleImporterTests|MacBundleTypeTests|IOSShareTypeTests|MacTranscriber'
python3 -I -m unittest discover -s apps/ci -p 'test_parse_swift.py' -v
before=$(ls "${TMPDIR:-/tmp}" | grep -c '^TemporaryDirectory\.' || true); bash apps/ci/parse_swift.sh; after=$(ls "${TMPDIR:-/tmp}" | grep -c '^TemporaryDirectory\.' || true); test "$before" = "$after"
python3 -I apps/ci/apple_config.py --check
git diff --name-only origin/apps... -- bin python tests etc install.sh .github apps/project.yml apps/macOS/Support/EarshotMac.entitlements apps/macOS/App/PrivacyInfo.xcprivacy apps/iOS   # expect nothing
grep -rn "application(_ application: NSApplication, open\|DocumentGroup\|CFBundleURLTypes" apps/macOS   # expect nothing
git diff origin/apps... -- apps/EarshotCore/Tests | grep '^-' | grep -v '^---'   # expect only the harness parameter line
```

The verifier also reads: the Mac `Info.plist` matches 4.7; every title,
file name and message in the new views goes through `Text(verbatim:)`;
`UploadAudioConverter` opens the source only with `AVAudioFile(forReading:)`;
new log lines are fixed text.

### 7.2 CI's macOS job

`make check-apple` compiles both apps (the Mac with the new views, models,
converter and `Info.plist` keys; the iPhone unchanged against the changed
EarshotCore), runs `UploadAudioConverterTests` and `MacDocumentTypeTests`, and
the existing Mac and iPhone suites (`LibraryWiringTests`,
`TranscriptionWiringTests` keep compiling with the defaulted `converter`).

### 7.3 Operator, on a Mac (UNVERIFIED until then; written into the checklist)

- B1. Open earshot on the existing CLI archive and click Pending. → the same
  meetings as `earshot pending` in Terminal, with lengths and sizes in MB
  that match its columns (length in earshot's `H:MM:SS` form), and the hidden
  ignored count when there are ignored ones.
- B2. Note `shasum` of an old CLI call's `near_me.wav` and `far_remote.wav`,
  then click Transcribe on it. → Uploading, Waiting, Transcribing, then the
  row leaves Pending and the library shows a transcript with your name and
  `REMOTE`. `shasum` and `ls -l` of both WAVs are unchanged; the folder has
  `transcript.json` and `transcript.md` and no `.earmark.json`;
  `~/Library/Containers/<bundle id>/Data/Library/Application Support/Transcription/Uploads`
  is empty.
- B3. Transcribe an old in-person CLI recording. → speakers are `ROOM`.
- B4. Transcribe a long CLI meeting and quit earshot while it shows
  Transcribing; relaunch. → it continues to Done without uploading again
  (earmark's log shows one upload).
- B5. Ignore a pending meeting. → it leaves the list; `ls -a` shows
  `.earshot-ignore`; `earshot pending` no longer lists it. Turn on Show
  Ignored, click Stop Ignoring. → it is back and the marker is gone.
- B6. Delete Recording… on a pending meeting. → the confirmation names it;
  after Delete the folder is gone from Finder.
- B7. Click Ignore on a meeting showing Uploading or Transcribing. → no
  Ignore button is offered; from the library row delete is refused with
  "This meeting is being transcribed...".
- B8. Start `earshot rec` in Terminal. → its folder does not appear in
  Pending while it records; it appears after you stop it.
- B9. Transcribe the largest old CLI WAV meeting you have (ideally over an
  hour, 48 kHz). → it uploads (earmark does not answer 413), the app stays
  responsive during the conversion, and Little Snitch or `nettop` shows
  traffic only to the earmark host.
- I1. On the iPhone, share a transcribed meeting with "Include audio" on and
  choose AirDrop to this Mac. → On the Mac the file is received and earshot
  comes forward with an Import sheet showing the meeting's title and date,
  "With transcript", "With audio", and Save to preset to your default context.
  Click Import. → the library shows All meetings with the meeting selected
  and its transcript; Finder shows the folder under that context with
  `meeting.json`, `transcript.json`, `transcript.md` and the audio; the
  `.earshotmeeting` stays in Downloads.
- I2. AirDrop an iPhone meeting that has no transcript yet (for example
  recorded with earmark unreachable). → it imports and appears in Pending as
  "In person"; it is not transcribed until you click Transcribe; then the
  speaker is `ROOM`.
- I3. Open the same bundle again from Downloads. → "A meeting named ... is
  already in the library." Import as Copy → a `-2` folder; repeat and Cancel
  → nothing new in Finder.
- I4. Close the library window (app still in the menu bar) and double-click a
  bundle in Finder. → the library window opens with the Import sheet. Quit
  earshot and double-click again. → earshot launches and shows the sheet.
- I5. Drag a bundle onto the library window, then onto earshot's Dock icon
  while it is running. → the Import sheet both times. Drag a `.txt` file onto
  the window. → nothing happens.
- I6. Make a damaged bundle (`cp` one, then change a byte in the middle with
  a hex editor, or rename a text file to `x.earshotmeeting`) and open it. →
  "earshot could not import this file: ... Nothing was added to the library."
  and `ls -a` of the meetings folder and both context folders shows no new
  folder and no `.import-*`.
- I7. Finder Get Info on a `.earshotmeeting`. → Kind "earshot meeting", Open
  with earshot (default).
- I8. Open a bundle while earshot shows its setup screen (for example after
  removing the token). → no sheet yet; after setup is saved the library
  appears with the Import sheet.

## 8. Deviations

- **`apps/DESIGN.md` 4.3** gains "Pinned by step 22 (Mac upload conversion)".
- **`apps/DESIGN.md` 4.4** gains "Pinned by step 22 (Mac import)": declaration,
  receiving path, flow, `.import-*` sweep.
- **`apps/DESIGN.md` 4.11**, "Which meetings": the sentence "A pass never
  reads or writes their files" is replaced by the taking rule (Transcribe in
  this process, or an app-written state after a relaunch), the routing of
  such meetings and the conversion.
- **`apps/DESIGN.md` 4.13** added (pending backlog).
- **Length is shown in the app's form** (`M:SS` / `H:MM:SS`, "Length unknown"),
  not the CLI's `HH:MM:SS` / `?`, so pending rows match library rows. Size is
  the CLI's value and rounding.
- **No one-by-one walk and no "transcribe all"**: each row has its own
  buttons, which is how a window offers the CLI's per-meeting choice; Quit has
  no equivalent.
- **Delete Recording deletes the whole meeting folder**, as the CLI's does,
  through step 21's delete with its refusals.
- **The CLI's local channel-silence skip** (`channel_peak_db`) is not
  reproduced: earmark's `/v1/calls` skips a silent channel itself (decision
  12).
- **A CLI job resumed by Transcribe keeps the CLI's state** (no `started_at`),
  so after a relaunch the app does not continue it on its own until
  Transcribe is clicked again (no second upload: same key).

## 9. Out of scope

- "Transcribe all", a summary after transcription (`--summarize`), audio
  playback.
- Exporting or sharing bundles from the Mac; a File > Import menu command.
- `application(_:open:)` as a fallback receiver (only if I4 fails).
- Moving or deleting the received `.earshotmeeting` file.
- Converting the Mac app's own WAV fallbacks (a failed encode keeps a 16 kHz
  mono WAV, which step 20 uploads as is).
- The release runbook and the ordering of the Mac sitting (step 23).

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option. No
entitlement was added.

1. **How Transcribe reaches the transcriber: take the meeting in
   `MacTranscriber`.** Options: (a) a request set plus app-written state
   (`started_at`) after a relaunch; (b) a persistent list of requested keys in
   the container; (c) a second transcriber for non-Mac meetings. (b) is one
   more file to keep in step with renames and deletes; (c) duplicates step
   20's write path and races it on the same folder. Chosen (a), the rule 4.12
   already uses for summaries.
2. **Routing of a CLI or iPhone meeting: step 20's rule with `mode` from
   `meeting.json`**, missing or unreadable meaning call, as
   `python/transcribe.py` does. A CLI call with both channels goes to
   `/v1/calls` (decision 12: the apps never merge), not as two jobs as the CLI
   did.
3. **What is converted: every upload of a non-Mac meeting except a 16 kHz mono
   FLAC.** Options: (a) `.wav` only; (b) everything but 16 kHz mono FLAC; (c)
   everything. (a) would upload the CLI's 48 kHz stereo FLACs (from
   `earshot clean`) unconverted; (c) re-encodes iPhone FLACs for nothing.
   Chosen (b), matching `convert_for_upload` in effect.
4. **Where conversion happens: inside the job's submit**, in the container,
   with the request key over the original. Converting before the job starts
   would need a second state to survive a relaunch.
5. **Receiving opened documents: SwiftUI `onOpenURL` on the library `Window`
   with `handlesExternalEvents`.** Options: (a) this; (b)
   `application(_:open:)` in the delegate adaptor; (c) `DocumentGroup`. (b)
   receives the event but cannot open a SwiftUI `Window` scene without a view's
   `openWindow`; (c) is a document app. Chosen (a), documented to open the
   matching scene; I4 checks it, (b) is the fallback.
6. **Pending lives in the library window**, as a sidebar item, not a separate
   window, so a row opens its detail like any meeting.
7. **Ignore while a job runs is refused** (the reservation of step 21), and a
   "Show Ignored" switch with Stop Ignoring replaces the CLI's "delete the
   marker to undo".
8. **Context choice**: Business, Personal or the meetings folder itself (the
   recorder's three), preset to the default context.
9. **Invalid bundles are refused before the context question** (inspect
   first), so nothing is asked about a file that cannot be imported; import
   still re-checks.
10. **`.import-*` leftovers are swept before each import**, never while one
    runs (imports are serial).
11. **`parse_swift.sh` uses its own `TMPDIR`**, as the orchestrator asked, with
    a unit test that proves the temporaries go.
