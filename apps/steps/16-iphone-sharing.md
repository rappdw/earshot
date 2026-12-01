# Step 16: iPhone sharing and audio retention

No operator decision is needed and no section 2 decision changes. Open
questions were settled by the orchestrator's rule (the recommended option) and
are listed under "Orchestrator decisions (dark mode, 2026-11-30)" at the end.
What the operator should know:

- **No new entitlement, no background mode, no new settings key.**
  `EarshotiOS.entitlements` stays an empty dict. The only `Info.plist` change
  is one exported type declaration for `.earshotmeeting` (section 4.6), which
  step 22's Mac app matches.
- **The share sheet hides every service Apple lets an app hide** (19
  documented activity types, everything but AirDrop, plus the row of
  suggested people). Save to Files cannot be hidden and stays. **Other apps'
  share extensions cannot be hidden by any app**, so the share options screen
  tells the user to choose AirDrop or Save to Files.
- **Audio is deleted only from meetings that have a transcript and no
  transcription job left**, as step 09's rule says. Summaries need only the
  transcript, so a summary job never keeps audio. A meeting being exported is
  skipped until the export is written.

`apps/DESIGN.md` changes are listed in section 8.

## 1. Outcome

A meeting row (swipe and context menu) and the meeting screen (toolbar) offer
Share. Share opens an options sheet with two choices: "Send to earshot on a
Mac", a `.earshotmeeting` bundle written by step 07's `MeetingBundle.export`,
with an "Include audio" switch; and "Share as text", copies of `transcript.md`
and `notes.md`. The chosen files are written to a fresh folder under
`<tmp>/Outgoing/`, excluded from backup and protected until first unlock, and
handed to a `UIActivityViewController` that excludes the documented service
activity types. When the sheet completes or is cancelled the folder is
removed; leftovers are removed at launch.

Audio retention runs when the app becomes active (always on the first
activation of the process, then when 24 hours have passed) and is checked
hourly while the app stays active. It deletes the audio files step 09's
`AudioRetention.expiredAudio` returns, after removing meetings whose recording
is unfinished or that a share is reading. A row whose meeting has a transcript
and no channel audio shows "Audio removed"; transcript and notes are
untouched.

- **EarshotCore** gains `MeetingShare` (choices, prepare, remove, sweep),
  `ShareFormat`, `MeetingShareChoices`, `MeetingShareError`, `SharePackage`,
  `MeetingShareText`, `RetentionSchedule`, `RetentionSweepReport`, the
  `PhoneAudioRetention` actor, `PhoneMeetingsLocation.outgoing(...)`, and
  `MeetingListRow.audioRemoved`.
- **iOS app** gains `RetentionModel`, `ShareModel`, `ShareSheet`,
  `ShareOptionsSheet`, Share actions in `PhoneHomeView` and `MeetingScreen`,
  the "Audio removed" row line, the wiring in `EarshotiOSApp` and
  `PhoneRootView`, and the type declaration in `Info.plist`.

## 2. Findings

### 2.1 Apple documentation (fetched 2026-11-30)

Read from the DocC JSON behind developer.apple.com
(`/tutorials/data/documentation/uikit/uiactivity/activitytype-swift.struct.json`
and each constant's page, `.../uiactivityviewcontroller/*.json`,
`.../uikit/uiactivitysectiontypes.json`):

- `UIActivity.ActivityType` lists exactly 20 constants, none marked
  deprecated: `addToHomeScreen` (iOS 16.4), `addToReadingList`, `airDrop`,
  `assignToContact`, `collaborationCopyLink` (16.0),
  `collaborationInviteWithLink` (16.0), `copyToPasteboard`, `mail`,
  `markupAsPDF` (11.0), `message`, `openInIBooks` (9.0), `postToFacebook`,
  `postToFlickr`, `postToTencentWeibo`, `postToTwitter`, `postToVimeo`,
  `postToWeibo`, `print`, `saveToCameraRoll`, `sharePlay` (15.4). There is no
  constant for Save to Files, so it cannot be excluded and needs no action.
- `excludedActivityTypes: [UIActivity.ActivityType]?`: "Each string you
  specify indicates a service that you do not want displayed". Default nil.
- `excludedActivitySectionTypes: UIActivitySectionTypes` (iOS 18.0): "Hides
  some sections of the activity view controller." Its only documented member
  is `peopleSuggestions` (no description on its page). Planned as hiding the
  suggested-people row, whose entries (Messages conversations, other apps'
  contacts) would bypass type exclusion. Whether AirDrop devices in that row
  also disappear is a device check (S4); the AirDrop button stays either way.
- `completionWithItemsHandler: (UIActivity.ActivityType?, Bool, [Any]?, (any
  Error)?) -> Void`: runs "when the user-selected service finishes operating
  on the data, or when the user dismisses the view controller". The docs do
  not name a thread, so the app hops to the main actor with a `Task`.
- Third-party (and Apple's own app) share extensions have no documented
  constant. An app could only guess their raw values, which are other
  bundles' identifiers and change; this plan does not guess.
- Build settings reference: `INFOPLIST_EXPAND_BUILD_SETTINGS`, "Expand build
  settings in the Info.plist file." The page does not state the default;
  Xcode's default is YES and the generated `CFBundleIdentifier` relies on it.
  The simulator test `shareTypeIsDeclared` proves the nested value is
  expanded.

### 2.2 The code as it is

- `MeetingBundle.export(_:includeAudio:to:limits:openFile:)` writes a temp
  file beside `destination` and renames it; it opens every source before
  writing. It throws `invalidFolderName`, `missingRecord`,
  `unreadableRecord`, `entryTooLarge`, `totalTooLarge`, `tooManyEntries`,
  `sourceChanged`, or an I/O error. With `includeAudio` and no audio it
  silently writes no audio entry, so the share layer must check first.
  `MeetingBundle.fileName(for:)` is `<folder>.earshotmeeting`.
- `AudioRetention.expiredAudio(in:now:days:)` returns every audio file
  (`far_remote`, `near_me`, `monitor_stereo`) of entries that have
  `transcript.json`, no `.earmark.json`, and a reference date at least N days
  old; days <= 0 returns nothing. It reads no file.
- Step 14 job state against the rule: the transcriber writes the transcript
  while `.earmark.json` exists (phase `waiting` or `done`), then
  `JobRunner.finish` sets `deleting`, sends the DELETE and clears the file
  (it clears even when the DELETE failed). A kill in between leaves `done` or
  `deleting`, which `TranscriptionPlan` turns into `.finish`. So audio is
  never due while the transcription job is open. With a transcript present,
  `TranscriptionPlan.decide` returns `.done` or `.finish` without looking at
  audio, and `JobRunner.finish` never reads the audio, so removing audio
  cannot make the transcriber fail or re-upload.
- Step 15: `MeetingFolder.summaryInput()` reads `transcript.md`, else
  `transcript.json`; it never reads audio. A summary job (`.earmark-summary.json`)
  therefore does not need audio, and `AudioRetention` rightly ignores it.
- Unlinking a file after `FileHandle(forReadingFrom:)` keeps it readable
  (probe below), so a sweep that removes audio while an export streams it
  would not corrupt the bundle; but a sweep before the export opens the file
  makes `MeetingAudio.find` return nil. The share holds the meeting in the
  retention actor for the duration of the export to close that window.
- `MeetingListRow.rows(from:recordingFolder:)` builds rows from the scan; its
  memberwise `public init` is called only inside `MeetingListRow.swift`, and
  `RecordingRow(` is built only in `RecorderModel.refreshList`. Adding fields
  breaks no test.
- `PhoneEarmarkAccess.currentSettings().audioRetentionDays` gives the days
  (default 14, 0 means never).
- `apps/ci/apple_config.py` word-scans every `.plist`, `.entitlements`,
  `.xcprivacy`, `.xcconfig`, `.yml` under `apps/iOS`, `apps/Shared`,
  `apps/macOS` and `project.yml` for the forbidden service names, and
  refuses `info:` in `project.yml`. The type declaration therefore goes in
  `apps/iOS/Support/Info.plist`, and no comment or string anywhere names
  Apple's cloud service. Logging is `AppLogger` only.
- `IOSAppConfigTests` (EarshotCore, Linux) already reads
  `iOS/Support/Info.plist` with `PropertyListSerialization`; a new suite can
  check the declaration in the sandbox.
- App test code cannot import EarshotCore (DESIGN 3): `ShareModel` and
  `RetentionModel` expose Foundation-typed results and `#if DEBUG`
  factories.

### 2.3 Probes (Swift 6.0.3, Linux, `swiftc -swift-version 6`, compiled and run)

- `FileManager.copyItem(at:to:)` into `<tmp>/Outgoing/<UUID>/` copies bytes
  unchanged (CRLF kept).
- A 3 MB file opened with `FileHandle(forReadingFrom:)`, then removed,
  still reads 3,000,000 bytes.
- An actor method
  `func whileHolding<T: Sendable>(_ name: String, _ work: @Sendable () async throws -> T) async rethrows -> T`
  that increments a count, runs `work` in `do`/`catch`, and decrements on
  both paths compiles in Swift 6 mode and releases the hold after a throw.
- The schedule rule (due when no last sweep, when `now >= last + 86400`, or
  when `now < last`) gives true, false at +86,399 s, true at +86,400 s, true
  for a clock moved back.
- `PropertyListSerialization` on Linux reads an XML plist with
  `UTExportedTypeDeclarations` (array of dict, nested dict and arrays) and
  returns the `$(EARSHOT_BUNDLE_ID_PREFIX)...` string literally.

### 2.4 Not checkable here

Everything under `apps/iOS` (UIKit, SwiftUI) cannot be compiled in the
sandbox; CI's macOS job is the first compiler. Planned APIs:
`UIActivityViewController(activityItems:applicationActivities:)`,
`excludedActivityTypes`, `excludedActivitySectionTypes` (iOS 18, the app
targets 26), `completionWithItemsHandler`, `UIWindowScene.keyWindow`,
`present(_:animated:)`, `.onChange(of:initial:_:)`, `.toolbar`,
`.sheet(item:)`, `Toggle`. What the share sheet shows, AirDrop, Save to
Files, the data protection class of the outgoing files and retention on a
real calendar are device checks (section 7).

## 3. Files

EarshotCore (`apps/EarshotCore/Sources/EarshotCore/`):

| File | Change |
|---|---|
| `MeetingShare.swift` | New. `ShareFormat`, `MeetingShareChoices`, `MeetingShareError`, `SharePackage`, `MeetingShareText`, `MeetingShare`. |
| `PhoneAudioRetention.swift` | New. `RetentionSchedule`, `RetentionSweepReport`, the `PhoneAudioRetention` actor. |
| `RecordingTypes.swift` | `PhoneMeetingsLocation`: add `outgoingFolderName`, `outgoing(temporaryDirectory:)`. |
| `MeetingListRow.swift` | Add `audioRemoved` (stored, init parameter with default `false`), `audioRemovedText`; `rows` sets it. |

EarshotCore tests (`apps/EarshotCore/Tests/EarshotCoreTests/`), all new:

| File | Purpose |
|---|---|
| `Support/ShareFixtures.swift` | Temp root and outgoing folders; a meeting with chosen files; a protect-call recorder. |
| `MeetingShareChoicesTests.swift` | What the options sheet offers. |
| `MeetingSharePrepareTests.swift` | Prepare, refusals, protection order, cleanup. |
| `RetentionScheduleTests.swift` | Each schedule branch. |
| `PhoneAudioRetentionTests.swift` | The sweep against step 14 and 15 state. |
| `MeetingListRowAudioTests.swift` | The "Audio removed" flag. |
| `IOSShareTypeTests.swift` | The `Info.plist` declaration, read on Linux. |

App layer:

| File | Change |
|---|---|
| `apps/iOS/App/Sharing/ShareModel.swift` | New. `@MainActor @Observable`: choices, prepare (holding the meeting in retention), finish, leftover sweep. |
| `apps/iOS/App/Sharing/ShareSheet.swift` | New. The excluded types, the controller factory, the UIKit presenter. |
| `apps/iOS/App/Sharing/ShareOptionsSheet.swift` | New. The two-choice options view. |
| `apps/iOS/App/Sharing/SharingDebugSupport.swift` | New, `#if DEBUG`: `ShareModel.forTesting`, `RetentionModel.forTesting`, `RetentionModel.sweepForTesting`. |
| `apps/iOS/App/Library/RetentionModel.swift` | New. `@MainActor` wiring of `PhoneAudioRetention`: scene phase, hourly loop, list refresh. |
| `apps/iOS/App/Recording/RecorderModel.swift` | `RecordingRow` gains `audioRemoved`; `refreshList` maps it. |
| `apps/iOS/App/Recording/PhoneHomeView.swift` | "Share" in the row actions; the "Audio removed" line; the options sheet. |
| `apps/iOS/App/Library/MeetingScreen.swift` | A toolbar Share button opening the options sheet. |
| `apps/iOS/App/Transcription/PhoneRootView.swift` | `.onChange(of: scenePhase, initial: true)` for retention. |
| `apps/iOS/App/EarshotiOSApp.swift` | Build `RetentionModel.live(recorder:)` and `ShareModel.live(retention:)`, sweep leftovers, put both in the environment. |
| `apps/iOS/Support/Info.plist` | Add `UTExportedTypeDeclarations` (4.6). |
| `apps/iOS/Tests/SharingWiringTests.swift` | New simulator tests (section 6). |
| `apps/LIVE-CHECKLIST.md` | New section "Step 16: iPhone sharing and audio retention", S1 to S9 (section 7), after the step 15 section. |
| `apps/DESIGN.md` | Done by this planner (section 8). |

Nothing under `bin/`, `python/`, `tests/`, `etc/`, `install.sh`, `.github/`,
`apps/ci/`, `apps/project.yml`, `apps/Shared/`, `apps/macOS/`, the
entitlements or the privacy manifests changes. No existing test file is
edited.

## 4. Interfaces

### 4.1 `MeetingShare.swift`

```swift
public enum ShareFormat: String, Sendable, CaseIterable {
    case bundle   // "Send to earshot on a Mac"
    case text     // "Share as text"
}

/// What the options sheet offers for one meeting. Reads files; writes nothing.
public struct MeetingShareChoices: Sendable, Equatable {
    /// .stillRecording or .notFound; when set, every other field is false.
    public let refusal: MeetingShareError?
    /// meeting.json is a file and MeetingBundle.isValidFolderName(folder.name).
    public let canSendBundle: Bool
    /// MeetingAudio.find(.far) or (.near) is non-nil.
    public let hasAudio: Bool
    /// transcript.json is a file and hasAudio is false.
    public let audioRemoved: Bool
    /// transcript.md or notes.md is a file.
    public let canShareText: Bool
    public init(refusal: MeetingShareError?, canSendBundle: Bool, hasAudio: Bool,
                audioRemoved: Bool, canShareText: Bool)
}

public enum MeetingShareError: String, Error, Sendable, Equatable, CaseIterable {
    case stillRecording, notFound, noRecord, audioRemoved, nothingToShare, tooLarge, couldNotPrepare
    public var message: String
}

/// The files of one share, in one folder of their own.
public struct SharePackage: Sendable, Equatable {
    /// <outgoing>/<UUID>
    public let directory: URL
    /// The files handed to the share sheet, in order.
    public let files: [URL]
    public init(directory: URL, files: [URL])
}

/// Fixed texts of the options sheet.
public enum MeetingShareText {
    public static let bundleTitle = "Send to earshot on a Mac"
    public static let bundleDetail = "One file that earshot on a Mac imports, with the transcript and the summary."
    public static let includeAudio = "Include audio"
    public static let textTitle = "Share as text"
    public static let textDetail = "The transcript and the summary as Markdown files."
    public static let noText = "There is no transcript or summary to share yet."
    public static let destinationNotice = "Choose AirDrop or Save to Files. Other apps can send it off this iPhone."
    public static let preparing = "Preparing the file"
}

public enum MeetingShare {
    public static let transcriptSuffix = "-transcript.md"
    public static let notesSuffix = "-notes.md"

    public static func choices(for folder: MeetingFolder) -> MeetingShareChoices

    /// Checks, then writes the share's files into a new <outgoing>/<UUID>
    /// folder. `protect` is called on `outgoing` after it is created, on the
    /// package folder before any file is written, and on the package folder
    /// again after the files are written. On any error the package folder is
    /// removed and a MeetingShareError is thrown.
    public static func prepare(_ folder: MeetingFolder, format: ShareFormat, includeAudio: Bool,
                               outgoing: URL, limits: MeetingBundleLimits = .standard,
                               protect: (URL) throws -> Void) throws -> SharePackage

    /// Removes package.directory; errors ignored.
    public static func remove(_ package: SharePackage)

    /// Removes every entry inside `outgoing`; keeps `outgoing`; a missing folder is fine.
    public static func sweep(outgoing: URL)
}
```

| Error | `message` |
|---|---|
| `stillRecording` | `This recording is still being saved. Try again when it is finished.` |
| `notFound` | `This meeting is no longer on this iPhone.` |
| `noRecord` | `This meeting's details could not be read, so it cannot be sent to a Mac.` |
| `audioRemoved` | `The audio of this meeting has been removed. Turn off Include audio to send the rest.` |
| `nothingToShare` | `There is no transcript or summary to share yet.` |
| `tooLarge` | `This meeting is too large to send. Turn off Include audio and try again.` |
| `couldNotPrepare` | `earshot could not prepare the file. Free some space and try again.` |

### 4.2 `PhoneAudioRetention.swift`

```swift
public enum RetentionSchedule {
    public static let interval: TimeInterval = 86_400
    /// True when lastSweep is nil, when now - lastSweep >= interval, or when
    /// now < lastSweep (the clock moved back).
    public static func isDue(lastSweep: Date?, now: Date) -> Bool
}

public struct RetentionSweepReport: Sendable, Equatable {
    /// Folder names with at least one file removed, in scan order.
    public var meetings: [String]
    public var deletedFiles: Int
    public var failedFiles: Int
    public init(meetings: [String] = [], deletedFiles: Int = 0, failedFiles: Int = 0)
}

/// Deletes expired audio on the iPhone (DESIGN 4.5, 4.10). One instance per process.
public actor PhoneAudioRetention {
    public init(root: URL, clock: any Clock, timeZone: TimeZone, logger: AppLogger,
                removeFile: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) })
    /// The time of this instance's last sweep, nil before the first.
    public var lastSweep: Date? { get }
    /// sweep(days:) when RetentionSchedule.isDue(lastSweep:now: clock.now()); else nil.
    public func sweepIfDue(days: Int) -> RetentionSweepReport?
    /// Always sweeps and sets lastSweep to clock.now().
    @discardableResult
    public func sweep(days: Int) -> RetentionSweepReport
    /// Holds `folderName` (a sweep skips it) while `work` runs; released on return and on throw.
    public func whileHolding<T: Sendable>(_ folderName: String,
                                          _ work: @Sendable () async throws -> T) async rethrows -> T
}
```

`sweep` and `sweepIfDue` are synchronous actor methods: the scan and the
removals happen with no suspension point, so a hold either precedes the scan
or follows the whole sweep.

### 4.3 Other EarshotCore additions

```swift
extension PhoneMeetingsLocation {
    public static let outgoingFolderName = "Outgoing"
    /// temporaryDirectory/Outgoing
    public static func outgoing(temporaryDirectory: URL) -> URL
}

public struct MeetingListRow {
    /// hasTranscript, recorderState == .none, and entry.hasAudio is false.
    public let audioRemoved: Bool                       // new; init parameter `audioRemoved: Bool = false`, last
    public static let audioRemovedText = "Audio removed"
}
```

### 4.4 App layer

```swift
// apps/iOS/App/Library/RetentionModel.swift
@MainActor
final class RetentionModel {
    let retention: PhoneAudioRetention
    init(retention: PhoneAudioRetention, days: @escaping @MainActor () -> Int)
    static func live(recorder: RecorderModel) -> RetentionModel   // weak recorder; days from PhoneEarmarkAccess.currentSettings()
    /// .active: sweepIfDue now, then start the hourly loop if none runs.
    /// .background: cancel the loop. Other phases: nothing.
    func scenePhaseChanged(isActive: Bool, isBackground: Bool)
}

// apps/iOS/App/Sharing/ShareModel.swift
@MainActor @Observable
final class ShareModel {
    enum Kind: Equatable { case bundle, text }
    struct Choices: Equatable {
        let refusal: String?        // the MeetingShareError message
        let canSendBundle: Bool
        let hasAudio: Bool
        let audioRemoved: Bool
        let canShareText: Bool
    }
    enum PrepareResult: Equatable { case ready([URL]), refused(String) }
    private(set) var isPreparing = false
    init(root: URL, outgoing: URL, retention: PhoneAudioRetention)
    static func live(retention: PhoneAudioRetention) -> ShareModel      // root: PhoneMeetingsLocation.root(applicationSupport:), outgoing: PhoneMeetingsLocation.outgoing(temporaryDirectory: URL.temporaryDirectory)
    func choices(folderName: String) async -> Choices
    func prepare(folderName: String, kind: Kind, includeAudio: Bool) async -> PrepareResult
    /// Removes the current package (off the main actor); idempotent.
    func finished() async
    /// MeetingShare.sweep(outgoing:), off the main actor.
    func sweepLeftovers() async
}

// apps/iOS/App/Sharing/ShareSheet.swift
@MainActor
enum ShareSheet {
    static let excludedActivityTypes: [UIActivity.ActivityType]   // section 5.3, in that order
    static func makeController(items: [URL],
                               completion: @escaping @MainActor @Sendable () -> Void) -> UIActivityViewController
    /// Presents on the topmost presented controller of the foreground-active scene's key window. False when none.
    static func present(_ controller: UIViewController) -> Bool
}

// apps/iOS/App/Sharing/ShareOptionsSheet.swift
struct ShareTarget: Identifiable, Hashable { let id: String /* folder name */; let title: String }
struct ShareOptionsSheet: View { let target: ShareTarget }

// apps/iOS/App/Sharing/SharingDebugSupport.swift (#if DEBUG)
extension ShareModel { static func forTesting(root: URL, outgoing: URL) -> ShareModel }   // its own PhoneAudioRetention over root
extension RetentionModel {
    static func forTesting(root: URL) -> RetentionModel
    /// retention.sweep(days:) now; returns deletedFiles.
    func sweepForTesting(days: Int) async -> Int
}

// RecordingRow (RecorderModel.swift)
let audioRemoved: Bool
```

App test code uses only `ShareModel.Kind`, `Choices`, `PrepareResult`, `URL`,
`Int` and `UIActivityViewController`.

### 4.5 Files on disk

- `<tmp>/Outgoing/<UUID>/<folder>.earshotmeeting` (bundle), or
  `<tmp>/Outgoing/<UUID>/<folder>-transcript.md` and
  `<tmp>/Outgoing/<UUID>/<folder>-notes.md` (text, only those that exist,
  transcript first). `<tmp>` is `URL.temporaryDirectory` (the app
  container's `tmp/`).
- No settings key, no new state file, no marker for removed audio.
  `meeting.json` is not touched by retention.

### 4.6 `Info.plist` (`apps/iOS/Support/Info.plist`), added key

```xml
<key>UTExportedTypeDeclarations</key>
<array>
	<dict>
		<key>UTTypeIdentifier</key>
		<string>$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle</string>
		<key>UTTypeDescription</key>
		<string>earshot meeting</string>
		<key>UTTypeConformsTo</key>
		<array>
			<string>public.data</string>
		</array>
		<key>UTTypeTagSpecification</key>
		<dict>
			<key>public.filename-extension</key>
			<array>
				<string>earshotmeeting</string>
			</array>
		</dict>
	</dict>
</array>
```

No `CFBundleDocumentTypes`, `UTImportedTypeDeclarations`,
`LSSupportsOpeningDocumentsInPlace` or `UIFileSharingEnabled`: the iPhone
sends bundles and never opens them. **Step 22** puts the identical dict in
`apps/macOS/Support/Info.plist` under `UTExportedTypeDeclarations` (same
identifier, expanded from the same `EARSHOT_BUNDLE_ID_PREFIX`, same extension
and conformance) and adds `CFBundleDocumentTypes` with `LSItemContentTypes`
`[$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle]`, `CFBundleTypeRole`
`Viewer` and `LSHandlerRank` `Owner`. The two apps then agree on the type by
identifier, and a file that arrives without type metadata (Finder, a USB
stick) still matches by its extension.

## 5. Behaviour and edge cases

### 5.1 `MeetingShare.choices`

1. `RecordingFinisher.isUnfinished(folder)` → refusal `.stillRecording`, all
   flags false.
2. Not a directory → refusal `.notFound`, all flags false.
3. Otherwise the flags as documented in 4.1. A folder with transcript but no
   audio has `audioRemoved` true; one with neither has it false.

### 5.2 `MeetingShare.prepare`

Checks, in order, before anything is created:

1. `.stillRecording` / `.notFound` as in 5.1.
2. `.bundle`: `meeting.json` not a file, or `!isValidFolderName` →
   `.noRecord`. `includeAudio` and no channel audio (`MeetingAudio.find`
   for both channels nil) → `.audioRemoved`.
3. `.text`: neither `transcript.md` nor `notes.md` is a file →
   `.nothingToShare`.

Then:

4. `createDirectory(outgoing, withIntermediateDirectories: true)`;
   `protect(outgoing)`.
5. `directory = outgoing/<UUID>`; create it; `protect(directory)`.
6. `.bundle`: `MeetingBundle.export(folder, includeAudio:, to:
   directory/MeetingBundle.fileName(for: folder), limits:)`. `.text`:
   `copyItem` of `transcript.md` to `<name>-transcript.md`, then `notes.md`
   to `<name>-notes.md`, each only when it is a file.
7. `protect(directory)` again (sets the class on the written files).
8. Return `SharePackage(directory:, files:)`.

Any throw in 4 to 7: remove `directory` if it was created, then throw the
mapped error. `MeetingBundleError.invalidFolderName`, `.missingRecord`,
`.unreadableRecord` → `.noRecord`; `.entryTooLarge`, `.totalTooLarge`,
`.tooManyEntries` → `.tooLarge`; every other error (including a throwing
`protect` and `sourceChanged`) → `.couldNotPrepare`. The bundle never holds
`.earmark.json`, `.earmark-summary.json`, `.earshot-ignore` or
`.earshot-recording` (step 07's export picks files by name).

### 5.3 The share sheet

`ShareSheet.makeController(items:completion:)`:
`UIActivityViewController(activityItems: items, applicationActivities: nil)`,
`excludedActivityTypes = excludedActivityTypes`,
`excludedActivitySectionTypes = .peopleSuggestions`,
`completionWithItemsHandler = { _, _, _, _ in Task { @MainActor in completion() } }`
(completion on success, failure and cancel alike), and
`popoverPresentationController?.sourceView` set to the presenting view when
presenting (harmless on iPhone).

`excludedActivityTypes`, exactly these 19, in this order (every documented
constant except `airDrop`):

| Type | Why excluded |
|---|---|
| `.mail` | Sends the file through a mail server. |
| `.message` | Sends through Messages (Apple's servers or a carrier). |
| `.postToFacebook` | Posts to a social service. |
| `.postToTwitter` | Posts to a social service. |
| `.postToWeibo` | Posts to a social service. |
| `.postToTencentWeibo` | Posts to a social service. |
| `.postToFlickr` | Uploads to a photo service. |
| `.postToVimeo` | Uploads to a video service. |
| `.sharePlay` | Shares through a FaceTime session. |
| `.collaborationInviteWithLink` | Makes an Apple-hosted collaboration link. |
| `.collaborationCopyLink` | Makes an Apple-hosted collaboration link. |
| `.addToReadingList` | Safari's reading list, synced by Apple's account service. |
| `.saveToCameraRoll` | The photo library, which may sync off the device. |
| `.openInIBooks` | Books, which may sync documents off the device. |
| `.copyToPasteboard` | Any app can read the pasteboard, and Universal Clipboard moves it to other devices. |
| `.print` | Hands the content to a printer that may not be the user's. |
| `.markupAsPDF` | Makes a PDF copy that leaves earshot's control. |
| `.assignToContact` | Writes into Contacts, which may sync. |
| `.addToHomeScreen` | Not a destination for a meeting; excluded so only AirDrop and Save to Files are system choices. |

Kept: `.airDrop`. Save to Files has no constant and stays. App extensions
(Notes, Reminders, other apps' share extensions, "Open in" apps that accept
any file) cannot be excluded; `MeetingShareText.destinationNotice` is shown
above the choices.

`ShareSheet.present`: the first `UIWindowScene` in
`UIApplication.shared.connectedScenes` whose `activationState` is
`.foregroundActive`; its `keyWindow?.rootViewController`; follow
`presentedViewController` to the top; `present(controller, animated: true)`;
true. None found → false.

### 5.4 The share flow (app)

`ShareOptionsSheet(target:)`, shown with `.sheet(item:)` from a row action or
the meeting screen's toolbar:

- `.task`: `choices = await share.choices(folderName: target.id)`;
  `includeAudio = choices.hasAudio` (on by default when there is audio).
- A refusal shows `Text(verbatim: refusal)` and a Close button only.
- Otherwise a `Form`: `Text(verbatim: MeetingShareText.destinationNotice)`
  (secondary); section one: `Text(verbatim: bundleTitle)` button (disabled
  unless `canSendBundle`), `bundleDetail` (footnote), then
  `Toggle(MeetingShareText.includeAudio, isOn:)` when `hasAudio`, or
  `Text(verbatim: MeetingListRow.audioRemovedText)` when `audioRemoved`
  (app code may name EarshotCore; only app test code may not); section two: `textTitle` button, disabled with `noText` shown when
  `!canShareText`, `textDetail` (footnote). A Cancel toolbar button.
- A tap: `isPreparing` shows a `ProgressView` with `preparing`; `result =
  await share.prepare(...)`. `.refused(text)` → an alert with
  `Text(verbatim: text)`. `.ready(urls)` → `ShareSheet.makeController(items:
  urls) { Task { await share.finished(); dismiss() } }`, then
  `ShareSheet.present`; false → `await share.finished()` and an alert
  "earshot could not open the share sheet."

`ShareModel.prepare`: find the folder with
`PhoneMeetingsLocation.folder(named:in: root)` (nil →
`.refused(MeetingShareError.notFound.message)`); `isPreparing = true`;
`try await retention.whileHolding(folderName) { try MeetingShare.prepare(folder,
format:, includeAudio:, outgoing:, protect: { try
DeviceFileProtection.protectFolder($0) }) }`; `isPreparing = false`; keep
the package as `current` (a previous one still set is removed first);
`.ready(package.files)`. A `MeetingShareError` → `.refused(message)`; any
other error → `.refused(couldNotPrepare.message)`. Logs: `info("share
prepared \(format)")`, `error("share refused \(error)")` (both
`CaseIterable` String enums). No name, title or path in any log.

`ShareModel.finished()`: take `current`, set it nil, remove it in
`Task.detached`, awaited. `EarshotiOSApp.init` starts `Task { await
share.sweepLeftovers() }`.

### 5.5 `PhoneAudioRetention.sweep(days:)`

1. `now = clock.now()`; `lastSweep = now`.
2. Scan `MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone:)`; a
   thrown scan → log "audio retention scan failed", return an empty report.
3. Keep entries whose `folder.name` is not held and that are not
   `RecordingFinisher.isUnfinished`.
4. `files = AudioRetention.expiredAudio(in: kept, now:, days:)` (so `days <=
   0`, no transcript, a transcription job state, a recent or unknown date all
   keep the audio).
5. For each file, `removeFile(url)`: success → `deletedFiles += 1` and its
   folder name is appended to `meetings` once; throw → `failedFiles += 1`
   (the next sweep tries again).
6. Log `info("audio retention removed \(deletedFiles) files from \(meetings.count) meetings")`
   when `deletedFiles > 0`, and `error("audio retention could not remove \(failedFiles) files")`
   when `failedFiles > 0`. Counts only.

`.earmark-summary.json` does not keep audio, by design (2.2). The
transcription state file, in any phase, does (step 09's rule).

### 5.6 Retention in the app

- `PhoneRootView` adds `.onChange(of: scenePhase, initial: true) {
  retention.scenePhaseChanged(isActive: scenePhase == .active, isBackground:
  scenePhase == .background) }` as its own modifier; the existing
  `.onChange(of: scenePhase)` for the transcriber and library is unchanged.
  `initial: true` covers a launch that starts active (the "on launch" sweep).
  A launch straight into the background (a background upload relaunch) does
  not sweep until the user opens the app.
- `scenePhaseChanged(isActive: true, ...)`: `Task { await sweepIfDue() }`,
  and, when no loop task exists, `loop = Task { while !Task.isCancelled {
  try? await Task.sleep(for: .seconds(3600)); if Task.isCancelled { return };
  await sweepIfDue() } }`. `isBackground: true` cancels and clears the loop.
- `sweepIfDue()`: `days = self.days()`; `report = await
  retention.sweepIfDue(days: days)`; when `report?.deletedFiles ?? 0 > 0`,
  `await recorder?.refreshList()`.
- Retention needs no server or token and runs before setup is complete
  (there are no transcribed meetings then anyway).
- Changing the retention days in settings takes effect at the next due
  sweep (at most a day, or the next launch).

### 5.7 Screens

- **Row.** `RecordingRow.audioRemoved` from `MeetingListRow.audioRemoved`.
  `rowBody` shows `Text(verbatim: MeetingListRow.audioRemovedText)` as a
  secondary footnote line under the transcription line when true. The row
  actions (swipe and context menu, only when `canEdit`) gain "Share"
  (`square.and.arrow.up`) setting `sharing = ShareTarget(id: folderName,
  title:)`; `.sheet(item: $sharing) { ShareOptionsSheet(target: $0) }`.
- **MeetingScreen.** `.toolbar { ToolbarItem(placement: .topBarTrailing) {
  Button { sharing = ShareTarget(...) } label: { Label("Share", systemImage:
  "square.and.arrow.up") } } }` and the same `.sheet(item:)`.
- `ShareModel` and `RetentionModel` reach the views through
  `.environment(share)`; `RetentionModel` is not `@Observable` and is passed
  to `PhoneRootView` as a property built in `EarshotiOSApp`.

### 5.8 Things that are easy to get wrong

- Do not check `includeAudio` after the export: `export` silently drops
  missing audio. Check before (5.2 step 2), inside the hold.
- Protect the package folder **before** writing into it, then again after:
  a file written by rename takes its folder's class, a copied file may not.
- Remove the package on every completion call, cancel included, and only
  there (and at the next launch). Never before the handler fires: Save to
  Files and AirDrop read the file until then.
- `sweep` must not `await` between the scan and the removals, or a hold
  taken in between would be ignored.
- Never delete audio of an unfinished recording even if a `transcript.json`
  somehow exists, and never touch `meeting.json`, `transcript.*`,
  `notes.md` or state files.
- Only `Text(verbatim:)` for titles and messages; no title, folder name or
  path in a log line (`AppLogger` refuses String interpolation anyway).
- In `@Sendable` closures capture `let`s only (Swift 6); no captured `var`.
- No string anywhere names Apple's cloud service (the config word scan).

## 6. Tests

All EarshotCore tests use temp folders (`RepoFiles.temporaryDirectory()`,
removed in `defer`), `FakeClock`, `MemoryLogSink`; no socket, no sleep. Every
new file is a `struct` suite of `@Test` functions. Every throwing call inside
`#require`/`#expect` has its own inner `try`. No string interpolation in trait
comments. No test relies on file permissions (CI may run as root); failures
are injected through `removeFile` and `protect`. Async results are awaited
(`await` on the actor), never assumed.

### 6.1 Fakes and support

- `Support/ShareFixtures.swift`: `root` and `outgoing` temp folders; `func
  meeting(_ name: String = "2026-11-28_090000_weekly-sync", files:
  [String: Data]) -> MeetingFolder` (writes the named files; `record(startedAt:)`
  gives a finished `meeting.json` via `LibraryFixtures.record`);
  `final class ProtectLog: @unchecked Sendable` (lock-protected) whose
  `record(_ url:)` appends `(path, sorted child names)` and can be told to
  throw on call n; `func packages() -> [String]` lists `outgoing`.
- Retention tests build meetings with `LibraryFixtures.meeting` and
  `LibraryFixtures.record`, and the step 14 state file text
  `{"jobs": {"far": {"job_id": "...", "key": "k", "phase": "<phase>"}}}`.
- No new fake transport: nothing here touches the network.

### 6.2 Acceptance criteria → tests

| Criterion | Tests |
|---|---|
| Share offers two choices: a `.earshotmeeting` bundle with an include-audio switch, and text (`transcript.md` and `notes.md`) | Core `MeetingShareChoicesTests.transcribedMeetingWithAudioOffersBoth` (all of `canSendBundle`, `hasAudio`, `canShareText` true, `audioRemoved` false, no refusal); `untranscribedMeetingOffersBundleOnly` (`canShareText` false, `hasAudio` true); `meetingWithoutRecordCannotBeBundled` (`canSendBundle` false); `unfinishedRecordingIsRefused` (refusal `.stillRecording`, every flag false); `missingFolderIsNotFound`. `MeetingSharePrepareTests.bundleWithAudioHoldsMeetingFiles` (fixture with `meeting.json`, `transcript.json`, `transcript.md`, `notes.md`, `far_remote.flac`, `.earmark-summary.json`, `.earshot-ignore`: one file named `2026-11-28_090000_weekly-sync.earshotmeeting` directly in a single `<outgoing>/<UUID>`; `MeetingBundle.inspect(at:)` gives entries exactly `[meeting.json, transcript.json, transcript.md, notes.md, far_remote.flac]`); `bundleWithoutAudioLeavesAudioOut` (entries without `far_remote.flac`); `audioRequestedButRemovedIsRefused` (no audio, `includeAudio: true`: `.audioRemoved`, `outgoing` holds no package); `textShareCopiesFilesUnchanged` (transcript text with CRLF and `[a](https://e.invalid)`: files `<name>-transcript.md` then `<name>-notes.md`, bytes equal to the sources); `textShareSkipsMissingNotes` (one file); `textShareWithNothingIsRefused` (`.nothingToShare`); `messagesAreExact` (every row of the 4.1 table and every `MeetingShareText` constant). iOS `SharingWiringTests.bundleIsPreparedAndRemoved`, `textIsPreparedAndRemoved`. The two buttons and the switch: by reading (5.4) and device check S1 to S3. |
| The share sheet excludes data-sending activity types as far as the system allows; AirDrop and Save to Files remain | iOS `SharingWiringTests.shareSheetExcludesServicesKeepsAirDrop` (`makeController`: `Set(excludedActivityTypes ?? [])` equals the 19 types of 5.3, does not contain `.airDrop`, count 19; `excludedActivitySectionTypes.contains(.peopleSuggestions)`). Device check S4. |
| The exported file is written to a temporary location that is itself excluded from backup | Core `MeetingSharePrepareTests.packageIsProtectedBeforeAndAfterWriting` (`ProtectLog` calls exactly: `outgoing` with its children, the package folder with no children, the package folder with the exported file); `protectFailureRemovesPackage` (throw on the package folder's first call: `.couldNotPrepare`, `outgoing` empty); `exportFailureRemovesPackage` (`limits` with `audioBytes: 1`: `.tooLarge`, `outgoing` empty). iOS `SharingWiringTests.bundleIsPreparedAndRemoved` (the package folder and `Outgoing` read back `isExcludedFromBackup == true` through a fresh URL). Protection class: device check S5. |
| ... and removed after the share completes or is cancelled | Core `MeetingSharePrepareTests.removeDeletesOnlyThePackage` (`outgoing` stays, package gone); `sweepRemovesLeftovers` (two package folders and a stray file removed, `outgoing` kept; a missing `outgoing` does not throw). iOS `bundleIsPreparedAndRemoved` and `textIsPreparedAndRemoved` (after `await finished()` the files and the package folder are gone; a second `finished()` is harmless). Completion on both paths: `makeController` sets one handler for every outcome (by reading, 5.3); device check S5. |
| On launch and daily while active, the retention rule of step 09 deletes expired audio | Core `RetentionScheduleTests.firstSweepIsDue`, `dueAfterOneDay` (exactly 86,400 s), `notDueWithinADay` (86,399 s), `dueWhenClockMovedBack`. `PhoneAudioRetentionTests.sweepIfDueRunsOncePerDay` (first call returns a report and removes an expired meeting's audio; a second expired meeting added and a call at the same time returns nil and keeps it; `clock.advance(by: 86_400)`: a report that removes it); `expiredAudioIsDeleted` (started 15 days ago, `days: 14`: `far_remote.flac` and `monitor_stereo.wav` gone, report `deletedFiles == 2`, `meetings == [name]`); `recentAudioIsKept` (13 days); `zeroDaysDeletesNothing`. iOS `SharingWiringTests.retentionRemovesExpiredAudio`. Scene-phase wiring by reading (5.6); device check S6. |
| Retention never deletes audio that pending transcription or summary work still needs (added, brief) | Core `PhoneAudioRetentionTests.untranscribedAudioIsKept` (no transcript, 100 days old, also with `.earshot-ignore`); `transcriptionStateKeepsAudio` (parameterized over phases `submitting`, `waiting`, `done`, `deleting` with `transcript.json` present: audio kept; after the state file is removed a sweep deletes it); `unfinishedRecordingIsKept` (transcript plus `.earshot-recording`: kept); `summaryJobDoesNotNeedAudio` (`.earmark-summary.json` in `waiting`, transcribed, 30 days: audio removed, `.earmark-summary.json` byte-identical, `summaryInput()` still equals `transcript.md`'s text); `heldMeetingIsSkippedUntilReleased` (inside `whileHolding(name)`, `await retention.sweep(days: 14)` deletes nothing and the file exists; after it returns, a sweep deletes it); `holdIsReleasedWhenWorkThrows`. |
| The meeting then shows "audio removed"; transcript and notes are unaffected | Core `MeetingListRowAudioTests.transcribedWithoutAudioShowsAudioRemoved` (`audioRemoved` true, `audioRemovedText == "Audio removed"`); `audioPresentIsNotRemoved`; `untranscribedWithoutAudioIsNotRemoved` (only `meeting.json`); `unfinishedRecordingIsNotRemoved` (marker, transcript, no audio). `MeetingShareChoicesTests.audioRemovedMeetingOffersNoAudio` (`hasAudio` false, `audioRemoved` true, both choices still offered). `PhoneAudioRetentionTests.expiredAudioIsDeleted` also checks `meeting.json`, `transcript.json`, `transcript.md` and `notes.md` are byte-identical after the sweep. iOS `retentionRemovesExpiredAudio` (same check through the app wiring). Row line by reading (5.7); device check S6. |
| A failed removal is counted and retried, and logs carry no names (added) | Core `PhoneAudioRetentionTests.failedRemovalIsRetried` (`removeFile` throws on the first sweep: `failedFiles == 1`, `meetings == []`, file kept; a second instance with the default remover deletes it); `logsCarryCountsOnly` (after a sweep and a refused share, no `MemoryLogSink` entry contains the folder name or the title). |
| The iPhone declares the bundle type and opens none (added) | Core `IOSShareTypeTests.meetingBundleTypeIsExported` (one dict: identifier `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle`, description `earshot meeting`, conforms `["public.data"]`, extensions `[MeetingBundle.fileExtension]`); `iPhoneOpensNoDocuments` (no `CFBundleDocumentTypes`, `UTImportedTypeDeclarations`, `LSSupportsOpeningDocumentsInPlace`, `UIFileSharingEnabled`). Existing `IOSAppConfigTests.entitlementsStayEmpty` and `backgroundModesIsAudioOnly` unchanged and passing. iOS `SharingWiringTests.shareTypeIsDeclared` (`Bundle.main.infoDictionary`: identifier has suffix `.earshot.meeting-bundle`, has no `$(`, starts with the bundle id's prefix before `.earshot.ios`). |
| Checklist items cover AirDrop of a bundle to a Mac and Save to Files | `apps/LIVE-CHECKLIST.md` section "Step 16: iPhone sharing and audio retention" holds S1 to S9 as written in section 7 (grep). |

### 6.3 Simulator tests (`apps/iOS/Tests/SharingWiringTests.swift`)

`@Suite(.serialized) @MainActor struct SharingWiringTests`, temp `root` and
`outgoing` per test under `FileManager.default.temporaryDirectory`, removed in
`defer`. Meetings are written as in `LibraryWiringTests.makeMeeting` plus
`far_remote.flac` bytes (any content; export does not decode audio) and
`transcript.md`.

- `shareSheetExcludesServicesKeepsAirDrop` (6.2).
- `bundleIsPreparedAndRemoved`: `ShareModel.forTesting(root:outgoing:)`;
  `prepare(folderName:, kind: .bundle, includeAudio: true)` is `.ready([u])`,
  `u.lastPathComponent == name + ".earshotmeeting"`, the file exists, its
  parent and `outgoing` are excluded from backup; `await finished()`: the
  parent is gone, `outgoing` exists.
- `textIsPreparedAndRemoved`: `.text` gives two URLs, names as 4.5, bytes
  equal; `finished()` removes them.
- `refusalIsAMessage`: an unfinished meeting gives `.refused("This recording
  is still being saved. Try again when it is finished.")`; `".."` gives
  `.refused("This meeting is no longer on this iPhone.")`.
- `retentionRemovesExpiredAudio`: `RetentionModel.forTesting(root:)`, a
  transcribed meeting started 2026-01-01 with `far_remote.flac`;
  `await sweepForTesting(days: 14) == 1`; audio gone; `meeting.json`,
  `transcript.json`, `transcript.md` unchanged.
- `shareTypeIsDeclared` (6.2).

## 7. Verification

**Sandbox (the verifier runs):**

```sh
make check
cd apps/EarshotCore && swift test --filter 'MeetingShare|RetentionSchedule|PhoneAudioRetention|MeetingListRowAudio|IOSShareType|AudioRetention|IOSAppConfig|MeetingListRow'
grep -n "excludedActivity" apps/iOS/App/Sharing/ShareSheet.swift        # the 19 types and .peopleSuggestions
grep -rn "\.airDrop" apps/iOS/App                                        # expect nothing
grep -rniE "i[c]loud" apps/iOS apps/EarshotCore/Sources                  # expect nothing
grep -n "Step 16: iPhone sharing and audio retention" apps/LIVE-CHECKLIST.md
git diff --stat apps...HEAD -- bin python tests etc install.sh .github apps/ci apps/project.yml apps/macOS apps/Shared apps/iOS/Support/EarshotiOS.entitlements apps/iOS/App/PrivacyInfo.xcprivacy   # expect nothing
git diff apps...HEAD -- apps/EarshotCore/Tests apps/iOS/Tests apps/Shared/Tests | grep -E '^-[^-]' | head   # expect no removed lines
```

The verifier also reads the app files against 5.3, 5.4, 5.6 and 5.7: no
branch that decides what is shared, what is excluded from backup or what
audio is deleted lives outside EarshotCore, except the activity type list
(UIKit constants), which `shareSheetExcludesServicesKeepsAirDrop` pins.

**CI's macOS job** (`make check-apple`) proves both apps compile with the new
iOS files and the `Info.plist` change, and runs `SharingWiringTests` (all six)
plus every earlier suite unchanged.

**Device checks** (the verifier lists them as UNVERIFIED; the implementer
adds them to `apps/LIVE-CHECKLIST.md` as below):

- S1, AirDrop a bundle to a Mac. Open a transcribed and summarized meeting,
  Share, leave Include audio on, Send to earshot on a Mac, AirDrop, choose
  your Mac, and keep the sheet open until it says Sent. → On the Mac,
  `~/Downloads/<folder>.earshotmeeting` exists; `unzip -t` reports no errors
  and lists `meeting.json`, `transcript.json`, `transcript.md`, `notes.md`
  and `far_remote.flac` under one folder. (Step 22 imports it.)
- S2, bundle without audio. Same, with Include audio off. → the archive lists
  no audio file and is a few KB to a few hundred KB.
- S3, Save to Files. Share, Share as text, Save to Files, On My iPhone, Save.
  Then the same with Send to earshot on a Mac. → Files shows
  `<folder>-transcript.md`, `<folder>-notes.md` and the bundle; the Markdown
  files open with the same text as the meeting screen; the bundle's size in
  Files matches what S1 produced.
- S4, the share sheet. Open each share choice. → AirDrop and Save to Files are
  offered; Mail, Messages, Copy, Print, Markup, Books, SharePlay, Reading
  List, Save Image and any social service are not; no row of suggested
  people. The notice "Choose AirDrop or Save to Files. Other apps can send it
  off this iPhone." is shown. (Third-party apps or Notes may appear in the
  app row; that is the documented limit.)
- S5, cleanup and protection. Run the iOS tests on the device (Xcode, the
  phone as destination): `SharingWiringTests` and
  `DeviceFileProtectionTests` pass. Then start a share and, with the sheet
  open, download the app container (Xcode, Devices, the app, Download
  Container): `tmp/Outgoing/<UUID>/` holds the file. Cancel the sheet and
  download again. → `tmp/Outgoing` is empty. Repeat after a completed
  AirDrop. → empty.
- S6, retention. In Settings set audio retention to 1 day. Pick a transcribed
  meeting recorded more than a day ago (or turn off automatic date and time
  and set the date 2 days ahead), then bring earshot to the foreground. → the
  row shows "Audio removed"; the transcript and summary open unchanged; Share
  shows "Audio removed" instead of the switch, and a bundle holds no audio.
  Restore automatic date and time.
- S7, retention keeps pending audio. With WireGuard off, record 30 seconds and
  stop (it waits for earmark). Set the date 30 days ahead and open earshot. →
  no "Audio removed" on that row. Restore the date and turn WireGuard on. →
  it uploads and is transcribed.
- S8, retention off. Set retention to 0 days and repeat S6's date change. →
  no audio is removed.
- S9, a long share. Share a 2-hour meeting with audio by AirDrop to the Mac.
  → the sheet shows a progress state while it prepares, the transfer
  completes, `unzip -t` passes on the Mac, and `tmp/Outgoing` is empty
  afterwards.

## 8. Deviations

- **DESIGN.md (agent contracts; section 2 untouched):**
  - 4.4 gains "Pinned by step 16: Type" (the exported type declaration and
    how step 22 matches it).
  - New 4.10 "iPhone sharing and audio retention": the two choices, the
    outgoing folder and its cleanup, the excluded activity types and the
    limit for extensions, the retention schedule, the extra skips (unfinished
    recording, a meeting being exported), summary jobs not keeping audio,
    `meeting.json` left alone, the "Audio removed" rule.
- **Retention keeps two more kinds of audio than step 09's rule**: an
  unfinished recording and a meeting being exported. Both are filters in
  `PhoneAudioRetention` before `AudioRetention.expiredAudio`; step 09's pure
  rule is unchanged.
- **"Share as text" sends copies with the folder name in their file names**
  (`<folder>-transcript.md`), not files named `transcript.md`, so two
  meetings saved to one place do not collide. Content is byte for byte the
  meeting's files.
- **Print and Copy are excluded** although they are not network services:
  the operator's rule keeps AirDrop and Save to Files as the only system
  destinations.

## 9. Out of scope

- Importing a bundle (the Mac, step 22); opening a bundle on the iPhone.
- Excluding app extensions by guessed identifiers.
- A diagnostics view of retention reports; a manual "remove audio now".
- Sweeping right after the retention setting changes.
- Rewriting `meeting.json`'s `files` when audio is removed.
- The release runbook and the merged iPhone checklist: step 17.

## Orchestrator decisions (dark mode, 2026-11-30)

The operator is away; each open question took the recommended option.

1. **Share lives on the row** (swipe and context menu, next to Rename and
   Delete) **and in the meeting screen's toolbar**, and opens an options
   sheet with the two choices. Alternative: two separate share buttons.
2. **Include audio is on by default** when the meeting has audio: the bundle
   carries the whole meeting to the Mac's archive, which keeps audio after
   the phone deletes it.
3. **Text is shared as two Markdown files** (copies, folder-name prefixed),
   not one merged file and not a text string, so Save to Files and AirDrop
   produce the same `.md` files the CLI's archive holds.
4. **Every documented activity type except AirDrop is excluded**, and the
   suggested-people row is hidden. App extensions cannot be excluded; a
   one-line notice points to AirDrop and Save to Files.
5. **The iPhone exports the `.earshotmeeting` type** in `Info.plist`
   (`$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle`, conforming to
   `public.data`) and declares no document type. Step 22's Mac app exports
   the identical declaration and adds a document type for it.
6. **Outgoing files live in `<tmp>/Outgoing/<UUID>/`**, excluded from backup
   and protected until first unlock, removed on the share sheet's completion
   (any outcome) and swept at launch.
7. **"Audio removed" is derived** (a transcript and no channel audio), with
   no marker file and no change to `meeting.json`, as `earshot clean
   --purge-audio` leaves it.
8. **Retention sweeps when the app becomes active** if a day has passed since
   this process's last sweep (always on the first activation), with an
   hourly check while active; not on a background relaunch.
9. **A summary job does not keep audio**; a transcription job state,
   an unfinished recording and a share in progress do.
10. **No new entitlement**; the only `Info.plist` addition is the type
    declaration.
