# Step 24e: Meeting rows and playback

No operator decision is needed. The step can be done as briefed, as one
step. It is large: about 15 app files and 8 EarshotCore files. It has a
clean seam if the orchestrator wants to split it. Part A is the list reload,
the row menu without Play Recording, and Delete Recording on both apps.
Part B is playback, Play Recording and the timestamp jump. This plan is
written as one step, and section 5 keeps the two parts separate so that a
split can follow it unchanged.

One naming point is worth the operator's attention (Deviations 4). The Mac's
Pending view already has a "Delete Recording…" that deletes the whole folder
(DESIGN 4.13). The library's new "Delete Recording…" removes only the audio.
Both labels are accurate for their rows: pending rows have no transcript, so
nothing else would be kept. The brief says Mac Delete is otherwise unchanged,
so the plan keeps Pending as it is. The confirmations say what each one
removes.

## 1. Outcome

**iPhone list.** When the transcriber stores a transcript, or clears a
finished job's state, the recordings list is scanned again. A row that turns
Done opens its transcript on the first tap.

**Long-press menu.** A long press on a row shows, in this order: Open
Transcript, Play Recording, Rename, Share, Delete Recording, Delete Meeting.
Each item appears only when the row allows it. A row that is recording or
saving shows no menu. Swipe actions are unchanged.

**Delete Recording.** On the iPhone (row menu) and the Mac (library row
context menu), Delete Recording removes the meeting's audio files. It keeps
`meeting.json`, the transcript, the notes and the summary state. It is
offered only when the meeting has a transcript and audio and no
transcription job is in flight. It refuses again, from disk, at the moment
of the delete. On the iPhone it runs through `PhoneAudioRetention`, so it
never races a retention sweep or a share.

**Playback.** Both apps play a meeting's local audio on the meeting screen
(iPhone `MeetingScreen`, Mac detail pane). The player has play and pause, a
scrub bar, elapsed and total time, and skip back or forward 15 seconds. A
call's channels play together and in sync. A meeting with no audio shows
"Audio removed" in place of the player.

**Timestamp jump.** Tapping (iPhone) or clicking (Mac) a transcript line's
`[HH:MM:SS]` jumps playback there, and starts it if it was stopped.
Selection and Copy still work.

**Recording takes priority.** Playback cannot start while a recording is in
progress, and Record stops playback. Leaving the screen stops playback. On
the iPhone, going to the background stops it, and nothing appears on the
lock screen.

**Where the logic lives.** All of it is in EarshotCore with tests:
`MeetingRowMenu`, `MeetingAudioRemoval`, `MeetingPlayback`,
`MeetingPlaybackFiles` and `TranscriptSeekMap`, plus `filesChanged` and
`TranscriptionStatus.isInFlight`. The app layer holds an `AVAudioPlayer`
adapter, one shared `PlaybackModel`, the views and the wiring. App tests use
DEBUG or app-side seams and do not import EarshotCore.

**Docs.** DESIGN.md 4.8, 4.9, 4.10 and 4.12 are updated, and a new 4.14 is
added (the planner has already made these edits). LIVE-CHECKLIST gets a
"Step 24e" section.

## 2. Findings

**Checked in the code (read in full):**

- **Why the row will not open.** `RecorderModel.refreshList()` is called
  only from `.task` on `PhoneHomeView`, from start/stop/finish, from
  recovery, and from rename, delete and retention. `TranscriptionModel.show`
  only updates `statuses`. The row's `NavigationLink` is built only when
  `row.hasTranscript && row.canEdit`, and `hasTranscript` comes from the
  scan. This confirms the brief.
- **When the transcriber writes files** (`PhoneTranscriber.swift`):
  - *Poll `.finished`:* `store` (writes the transcript), then
    `finishRemote` (DELETE, then the runner clears `.earmark.json`), then
    `setStatus(.done)`.
  - *Skipped:* `store`, `clear()` of the job file, then `.done`.
  - *Resumed finish* (`case .finish(let state)` in the pass): `.done` is set
    **before** the spawned `finishRemote`.
  - So a reload keyed on the `.done` status would miss the resumed case's
    `.earmark.json` removal, and Delete Recording would stay hidden. The plan
    adds a `filesChanged` callback, fired after the last file change of each
    path, instead of keying on status.
  - `setStatus` deduplicates, so `.done` cannot be re-sent.
- **The existing `.contextMenu`** on a row is the same three actions as the
  swipe (Delete, Rename, Share), shown only when `canEdit`. The swipe stays.
  The context menu is replaced.
- **Audio removal.** Retention removes `entry.audioFiles`, which is every
  `far_remote`, `near_me` and `monitor_stereo`, `.wav` and `.flac`
  (`MeetingLibrary.audioBaseNames`). It does not change `meeting.json`.
  `LibraryEntry.hasAudio` is channel audio only. `hasTranscriptionJob` is
  `.earmark.json` being a file. `PhoneAudioRetention` is an actor with a
  `held` count (shares) and no suspension inside `sweep`, so a removal
  method on the same actor is serialized with sweeps.
- **The Mac delete path.** `MacMeetingEditor.delete` checks
  `deletionRefusal` (gone, unfinished, the CLI recording, being delivered),
  then `transcriber.reserveForDeletion(id:)`. That call returns false while
  a task runs, and holds the reservation until `endReservation`. Delete
  Recording reuses both.
- **Seeking needs segment starts.** `TranscriptLine` has only the formatted
  timestamp. `TranscriptPageTests` compares `page.lines` with
  `TranscriptLine(id:timestamp:speaker:text:)`, so adding a field to
  `TranscriptLine` would break an existing test. The plan adds a separate
  stored `seekMap` to `TranscriptPage` instead.
- **`plainText` layout.** Lines are joined by `"\n\n"`, and each line starts
  with `"[" + timestamp + "]"`. The timestamp can be longer than 8
  characters (100 hours or more, or Python's negative-hour form). Offsets
  must therefore be computed from the actual strings, in UTF-16 units, which
  is what both text views index by.
- **The iPhone audio session.** `AudioEngineInput.startCapture` sets
  `.playAndRecord` and activates the session on every start. `endCapture`
  deactivates it with `.notifyOthersOnDeactivation`. `Info.plist` already
  has `UIBackgroundModes` `audio` (for the recorder). This means a
  `.playback` session would keep playing in the background unless the app
  stops it, so the plan stops it on `.background`. `MeetingRecorder`'s
  interruption and media-reset handlers do nothing while idle, so playback
  interruptions do not affect it.
- **The Mac recorder.** `MacRecorderModel.activity == .idle` means no
  recording. `performStart` is the one place a capture starts. The process
  tap excludes earshot's own audio, but the brief's rule applies anyway.
- **Shared code.** `Shared/Sources` is compiled into both apps and
  `Shared/Tests` into both test bundles (`project.yml`). `Shared/Sources`
  already imports AVFAudio (`Audio/AudioFileReader.swift`).
- **The test rule.** In step 24d, a test that named EarshotCore types failed
  verification. The fix there was app-side `...ForTesting` seams that return
  Foundation values (`PanelSnapshot`). Tests also cannot call EarshotCore
  functions directly, because the test bundles do not link it. Every app
  test below calls only app-defined symbols.

**Checked against Apple's documentation** (JSON from
`developer.apple.com/tutorials/data/documentation/...`, fetched
2026-12-03):

- **`AVAudioPlayer.play(atTime:) -> Bool`** (iOS 4, macOS 10.7). "Use this
  method to precisely synchronize the playback of two or more audio player
  objects." The example sets `let timeOffset = playerOne.deviceCurrentTime +
  0.01` and calls `play(atTime:)` on both players. It implicitly calls
  `prepareToPlay()`.
- **`deviceCurrentTime`.** It increases while any player is playing or
  paused, and "if the audio output device has no connected audio players
  that are either playing or are in a paused state, device time reverts to
  0.0". The plan therefore uses device time **only** to start players
  together. Position and stall detection use the injected `Clock`.
- **`currentTime { get set }`.** When playing, it is the offset into the
  file. When not playing, it is where `play()` starts. Use it to seek.
- **`AVAudioSession.Mode.spokenAudio`** (iOS 9). It is for continuous
  spoken audio, and the app's audio is paused (not ducked) for another
  app's spoken prompt. This fits recordings of speech.
- **`UITextInput.closestPosition(to:) -> UITextPosition?`** (iOS 3.2). With
  `offset(from: beginningOfDocument, to:)` it gives a UTF-16 offset in a
  `UITextView`.
- **`NSTextView.characterIndexForInsertion(at:) -> Int`** (macOS 10.5). "This
  method should be used for insertion points associated with mouse clicks."

**Checked by a probe.** I built and tested a scratch package with Swift
6.0.3 on Linux, in Swift 6 mode with tools 6.0. It held a `@MainActor public
protocol PlaybackChannel: AnyObject` with get/set properties, a `@MainActor
public final class` that drives `[any PlaybackChannel]`, and a swift-testing
`@MainActor struct` suite with a `@MainActor final class` fake. It built
and passed. `@MainActor` has not been used in EarshotCore before, but it
needs no import (SourceImportsTests allows only Foundation) and it works on
Linux.

**Not checked (no Apple SDK here).**

- Every SwiftUI, UIKit, AppKit and AVFoundation call. CI's macOS job is the
  first compile.
- That `NSTextView.mouseDown(with:)` returns only after the mouse goes up.
  This is long-standing AppKit behaviour: it runs its own tracking loop.
  The plan relies on it to tell a click from a drag-selection (by checking
  the selection afterwards). If it is wrong, a drag that starts on a
  timestamp would also seek. That is harmless, and Mac checklist item M6
  catches it.
- That AVAudioPlayer plays the archive's FLAC files. AudioToolbox reads
  FLAC, and the apps already read FLAC through AVAudioFile. The device
  checklist confirms it.
- Delegate callback threads. The adapter hops to the main actor itself, so
  this does not matter.

**Dead ends to avoid:**

- **Do not mark timestamps as `.link`** or set `attributedText` with link
  attributes. DESIGN 5.5 and the existing no-link tests forbid it. The text
  stays plain, set through `text` or `string`, with no attributes added. The
  plan adds no colouring at all, and a hint line says that times can be
  tapped.
- **Do not touch `UITextView.layoutManager`.** It switches the view to
  TextKit 1. Use `closestPosition(to:)`.
- **Do not use AVPlayer or AVMutableComposition** for the two channels. Two
  `AVAudioPlayer`s started with `play(atTime:)` is Apple's documented way to
  sync players, and it keeps one simple adapter type.
- **Do not compute position from `deviceCurrentTime`.** It drops to 0 when
  every player stops.
- **Do not set `MPNowPlayingInfoCenter` or `MPRemoteCommandCenter`,** and do
  not import MediaPlayer. That is what keeps playback off the lock screen.
- **Do not add a `TranscriptLine` field** (the existing test breaks), and do
  not edit `TranscriptPageTests`.
- **Do not key the iPhone reload on `.done` alone** (see the resumed-finish
  order above).
- **No test may name or call an EarshotCore type or function.**

## 3. Files

### EarshotCore (`apps/EarshotCore/Sources/EarshotCore/`)

| File | Change |
|---|---|
| `MeetingAudioRemoval.swift` | New: `AudioRemovalError`, `MeetingAudioRemoval` (offer rule, disk refusal, removal, confirmation texts). |
| `MeetingRowMenu.swift` | New: `MeetingRowAction`, `MeetingRowMenu`. |
| `MeetingPlayback.swift` | New: `PlaybackChannel`, `PlaybackRefusal`, `MeetingPlayback`, `MeetingPlaybackFiles`. |
| `TranscriptPage.swift` | Add `TranscriptSeekTarget`, `TranscriptSeekMap` and a stored `seekMap` on `TranscriptPage`. `TranscriptLine` is unchanged. |
| `MacMeetingDetail.swift` | `TranscriptContent.seekMap`; `MacMeetingDetail.playbackFiles: [URL]`. |
| `MeetingListRow.swift` | Add `hasAudio`, `hasTranscriptionJob` (init parameters with default `false`, set from the scan). |
| `MacLibrary.swift` | `MacLibraryRow`: the same two fields, the same way. |
| `TranscriptionStatus.swift` | `public var isInFlight: Bool`. |
| `PhoneTranscriber.swift` | `PhoneTranscriberEnvironment.filesChanged` (init parameter last, default `{ _ in }`); the three calls (section 5). |
| `PhoneAudioRetention.swift` | `func removeAudio(folderName:transcriptionInFlight:) throws -> Int`. |
| `MacMeetingEditor.swift` | `func deleteRecording(key:) async throws -> Int`. |

### EarshotCore tests (`apps/EarshotCore/Tests/EarshotCoreTests/`)

| File | Change |
|---|---|
| `MeetingRowMenuTests.swift` | New. |
| `MeetingAudioRemovalTests.swift` | New. |
| `PhoneAudioRetentionRemoveTests.swift` | New. |
| `MacMeetingDeleteRecordingTests.swift` | New (uses `MacTranscriberHarness`, as `MacMeetingDeleteTests` does). |
| `MeetingPlaybackTests.swift` | New. |
| `MeetingPlaybackFilesTests.swift` | New. |
| `TranscriptSeekMapTests.swift` | New. |
| `TranscriptionStatusInFlightTests.swift` | New. |
| `PhoneTranscriberFilesChangedTests.swift` | New (uses `PhoneHarness`). |
| `MeetingListRowAudioTests.swift`, `MacLibraryRowTests.swift` | Add tests for the new fields only. Existing tests are untouched. |
| `Fakes/FakePlaybackChannel.swift` | New: `@MainActor final class FakePlaybackChannel: PlaybackChannel`. |
| `Support/PhoneHarness.swift` | Add a recorder for `filesChanged` calls (an optional `FilesChangedLog`, passed into the environment it builds). Existing behaviour is unchanged. |

### Shared app layer (`apps/Shared/`)

| File | Change |
|---|---|
| `Sources/Playback/AudioPlayerChannel.swift` | New: `@MainActor final class AudioPlayerChannel: NSObject, PlaybackChannel, AVAudioPlayerDelegate` wrapping one `AVAudioPlayer`. |
| `Sources/Playback/PlaybackModel.swift` | New: `@MainActor @Observable final class PlaybackModel`, shared by both apps. |
| `Sources/Playback/PlaybackControls.swift` | New: the SwiftUI player view (both apps). |
| `Sources/Playback/PlaybackDebugSupport.swift` | New, `#if DEBUG`: Foundation-typed test seams. |
| `Tests/PlaybackModelTests.swift` | New: runs in both test bundles. |

### iPhone (`apps/iOS/`)

| File | Change |
|---|---|
| `App/Recording/RecorderModel.swift` | `RecordingRow` gains `hasAudio`, `hasTranscriptionJob`; `onWillStartRecording` hook; `meetingFilesChanged(folderName:)`; `menuItems(for:transcriptionInFlight:)`; `RowMenuItem`. |
| `App/Recording/PhoneHomeView.swift` | The new context menu, the Delete Recording confirmation, the Open Transcript push, the player sheet. Swipe actions are unchanged. |
| `App/Library/PlayerSheet.swift` | New: title and `PlaybackControls`, Done; starts on open, stops on close. |
| `App/Library/MeetingScreen.swift` | Player above the picker; tap-to-seek; stop on disappear. |
| `App/Transcription/TranscriptScreen.swift` | `TranscriptTextView` gains an optional tap handler (UTF-16 offset). |
| `App/Transcription/TranscriptionModel.swift` | `TranscriptPageResult.page` gains `seekMap`; static loader; `StatusRow.isInFlight`; `filesChanged` wiring; weak recorder. |
| `App/Library/LibraryModel.swift` | `deleteRecording(folderName:)`; holds the `PhoneAudioRetention`. |
| `App/Library/LibraryDebugSupport.swift` | `forTesting` also builds a retention actor over `root`. |
| `App/Playback/PhonePlayback.swift` | New: the iPhone audio session closures and `PlaybackModel.live()` for the iPhone. |
| `App/EarshotiOSApp.swift` | Build retention before the library, build `PlaybackModel`, wire hooks, put it in the environment. |
| `App/Transcription/PhoneRootView.swift` | `.background` stops playback. |
| `App/Recording/RecordingDebugSupport.swift` | `rowMenuForTesting`, `rowForTesting`. |
| `Tests/RecorderModelTests.swift` | Add tests (section 6). |
| `Tests/LibraryWiringTests.swift` | Add tests (section 6). |
| `Tests/TranscriptionWiringTests.swift` | Add tests (section 6). |

### Mac (`apps/macOS/`)

| File | Change |
|---|---|
| `App/Library/MacLibraryModel.swift` | `Row.canDeleteRecording`; `Detail.playbackFiles`, `Detail.seekMap`; `deleteRecording(key:)`; `seekSeconds(atTranscriptIndex:)`. |
| `App/Library/MacLibraryView.swift` | The "Delete Recording…" context item and its confirmation; close playback before either delete. |
| `App/Library/MeetingDetailView.swift` | `PlaybackControls` under the header; load, close, seek. |
| `App/Library/PlainTextView.swift` | Uses `SeekableTextView` (an `NSTextView` subclass) with an optional click handler. |
| `App/Library/LibraryDebugSupport.swift` | `canDeleteRecordingForTesting`, `detailPlaybackFileNamesForTesting`. |
| `App/Recorder/MacRecorderModel.swift` | `onWillStartRecording` hook at the start of `performStart`. |
| `App/MacAppDelegate.swift` | Build `PlaybackModel`, wire the hooks. |
| `App/EarshotMacApp.swift` | `.environment(delegate.playback)` on the library window. |
| `Tests/LibraryWiringTests.swift` | Add tests (section 6). |
| `Tests/RecorderWiringTests.swift` | Add tests (section 6). |
| `Tests/PlainTextViewTests.swift` | Add tests (section 6). |

### Docs

| File | Change |
|---|---|
| `apps/DESIGN.md` | Already edited by the planner: 4.8 "Files changed", 4.9 list reload, "Row menu", "Delete Meeting", 4.10 retention note, 4.12 "Delete Recording…" and "Player", and a new 4.14 "Delete Recording and playback". The implementer changes these only if the built behaviour differs, and says so. |
| `apps/LIVE-CHECKLIST.md` | A "## Step 24e: Meeting rows and playback" section (section 5). Existing items are checked; none needs a change (section 5). |

## 4. Interfaces

### 4.1 EarshotCore

```swift
// TranscriptionStatus.swift
extension TranscriptionStatus {
    /// True for .uploading, .waiting and .transcribing.
    public var isInFlight: Bool
}
```

```swift
// MeetingAudioRemoval.swift
public enum AudioRemovalError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, beingTranscribed, beingShared,
         noTranscript, noAudio, couldNotRemove

    public func message(for platform: AppPlatform) -> String
}
```

The messages are exact. Where a cell holds one string, both platforms use
it.

| case | `.iPhone` | `.mac` |
|---|---|---|
| notFound | "This meeting is no longer on this iPhone." | "This meeting is no longer in the meetings folder." |
| stillRecording | "This recording is still being saved. Try again when it is finished." | "This meeting is still being recorded. Try again when the recording has stopped." |
| beingDelivered | "earshot is still moving this recording into the meetings folder. Try again in a moment." | the same |
| beingTranscribed | "This meeting is being transcribed. Try again when it is finished." | the same |
| beingShared | "This meeting is being shared. Try again when the share is finished." | the same |
| noTranscript | "The recording is kept until the meeting has a transcript." | the same |
| noAudio | "This meeting's audio was already removed." | the same |
| couldNotRemove | "earshot could not remove all of the recording's audio. Some of it may be left." | the same |

These match `MeetingEditError` and `MacMeetingEditError` word for word where
they overlap.

```swift
public enum MeetingAudioRemoval {
    /// The menu rule: hasTranscript && hasAudio && !hasTranscriptionJob && !transcriptionInFlight.
    public static func isOffered(hasTranscript: Bool, hasAudio: Bool, hasTranscriptionJob: Bool,
                                 transcriptionInFlight: Bool) -> Bool

    /// Read from disk, first failure wins: notFound (folder.url is not a directory),
    /// stillRecording (RecordingFinisher.isUnfinished), noTranscript (transcript.json
    /// is not a file), beingTranscribed (.earmark.json is a file), noAudio (no channel
    /// audio: MeetingAudio.find(.far) and MeetingAudio.find(.near) both nil).
    public static func refusal(for folder: MeetingFolder) -> AudioRemovalError?

    /// refusal(for:) first (thrown). Then scans the folder (MeetingLibrary(roots:
    /// [MeetingsRoot(url: parent)], timeZone:).entry(for: folder.url, context:)) and calls
    /// removeFile on every entry.audioFiles URL, in order, trying each even after a
    /// failure. Returns the count removed; throws .couldNotRemove if any failed.
    /// Touches no other file.
    @discardableResult
    public static func removeAudio(_ folder: MeetingFolder, context: MeetingContext?, timeZone: TimeZone,
                                   removeFile: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) })
        throws -> Int

    public static let confirmationTitle = "Delete this recording?"   // iPhone; the Mac builds "Delete the recording of “<title>”?"
    public static let confirmButtonTitle = "Delete Recording"
    /// iPhone: "The audio is removed from this iPhone. The transcript, the summary and the
    /// meeting's details are kept."
    /// Mac: "The audio files are removed from the meeting folder. The transcript, the notes
    /// and meeting.json are kept. This cannot be undone."
    public static func confirmationMessage(for platform: AppPlatform) -> String
}
```

If the scan cannot make an entry after `refusal` passed (a race), throw
`.notFound`.

```swift
// MeetingRowMenu.swift
public enum MeetingRowAction: String, Sendable, CaseIterable, Identifiable {
    case openTranscript, playRecording, rename, share, deleteRecording, deleteMeeting
    public var id: String { rawValue }
    /// "Open Transcript", "Play Recording", "Rename", "Share", "Delete Recording", "Delete Meeting"
    public var title: String
    /// "doc.text", "play.fill", "pencil", "square.and.arrow.up", "waveform.slash", "trash"
    public var systemImage: String
    /// deleteRecording and deleteMeeting.
    public var isDestructive: Bool
}

public enum MeetingRowMenu {
    public struct Item: Sendable, Equatable, Identifiable {
        public let action: MeetingRowAction
        public let isEnabled: Bool
        public var id: MeetingRowAction { action }
        public init(_ action: MeetingRowAction, isEnabled: Bool)
    }

    /// [] when !canEdit. Otherwise, in MeetingRowAction.allCases order:
    /// openTranscript if hasTranscript; playRecording if hasAudio (enabled = !recordingInProgress);
    /// rename; share; deleteRecording if MeetingAudioRemoval.isOffered(...); deleteMeeting.
    /// Every item but playRecording is enabled.
    public static func items(canEdit: Bool, hasTranscript: Bool, hasAudio: Bool, hasTranscriptionJob: Bool,
                             transcriptionInFlight: Bool, recordingInProgress: Bool) -> [Item]
}
```

```swift
// TranscriptPage.swift (additions)
public struct TranscriptSeekTarget: Sendable, Equatable {
    /// The "[HH:MM:SS]" span of one line in plainText, in UTF-16 code units.
    public let utf16Range: Range<Int>
    /// The segment's start: finite and >= 0, else 0.
    public let seconds: Double
}

public struct TranscriptSeekMap: Sendable, Equatable {
    public static let empty: TranscriptSeekMap
    public let targets: [TranscriptSeekTarget]
    /// The seconds of the target whose range contains offset, with both ends
    /// included (lowerBound...upperBound); nil otherwise.
    public func seconds(atUTF16Offset offset: Int) -> Double?
}

// In TranscriptPage: a new stored property, set in init alongside lines,
// from the same kept segments.
public let seekMap: TranscriptSeekMap
```

How `seekMap` is built: walk the kept lines in order with a running UTF-16
offset `o = 0`. For line `i`, its text is exactly what `plainText` emits.
The target range is `o ..< o + ("[" + line.timestamp + "]").utf16.count`.
Then add the line's UTF-16 length and, for every line but the last, 2 (for
`"\n\n"`). With no lines, use `.empty` (plainText is then `noSpeech`).
Factor the line-text builder so `plainText` and `seekMap` share it.

```swift
// MacMeetingDetail.swift (additions)
extension TranscriptContent { public var seekMap: TranscriptSeekMap }   // page: page.seekMap; else .empty
// MacMeetingDetail: public let playbackFiles: [URL]; it is MeetingPlaybackFiles.files(in: folder.url)
```

```swift
// MeetingPlayback.swift
public enum MeetingPlaybackFiles {
    /// [MeetingAudio.find(.far, in:), MeetingAudio.find(.near, in:)] without nils, in that
    /// order. Never monitor_stereo.
    public static func files(in folder: URL) -> [URL]
}

@MainActor public protocol PlaybackChannel: AnyObject {
    /// Seconds; a non-finite or negative value counts as 0.
    var duration: Double { get }
    var currentTime: Double { get set }
    var isPlaying: Bool { get }
    /// True after the channel played to its end; false again after play, stop or a set of currentTime.
    var hasFinished: Bool { get }
    /// The output device clock that play(atDeviceTime:) is scheduled on.
    var deviceCurrentTime: Double { get }
    func play(atDeviceTime time: Double) -> Bool
    func pause()
    func stop()
}

public enum PlaybackRefusal: Error, Sendable, Equatable, CaseIterable {
    case recordingInProgress, couldNotStart
    /// "Playback is off while a recording is in progress." /
    /// "earshot could not play this recording."
    public var message: String
}

@MainActor public final class MeetingPlayback {
    public static let skipInterval: Double = 15
    public static let startLead: Double = 0.05
    public static let stallGrace: Double = 0.5

    /// nil when channels is empty.
    public init?(channels: [any PlaybackChannel], clock: any Clock)

    public private(set) var isPlaying: Bool
    /// The longest channel's duration.
    public var duration: Double { get }
    /// Paused: the stored anchor. Playing: anchor + max(0, clock.now - anchorWall), clamped to 0...duration.
    public var position: Double { get }
    public var elapsedText: String { get }   // RecordingTimeText.elapsed(position)
    public var totalText: String { get }     // RecordingTimeText.elapsed(duration)

    @discardableResult public func play(recordingInProgress: Bool) -> PlaybackRefusal?
    public func pause()
    @discardableResult public func togglePlay(recordingInProgress: Bool) -> PlaybackRefusal?
    public func seek(to seconds: Double)
    public func skip(by delta: Double)
    /// seek(to:), then play when not playing. Refused (and nothing moves) while recording.
    @discardableResult public func jump(to seconds: Double, recordingInProgress: Bool) -> PlaybackRefusal?
    /// Stops every channel; isPlaying false; the position is kept.
    public func halt()
    /// Call about four times a second while playing; detects the end and a system stop.
    public func tick()
}
```

### 4.2 PhoneTranscriber and PhoneAudioRetention

```swift
// PhoneTranscriberEnvironment: new stored property, last init parameter with a default
public var filesChanged: @Sendable (String) async -> Void   // default { _ in }

// PhoneAudioRetention
/// Refuses .beingShared while the folder is held, then .beingTranscribed when
/// transcriptionInFlight; .notFound when PhoneMeetingsLocation.folder(named:in: root) is nil;
/// then MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone:, removeFile: self.removeFile).
/// Logs "audio removed by the user, \(count) files" (an Int, nothing else).
public func removeAudio(folderName: String, transcriptionInFlight: Bool) throws -> Int
```

### 4.3 MacMeetingEditor

```swift
/// deletionRefusal(key:) mapped to AudioRemovalError (.notFound, .stillRecording,
/// .beingDelivered); then reserveForDeletion(id: key) or .beingTranscribed; then
/// MeetingAudioRemoval.removeAudio(folder, context: parsed.context, timeZone:) with the
/// reservation held; endReservation on every path after a successful reserve.
/// The summarizer is not touched. Returns the count removed.
public func deleteRecording(key: String) async throws -> Int
```

### 4.4 Shared app layer

```swift
@MainActor final class AudioPlayerChannel: NSObject, PlaybackChannel, AVAudioPlayerDelegate {
    init(url: URL) throws          // AVAudioPlayer(contentsOf:), delegate = self, prepareToPlay()
    // duration, currentTime (set clears hasFinished), isPlaying, deviceCurrentTime: the player's own.
    // play(atDeviceTime:) clears hasFinished and returns player.play(atTime:).
    // pause() -> player.pause(); stop() -> player.stop() and clears hasFinished.
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool)
        // Task { @MainActor in self.hasFinished = true }   (do not capture `player`)
}

@MainActor @Observable final class PlaybackModel {
    enum Availability: Equatable { case none, loading, noAudio, unplayable, ready }
    private(set) var key: String?              // the loaded meeting's key (iPhone folder name, Mac key)
    private(set) var availability: Availability
    private(set) var isPlaying: Bool
    private(set) var position: Double
    private(set) var duration: Double
    private(set) var elapsedText: String
    private(set) var totalText: String
    private(set) var refusalText: String?      // PlaybackRefusal.message, cleared by the next successful action
    var canPlay: Bool                          // availability == .ready && !recordingInProgress()

    init(clock: any Clock = SystemClock(),
         recordingInProgress: @escaping @MainActor () -> Bool,
         activateSession: @escaping @MainActor () -> Bool = { true },
         deactivateSession: @escaping @MainActor () -> Void = {},
         makeChannel: @escaping @MainActor (URL) throws -> any PlaybackChannel = { try AudioPlayerChannel(url: $0) })

    /// Same key and same files: nothing happens. Otherwise close(), then build one channel per
    /// file. No files: .noAudio. A channel init throws: .unplayable. Else .ready, at 0, paused.
    func load(key: String, files: [URL])
    /// Halts, drops the channels, deactivates the session, availability .none. Only when key
    /// matches the loaded one (nil key: always).
    func close(key: String? = nil)
    func togglePlay()
    func play()
    func pause()
    func seek(to seconds: Double)
    func skip(by delta: Double)
    func jump(to seconds: Double)
    /// Halts and deactivates the session; the meeting stays loaded (Record pressed).
    func recordingWillStart()
    /// The same as recordingWillStart (the iPhone went to the background).
    func enteredBackground()
}
```

Play, toggle and jump call `activateSession()` before starting. When it
returns false, they set the `.couldNotStart` refusal text. While playing, a
`Task` ticks every 250 ms. It calls `playback.tick()` and copies the state,
and it ends when not playing. That is the only sleep, and it is in the app
layer, like the recorder's poll.

`PlaybackControls(model: PlaybackModel)` is a SwiftUI view:

- When availability is `.noAudio`: `Text(verbatim: MeetingListRow.audioRemovedText)`,
  in secondary style.
- When `.unplayable`: "This recording could not be played."
- When `.loading` or `.none`: nothing.
- When `.ready`, a `VStack` with:
  - `Slider(value:in: 0...max(duration, 0.1), onEditingChanged:)` with
    `.accessibilityLabel("Position")`. It is bound to a local `@State`
    while dragging, and `seek` is called only when editing ends.
  - An `HStack`: elapsed text, Spacer, total text, in monospaced digits.
  - An `HStack` of three buttons:
    - Back 15: `gobackward.15`, label "Back 15 seconds".
    - Play/Pause: `play.fill` or `pause.fill`, label "Play" or "Pause",
      `.disabled(!model.canPlay && !model.isPlaying)`.
    - Forward 15: `goforward.15`, label "Forward 15 seconds".

    Each button has an explicit `.buttonStyle(.borderless)`, so buttons in
    a list row do not merge.
  - The refusal text, if any.

The view uses no Text with Markdown interpretation of user data: the times
are fixed formats.

### 4.5 App-side Foundation seams (all callable from tests)

**iPhone:**

- `RecordingRow` gains `hasAudio: Bool` and `hasTranscriptionJob: Bool`.
- `struct RowMenuItem: Identifiable, Equatable { let id: String /* action rawValue */; let title: String; let systemImage: String; let isDestructive: Bool; let isEnabled: Bool }`.
- `RecorderModel.menuItems(for row: RecordingRow, transcriptionInFlight: Bool) -> [RowMenuItem]`.
  It calls `MeetingRowMenu.items` with `recordingInProgress: phaseName != "idle"`.
- `RecorderModel.meetingFilesChanged(folderName: String) async`, which awaits
  `refreshList()`. The folder name is only for logging, if at all.
- `RecorderModel.onWillStartRecording: (@MainActor () -> Void)?`, called in
  `startTapped()` right after `guard canStart`.
- `TranscriptionModel.StatusRow.isInFlight: Bool`.
- `TranscriptPageResult` becomes
  `.page(title: String, text: String, seekMap: TranscriptSeekMap)` or
  `.unreadable`. It keeps `Equatable` and adds
  `func seekSeconds(atUTF16Offset: Int) -> Double?` (nil for `.unreadable`).
- `static func TranscriptionModel.loadTranscriptPage(folderName: String, root: URL) async -> TranscriptPageResult`.
  The instance `transcriptPage(folderName:)` calls it.
- `LibraryModel.deleteRecording(folderName: String) async -> EditResult`.
- DEBUG:
  - `RecorderModel.rowMenuForTesting(folderName:transcriptionInFlight:) -> [String]`
    returns the titles, with " (disabled)" appended to a disabled item.
  - `RecorderModel.rowForTesting(folderName:) -> RecordingRow?`.

**Mac:**

- `MacLibraryModel.Row.canDeleteRecording: Bool`.
- `Detail.playbackFiles: [URL]` and `Detail.seekMap: TranscriptSeekMap`.
- `MacLibraryModel.deleteRecording(key:) async -> Bool`, shaped like
  `delete(key:)`.
- `MacLibraryModel.seekSeconds(atTranscriptIndex: Int) -> Double?`.
- `MacRecorderModel.onWillStartRecording`.
- DEBUG: `canDeleteRecordingForTesting(key:) -> Bool?` and
  `detailPlaybackFileNamesForTesting: [String]`.

**Shared** (DEBUG, `PlaybackDebugSupport.swift`):

- `PlaybackModel.forTesting(recordingInProgress: @escaping @MainActor () -> Bool) -> PlaybackModel`
  (system clock, no session).
- `var availabilityNameForTesting: String` ("none", "loading", "noAudio",
  "unplayable", "ready").

## 5. Behaviour and edge cases

### Part A: rows and deletes

**The reload** (`PhoneTranscriber`). `env.filesChanged(name)` is called in
three places:

1. In `poll`'s `.finished` branch, after `finishRemote` and before
   `setStatus(name, .done)`.
2. In the skipped branch, after `clear()` and before `.done`.
3. In the pass's `.finish(let state)` branch, inside the spawned closure,
   after `finishRemote` returns.

It is not called when `store` fails.

`TranscriptionModel` wires it with `filesChanged: { name in await relay.filesChanged(name) }`.
The relay hops to the main actor and calls `model.recorder?.meetingFilesChanged(folderName:)`.
`connect(app:recorder:)` stores the recorder weakly. Nothing else changes
in the transcriber.

The menu's in-flight part reads `transcriptions.statuses` live, so it
updates with the status. Only the disk facts need the rescan.

**iPhone context menu** (`PhoneHomeView.rowView`):

- `.contextMenu` builds
  `ForEach(model.menuItems(for: row, transcriptionInFlight: transcriptions.statuses[row.folderName]?.isInFlight ?? false))`.
- Each item is a `Button(role: item.isDestructive ? .destructive : nil)`
  with `Label(item.title, systemImage: item.systemImage)` and
  `.disabled(!item.isEnabled)`.
- The action switches on `MeetingRowAction(rawValue: item.id)`. This is a
  `switch` with no `default` over the optional's unwrapped value:
  - `openTranscript`: `openRoute = MeetingRoute(folderName:title:)`. The
    view adds `.navigationDestination(item: $openRoute) { MeetingScreen(route: $0) }`
    next to the existing value destination.
  - `playRecording`: `playing = PlayTarget(id: folderName, title:)`, shown
    with `.sheet(item:)` as `PlayerSheet`.
  - `rename`, `share`: the same as the swipe.
  - `deleteRecording`: `pendingAudioDelete = RenameTarget(...)`.
  - `deleteMeeting`: `pendingDelete = RenameTarget(...)`. This is the
    existing dialog and text.
- An empty item list gives an empty context menu, which the system does not
  show.
- `.swipeActions` keeps `rowActions(row)`, which is unchanged.
- The `NavigationLink` rule for the row body is unchanged.

**The Delete Recording dialog** (iPhone) is a second `confirmationDialog`:

- title `MeetingAudioRemoval.confirmationTitle`, visible;
- button `confirmButtonTitle`, destructive, which runs
  `library.deleteRecording`;
- Cancel;
- message `confirmationMessage(for: .iPhone)`.

A refusal goes into the existing `refusal` alert ("The meeting was not
changed").

**`LibraryModel.deleteRecording`:**

1. Read `transcriptions?.statuses[folderName]?.isInFlight ?? false`.
2. Call `retention.removeAudio(folderName:transcriptionInFlight:)` on the
   actor. An `AudioRemovalError` becomes `.refused(error.message(for: .iPhone))`,
   and any other error becomes `couldNotRemove`'s message.
3. On success, and also on `.couldNotRemove` (some files are gone), await
   `recorder?.refreshList()`, and `search()` when searching.

The retention actor comes from the app's `RetentionModel`. Build
`RetentionModel` before `LibraryModel` in `EarshotiOSApp.init` and pass
`retention.retention` into `LibraryModel.live(transcriptions:retention:)`.
`forTesting(root:)` builds `PhoneAudioRetention(root: root, clock:
SystemClock(), timeZone: .current, logger:)`.

**The Mac context menu** (`MacLibraryView`). After the `Divider()`, add
`if row.canDeleteRecording { Button("Delete Recording\u{2026}") { audioDeleteTarget = EditTarget(...) } }`,
then the existing `Button("Delete…")`. `Row.canDeleteRecording` is
`MeetingAudioRemoval.isOffered(hasTranscript:hasAudio:hasTranscriptionJob:transcriptionInFlight: transcription.row(id:)?.status.isInFlight ?? false)`.

The confirmation dialog has:

- title `"Delete the recording of \u{201C}" + title + "\u{201D}?"`, built as
  a String, like `deleteTitle`;
- a destructive "Delete Recording" button, which calls
  `playback.close(key:)` and then `Task { _ = await model.deleteRecording(key:) }`;
- Cancel;
- message `confirmationMessage(for: .mac)`.

`deleteRecording` shows a refusal in `model.message` (the existing alert),
then calls `refresh()` and `reloadDetail()` when the meeting is selected.
The existing Delete confirm also calls `playback.close(key:)` first.

**Refusal order** (core): the disk refusal first, then (iPhone) the share
hold and in-flight status, or (Mac) the reservation. Concretely:

- `PhoneAudioRetention.removeAudio` checks `held`, then
  `transcriptionInFlight`, then the folder lookup, then
  `MeetingAudioRemoval.removeAudio`. That last call checks gone, unfinished,
  no transcript, `.earmark.json` and no audio, in that order.
- Mac: `deletionRefusal`, then the reservation, then `removeAudio`.

### Part B: playback

**`MeetingPlayback` rules:**

- **State.** It holds `anchor` (seconds), `anchorWall` (Date), `isPlaying`
  and the started channel set.
- **`play`.**
  - If `recordingInProgress`, return `.recordingInProgress` and touch
    nothing.
  - If `anchor >= duration - 0.01`, set `anchor = 0`.
  - Let `t = channels[0].deviceCurrentTime + startLead`.
  - For each channel with `anchor < channel.duration`: set
    `currentTime = anchor`, then `play(atDeviceTime: t)`. Record the ones
    that return true.
  - If none started, call `stop()` on all and return `.couldNotStart`.
  - Otherwise set `anchorWall = clock.now() + startLead` and
    `isPlaying = true`.
- **`pause`.** If playing: `anchor = position`, `pause()` every channel,
  `isPlaying = false`.
- **`seek(to:)`.** Clamp to `0...duration`; a non-finite value becomes 0.
  If playing: `pause()` every channel, set `anchor`, and start again as
  `play` does. Recording cannot be in progress while playing, because
  recording halts playback. If not playing, set `anchor` only.
- **`skip(by:)`.** `seek(to: position + delta)`.
- **`jump(to:recordingInProgress:)`.** If recording, return the refusal and
  change nothing. Otherwise seek, then play if not playing.
- **`halt`.** `anchor = position`, `stop()` every channel,
  `isPlaying = false`.
- **`tick`.** If not playing, return.
  - If every started channel `hasFinished`, or `position >= duration` and
    no channel `isPlaying`: `stop()` all, `anchor = duration`,
    `isPlaying = false`.
  - Else if `clock.now() >= anchorWall + stallGrace` and no channel
    `isPlaying` (the system stopped them, for example for a call): set
    `anchor` to the largest `currentTime` among started channels that have
    not finished, clamped to `0...duration` (or `position` if there are
    none), and `isPlaying = false`.
- **Clamping.** `position` and `duration` never return negative or
  non-finite values.

**`PlaybackModel`:**

- It owns at most one `MeetingPlayback`. It copies `isPlaying`, `position`,
  `duration` and the texts after every call and every tick.
- `recordingWillStart` and `enteredBackground` call `halt()` and
  `deactivateSession()`.
- `close` calls `halt()`, drops the channels and calls
  `deactivateSession()`.
- `deactivateSession` is called only if `activateSession` was called since
  the last deactivate. This avoids a needless deactivate error on the
  iPhone.

**The iPhone session** (`PhonePlayback.swift`):

- `activateSession`: `AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [])`,
  then `setActive(true)`. It returns false on a throw, and logs the code
  with `AppLogger` (an Int only).
- `deactivateSession`: `setActive(false, options: .notifyOthersOnDeactivation)`.
  A throw is logged and ignored.
- `recordingInProgress`: `{ [weak recorder] in (recorder?.phaseName ?? "idle") != "idle" }`.
- `EarshotiOSApp.init` sets
  `recorder.onWillStartRecording = { [weak playback] in playback?.recordingWillStart() }`.
  This runs synchronously before `recorder.start`, so the session is
  deactivated before `AudioEngineInput` sets `.playAndRecord`.
- `PhoneRootView` calls `playback.enteredBackground()` on `.background`.

**The Mac** passes no session closures. `recordingInProgress` is
`{ [weak recorder] in recorder.map { $0.activity != .idle } ?? false }`.
`performStart` calls `onWillStartRecording?()` first, before the microphone
check.

**iPhone `MeetingScreen`:**

- `PlaybackControls(model: playback)` goes between the segmented picker and
  the content, with horizontal padding.
- `.task { playback.load(key: route.folderName, files: <files>) }`. The
  files come from
  `PhoneMeetingsLocation.folder(named: route.folderName, in: root).map { MeetingPlaybackFiles.files(in: $0.url) } ?? []`,
  which is a small helper in `PhonePlayback.swift`
  (`PlaybackModel.loadPhoneMeeting(folderName:)`).
- `.onDisappear { playback.close(key: route.folderName) }`.
- The transcript view is
  `TranscriptTextView(text: text, onTapOffset: { offset in if let s = page.seekSeconds(atUTF16Offset: offset) { playback.jump(to: s) } })`.
- When availability is `.ready` and the page has lines, a footnote above
  the text reads "Tap a time to play from there."
- The Summary tab's notes view gets no tap handler.

**`PlayerSheet`** is a `NavigationStack` with the title as
`Text(verbatim:)`, `PlaybackControls`, and a Done toolbar button.
`.task { playback.loadPhoneMeeting(folderName:); playback.play() }` and
`.onDisappear { playback.close(key: folderName) }`. Close it only when it
holds this key.

**`TranscriptTextView`.** Add `var onTapOffset: ((Int) -> Void)? = nil`.
`makeTextView(text:)` is unchanged, and the existing tests use it. With a
handler, `makeUIView` adds a `UITapGestureRecognizer` owned by a
`Coordinator` (which also stores the latest handler in `updateUIView`).

- Set `cancelsTouchesInView = false`.
- The coordinator is the recognizer's delegate and returns true from
  `gestureRecognizer(_:shouldRecognizeSimultaneouslyWith:)`, so the text
  view's own selection gestures still work.
- On `.ended`: `guard let position = view.closestPosition(to: recognizer.location(in: view))`,
  then
  `handler(view.offset(from: view.beginningOfDocument, to: position))`.
- No attribute is added to the text.

**Mac:**

- `MeetingDetailView` places `PlaybackControls(model: playback)` between
  the header and the picker, with horizontal padding.
- `.task(id: detail.key + "\u{0}" + detail.playbackFiles.map(\.path).joined(separator: "\u{0}"))`
  calls `playback.load(key: detail.key, files: detail.playbackFiles)`.
- `.onDisappear { playback.close(key: detail.key) }`.
- The transcript page's `PlainTextView` gets
  `onClickIndex: { if let s = model.seekSeconds(atTranscriptIndex: $0) { playback.jump(to: s) } }`.
  The Notes page gets none.
- With `.ready` and a non-empty seek map, a caption reads "Click a time to
  play from there."
- `MacLibraryModel.select(nil)` and deletes already change the detail. The
  view's `onDisappear`, `.task(id:)` and `load`'s close-on-change cover a
  selection change. The window closing triggers `onDisappear`.

**`SeekableTextView: NSTextView`** (in `PlainTextView.swift`):

- It has `var onClickIndex: ((Int) -> Void)?`.
- It overrides `mouseDown(with:)`:
  1. `let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))`;
  2. `super.mouseDown(with: event)`;
  3. then, if `event.clickCount == 1 && selectedRange().length == 0`, call
     `onClickIndex?(index)`.
- `makeScrollView()` creates a `SeekableTextView`. Every existing flag
  stays.
- `PlainTextView` gains `var onClickIndex: ((Int) -> Void)? = nil`, set on
  the text view in `makeNSView` and `updateNSView`.

**Edge cases:**

- **A different meeting loads while one plays** (iPhone: pushing another
  screen is not possible; Mac: selection). `load` closes the old one first.
- **Retention removes files under a playing meeting.** On Unix the open
  player keeps playing. The next load shows Audio removed. Nothing more is
  needed.
- **A call recording where near is shorter than far.** Total is far's
  length. A seek past near's end starts only far.
- **Play at the end** starts from 0.
- **Jump to a segment past the shorter audio** (the transcript is longer
  than the audio): the seek clamps to the total.
- **`transcript.md`-only meetings** (Mac): `.empty` seek map, no hint, and
  clicks do nothing.
- **Search results** on the iPhone keep their `NavigationLink`, with no
  menu change: the brief names only the recordings list.
- **Strings.** Fixed labels are literals. Titles and other user or earmark
  strings are `Text(verbatim:)`, as today.

### LIVE-CHECKLIST

**Existing items.** I checked items that mention rows, Delete, swipe or
transcript selection:

- iPhone 20, 27, 32 and 35;
- Mac 37, 50 and 61.

Each still matches as written. iPhone 35 and 27 use the swipe Delete, which
is unchanged. iPhone 20 and 32 check selection and Copy, which are kept.
Mac 50's "Delete Recording…" is the Pending view's, which is unchanged. Do
not edit them.

**New section.** Append this after "## Step 24d", in the same style:

```
## Step 24e: Meeting rows and playback

Run with TestFlight builds made after step 24e was merged, before or at the
start of the G4 and G5 sittings. Use a meeting you can delete.

iPhone
- [ ] **E1.** Title "Row test", record 30 s, Stop, and watch the row without
      leaving the list. → When it shows Done, one tap opens the transcript
      (no relaunch, rename or new recording needed).
- [ ] **E2.** Long-press "Row test". → Open Transcript, Play Recording,
      Rename, Share, Delete Recording, Delete Meeting, in that order. Open
      Transcript opens it. Long-press a row while it says Uploading. → no
      Delete Recording. Start a recording and long-press its row. → no menu;
      long-press another row. → Play Recording is greyed. Stop.
- [ ] **E3.** Swipe a row. → Delete, Rename and Share, as before.
- [ ] **E4.** Long-press "Row test" > Play Recording. → a sheet with the
      title and the player, already playing what you said; Pause, Play,
      back and forward 15 s and dragging the bar each work; the times read
      M:SS. Done. → playback stops.
- [ ] **E5.** Open "Row test". → the player above Transcript / Summary with
      "Tap a time to play from there." Tap a line's [00:00:10]-style time.
      → playback starts there. Long-press the text. → a range selects and
      Copy works. Go back to the list. → playback stops.
- [ ] **E6.** Open "Row test", play, then press the side button to lock, and
      also try going to the Home screen. → playback stops; nothing shows on
      the lock screen.
- [ ] **E7.** Open "Row test", play, go back, tap Record. → no sound from the
      app while recording, the recording works (Stop, it uploads). While it
      records, open another meeting. → Play is greyed.
- [ ] **E8.** Long-press "Row test" > Delete Recording. → "Delete this
      recording?" with "The audio is removed from this iPhone. The
      transcript, the summary and the meeting's details are kept." Cancel
      keeps it. Delete Recording. → the row shows "Audio removed"; opening
      it shows the transcript and "Audio removed" in place of the player;
      its menu has no Play Recording or Delete Recording.
- [ ] **E9.** Long-press "Row test" > Delete Meeting. → the existing
      confirmation; Delete removes the row.

Mac
- [ ] **M1.** Select a call meeting with both channels. → the player under
      the title; play. → you hear both sides of the call together, in sync
      (your voice and the remote side, no echo-like offset).
- [ ] **M2.** Drag the bar, back and forward 15 s, pause and play. → each
      works; elapsed and total update.
- [ ] **M3.** Click a transcript line's time. → playback jumps there and
      plays. Drag-select some text starting on a time and Copy. → the
      selection and copy work.
- [ ] **M4.** While playing, select another meeting. → playback stops. Play,
      then press Record in the menu-bar window. → playback stops, the
      recording works; while it records, the player's Play is disabled.
- [ ] **M5.** Right-click a transcribed meeting. → Delete Recording… above
      Delete…. Choose it. → "Delete the recording of “<title>”?" with "The
      audio files are removed from the meeting folder. The transcript, the
      notes and meeting.json are kept. This cannot be undone."; Delete
      Recording. → Finder shows the folder without its .flac/.wav files and
      with transcript.json, transcript.md, notes.md and meeting.json; the
      detail shows "Audio removed". Right-click it again. → no Delete
      Recording….
- [ ] **M6.** Right-click a meeting while it is Uploading or Transcribing,
      and one with no transcript. → no Delete Recording…. Pending's Delete
      Recording… is unchanged (whole folder).
```

## 6. Tests

**Fakes.**

- `Fakes/FakePlaybackChannel.swift` (EarshotCore tests) is a `@MainActor`
  class with settable `duration`, `currentTime`, `isPlaying`,
  `hasFinished` and `deviceCurrentTime`. It records `playCalls: [Double]`
  (device times), `pauseCount` and `stopCount`, and has a settable
  `playResult` (default true). `play` sets `isPlaying` to the result.
- `FakeClock` (existing) gives time, moved with its `advance(by:)`.
- `PhoneHarness` gains a `FilesChangedLog` (an actor or locked class) that
  records each call's folder name together with whether `transcript.json`
  and `.earmark.json` exist at the moment of the call.

App tests use real files in a temporary folder, with WAV audio built in the
test (a 44-byte header plus 16 kHz mono samples, as
`macOS/Tests/LibraryWiringTests` already does). There are no fakes in the
app layer.

**Acceptance criteria and their tests:**

| Criterion | Proved by |
|---|---|
| The list reloads when a transcript is written; a Done row opens on the first tap | Core `PhoneTranscriberFilesChangedTests.finishedJobCallsAfterTranscriptAndClear` (transcript.json exists and .earmark.json is gone at the call), `.skippedJobCallsAfterTranscript`, `.resumedFinishCallsAfterStateCleared`, and `.failedStoreDoesNotCall`. iOS `RecorderModelTests.filesChangedReloadsRows`: a meeting with audio and no transcript; `refreshList`; `rowForTesting(...).hasTranscript == false`; write transcript.json; `await meetingFilesChanged(folderName:)`; `hasTranscript == true` and `canEdit == true` (the `NavigationLink` condition). The relay wiring is checked by reading. |
| Tap on a transcribed row opens it; a row without one stays | Unchanged view code (by reading); the row facts are covered by the test above. |
| Long-press menu items and order per row state; only `canEdit` rows have items | Core `MeetingRowMenuTests`: `notEditableHasNoItems`; `orderIsFixed` (all flags allowing it gives all six in order); `openTranscriptNeedsTranscript`; `playNeedsAudioAndIsDisabledWhileRecording`; `deleteRecordingFollowsTheRule` (each of the four facts removes it); `renameShareDeleteMeetingAlways`; `titlesImagesDestructive`. iOS `RecorderModelTests.rowMenuForStates`: idle meeting with transcript and audio gives the six titles; while a recording is in progress, the recording row gives [] and the other row's Play Recording is disabled; `transcriptionInFlight: true` drops Delete Recording. |
| Swipe actions unchanged | By reading (`rowActions` untouched). |
| Delete Recording keeps transcript, summary and meeting.json; removes all audio; refused while a job is in flight or with no transcript | Core `MeetingAudioRemovalTests`: `removesEveryAudioFileAndKeepsTheRest` (far and near wav and flac plus monitor_stereo removed; meeting.json, transcript.json, transcript.md, notes.md and .earmark-summary.json byte-identical); `refusalOrder` (each case, and the first wins); `refusedWithEarmarkJob`; `refusedWithoutTranscript`; `refusedUnfinished`; `noAudio`; `oneFailureStillTriesTheRest` (removeFile throws for one URL: the others are removed and `.couldNotRemove` is thrown); `isOfferedRule` (16 combinations); `messages` (both platforms, exact). `PhoneAudioRetentionRemoveTests`: `refusedWhileHeld` (inside `whileHolding`), `refusedWhileInFlight`, `notFound`, `removesAndCounts`. `MacMeetingDeleteRecordingTests`: `removesAudioKeepsRest`, `refusedWhileTranscribing` (a running task makes the reservation fail), `refusedWhileDelivering`, `refusedWhenCLIRecording`, `reservationEndsOnSuccessAndRefusal` (a later `reserveForDeletion` succeeds), `notFound`. iOS `LibraryWiringTests.deleteRecordingKeepsTranscript` and `.deleteRecordingRefusedWithoutTranscript` (message text). Mac `LibraryWiringTests.deleteRecordingRemovesAudioAndHidesTheItem` (`canDeleteRecordingForTesting` true, then false after, files checked) and `.deleteRecordingOfferedOnlyWithTranscriptAndAudio`. |
| Each delete confirms with what is removed and kept | Core `MeetingAudioRemovalTests.messages` pins the texts; the view use is checked by reading; device items E8, E9 and M5. |
| Mac context menu gains Delete Recording with the same rule | Mac `LibraryWiringTests` above; core `MeetingAudioRemoval.isOffered` is shared. |
| Playback controls; channels together; only local files | Core `MeetingPlaybackTests`: `startsChannelsOnOneDeviceTime`, `shorterChannelNotStartedPastItsEnd`, `seekWhilePlayingRestartsTogether`, `seekWhilePausedOnlyMoves`, `seekAndSkipClamp`, `skipFifteen`, `pauseKeepsPosition` (clock advanced 3 s gives 3), `playAtEndStartsFromZero`, `couldNotStartWhenNoneStart`, `tickEndsWhenAllFinished`, `tickSeesSystemStop` (after the grace, nothing playing, so paused at the channel's currentTime), `tickWaitsForGrace`, `textsUseElapsedFormat`, `emptyChannelsGiveNil`. `MeetingPlaybackFilesTests`: far then near; wav before flac; monitor excluded; directory names ignored; none gives []. Only local URLs are produced (no network type is used, by reading). Shared `PlaybackModelTests.loadsRealWAVFiles` (two WAVs of 2 s and 3 s: availability "ready", totalText "0:03"), `.noFilesShowsAudioRemoved`, `.unreadableFileIsUnplayable` (a 10-byte .wav), `.sameKeyAndFilesKeepsState`, `.closeOnlyMatchingKey`. |
| Audio gone shows "Audio removed" | `PlaybackModelTests.noFilesShowsAudioRemoved`; `PlaybackControls` by reading; Mac `LibraryWiringTests.detailListsPlaybackFiles` (names before and after a Delete Recording). |
| Playback cannot start while recording; Record stops playback | Core `MeetingPlaybackTests.playRefusedWhileRecordingTouchesNothing` and `.jumpRefusedWhileRecording`. Shared `PlaybackModelTests.playRefusedWhileRecording` (refusalText is the exact message, no channel started). iOS `RecorderModelTests.startCallsWillStartHookFirst` (the hook runs before the folder exists: count the folders in the hook). Mac `RecorderWiringTests.startCallsWillStartHook`. `PlaybackModelTests.recordingWillStartHalts` (after load and `recordingWillStart`, isPlaying is false and the key is still loaded). |
| Leaving the screen stops playback; the iPhone stops in the background; no lock-screen playback; the session does not disturb the recorder | By reading (`onDisappear`, `PhoneRootView`, no MediaPlayer import, session closures); `PlaybackModelTests.enteredBackgroundHalts`; device items E4 to E7 and M4. |
| Timestamp tap jumps (and starts); selection and Copy still work | Core `TranscriptSeekMapTests`: `singleLineRange` ("[00:01:02]" gives 0..<10 and start 62.4); `rangeEndsIncluded` (offsets 0 and 10 hit, 11 misses); `secondLineOffsetCountsBlankLine`; `speakerLinesSameRange`; `utf16CountsAstralCharacters` (an emoji in line 1 shifts line 2 by 2 units); `longHoursTimestampWidth` (start 360000 gives "[100:00:00]", width 11); `missingOrNegativeStartIsZero`; `emptyPageHasNoTargets`; `betweenLinesIsNil`; `skippedEmptySegmentsNotCounted`; `plainTextUnchanged` (equals the old output for a fixture). Existing `TranscriptPageTests` pass unchanged. iOS `TranscriptionWiringTests.loadedPageSeeksFromItsText` (write a transcript.json with segments at 5.0 and 65.5; `loadTranscriptPage`; `seekSeconds(atUTF16Offset: 0) == 5.0`; the offset of the second "[" gives 65.5; an offset inside the text gives nil) and `.tapHandlerKeepsViewPlain` (a view built with a handler has no link attribute and stays selectable). Mac `LibraryWiringTests.seekSecondsFromDetail` and `PlainTextViewTests.clickableViewKeepsEveryFlag` (the `SeekableTextView` from `makeScrollView` passes the same flag checks, `onClickIndex` set). Device items E5 and M3. |
| Tests cover menu per state, the delete rule, time-to-seek | As above. |
| App test code does not import EarshotCore | Every new app test imports only Foundation, Testing, UIKit or AppKit, and `@testable import EarshotiOS` or `EarshotMac`. It calls only app symbols (`...ForTesting`, `menuItems`, `deleteRecording`, `loadTranscriptPage`, `seekSeconds`, `PlaybackModel`). The verifier greps the test folders for `EarshotCore` and for the new core type names. |
| No new entitlement, background mode, network call or dependency | `make check` (`apple_config.py --check`, the Info.plist tests) passes with both files unchanged; by reading. |
| LIVE-CHECKLIST section; existing items still match | By reading (section 5). |

**Added by the planner:**

- `TranscriptionStatusInFlightTests.onlyUploadingWaitingTranscribing`, over
  every case.
- `MeetingListRowAudioTests.rowsCarryAudioAndJobFacts` and
  `MacLibraryRowTests.rowsCarryAudioAndJobFacts`: the scan facts reach the
  rows.
- `PlaybackModelTests` run on both simulators, because `Shared/Tests` is
  in both bundles.

## 7. Verification

**In the sandbox:**

```
make check
swift test --package-path apps/EarshotCore --filter 'MeetingRowMenuTests|MeetingAudioRemovalTests|PhoneAudioRetentionRemoveTests|MacMeetingDeleteRecordingTests|MeetingPlaybackTests|MeetingPlaybackFilesTests|TranscriptSeekMapTests|TranscriptionStatusInFlightTests|PhoneTranscriberFilesChangedTests|TranscriptPageTests|MeetingListRowAudioTests|MacLibraryRowTests'
grep -rn "EarshotCore\|MeetingRowMenu\|MeetingPlayback\|TranscriptSeekMap\|AudioRemovalError\|MeetingAudioRemoval" apps/iOS/Tests apps/macOS/Tests apps/Shared/Tests   # expect no match
grep -rn "MediaPlayer\|MPNowPlaying\|MPRemoteCommand" apps/iOS apps/macOS apps/Shared   # expect no match
git diff --stat -- apps/iOS/Support apps/macOS/Support   # expect nothing
```

`make check` includes `parse_swift.sh`, which syntax-checks the app files.

**CI's macOS job** (`make check-apple`) proves:

- both apps compile against the iOS 26 and macOS 26 SDKs with every new
  view, AVAudioPlayer, AVAudioSession, UITextView and NSTextView call;
- the new iOS, Mac and Shared tests pass on the simulator and on the Mac
  (including real `AVAudioPlayer` opens of WAV files);
- the Release builds contain no debug seams (the step 22a checks).

**On a device** (the operator, from the new LIVE-CHECKLIST section): items
E1 to E9 on the iPhone and M1 to M6 on the Mac. Each item there states its
action and the expected result. The verifier lists these as UNVERIFIED.
The key ones are:

- E1: a Done row opens at once.
- E5 and M3: a timestamp jump, with selection and Copy kept.
- M1: a call's channels play in sync.
- E6: no lock-screen or background playback.
- E7 and M4: Record stops playback, and Play is disabled while recording.
- E8 and M5: Delete Recording keeps the transcript and notes.

## 8. Deviations

1. **DESIGN.md.** The planner added 4.14 and amended 4.8, 4.9, 4.10 and
   4.12. These pin the brief's behaviour and the choices below. Section 2
   decisions are untouched. Decision 14 (retention) is unaffected: Delete
   Recording removes the same files sooner, at the user's request.
2. **Menu wording.** The brief's lowercase items become title-case menu
   labels: "Open Transcript", "Play Recording", "Delete Recording", "Delete
   Meeting" (and "Delete Recording…" on the Mac, whose confirming items end
   in an ellipsis). The order is the brief's.
3. **Play Recording from the menu opens a player sheet.** It does not push
   the meeting screen. A row with audio but no transcript (failed or
   waiting) can then still be played, and the meeting screen keeps its rule
   of transcribed meetings only. The timestamp jump is on the meeting
   screen.
4. **Pending's "Delete Recording…" (Mac, 4.13)** keeps its label and its
   whole-folder effect, as the brief keeps Mac Delete unchanged. It is noted
   in 4.12. If the operator would rather rename it ("Delete…"), that is a
   small later change.
5. **No timestamp styling.** Times are not coloured or underlined. A hint
   line says they can be tapped. This keeps the transcript's text view
   exactly as plain as DESIGN 4.12 and 5.5 require.
6. **Seek target is the segment's exact `start`,** not the whole second
   shown, so a jump lands at the start of the line's speech.
7. **`@MainActor` in EarshotCore** for the first time (`PlaybackChannel`,
   `MeetingPlayback`). It is checked on Swift 6.0.3/Linux by a probe. It
   needs no import.

## 9. Out of scope

- The context selector (step 24f).
- Playback from search results, playback speed, waveform display, and
  per-channel volume or mute.
- Lock-screen or background playback (deliberately not supported).
- Changing Pending's Delete Recording… label or behaviour.
- Any change to swipe actions, rename, share or the Delete Meeting
  behaviour.
- Running gates G4 and G5, which the operator does on builds made after
  steps 24e and 24f.

## Orchestrator additions

**CI round 1.** `TranscriptionWiringTests.tapHandlerKeepsViewPlain` failed on
the macOS job: `UITextView` carries its own tap recognizers, so counting every
`UITapGestureRecognizer` gave 5 and the first one had
`cancelsTouchesInView == true`. The test now selects only recognizers whose
delegate is the coordinator, expects exactly one, expects its
`cancelsTouchesInView == false`, and uses it for the
`shouldRecognizeSimultaneouslyWith` check. The app code is unchanged.
