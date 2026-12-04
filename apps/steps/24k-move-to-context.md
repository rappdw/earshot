# Step 24k: Move a meeting to another context

**For the operator (nothing blocks the step).** One part of the brief cannot
be guaranteed as written, and the plan says what it does instead:

- *"Refused while ... transcribing, summarizing"* covers the app's own jobs.
  The app cannot see a CLI command (`earshot transcribe`, `summarize`,
  `offload`) that is running on the same folder in a terminal. If the operator
  moves a meeting while such a command runs, the command's next write fails
  (its folder path is gone) and it stops with an error. Nothing is lost: the
  audio, the transcript files written so far and `.earmark.json` move with the
  folder, the earmark job stays, and running the command again on the new
  path collects it (`request_key` reads only the file's base name, size and
  mtime). **Options:** (A) accept this, document it in DESIGN 4.15 and the
  checklist (recommended: the CLI is retired at G5 and the operator is the
  only one who runs it); (B) also refuse a move while `.earmark.json` or
  `.earmark-summary.json` holds a state the CLI wrote (no `started_at`). B
  would also block moving every meeting with a stale CLI job, which the
  operator cannot clear from the app. The plan does A.
- *"the field and the folder never disagree"* cannot hold across a crash
  between two filesystem operations. The plan renames first and writes
  `meeting.json` after (as the brief suggests), rolls the rename back when the
  write fails, and accepts that a crash in between leaves the old `context`
  field. On the Mac the folder decides (DESIGN 4.2, 4.6), so nothing the Mac
  shows is wrong, and the next move rewrites it. Listed under Deviations.

## 1. Outcome

On the Mac, the library's list allows several selected rows, and both the
row context menu and the open meeting's More menu have a "Move to" submenu
with Business, Personal and Other. A move renames each meeting folder with a
single `rename(2)` between the meetings folder, `business/` and `personal/`,
then sets or removes `meeting.json`'s `context`. EarshotCore's new
`MacMeetingMover` holds every refusal and the order of operations; the
transcriber and the summarizer gain the hooks that carry their in-memory
state to the new key, and a summarizer reservation like the transcriber's.
The app wires it: playback of a moved meeting is closed, the selection
follows, and the list, counts, search and passes are run again. DESIGN gains
section 4.15 (already written by this plan) and LIVE-CHECKLIST a "Step 24k"
section.

## 2. Findings

What I checked, and how:

1. **`rename(2)` semantics for directories** (probe compiled with Swift
   6.0.3 on Linux, `swiftc -swift-version 6`): a directory renamed onto an
   **empty** directory replaces it (`ok`); onto a non-empty directory fails
   `ENOTEMPTY` (39); onto a file, a symlink to a directory, or a dangling
   symlink fails `ENOTDIR` (20); into a missing parent fails `ENOENT`. So a
   plain `rename(2)` can only ever destroy an empty directory that appeared in
   the instant between the mover's existence check and the rename. POSIX
   specifies the same for APFS; not checkable here.
2. **Exclusive rename is not portable.** `renameat2`/`RENAME_NOREPLACE` is
   not visible through Foundation on Linux (`cannot find 'renameat2' in
   scope`). macOS has `renamex_np(..., RENAME_EXCL)`, but that would be a
   Darwin-only branch the sandbox cannot test. The plan uses `lstat` check +
   `rename(2)`, behind a seam (finding 1 bounds the risk).
3. **`FileManager.moveItem` copies across volumes.** Probe: `rename(2)` from
   `/tmp` (tmpfs) to `/dev/shm` answered `EXDEV`; `moveItem` then succeeded by
   copying and removing the source. A copy is not crash-safe ("never both,
   never neither"). Do **not** use `moveItem`; use `rename(2)` and refuse
   `EXDEV`. (`moveItem` onto an existing empty directory threw 516,
   `fileWriteFileExists`, on Linux; irrelevant once it is not used.)
4. **Child mtimes survive the parent's rename** (probe: a file's
   modification date was equal before and after its folder moved into a
   subfolder). Request keys (`request_key` in `python/transcribe.py`:
   `basename|size|int(mtime)|prompt|language`; the call key likewise; the
   summary key over the transcript text) are therefore unchanged, and a
   saved job resumes instead of restarting, for the app and for the CLI.
5. **The CLI sees a moved meeting.** `bin/earshot`'s `export_meeting_roots`
   builds `EARSHOT_ROOTS` from `EARSHOT_OUT_ROOT` (default
   `~/Notes/meetings`), `EARSHOT_OUT_ROOT_BUSINESS` and
   `EARSHOT_OUT_ROOT_PERSONAL` (defaults `<root>/business`, `<root>/personal`;
   `etc/earshot.conf` ships exactly these). `python/meetings.py` scans each
   root one level deep, so `earshot list`/`pending`/`grep` show the meeting
   in its new root. It reads `meeting.json` with `dict.get` only and never
   reads `context`. `infer_context_from_dir` is defined but unused.
   Caveat (unchanged since step 19): an operator whose config points the
   business or personal root somewhere else than `<meetings folder>/business`
   would not see app-made or app-moved meetings there.
6. **Everything keyed by location** (read in the code):
   - `MacTranscriber` (actor): `rows`, `info`, `held`, `tasks`, `taskTokens`,
     `lastJobID`, `pendingRetries`, `reserved`, `requested`, all keyed by
     `business/<folder>`-style id. `reserveForDeletion(id:)` returns false
     while a task runs and is **idempotent** (pinned by
     `MacTranscriberReservationTests.reserveIsIdempotentAndEndIsANoOpWithoutOne`),
     so it is not a mutex between two app operations. `performPass` does
     `requested.formIntersection(seen)` and drops `held` for unseen ids: a
     pass that runs after the rename and before the transcriber learns of
     the move would drop the old key's request. `isTaken` keeps a non-Mac
     meeting taken across relaunches only through a saved state with
     `started_at`.
   - `PhoneSummarizer` (actor): `statusMap`, `held`, `tasks` keyed by the
     key; no reservation; `forget(folderName:)` cancels the task (wrong for
     a move, which must refuse instead).
   - `.earmark.json`, `.earmark-summary.json`: inside the folder, move with
     it. The Mac deletion queue is keyed by job id only. Upload staging
     (`Transcription/Uploads`, `convert-*`) is used only while a task runs.
   - `PlaybackModel`: keyed by key and file URLs; `load(key:files:)` with a
     new key closes the old player. `MeetingDetailView` reloads it from
     `.task(id: key + files)`.
   - `MacLibraryModel`: `selection: String?`, `detail`, `statuses[key]`,
     `libraryRows`, `searchRows`. `scanOnce` drops the selection as gone
     ("This meeting is no longer in the meetings folder.") when its key is no
     longer in the scan, which a watcher- or poll-triggered scan during a
     move will do.
   - `MacPendingModel`: rebuilt from each scan; nothing to carry.
   - Step 20a's `ExclusiveFile` rules apply to the app's transcript writes,
     which only happen inside a transcriber task; the move is refused while
     one runs. The mover writes only `meeting.json`, with `AtomicFile`, as
     rename does.
   - Delivery (step 19): `RecordingDelivery.isDelivering` (a staged
     `.earshot-delivering` marker naming the folder in its destination). If a
     just-delivered folder were moved before its staged source is removed,
     `cleanUpIncoming` would find the marker naming a missing folder and
     **deliver the recording again** (a duplicate). The refusal is required.
   - Import (step 22): writes `.import-*` then renames into place; a meeting
     being imported is not listed, so it cannot be chosen. The brief's
     "being imported" is honoured by refusing any move while the importer's
     stage is `.working` (`MacBundleImportModel`).
   - Audio retention runs only on the iPhone. The Mac's Delete Recording
     works by key with the transcriber reservation.
   - "Being shared": the Mac app has no Share (only a Debug export), so
     nothing to check.
7. **`contextMenu(forSelectionType:menu:primaryAction:)`** (Apple's
   documentation JSON, fetched): macOS 13.0+; declared
   `func contextMenu<I, M>(forSelectionType itemType: I.Type = I.self,
   @ViewBuilder menu: @escaping (Set<I>) -> M, primaryAction: ((Set<I>) ->
   Void)? = nil) -> some View where I: Hashable, M: View`. Added to a
   container that supports selection (a `List` with a selection binding),
   the closure receives the selected items when the menu starts on a
   selected item, the clicked item otherwise, and an empty set on empty
   space. It never activates without a selecting container.
8. **`JSONObject`'s subscript with `nil` removes a key** and a new key is
   appended at the end (read in `JSONValue.swift`), so `MeetingRecord` can
   remove or add `context` with every other field in place.
9. **The 24i test `MeetingMoreMenuTests.itemsAndOrder`** pins the More
   menu's items. Adding Move to must change it (Deviations).
10. A context name as a meeting folder name: `MacMeetingsLocation.parse`
    accepts `business/personal`. Moving it to Other would create
    `<root>/personal`, which *is* the Personal context folder (when it did
    not exist) or collides with it. Refused explicitly.

Not checkable here: anything under `apps/macOS` (CI's macOS job compiles and
runs its tests), the SwiftUI multi-selection and context-menu behaviour on a
real window, and `rename(2)` on APFS. Planned from Apple's documentation,
the existing app code and the POSIX probe.

## 3. Files

EarshotCore (`apps/EarshotCore`):

| File | Change |
|---|---|
| `Sources/EarshotCore/MacMeetingMove.swift` | **New.** `MacMeetingMoveError`, `MacMeetingMoved`, `MacMeetingMoveRefusal`, `MacMeetingMoveReport`, `MacMeetingMover`, `MeetingMoveChoice`, `MeetingMoveMenu`. |
| `Sources/EarshotCore/MeetingRecord.swift` | Add `setContext(_:)`. |
| `Sources/EarshotCore/MacTranscriber.swift` | Add `moved(from:to:)`; `performPass` keeps `requested` and `held` of reserved ids. |
| `Sources/EarshotCore/PhoneSummarizer.swift` | Add `reserve(folderName:)`, `endReservation(folderName:)`, `moved(from:to:)`; `summarize` and the pass leave reserved keys alone. |
| `Tests/EarshotCoreTests/MacMeetingMoveTests.swift` | **New.** The mover on disk. |
| `Tests/EarshotCoreTests/MacMeetingMoveJobsTests.swift` | **New.** The mover with running and saved jobs. |
| `Tests/EarshotCoreTests/MeetingMoveMenuTests.swift` | **New.** Choices, report text, selection mapping. |
| `Tests/EarshotCoreTests/MeetingRecordSetContextTests.swift` | **New.** |
| `Tests/EarshotCoreTests/MacTranscriberMoveTests.swift` | **New.** |
| `Tests/EarshotCoreTests/PhoneSummarizerReservationTests.swift` | **New.** |
| `Tests/EarshotCoreTests/Support/MacMoveFixtures.swift` | **New.** `MacTranscriberHarness.macMover(transcriber:summarizer:renameItem:)`. |

Mac app (`apps/macOS`):

| File | Change |
|---|---|
| `App/Library/MacLibraryModel.swift` | Multi-selection (`selectedKeys`, `selectMany`), `MoveChoice`, `moveChoices(for:)`, `move(keys:to:)`, busy keys, `isImporting` hook, `selectionCountText`. |
| `App/Library/MacLibraryView.swift` | `List` selection becomes `Set<String>` in the section list; `contextMenu(forSelectionType:)` replaces the per-row `.contextMenu`; detail pane shows "N meetings selected."; closes playback before a move. |
| `App/Library/MeetingMoreMenu.swift` | `MeetingMoreAction.move`; `MeetingMoreMenu` renders it as a submenu. |
| `App/Library/MeetingDetailView.swift` | Passes the move choices and handler to `MeetingMoreMenu`. |
| `App/Library/LibraryDebugSupport.swift` | Test seams (below). |
| `App/Import/MacBundleImportModel.swift` | `var isWorking: Bool { stage == .working }`. |
| `App/MacAppDelegate.swift` | `library.isImporting = { [weak importer] in importer?.isWorking ?? false }`. |
| `Tests/MeetingMoreMenuTests.swift` | Updated for the new item (Deviations). |
| `Tests/MoveWiringTests.swift` | **New.** |

Docs: `apps/DESIGN.md` (done by this plan: 4.2's `context` line, 4.12's
Toolbar bullet, new 4.15), `apps/LIVE-CHECKLIST.md` (new "Step 24k"
section, below "Step 24i").

No change to `project.yml` (test folders are globbed), `apps/ci`, `bin/`,
`python/`, the iPhone app or `Shared/`.

## 4. Interfaces

### 4.1 EarshotCore: `MacMeetingMove.swift`

```swift
public enum MacMeetingMoveError: Error, Sendable, Equatable, CaseIterable {
    case notFound, alreadyThere, stillRecording, beingDelivered, reservedName,
         nameTaken, beingTranscribed, beingSummarized, otherVolume, couldNotMove,
         beingImported, beingChanged

    public var message: String
}
```

Messages, exactly:

| Case | Message |
|---|---|
| notFound | `This meeting is no longer in the meetings folder.` |
| alreadyThere | `This meeting is already there.` |
| stillRecording | `This meeting is still being recorded. Try again when the recording has stopped.` |
| beingDelivered | `earshot is still moving this recording into the meetings folder. Try again in a moment.` |
| reservedName | `A meeting folder named business or personal cannot go directly in the meetings folder.` |
| nameTaken | `A folder with the same name is already there. Neither folder was changed.` |
| beingTranscribed | `This meeting is being transcribed. Try again when it is finished.` |
| beingSummarized | `This meeting is being summarized. Try again when it is finished.` |
| otherVolume | `That folder is on another disk, so earshot cannot move the meeting there safely. Nothing was changed.` |
| couldNotMove | `earshot could not move the meeting. Nothing was changed.` |
| beingImported | `earshot is importing a meeting. Try again when the import is finished.` |
| beingChanged | `This meeting is being changed. Try again in a moment.` |

```swift
public struct MacMeetingMoved: Sendable, Equatable {
    public let oldKey: String
    public let newKey: String
    /// false only when meeting.json was written, the write failed, and the
    /// folder could not be renamed back (the meeting is moved; its context
    /// field is stale). Missing or unreadable meeting.json: true (nothing to write).
    public let recordUpdated: Bool
}

public struct MacMeetingMoveRefusal: Sendable, Equatable {
    public let key: String
    /// entry.title, else the folder name, else the key. User text.
    public let title: String
    public let error: MacMeetingMoveError
}

public struct MacMeetingMoveReport: Sendable, Equatable {
    public let destination: RecordingDestination
    /// In the order asked. Meetings already in the destination are in `unchanged`, not here.
    public let moved: [MacMeetingMoved]
    public let unchanged: [String]
    public let refused: [MacMeetingMoveRefusal]

    /// The number asked for (moved + unchanged + refused).
    public var total: Int
    /// nil when nothing was refused and every record was updated. One key asked:
    /// the refusal's message alone. Several: "Moved M of N meetings to <title>."
    /// (M = moved + unchanged; <title> = MeetingMoveMenu.title(for: destination)),
    /// then one line per refusal: "\u{201C}<title>\u{201D}: <message>".
    /// A moved meeting with recordUpdated false adds the line
    /// "\u{201C}<title>\u{201D}: moved, but its meeting.json still names the old context."
    /// (title from the moved entry; for this the report also keeps titles of moved keys).
    public var message: String?
    /// `keys` with each moved oldKey replaced by its newKey; other keys kept.
    public func followingSelection(_ keys: Set<String>) -> Set<String>
}
```
The report also holds `public let movedTitles: [String: String]` (old key → title) for the warning line.

```swift
public struct MacMeetingMover: Sendable {
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer,
                renameItem: @escaping @Sendable (String, String) -> Int32 = { rename($0, $1) })

    /// Refusals that read only the disk, in DESIGN 4.15's order up to nameTaken:
    /// notFound, alreadyThere, stillRecording, beingDelivered, reservedName, nameTaken.
    public func refusal(key: String, to destination: RecordingDestination) -> MacMeetingMoveError?

    /// One meeting. Throws MacMeetingMoveError. Returns the new key.
    public func move(key: String, to destination: RecordingDestination) async throws -> MacMeetingMoved

    /// Several, one at a time in the given order; never throws. alreadyThere goes to `unchanged`.
    /// A key given twice is handled once (first position).
    public func move(keys: [String], to destination: RecordingDestination) async -> MacMeetingMoveReport
}
```

`renameItem` is a seam like `ExclusiveFile.publish`'s `linkFile`: it returns
0 or -1 with `errno` set. Tests pass one that fails with `EXDEV`, or fails
only on the second call (the roll-back), or renames and then fails.

```swift
public struct MeetingMoveChoice: Sendable, Equatable, Identifiable {
    public let destination: RecordingDestination
    public let title: String          // "Business", "Personal", "Other"
    public let isEnabled: Bool
    /// destination.stagingFolderName: "business", "personal", "root".
    public var id: String
}

public enum MeetingMoveMenu {
    /// "Move to"
    public static let title: String
    /// "Business", "Personal", "Other" (MacLibrarySection.other.title for .meetingsFolder).
    public static func title(for destination: RecordingDestination) -> String
    /// RecordingDestination.allCases order (business, personal, meetings folder).
    /// A choice is disabled when every parseable key is already in it; with no
    /// parseable key every choice is disabled.
    public static func choices(forKeys keys: [String]) -> [MeetingMoveChoice]
    /// "2 meetings selected." (count >= 2; the detail pane's text).
    public static func selectionText(count: Int) -> String
}
```

### 4.2 EarshotCore: other additions

```swift
// MeetingRecord
/// "context" = context.rawValue, in place when present, else appended last;
/// nil removes the key. Every other field stays where it was.
public mutating func setContext(_ context: MeetingContext?)

// MacTranscriber
/// The meeting `old` now lives at `new`. Moves the in-process request
/// (requested) and held status to `new`, drops info[old], and shows `old`'s
/// row as gone (itemChanged with .notNeeded) when there was one. The next pass
/// makes `new`'s row. The caller holds reservations on both keys.
public func moved(from old: String, to new: String) async

// PhoneSummarizer
/// False when a task runs for the key; else marks it reserved (true).
/// Idempotent while reserved. While reserved, summarize(folderName:) logs and
/// returns, and a pass skips the key.
public func reserve(folderName: String) -> Bool
/// No-op without a reservation.
public func endReservation(folderName: String)
/// Moves held[old] to held[new] and the shown status: statusChanged(old, .none)
/// then statusChanged(new, status) when old showed one.
public func moved(from old: String, to new: String) async
```

`MacTranscriber.performPass`: replace `requested.formIntersection(seen)` with
`requested.formIntersection(seen.union(reserved))`, and skip reserved ids in
the loop that clears `held` for unseen ids. Rows are left as today (the
existing `passKeepsAReservedMeetingsRow` behaviour holds; `moved` drops the
old row).

### 4.3 The mover's order of operations (`move(key:to:)`)

1. `refusal(key:to:)`; throw it if any. Details:
   - parse + `MacMeetingsLocation.folder` → `notFound`;
   - `parsed.context == destination.context` → `alreadyThere`;
   - `RecordingFinisher.isUnfinished` or `LibraryPending.isStillRecording`
     (as `MacMeetingEditor.deletionRefusal` does) → `stillRecording`;
   - `RecordingDelivery.isDelivering(folderName:destination: RecordingDestination(parsed.context), staging:)` → `beingDelivered`;
   - destination `.meetingsFolder` and `MeetingContext(rawValue: name) != nil` → `reservedName`;
   - `lstat(<destination parent>/<name>) == 0` (any type, dangling links too) → `nameTaken`.
2. `newKey = MacMeetingsLocation.key(folderName: name, context: destination.context)`.
3. `transcriber.reserveForDeletion(id: old)` and `(id: new)`; a false →
   end what was taken, throw `beingTranscribed`.
4. `summarizer.reserve(folderName: old)` and `(new)`; a false → end all
   taken, throw `beingSummarized`.
5. From here every exit ends all four reservations (a `defer`-like
   structure; async calls, so end them explicitly on each path).
6. Create the destination context folder when missing
   (`createDirectory(withIntermediateDirectories: false)`; an existing
   directory is fine). Failure → `couldNotMove`.
7. `lstat` the target again → `nameTaken`.
8. `renameItem(source, target)`: 0 → go on. `EXDEV` → `otherVolume`;
   `EEXIST`, `ENOTEMPTY`, `ENOTDIR` → `nameTaken`; `ENOENT` → `notFound`;
   anything else → `couldNotMove`.
9. In the new folder: `readRecord()`; nil or a throw → no write,
   `recordUpdated = true`. Else `setContext(destination.context)`; when the
   JSON equals the original, no write. Else `writeRecord` (`AtomicFile`). On
   a throw: `renameItem(target, source)`; 0 → throw `couldNotMove` (nothing
   changed); else `recordUpdated = false` and continue.
10. `await transcriber.moved(from: old, to: new)`,
    `await summarizer.moved(from: old, to: new)`.
11. End the four reservations; return.

The mover never deletes anything and never calls `moveItem`.

### 4.4 App layer (Foundation-typed for tests)

`MacLibraryModel`:

```swift
struct MoveChoice: Identifiable, Equatable { let id: String; let title: String; let isEnabled: Bool }
private(set) var selectedKeys: Set<String> = []
/// The list's multi-selection. One key: select(key). None: select(nil).
/// Several: selection = nil, detail = nil, goneNotice = nil, selectedKeys = keys.
func selectMany(_ keys: Set<String>)
/// MeetingMoveMenu.selectionText(count:) when selectedKeys.count >= 2, else nil.
var selectionCountText: String? { get }
func moveChoices(for keys: Set<String>) -> [MoveChoice]
/// destinationID: "business", "personal" or "root". True when every key moved
/// (or was already there); a refusal or warning is shown in `message`.
func move(keys: Set<String>, to destinationID: String) async -> Bool
@ObservationIgnored var isImporting: @MainActor () -> Bool = { false }
```

`select(_:)` (existing) also sets `selectedKeys` to `[key]` or `[]`.
`dropSelection(gone:)` removes the dropped key from `selectedKeys`.
`scanOnce` keeps only `selectedKeys` present in the scan (no gone notice
for a multi-selection). A private `userSelectionChanges: Int` counts calls to
`select`/`selectMany` from the views.

Busy keys: `@ObservationIgnored private var busyKeys: Set<String>`. `move`
inserts its keys for its whole run; `delete`, `deleteRecording` and `rename`
insert their key while they run. `move` refuses with `beingChanged` (all
keys, nothing done) if any key is busy; `delete`, `deleteRecording` and
`rename` refuse with `MacMeetingMoveError.beingChanged.message` if their key
is busy (no other change to them).

`move(keys:to:)`:
1. `RecordingDestination(stagingFolderName:)`; nil → return false.
2. `isImporting()` → `message = beingImported.message`, false.
3. Busy check as above.
4. Keys in the order the list shows them (`rows` order; keys not in rows
   after, sorted by Unicode scalars).
5. Capture `before = selectedKeys`, `mark = userSelectionChanges`.
6. Run `MacMeetingMover.move(keys:to:)` in `Task.detached` (as `delete`).
7. `message = report.message`. If `userSelectionChanges == mark`:
   `selectMany(report.followingSelection(before))` without counting it as a
   user change.
8. `refresh()`, `transcription.runPass()`, `runSummaryPass()`, and
   `await search()` when searching. Remove the busy keys. Return
   `report.refused.isEmpty && every moved.recordUpdated`.

The view closes playback of each key (`playback.close(key:)`) before
calling `move`, as delete does.

`MacLibraryView`, section list only:
- `List(selection: Binding<Set<String>>(get: { model.selectedKeys }, set: { model.selectMany($0) }))`.
- `.contextMenu(forSelectionType: String.self) { keys in ... }` on the
  `List`, replacing the per-row `.contextMenu`. Empty set: no items. One
  key (look up its `Row`; none → only Move to): Summarize, Rename…, **Move
  to ▸**, Copy Recording Pointer, Reveal in Finder, divider, Delete
  Recording… (when offered), Delete…: the existing items and conditions
  in their order, with Move to after Rename…. Several: only Move to ▸.
- Move to ▸ is `Menu(MeetingMoveMenu.title)` (via a model string) holding a
  `Button` per `MoveChoice`, `.disabled(!choice.isEnabled)`, each calling
  `playback.close(key:)` for every key then `Task { await model.move(...) }`.
- Detail pane: `if let text = model.selectionCountText { Text(verbatim: text) }`
  before the existing branches.
- Search list and `MacPendingView` keep `selectionBinding` (single).

`MeetingMoreMenu`:
- `MeetingMoreAction` gains `case move` (title `"Move to"`, systemImage
  `"folder"`, not destructive). `sections == [[.rename, .move, .copyRecordingPointer, .revealInFinder], [.delete]]`.
- `MeetingMoreMenu(moveChoices: [MacLibraryModel.MoveChoice], move: (String) -> Void, perform:)`;
  for `.move` it renders `Menu(action.title) { ForEach(moveChoices) { Button(verbatim title).disabled(!isEnabled) { move(id) } } }`.
- `MeetingDetailView` passes `model.moveChoices(for: [detail.key])` and a
  closure that closes playback and calls `model.move(keys: [detail.key], to:)`.
  `perform(.move)` does nothing.

`LibraryDebugSupport` (DEBUG) adds:
`moveChoicesForTesting(_ keys: [String]) -> [String]` (each `"<id>:<title>:<enabled|disabled>"`),
`moveAndWaitForTesting(_ keys: [String], to: String) async -> Bool` (calls
`move`, then awaits the refresh and detail tasks), `selectManyForTesting(_:)`,
`selectedKeysForTesting: [String]` (sorted), `setImportingForTesting(_ Bool)`.

No new settings keys, file formats or entitlements.

## 5. Behaviour and edge cases

- **Single rename, nothing copied.** Never `moveItem` (finding 3). Crash
  safety comes from `rename(2)` being one directory-entry change on one
  volume. `EXDEV` (a context folder that is a link to another volume) is a
  refusal, not a copy.
- **What `rename(2)` could replace.** Only an empty directory created
  between steps 7 and 8 (finding 1). Accepted and written in the code
  comment.
- **Already there.** Single move: refused with `alreadyThere` (the menu
  disables that choice, so this is the race path). Multi-move: counted in
  `unchanged`, not an error.
- **Reserved name.** `business/personal` → Other is `reservedName` even when
  `<root>/personal` does not exist (it would become the Personal folder).
- **Collision.** Only the destination is checked (the brief's rule).
  Duplicates already in two places stay possible, as the CLI allows them.
- **Both keys reserved.** The transcriber and summarizer are reserved on the
  old and the new key, so no job starts on either during the move, and the
  pass changes of §4.2 keep the old key's request and held status until
  `moved` carries them.
- **`reserveForDeletion` is idempotent**, so it cannot stop a delete and a
  move of the same key from both proceeding. The app's busy keys do. Even
  without them the outcome is safe: both use a rename of the same source,
  and the second finds it gone (`notFound` / `couldNotDelete`).
- **meeting.json.** Rewritten only when it exists, parses, and changes.
  `"context": null` or `"meeting"` moved to Other → key removed; to Business
  → `"business"`. A record with unknown fields after `files` gets `context`
  appended last (JSONObject's rule). The title, mtimes of audio and every
  other byte stay. Unreadable `meeting.json` is left byte for byte; the move
  still happens.
- **Order of refusals** is fixed (§4.3) and tested; the app-level ones
  (import, busy) come first.
- **Selection.** A scan during the move drops the old key as gone; the
  model then puts back the mapped selection (step 7) unless the user
  selected something meanwhile. The section is not changed: a meeting moved
  out of the shown section leaves the list but stays open in the detail
  under its new key. When Other becomes empty the sidebar hides it and the
  existing rule switches to All meetings.
- **Playback.** Closed for each moved key before the move. The detail
  reopens with a new player at 0 (the `.task(id:)` changes with the key).
- **Statuses.** The summarizer's `moved` re-emits a shown status under the
  new key (e.g. "Waiting for earmark…"). The transcriber's old row goes;
  the following pass shows the new one from the saved state or the moved
  held status.
- **Pending meetings** can be moved from the More menu of their detail;
  the pending list itself has no Move.
- **Logging.** One fixed line per move outcome through `AppLogger`
  (`"meeting moved"`, `"meeting move refused"`), no key, path or title.
- **iPhone.** Untouched; `PhoneSummarizer`'s new methods are unused there and
  change nothing without a reservation.

## 6. Tests

Fakes: the existing `MacTranscriberHarness`, `MacSummaryLog`,
`MacLibraryFixtures.stagedRecording`, `GatedTransport`, `FakeClock`. New:
`Support/MacMoveFixtures.swift` with
`func macMover(transcriber:summarizer:renameItem:) -> MacMeetingMover` and a
`RenameScript` (a `@unchecked Sendable` class holding a list of results: for
each call either "do the real rename" or "fail with errno N", optionally
"rename then fail"). App tests use `StubURLProtocol` and `Folders` as
`LibraryWiringTests` does (copy the small helpers; no EarshotCore import).

| Acceptance criterion | Tests |
|---|---|
| Move to submenu with Business, Personal, Other; current context disabled; in the context menu and More menu | `MeetingMoveMenuTests.choicesInOrderWithTitles` (ids business, personal, root; titles Business, Personal, Other), `.currentContextDisabled` (key in business → only business disabled; root key → only root disabled), `.mixedSelectionEnablesAll`, `.allInOneContextDisablesIt`, `.noParseableKeyDisablesAll`; Mac `MeetingMoreMenuTests.itemsAndOrder` (updated: Rename…, Move to, Copy Recording Pointer, Reveal in Finder, Delete…), `.everyActionAppearsOnce`, `.onlyDeleteIsDestructiveAndLast` (unchanged); Mac `MoveWiringTests.moveChoicesShowCurrentContextDisabled`; the context menu by reading and LIVE-CHECKLIST M1, M2 |
| Applies to every selected meeting; list allows multi-selection | `MacMeetingMoveTests.severalMoveInOrder`; Mac `MoveWiringTests.selectManyClearsDetailAndCounts` (two keys: `selection` nil, `detail` nil, `selectionCountText` "2 meetings selected."), `.moveSeveralToPersonalAndBack`; `MeetingMoveMenuTests.selectionText`; LIVE-CHECKLIST M2 |
| Renames the folder, keeping everything in it | `MacMeetingMoveTests.moveRootToBusinessKeepsEveryFile` (audio, transcript.json/md, notes.md, meeting.json, .earmark.json, .earmark-summary.json, .earshot-ignore and an unknown file: same names, same bytes, same audio mtimes; source gone), `.moveBusinessToPersonal`, `.moveToOtherRemovesContext`, `.createsMissingContextFolder` |
| `context` set to the new context, or removed for Other | `MacMeetingMoveTests.moveSetsContextField`, `.moveToOtherRemovesContext`, `.missingRecordIsNotCreated`, `.unreadableRecordIsLeftAsIs` (bytes unchanged, folder moved), `.recordAlreadyRightIsNotRewritten` (inode unchanged); `MeetingRecordSetContextTests.setsInPlace`, `.appendsLastWhenAbsent`, `.nilRemoves`, `.otherFieldsKeepOrder` |
| Refused while recording/staged, transcribing, summarizing, importing; reason shown, nothing changed | `MacMeetingMoveTests.refusedWhileUnfinished`, `.refusedWhileCLIRecording`, `.refusedWhileDelivering` (and `.allowedWhenMarkerNamesAnotherFolder`); `MacMeetingMoveJobsTests.refusedWhileTranscribing` (GatedTransport holding a poll; folder unchanged; reservation released afterwards so a later move succeeds), `.refusedWhileSummarizing` (gated summary task), `.refusedWhenNewKeyIsBusy`; Mac `MoveWiringTests.refusedWhileImporting` (`setImportingForTesting(true)`: message is the beingImported text, folder unchanged); `MeetingMoveMenuTests.messagesAreExact` (every `MacMeetingMoveError` case's text) |
| Name collision reported, both left alone | `MacMeetingMoveTests.collisionLeavesBoth` (a folder, a file, an empty directory and a dangling link at the destination: `nameTaken`, both untouched), `.reservedNameToOther`; Mac `MoveWiringTests.collisionShowsMessage` |
| Partial multi-move reports which moved and which did not | `MacMeetingMoveTests.partialMoveReports` (three keys, the middle one collides: report moved 2, refused 1 with its title; `message` == "Moved 2 of 3 meetings to Business.\n\u{201C}<title>\u{201D}: <nameTaken message>"), `.alreadyThereCountsAsUnchanged`, `.singleRefusalMessageIsTheReason`, `.duplicateKeysHandledOnce` |
| Keyed state follows or is reset; a pending earmark job resumes rather than restarting | `MacMeetingMoveJobsTests.savedTranscriptionResumesAtNewKey` (Mac call meeting, `call` slot `waiting` with the current key; move root→business; a pass polls the saved job id, no `POST /v1/calls`, done under the new key), `.cliJobLeftToCliAfterMove` (CLI state without started_at stays untouched, no request), `.savedSummaryResumesAtNewKey` (summary `waiting` with started_at; pass under the new key polls, no POST), `.heldSummaryStatusFollows` (`waitingForEarmark(.unreachable)` logged for the new key, `.none` for the old); `MacTranscriberMoveTests.requestFollowsMove` (non-Mac meeting, `transcribe(id:)` with transport failing transiently, reserve both, rename, run a pass, `moved`, end: `isRequested(new)` true, old false), `.passDuringMoveKeepsRequest` (the pass in the middle is what would drop it), `.heldStatusFollows`, `.oldRowGoesNotNeeded`; `PhoneSummarizerReservationTests.reserveFailsWhileTaskRuns`, `.summarizeIgnoresReserved`, `.passSkipsReserved`, `.endLetsPassResume`, `.movedCarriesStatus`; Mac `MoveWiringTests.moveOneMeetingToBusiness` (detail reloads under the new key with transcript and notes, `detailPlaybackFileNamesForTesting` the audio) |
| The selection follows the moved meeting | `MeetingMoveMenuTests.followingSelectionMapsMovedKeys`; Mac `MoveWiringTests.moveOneMeetingToBusiness` (selection == "business/<name>"), `.moveSeveralToPersonalAndBack` (selectedKeys mapped each time) |
| Sidebar counts and lists update | Mac `MoveWiringTests.moveOneMeetingToBusiness` (sidebar counts before `[1,0,0,1]` for all/business/personal/other → after `[1,1,0]` with Other hidden; rows of Business contain it) |
| Crash-safe: one of the two places, never both or neither | `MacMeetingMoveTests.renameIsTheOnlyMove` (a `RenameScript` records exactly one call with source and target paths, and no other entries appear), `.otherVolumeRefused` (EXDEV: folder unchanged, `otherVolume`), `.recordWriteFailureRollsBack` (see the note below), `.rollBackFailureReportsWarning`, `.stateBetweenRenameAndWrite` (a `writeRecord` seam that, when called, records whether the folder exists at the target and not at the source, then throws, with a `renameItem` that refuses the roll-back: at that moment and afterwards the folder is only at the target) |
| iPhone out of scope | No iPhone change; `make check-apple` builds it unchanged |
| App test code does not import EarshotCore | `MoveWiringTests` imports `Foundation`, `Testing`, `@testable import EarshotMac` only; `make check`'s parse check |
| LIVE-CHECKLIST Step 24k | The section below |
| `make check`, `make check-apple`, CI | §7 |

Note on the record-write failure test: `MeetingFolder.writeRecord` has no
seam. Add an internal-for-tests parameter to the mover instead:
`writeRecord: @Sendable (MeetingFolder, MeetingRecord) throws -> Void =
{ try $0.writeRecord($1) }` as a second seam on `MacMeetingMover.init`
(public, defaulted). `.recordWriteFailureRollsBack` passes one that throws:
folder back at the source, meeting.json unchanged, `couldNotMove`, the
reservations released. `.rollBackFailureReportsWarning` also fails the
second `renameItem`: `recordUpdated == false`, the report's warning line.

Criteria added by this plan:

| Criterion | Tests |
|---|---|
| A meeting named `business`/`personal` cannot become a context folder | `MacMeetingMoveTests.reservedNameToOther` |
| Reservations are always released | every refusal test after step 3 ends with a successful `reserveForDeletion`/`reserve` + `end` on both keys |
| An existing-only check reads the disk without writing | `MacMeetingMoveTests.refusalWritesNothing` (`refusal(key:to:)` for each case leaves the tree's listing unchanged) |
| A delete and a move of the same meeting cannot run at once in the app | By reading (busy keys in `MacLibraryModel`; the app model has no gate seam), backed by the core's safe outcome: `MacMeetingMoveTests.sourceGoneIsNotFound` (a `renameItem` that removes the source first, as a concurrent delete would, then renames: `notFound`, nothing created at the target) |
| Old CLI still lists the moved meeting | By reasoning (finding 5) and LIVE-CHECKLIST M6 |

## 7. Verification

In the sandbox:

```
make check
cd apps/EarshotCore && swift build -Xswiftc -warnings-as-errors 2>&1 | tail -3
cd apps/EarshotCore && swift test --filter 'MacMeetingMove|MeetingMoveMenu|MeetingRecordSetContext|MacTranscriberMove|PhoneSummarizerReservation|MacTranscriberReservation|MacMeetingDelete'
grep -rn "moveItem" apps/EarshotCore/Sources/EarshotCore/MacMeetingMove.swift   # expect nothing
grep -rn "import EarshotCore" apps/macOS/Tests/MoveWiringTests.swift            # expect nothing
git diff --stat -- bin python tests etc install.sh .github                     # expect nothing
```

CI's macOS job (`make check-apple`) proves both apps compile and runs
`MoveWiringTests` and the updated `MeetingMoreMenuTests`.

On a device (operator, a TestFlight Mac build after 24k), the new
LIVE-CHECKLIST section "Step 24k: Move a meeting to another context":

- **M1.** Select a meeting under Other. "…" → Move to. → Business, Personal,
  Other; Other is greyed. Choose Business. → The row leaves Other, the
  detail stays on it with "Business" in its date line, Business's count is
  one higher, Other's one lower (gone at 0). Finder: the folder is in
  `business/`; `meeting.json` has `"context": "business"` after `files`.
- **M2.** Command-click three meetings, right-click one of them → Move to →
  Personal. → All three move; the detail said "3 meetings selected." and the
  three stay selected. Right-click an unselected row → the menu is that
  row's own (Summarize, Rename…, Move to, …).
- **M3.** Move those three back to Other. → They return to the meetings
  folder itself; `meeting.json` has no `context`.
- **M4.** Start a transcription (Pending → Transcribe), and while it shows
  Uploading or Transcribing, Move to Business. → "This meeting is being
  transcribed. …"; nothing moved. Same while a Summarize runs ("…being
  summarized…").
- **M5.** In Finder make an empty folder `business/<the meeting's folder
  name>`, then move the meeting to Business. → "A folder with the same name
  is already there. …"; both folders are as they were. Remove the empty folder.
- **M6.** The moved meeting plays (both channels of a call), the transcript
  and notes show, a click on a timestamp seeks. In Terminal: `earshot list`
  → the meeting is listed under its new folder.
- **M7.** Play a meeting, then move it. → Playback stops; the detail shows
  it again, ready to play from 0.

## 8. Deviations

1. **DESIGN changes** (done by this plan): 4.2's `context` is no longer
   "written only by the iPhone"; 4.12's Toolbar bullet lists Move to and
   notes the row menu's addition; new section 4.15 pins the move.
2. **"Never disagree"** is weakened to: never after a completed move; a
   failed write rolls the rename back; a crash between rename and write, or
   a failed roll-back, leaves a stale `context` and the folder decides
   (DESIGN 4.2, 4.6). Reported as a warning line in the latter case.
3. **CLI runs are not refused** (top of the plan, option A).
4. **An existing test is edited:** `MeetingMoreMenuTests.itemsAndOrder`
   gets "Move to" after "Rename…". The brief names the More menu built from
   `MeetingMoreAction` for this purpose, which implies it.
5. **The row context menu's structure changes** from a per-row
   `.contextMenu` to `contextMenu(forSelectionType:)` on the `List`, needed
   for multi-selection. Its single-row items and order are unchanged apart
   from Move to.
6. **App-level busy keys** make delete, Delete Recording and rename refuse
   (with "This meeting is being changed…") while a move holds the same
   meeting. New behaviour only during a move.
7. **Collision** checks only the destination, not all three locations as the
   import does; the brief's wording ("at the destination") is followed.

## 9. Out of scope

- Moving on the iPhone (one folder; context chosen at record, step 24f).
- Changing the `context` field of meetings that are not moved (no bulk
  reconcile of old CLI meetings).
- Move from the Pending list's own rows, drag and drop between sidebar
  sections, and undo.
- Making `reserveForDeletion` a counted or exclusive reservation.
- Any CLI change.

## Operator answers (2026-12-03)

The operator accepted both points raised at planning:

1. **A command-line job on the same meeting cannot be refused.** The app cannot
   see an `earshot transcribe` or `summarize` run in a terminal. A move during
   one makes that command's next write fail and stop; nothing is lost and a
   rerun on the new path finishes the job. Accepted as documented; no
   job-file check blocks the move. This ends with step 25.
2. **`meeting.json`'s `context` can briefly disagree with the folder** if the
   Mac crashes between the folder rename and the `context` write. On the Mac
   the folder decides the context, so nothing shown is wrong, and the next
   move rewrites the field. Accepted.

## Orchestrator additions

Approved by the coordinator after verifier round 1 (2026-12-03):

- A reservation-release test for every failure after the reservations are
  taken (`MacMeetingMoveJobsTests.failuresAfterReservingEndEveryReservation`,
  checked by mutation of the `endAll` call in the mover's catch).
- `apps/LIVE-CHECKLIST.md`: step 24i item L7 now mentions Move to in the "…"
  and row menus; iPhone G4 item 16 and the Mac G5 token line now allow token
  AutoFill (decline or choose Not Now for any save prompt), as step 24h intends.
- The em-dash in section 4.4 above is replaced with plain punctuation.

Approved after verifier round 2 (2026-12-03):

- D. `MeetingMoreMenu`'s doc comment no longer says every item is enabled:
  the Move to submenu disables the choices a meeting is already in.
- E. `MacMeetingMoveJobsTests.requestedTranscriptionContinuesAtNewKeyAfterMove`:
  a Transcribe requested with no earmark configured, a move through
  `MacMeetingMover`, then a pass uploads and writes the transcript at the new
  key. It goes red when the mover's `transcriber.moved` call is removed.

CI failure after commit a1fc69b (2026-12-03):

- `MoveWiringTests.moveOneMeetingToBusiness` asserted that the detail
  transcript contains "REMOTE-1: hello there". Cause: the test fixture, not
  the app. The fixture's `transcript.json` had one speaker, and a
  one-speaker transcript page is rendered without speaker labels
  ("[00:00:01] hello there"; checked with `MacMeetingDetail.load` on Linux).
  `LibraryWiringTests` passes with the same assertion because its fixture has
  two speakers. The detail did reload at the new key (the earlier
  `detail?.key` assertion passed). Fix: the fixture gets a second speaker
  ("YOU"); the assertion is unchanged.
