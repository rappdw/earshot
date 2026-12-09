# Step 24s: Move a context's earlier meetings

The step can be built as briefed. It needs no operator decision and changes
nothing in `apps/DESIGN.md` section 2. Two small additions to the brief are
listed under Deviations: a run that finds an import writing partway through
stops between meetings, and the Folders buttons are disabled while a move
runs.

## 1. Outcome

On the Mac, Settings' Folders section shows "N meetings in earlier folders"
and a **Move Meetings Here…** button under a context's folder row while any
reachable earlier folder of that context holds meetings. After the user
chooses a new folder for a context whose earlier folders hold meetings, a
sheet offers to move them, with **Move** and **Not Now**. The button opens
the same sheet. **Move** runs off the main actor. Each meeting goes through
step 24k's `MacMeetingMover.move(key:to:)`, so each is one `rename(2)` with
24k's refusals in 24k's order. Settings shows "Moving 12 of 340 meetings…"
while it runs. When it ends, a sheet shows "Moved M of N meetings to <folder
name>." with one line per meeting not moved. A folder on another volume gets
one line that sends the user to Finder. You can run it again, and it then
takes only what is left.

EarshotCore decides all of this: the counts, the plan, the run, the volume
rule, the stop rule, the report and every text. The app layer has three
parts. The library model runs the plan with its transcriber, summarizer and
busy keys. The Settings model holds counts, the sheet and progress. The
views show them.

## 2. Findings

What I checked, and how:

- **What 24r and 24r2 built** (read in the code, not the plans):
  - `MeetingsLayout.earlierLocations(of:)` returns the reachable earlier
    folders of a context. The standard folder comes first when the current
    folder is a chosen one, then the chosen earlier folders in stored order.
    Each is a `LibraryLocation` whose `locationKey` is `business` or
    `business@<id>`.
  - `MeetingLibrary(locations:timeZone:).scan()` fills
    `LibraryScan.listedCounts[location.id]` for each folder it listed.
  - `MacMeetingMover(layout:…)` exposes `destinationRefusal(_:)`,
    `refusal(key:to:)` and `move(key:to:)` (throws `MacMeetingMoveError`).
    It does not rewrite `meeting.json` when `setContext` leaves it equal
    (`changed != original`). It moves the transcriber's and summarizer's
    in-memory state (`moved(from:to:)`). Its `title(for:)` is private.
  - `MacMeetingMoveReport.message` returns nil when nothing was refused. That
    does not fit this step, which always reports "Moved M of N…", so this step
    has its own report.
  - `MacLibraryModel.move(keys:to:)` (`apps/macOS/App/Library/MacLibraryModel.swift:874`)
    is the wiring pattern to copy. It refuses the whole move while
    `isImporting()`, refuses keys in `busyKeys`, runs the mover in
    `Task.detached`, makes the selection follow the moved keys unless
    `userSelectionChanges` moved, then does refresh, transcription pass,
    summary pass and search.
  - `dropEmptyEarlierFolders` already waits while `busyKeys` is non-empty, so
    an earlier folder emptied by the run is pruned by the first scan after it
    ends, not during it.
  - Settings: `SettingsViewModel` (Shared, one per app life from
    `AppModel.makeSettingsModel()`) and `ContextFoldersSection` (Shared,
    `#if os(macOS)`). `AppModel.onContextFoldersChanged` is set by
    `MacAppDelegate` to `library.contextFoldersChanged()`. Settings reaches
    the library only through closures like that one. This step adds one more.
  - `MacLibraryModel.onScan` is a single closure that `MacPendingModel`
    already holds. Settings must not take it over.
- **Volume test on Linux.** A probe compiled with `swiftc -swift-version 6`
  under `import Foundation` only. `stat(path, &info)` and `info.st_dev` are
  available, `/tmp` and `/` report different devices in this sandbox, and a
  missing path fails. Setting `errno = EXDEV` inside a closure and reading it
  back works, which is what the existing `RenameScript` does. So "same
  volume" can be decided in EarshotCore by comparing `st_dev`, and tests
  inject the answer through a seam. Tests must not rely on the sandbox's
  mounts.
- **Swift 6 closures across actors.** A probe compiled cleanly with
  `swiftc -swift-version 6` (Swift 6.0.x, Linux). It covers a `@MainActor`
  model whose method takes `progress: @escaping @MainActor (Int, Int) -> Void`,
  captures it inside the `@Sendable … async` closure passed to a `Sendable`
  core struct run in `Task.detached`, and calls it with `await progress(d, t)`.
  It also covers a `@MainActor` settings class holding an optional closure of
  type `@MainActor (Int, @escaping @MainActor (Int, Int) -> Void) async ->
  String?`. Only "no async operations in await" warnings came from the
  probe's `main`. The app wiring below uses exactly these shapes.
- **Default argument of a seam.** I did not probe passing an unapplied static
  method as a `@Sendable` default argument. Use the closure form
  `{ MacEarlierMeetingsMover.sameVolume($0, $1) }`. It is certain to compile.
- **The order of refusals** is already pinned and tested in 24k:
  `notFound`, `destinationUnavailable`, `alreadyThere`, `stillRecording`,
  `beingDelivered`, `reservedName`, `nameTaken`, then `beingTranscribed`,
  `beingSummarized`, then `otherVolume` from the rename. Calling
  `move(key:to:)` per meeting keeps that order without restating it.
- **Not checkable here** (no Xcode, no macOS):
  - SwiftUI sheet placement. Settings already has one `.sheet(item:)` on its
    `Form`. The new sheet is attached to the `Section("Folders")` view, a
    different view, which is the long-standing safe pattern. Its behaviour is
    a device check (S1).
  - Whether `rename(2)` between two APFS volumes of one container returns
    `EXDEV` and whether their `st_dev` differ. Both are documented POSIX and
    APFS behaviour, and the run handles either outcome: a missed `st_dev`
    difference is caught by the first `EXDEV`. Device check S5.
  - Responsiveness with several hundred meetings: device check S3.

Dead ends to avoid:

- Do not use `FileManager.moveItem` or copy anything. Only the mover renames.
- Do not use `MacMeetingMover.move(keys:to:)` for the bulk run. Its report
  hides "all moved", lists each `otherVolume` refusal per meeting, and
  cannot stop between meetings.
- Do not count from the library's last scan. That count depends on scan
  timing, and app tests must not. Settings counts with its own scan of the
  earlier folders only, off the main actor.
- Do not use `MacLibraryModel.onScan`. Pending owns it.

## 3. Files

EarshotCore (sandbox-verified):

| File | Purpose |
|---|---|
| `Sources/EarshotCore/MacEarlierMeetings.swift` (new) | `EarlierMeetings.counts`, `EarlierMeetingsFolder`, `EarlierMeetingsPlan`, `EarlierMeetingsStop`, `MacEarlierMeetingsMover`, `EarlierMeetingsReport`. |
| `Sources/EarshotCore/EarlierMeetingsText.swift` (new) | Every user-facing string of this step. |
| `Tests/EarshotCoreTests/MacEarlierMeetingsMoveTests.swift` (new) | The run, refusals, volumes, stops, rerun, job state, scale. |
| `Tests/EarshotCoreTests/EarlierMeetingsPlanTests.swift` (new) | Counts and plan. |
| `Tests/EarshotCoreTests/EarlierMeetingsTextTests.swift` (new) | Exact texts and the report message. |
| `Tests/EarshotCoreTests/Support/EarlierMeetingsFixtures.swift` (new) | Helpers over `MacTranscriberHarness` (section 6). |

Mac app (compiled first by CI's macOS job):

| File | Change |
|---|---|
| `apps/macOS/App/Library/MacLibraryModel.swift` | `isMovingEarlierMeetings`; `moveEarlierMeetings(of:progress:)`. |
| `apps/Shared/Sources/AppModel.swift` | macOS: `moveEarlierMeetings` closure; `makeSettingsModel()` passes it on. |
| `apps/macOS/App/MacAppDelegate.swift` | Sets `app.moveEarlierMeetings` to the library's. |
| `apps/Shared/Sources/SettingsViewModel.swift` | macOS: counts, the sheet, progress, the run; new fields on `ContextFolderLine`; new init parameter (defaulted). |
| `apps/Shared/Sources/ContextFoldersSection.swift` | The count line, the button, the progress line; buttons disabled while moving. |
| `apps/Shared/Sources/SettingsView.swift` | macOS: `.sheet(item: $model.earlierMoveSheet)` on `Section("Folders")`; the meetings folder's Change… disabled while moving. |
| `apps/Shared/Sources/EarlierMoveSheet.swift` (new, `#if os(macOS)`) | The sheet view: prompt (Move / Not Now) or result (scrolling text, OK). |
| `apps/macOS/App/Library/EarlierMoveDebugSupport.swift` (new, `#if DEBUG`) | Seams for app tests (Foundation types only). |
| `apps/macOS/Tests/EarlierMoveWiringTests.swift` (new) | App wiring tests (section 6). |

Docs: `apps/DESIGN.md` (4.5 and 4.15, text in section 5.9 below) and
`apps/LIVE-CHECKLIST.md` (new "Step 24s" section after "Step 24w").

No change to `.github/workflows/`, `apps/ci/`, the entitlements, `bin/`,
`python/` or `tests/`. No existing test is edited.

## 4. Interfaces

### 4.1 EarshotCore: `MacEarlierMeetings.swift`

```swift
public enum EarlierMeetings {
    /// One scan of every context's reachable earlier folders
    /// (layout.earlierLocations(of:) for each MeetingContext.allCases, in that
    /// order) with MeetingLibrary(locations:timeZone:). Per context, the sum of
    /// scan.listedCounts over its earlier locations; every context is present
    /// (0 when none). Throws only CancellationError (from the scan).
    public static func counts(layout: MeetingsLayout, timeZone: TimeZone,
                              isCancelled: () -> Bool = { Task.isCancelled }) throws -> [MeetingContext: Int]
}

public struct EarlierMeetingsFolder: Sendable, Equatable {
    public let location: LibraryLocation
    /// MeetingsFolderLocation.displayPath(location.url, home:). Shown, never logged.
    public let displayPath: String
    /// Keys (MacMeetingsLocation.key(for: entry)) of the meetings the scan found
    /// in this folder, by folder name ascending (Unicode scalar order).
    public let keys: [String]
    public init(location: LibraryLocation, displayPath: String, keys: [String])
}

public struct EarlierMeetingsPlan: Sendable, Equatable {
    public let context: MeetingContext
    /// The last path component of the context's current folder
    /// (layout.target(for: .context(context)) when .folder). When the current
    /// folder is chosen and unreachable: the last path component of its
    /// displayPath. Shown verbatim, never logged.
    public let destinationName: String
    /// In layout.earlierLocations(of:) order; folders with no meetings are left out.
    public let folders: [EarlierMeetingsFolder]
    /// key -> entry.title (already stripped by the scan; non-empty), else the folder name.
    public let titles: [String: String]

    public init(context: MeetingContext, destinationName: String,
                folders: [EarlierMeetingsFolder], titles: [String: String])

    public var keys: [String] { folders.flatMap(\.keys) }
    public var total: Int { keys.count }

    /// Scans only layout.earlierLocations(of: context). Throws only CancellationError.
    public static func make(layout: MeetingsLayout, context: MeetingContext, timeZone: TimeZone,
                            home: URL, isCancelled: () -> Bool = { Task.isCancelled }) throws -> EarlierMeetingsPlan
}

public enum EarlierMeetingsStop: Sendable, Equatable {
    /// An import began writing during the run.
    case importing
    /// The running task was cancelled.
    case cancelled
}

/// Moves a context's earlier meetings into its current folder, one at a time,
/// with step 24k's mover. Never copies, never deletes, never removes a folder.
public struct MacEarlierMeetingsMover: Sendable {
    /// `mover` and `layout` must be built from the same layout snapshot.
    /// `sameVolume(folder, destination)` is the seam for the volume rule.
    public init(mover: MacMeetingMover, layout: MeetingsLayout,
                sameVolume: @escaping @Sendable (URL, URL) -> Bool = { MacEarlierMeetingsMover.sameVolume($0, $1) })

    /// Runs `plan`. Never throws. `isImporting` is asked before the first
    /// meeting and before each later one. `progress(done, total)` is called
    /// after each meeting tried, and once per skipped other-volume folder.
    public func run(_ plan: EarlierMeetingsPlan,
                    isImporting: @escaping @Sendable () async -> Bool = { false },
                    progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }) async -> EarlierMeetingsReport

    /// stat(2) st_dev of `folder` and of `destination` (its parent when
    /// `destination` does not exist) compared. True when either cannot be read,
    /// so the rename decides.
    public static func sameVolume(_ folder: URL, _ destination: URL) -> Bool
}

public struct EarlierMeetingsReport: Sendable, Equatable {
    public let context: MeetingContext
    public let destinationName: String
    /// N: every meeting in the plan, other-volume folders' meetings included.
    public let total: Int
    public let moved: [MacMeetingMoved]
    /// Keys the mover found alreadyThere (counted as moved; possible only if
    /// the layout changed under the plan).
    public let unchanged: [String]
    /// In run order. Never .otherVolume (folder lines instead) or .alreadyThere.
    public let refused: [MacMeetingMoveRefusal]
    /// Display paths of the earlier folders found on another volume, in plan order.
    public let otherVolumeFolders: [String]
    /// Set when the run stopped between meetings.
    public let stop: EarlierMeetingsStop?
    /// Set when nothing was tried: .destinationUnavailable or .beingImported.
    public let refusedWhole: MacMeetingMoveError?
    /// Old key -> title, for the moved meetings (for the stale-record line).
    public let movedTitles: [String: String]

    public init(…all of the above, with defaults [] / nil…)

    /// M: moved.count + unchanged.count.
    public var movedCount: Int
    /// Always a text (section 5.6).
    public var message: String
    /// `keys` with each moved oldKey replaced by its newKey (as 24k's report).
    public func followingSelection(_ keys: Set<String>) -> Set<String>
}
```

### 4.2 EarshotCore: `EarlierMeetingsText.swift`

```swift
public enum EarlierMeetingsText {
    /// "1 meeting in earlier folders" / "12 meetings in earlier folders"
    public static func countLine(_ count: Int) -> String
    /// "Move Meetings Here…" (U+2026)
    public static let buttonTitle: String
    /// "Move 12 existing Business meetings to Work?" / "Move 1 existing Business meeting to Work?"
    public static func promptTitle(count: Int, context: MeetingContext, destinationName: String) -> String
    /// "They are in folders Business used before. Each meeting folder is moved
    ///  into Work. Meetings not moved stay in the library where they are."
    public static func promptMessage(context: MeetingContext, destinationName: String) -> String
    /// "Move", "Not Now", "OK"
    public static let moveButton: String
    public static let notNowButton: String
    public static let okButton: String
    /// "Moving 12 of 340 meetings…"
    public static func progress(done: Int, total: Int) -> String
    /// "There are no meetings in earlier Business folders to move."
    public static func nothingToMove(_ context: MeetingContext) -> String
    /// "Earlier Business folder ~/Old is on another disk, so earshot cannot move
    ///  its meetings. Move them in Finder."
    public static func otherVolumeLine(context: MeetingContext, displayPath: String) -> String
    /// "earshot started importing a meeting, so the rest were not moved. Choose
    ///  Move Meetings Here… again when the import is finished."
    public static let stoppedForImport: String
    /// "The rest were not moved."
    public static let stoppedCancelled: String
    /// "earshot could not read the earlier folders. Nothing was changed."
    public static let couldNotRead: String
}
```

The exact strings are the ones in the comments. Each uses U+2026 for "…"
and U+201C/U+201D for the quotes around titles, as 24k does.

### 4.3 App: library model (`MacLibraryModel`, macOS)

```swift
/// True while moveEarlierMeetings runs. One run at a time, app-wide.
@ObservationIgnored private(set) var isMovingEarlierMeetings = false

/// Moves every meeting from the reachable earlier folders of `context` into
/// its current folder. Returns the text Settings shows. Never throws.
func moveEarlierMeetings(of context: MeetingContext,
                         progress: @escaping @MainActor (Int, Int) -> Void) async -> String
```

### 4.4 App: AppModel and the delegate (macOS)

```swift
// AppModel, #if os(macOS)
@ObservationIgnored var moveEarlierMeetings:
    (@MainActor (MeetingContext, @escaping @MainActor (Int, Int) -> Void) async -> String)?

// makeSettingsModel(), macOS branch: also passes
moveEarlierMeetings: { [weak self] context, progress in
    await self?.moveEarlierMeetings?(context, progress)
}

// MacAppDelegate.init, after the existing onContextFoldersChanged wiring:
app.moveEarlierMeetings = { [weak library] context, progress in
    await library?.moveEarlierMeetings(of: context, progress: progress)
        ?? MacMeetingMoveError.notFound.message
}
```

### 4.5 App: Settings model (`SettingsViewModel`, macOS parts under `#if os(macOS)`)

```swift
struct ContextFolderLine: Identifiable, Equatable {
    let id: String; let title: String; let path: String; let isMissing: Bool
    /// Meetings in this context's reachable earlier folders, at the last count.
    let earlierCount: Int
    /// EarlierMeetingsText.countLine(earlierCount); nil when 0.
    let earlierText: String?
}

/// The sheet of the Folders section.
enum EarlierMoveSheet: Identifiable, Equatable {
    case prompt(contextName: String, title: String, message: String)
    case result(String)
    var id: String   // "prompt-<contextName>" / "result"
}

// init gains, last and defaulted (macOS only):
moveEarlierMeetings: (@MainActor (MeetingContext, @escaping @MainActor (Int, Int) -> Void) async -> String?)? = nil

var earlierMoveSheet: EarlierMoveSheet?            // settable: the view binds it
private(set) var earlierMoveProgressText: String?  // "Moving 3 of 40 meetings…"
private(set) var movingContextName: String?
var isMovingEarlierMeetings: Bool { movingContextName != nil }
/// True when a move closure is wired; the button is shown only then.
var canMoveEarlierMeetings: Bool

func refreshEarlierCounts() async
func offerEarlierMove(_ contextName: String)   // the button
func confirmEarlierMove()                      // the sheet's Move
func dismissEarlierMoveSheet()                 // Not Now and OK
```

Private state: `earlierCounts: [MeetingContext: Int]`,
`countGeneration: Int`, and `earlierTask: Task<Void, Never>?`, the last task
started by apply, offer, confirm or remove (the seams await it).

### 4.6 DEBUG seams (Foundation types only; the app tests do not import EarshotCore)

In `apps/macOS/App/Library/EarlierMoveDebugSupport.swift`:

```swift
extension MacLibraryModel {
    /// A Settings model over `services` wired to this library: the move closure
    /// and onContextFoldersChanged -> contextFoldersChanged().
    func settingsModelForTesting(services: AppServices) -> SettingsViewModel
    /// Runs the move for "business"/"personal", then waits for the rescan and detail reload.
    func moveEarlierAndWaitForTesting(_ contextName: String) async -> String
}

extension SettingsViewModel {
    func applyContextFolderAndWaitForTesting(_ url: URL, contextName: String) async
    func refreshEarlierCountsForTesting() async
    func offerEarlierMoveAndWaitForTesting(_ contextName: String) async
    /// confirmEarlierMove(), then waits for earlierTask.
    func confirmEarlierMoveAndWaitForTesting() async
    func earlierCountForTesting(_ contextName: String) -> Int
    func earlierTextForTesting(_ contextName: String) -> String?
    /// The prompt's title, nil when no prompt is shown.
    var earlierPromptTitleForTesting: String? { get }
    var earlierPromptMessageForTesting: String? { get }
    /// The result text, nil when no result is shown.
    var earlierResultForTesting: String? { get }
    /// Every progress text shown during runs, in order (DEBUG only; appended by the progress closure).
    var earlierProgressLogForTesting: [String] { get }
}
```

`earlierProgressLogForTesting` is backed by a `#if DEBUG` stored array in
`SettingsViewModel`. A stored property cannot be added in an extension, so the
array is declared in the class under `#if DEBUG`.

No file format, preference key or setting is added.

## 5. Behaviour and edge cases

### 5.1 What counts and what moves

- Only meetings in `layout.earlierLocations(of: context)`: the standard
  folder when the current folder is chosen, and every reachable chosen
  earlier folder. The current folder, the other context's folders and the
  top level of the meetings folder are never read for this.
- "A meeting" is the scan's rule (`MeetingLibrary.meetingMarkerFiles`).
  Hidden names and folders that are not meetings are not counted and not
  moved.
- An unreachable earlier folder is neither counted nor moved, and gives no
  line. Settings already shows its "cannot be found" line with Remove.
- N in the prompt, on the count line and in "Moved M of N" includes the
  meetings in an other-volume folder. They are meetings that still need
  moving, and the folder line says why they were not moved.
- Order: folders in `earlierLocations(of:)` order. Within a folder, folder
  name ascending, which is oldest first for dated names.

### 5.2 The run (`MacEarlierMeetingsMover.run`)

1. `mover.destinationRefusal(.context(plan.context))` is non-nil: report
   `refusedWhole = .destinationUnavailable`. Nothing is tried.
2. `await isImporting()` is true: `refusedWhole = .beingImported`. Nothing
   is tried.
3. `plan.total == 0`: report with total 0. The message is `nothingToMove`.
4. The destination URL is `layout.target(for:)`'s `.folder` URL. For each
   folder in the plan:
   - If `!sameVolume(folder.location.url, destinationURL)`, append its
     `displayPath` to `otherVolumeFolders`, add `keys.count` to `done`, call
     `progress` once, and go to the next folder. No rename is tried.
   - For each key: check first (except before the very first meeting, which
     step 2 covered). `Task.isCancelled` stops with `.cancelled`.
     `await isImporting()` stops with `.importing`. Then
     `try await mover.move(key:to: .context(plan.context))`:
     - Success: append to `moved` and record its title in `movedTitles`.
     - `.alreadyThere`: append to `unchanged`.
     - `.otherVolume`: the folder is another volume after all (the first
       rename found `EXDEV`). Append the folder's `displayPath` to
       `otherVolumeFolders`. Count its remaining keys, this one included, as
       done. Leave the folder. There is no per-meeting line.
     - Any other `MacMeetingMoveError`: append a `MacMeetingMoveRefusal`
       with `plan.titles[key]` (else the key).
     - A non-`MacMeetingMoveError` error: `.couldNotMove`, as 24k does.
     - Then `progress(done, total)`.
   - On a stop, break out of both loops. Untried meetings stay where they
     are. They are not in `refused`, and the stop line covers them.
5. The report carries `total = plan.total`.

`sameVolume` default: `stat` each path. For the destination, use its parent
when the destination itself does not exist; a standard current folder can be
missing until the mover makes it. Compare `st_dev`. Either `stat` failing
gives true.

### 5.3 Atomicity, interruption and running again

- Each meeting is one `rename(2)` inside the mover. A quit or crash at any
  point leaves every meeting folder in exactly one of its two places. A
  crash between the rename and the `meeting.json` write can leave a stale
  `context` only when the meeting's record named another context. The
  folder decides on the Mac (4.6), and a later move writes it, as 24k says.
- The app does not delay quit for a running move (`applicationShouldTerminate`
  is unchanged). A move cut short by quit is safe for the reason above. The
  reservations and busy keys it held are in memory and end with the process.
- Running again: the plan is made fresh from disk each run, so only meetings
  still in earlier folders are taken. Refused meetings stay, and a later run
  tries them again.
- An emptied earlier folder is left on disk. `rmdir` is never called. A
  chosen earlier folder is then dropped from the list by 24r2's prune on the
  first scan after the run, because the run's keys leave `busyKeys` before
  that scan is started. The standard folder is never dropped.

### 5.4 The library model (`moveEarlierMeetings(of:progress:)`)

In this order, all on the main actor except the detached work:

1. `isMovingEarlierMeetings` is true: return
   `MacMeetingMoveError.beingChanged.message`.
2. `isImporting()`: return `MacMeetingMoveError.beingImported.message`.
3. `guard let layout = scanLayoutProvider()`. This re-resolves the context
   folders, so a drive plugged in since the last scan counts. If it is nil,
   return `MacMeetingMoveError.notFound.message`.
4. Set `isMovingEarlierMeetings = true`.
5. Build the plan in `Task.detached` with `EarlierMeetingsPlan.make(layout:,
   context:, timeZone:, home: MeetingsFolderAccess.realHomeDirectory())`.
   Compute `home` on the main actor first. If the scan throws, return
   `EarlierMeetingsText.couldNotRead`, with the flag cleared.
6. Some `plan.keys` are already in `busyKeys` (a rename, delete or Move to
   of this window is changing one): clear the flag and return
   `beingChanged.message`. Then `busyKeys.formUnion(plan.keys)`, and take
   `before = selectedKeys` and `mark = userSelectionChanges`.
7. Build `MacMeetingMover(layout: layout, …)` exactly as `move(keys:to:)`
   does, with the same layout, then `MacEarlierMeetingsMover(mover:layout:)`.
   Run it in `Task.detached`. Pass `isImporting` as a capture of the current
   `@MainActor` closure value (`let importing = isImporting`, then
   `{ await importing() }`). Pass `progress` as
   `{ done, total in await progress(done, total) }`.
8. Log one line, counts only:
   `"earlier meetings moved \(report.movedCount) of \(report.total), refused \(report.refused.count), other disk \(report.otherVolumeFolders.count)"`.
   No title, key, path or folder name.
9. If `userSelectionChanges == mark`, call
   `setSelection(many: report.followingSelection(before))`.
10. `busyKeys.subtract(plan.keys)` and `isMovingEarlierMeetings = false`.
    Only then run `refresh()`, `transcription.runPass()` and
    `runSummaryPass()`, and `if isSearching { await search() }`.
11. Return `report.message`.

`move(keys:to:)` (the 24k path) also returns `beingChanged.message` when
`isMovingEarlierMeetings` is true. This is one added guard at its top, after
the `isImporting()` check. It is needed because a Move to of a meeting the
plan has not reached yet is refused by `busyKeys` anyway, but a Move to into
the same current folder could race the bulk run's name check. One mover at a
time keeps 4.15's order. Delete, rename and Delete Recording are already
refused by `busyKeys` for the plan's meetings.

The watcher keeps rescanning during a run. A meeting's row can briefly
disappear and reappear under its new key, and an open meeting can show the
gone notice until step 9 puts the selection back. That is the same as a
24k multi-move, and is not hidden.

### 5.5 Settings

- **Counts.** `refreshEarlierCounts()` takes `services.contextLayout()`,
  runs `EarlierMeetings.counts` in `Task.detached`, then on the main actor
  stores them if this is still the newest request (`countGeneration`) and
  calls `refreshStored()`. A failed or cancelled count keeps the old values.
  It runs at the end of `load()`, after a choose (5.5.1), after Remove (in
  `earlierTask`), when the button is pressed, and after a run.
- **The line.** In `ContextFoldersSection`, under each context's row, when
  `line.earlierCount > 0` and `model.canMoveEarlierMeetings`: an `HStack`
  with `Text(verbatim: line.earlierText)` and a
  `Button(EarlierMeetingsText.buttonTitle)` that calls
  `model.offerEarlierMove(line.id)`. While `model.movingContextName ==
  line.id`, it shows a small `ProgressView()` and
  `Text(verbatim: model.earlierMoveProgressText ?? "")` in place of the
  button.
- **Disabled while moving.** While `isMovingEarlierMeetings`, these buttons
  are disabled, so the layout cannot change under a run: every Choose…,
  every Remove, every Move Meetings Here…, and the meetings folder's
  Change… in `SettingsView`.
- **5.5.1 After a choose.** In `applyContextFolder`, on `.changed` (new,
  reselect or standard), after `onContextFoldersChanged?()`, set
  `earlierTask = Task { await self.prepareEarlierMove(context) }`.
  `prepareEarlierMove` recounts. If the context's count is above 0, and no
  run is going, and a move closure is wired, it sets
  `earlierMoveSheet = .prompt(contextName:title:message:)`. The title and
  message come from `EarlierMeetingsText` with the fresh count and the
  destination name: the last component of the current folder's URL from
  `services.layout()`, or of its display path when unreachable. `.refused`
  and `.unchanged` offer nothing.
- **The button** calls `prepareEarlierMove` the same way: a fresh count, so
  the sheet's N is never stale. With a fresh count of 0 the line goes and no
  sheet opens.
- **Move.** `confirmEarlierMove()` reads the context from the `.prompt`.
  It sets `earlierMoveSheet = nil` and `movingContextName = name`, and sets
  `earlierMoveProgressText` to `progress(done: 0, total: count)`. Then
  `earlierTask = Task { … }`, which calls the closure. The progress closure
  sets `earlierMoveProgressText` and, in DEBUG, appends it to the log. When
  the closure returns, it clears `movingContextName` and the progress text,
  sets `earlierMoveSheet = .result(text)`, and awaits
  `refreshEarlierCounts()`. If the closure is nil, the task does nothing.
- **Not Now and OK.** `dismissEarlierMoveSheet()` sets the sheet to nil.
  Nothing moves.
- **The sheet view** (`EarlierMoveSheet.swift`):
  - Prompt: `Text(verbatim: title).font(.headline)`,
    `Text(verbatim: message)`, then Not Now (`.cancelAction`) and Move
    (`.defaultAction`).
  - Result: `ScrollView { Text(verbatim: text).textSelection(.enabled) }`
    with a `maxHeight` of 320 and a width of 420, then OK (`.defaultAction`).
  - Every string that can hold a title or a folder name is `verbatim`.
- The model is app-lifetime. A result that arrives while the Settings window
  is closed is shown when it opens again.
- The iPhone is unchanged. Every addition is under `#if os(macOS)`, except
  that `ContextFolderLine` gains its two fields on both platforms. They stay
  0 and nil on the iPhone, where the lines are empty anyway.

### 5.6 The report's message (exact)

- `refusedWhole` set: its `message` alone.
- `total == 0`: `EarlierMeetingsText.nothingToMove(context)`.
- Otherwise, lines joined by `"\n"`:
  1. `"Moved \(movedCount) of \(total) meetings to \(destinationName)."`
     This form is used even for 1, as 24k's alert does.
  2. One line per refusal, in run order:
     `"\u{201C}\(title)\u{201D}: \(error.message)"`.
  3. One line per moved meeting whose record was not updated:
     `"\u{201C}\(title)\u{201D}: moved, but its meeting.json still names the old context."`
  4. One `otherVolumeLine` per folder in `otherVolumeFolders`.
  5. `stoppedForImport` or `stoppedCancelled` when `stop` is set.

The title is user text, kept verbatim. The display path is shown, never
logged.

### 5.7 Privacy

The core types log nothing. The app logs the one count line in 5.4 and
nothing else new. No title, key, folder name, display path or id appears in
a log. No new entitlement, no new dependency, nothing over the network.

### 5.8 What is unchanged

These keep their behaviour:

- 24k's single and multi move: one guard added (5.4).
- Import.
- The prune rule.
- The CLI, which sees only the meetings folder and its two subfolders, so it
  stops seeing meetings moved out of `business/` into a chosen folder. 4.15
  already says so.

### 5.9 DESIGN text the implementer adds

- **4.5, the "Pinned by step 24r" block:** a new bullet after "Earlier
  folders are dropped when empty". "**Moving earlier meetings** (step 24s):
  Settings shows, under a context's row, '<N> meetings in earlier folders'
  and Move Meetings Here… while its reachable earlier folders hold meetings.
  N is counted by a scan of those folders only. After a choice that changes
  a context's folder, and when the button is pressed, a sheet asks 'Move N
  existing <Context> meetings to <name>?' with Move and Not Now, and says that
  meetings not moved stay in the library where they are. While a move runs,
  the Folders section's buttons are disabled. See 4.15."
- **4.15, a new block "Pinned by step 24s (moving a context's earlier
  meetings)":**
  - the scope: reachable earlier folders only, counted by the scan's rule;
  - the order: folders in layout order, names ascending;
  - each meeting through the mover, so 24k's refusals in 24k's order;
  - the whole refusals: destination unreachable, an import writing, another
    run, or a busy meeting;
  - the volume rule: `st_dev` first, `EXDEV` as backstop, one line per
    folder;
  - the stop between meetings for an import or a cancel;
  - the exact message form of 5.6;
  - "nothing copied, deleted or removed; an emptied folder stays; a chosen
    one is then dropped from the list (4.5)";
  - quit is not delayed, and why that is safe;
  - one run at a time, and Move to refused meanwhile;
  - the one log line.

## 6. Tests

Fakes and helpers:

- **EarshotCore:** `MacTranscriberHarness` with `ContextLayoutFixtures`
  (`chosenFolder`, `chosen`, `layout`, `namedCall`, `macSummarizer(log:layout:)`)
  and `RenameScript` (existing).
- **New `Support/EarlierMeetingsFixtures.swift`:**
  - `func earlierRig(_ h:, layout:, script:, writeRecord:, sameVolume:) -> (MacEarlierMeetingsMover, MacTranscriber, PhoneSummarizer)`.
    It builds the mover the way `MacMeetingMoveLayoutTests.mover` does.
  - `final class ImportingSwitch: @unchecked Sendable`, a lock-guarded Bool
    with an `after(n)` mode that turns true after n asks.
  - `final class ProgressRecorder: @unchecked Sendable`, which records
    `(done, total)`.
  - `func lightMeeting(_ name:, in:)`, a folder with only a `meeting.json`,
    for the scale test.
- **App:** `MacLibraryModel.forTesting` (existing) with
  `ContextFolderAccess.forTesting()` (plain-path bookmarks, ids `000000000001`…),
  `AppServices.testing(…)` and `useFolderForTesting`, as
  `ContextFolderWiringTests` does, plus the 4.6 seams. There are no new
  fakes. No sleeps: every wait is a seam awaiting a stored task.

### Acceptance criteria → tests

| Criterion (brief) | Tests |
|---|---|
| After a new folder is chosen and earlier folders hold meetings, a sheet asks to move the N meetings, with Move and Not Now, saying meetings not moved stay | App: `EarlierMoveWiringTests.choosingANewFolderOffersTheMove` (prompt title "Move 2 existing Business meetings to WorkMeetings?", message contains "Meetings not moved stay in the library where they are."); `notNowMovesNothing`; `choosingWithNoEarlierMeetingsOffersNothing`; `refusedChoiceOffersNothing`. Core: `EarlierMeetingsTextTests.promptTexts`. |
| "Move Meetings Here…" with the count beside the context while an earlier folder holds meetings; takes from every reachable earlier folder; not shown when nothing to move | Core: `EarlierMeetingsPlanTests.countsMeetingsInReachableEarlierFoldersPerContext`, `countsAreZeroOnTheStandardLayout`, `unreachableEarlierFolderIsNotCounted`, `planTakesEveryReachableEarlierFolder`. App: `settingsShowsTheCountBesideTheContext`, `noCountLineWhenNothingToMove`, `buttonRecountsBeforeTheSheet` (a meeting removed on disk before pressing gives N−1 in the title; 0 gives no sheet). |
| Each meeting via 24k's mover: one rename, same refusals in the same order, job state follows; `meeting.json` not rewritten when its context is right; nothing copied or deleted | Core: `MacEarlierMeetingsMoveTests.eachMeetingIsOneRename` (RenameScript calls == N, from/to paths); `nothingIsCopiedOrDeleted` (the set of files and their bytes under the earlier and current folders, before and after, differ only by parent); `recordIsNotRewrittenWhenContextIsRight` (writeRecord seam called 0 times; `meeting.json` bytes identical); `recordNamingAnotherContextIsRewritten` (called once; context business); `refusalsFollowTheMoversOrder` (a meeting that is both unfinished and nameTaken gives stillRecording; one only nameTaken gives nameTaken; one with a held summarizer reservation gives beingSummarized; one with a held transcriber reservation gives beingTranscribed); `jobStateFollowsTheMeeting` (a saved call job's state is read under the new folder; the old path is gone). |
| One at a time, window responsive; one message "Moved M of N meetings to <folder name>." with a line per meeting not moved (title verbatim, reason) | Core: `progressIsReportedAfterEachMeeting` ((1,N)…(N,N), in order); `messageListsEachRefusedMeeting` (exact text, a title with quotes and an emoji kept verbatim); `EarlierMeetingsTextTests.reportMessageForms` (all moved, some refused, stale record, nothing to move, refused whole). App: `moveRunsAndShowsTheResult` (files in the chosen folder, result "Moved 2 of 2 meetings to WorkMeetings.", count line gone, rows under new keys); `progressShowsEachMeeting` (progress log "Moving 1 of 2 meetings…", "Moving 2 of 2 meetings…"); `refusedMeetingIsListedAndStays`. Responsiveness: by reading (detached tasks, 5.4) and device check S3. |
| An earlier folder on another volume gives one line for the folder, not one per meeting | Core: `otherVolumeFolderGivesOneLineAndNoRename` (sameVolume false for one folder: no rename from it, one line, N counts it, M does not); `exdevOnTheFirstMeetingMarksTheFolder` (sameVolume true, `RenameScript([.fail(EXDEV)])`: one rename tried from that folder, its other meetings untried, one folder line, no otherVolume refusal line, the other folder still moved); `sameVolumeIsTrueForSiblingsAndForUnreadablePaths` (two temp folders: true; a missing destination uses its parent; a missing folder: true). |
| Can be run again, takes only what is left; an emptied earlier folder is left in place (then dropped by 24r) | Core: `runningAgainTakesOnlyWhatIsLeft` (first run refuses one for nameTaken; the clash is removed; the second plan's total is 1 and it moves it); `emptiedEarlierFolderIsLeftInPlace` (the folder exists and is empty after the run). App: `secondRunTakesWhatIsLeft`; `emptiedChosenEarlierFolderIsDroppedAfterTheRun` (earlierIDsForTesting empty after the library refresh; the folder still exists on disk); `standardFolderIsKeptWhenEmptied`. |
| Refused as a whole while an import is writing | Core: `importAtStartRefusesTheWhole` (no rename, message = beingImported.message). App: `moveIsRefusedWholeWhileImporting` (`setImportingForTesting(true)`; result text is the import message; nothing moved). |
| No folder path logged | By reading 5.4's one log line. Core types take no logger (`grep -n logger Sources/EarshotCore/MacEarlierMeetings.swift` is empty). |
| No new entitlement, no new dependency | `make check`'s apple config check; `Package.swift` unchanged. |
| App test code does not import EarshotCore | `grep -L` check in section 7; the seams take Strings and URLs. |
| `make check` passes; LIVE-CHECKLIST "Step 24s" | Section 7. |

### Criteria added by this plan

| Criterion | Tests |
|---|---|
| Safe to interrupt between meetings: every meeting in exactly one place | Core: `importMidwayStopsBetweenMeetings` (`ImportingSwitch.after(3)`: two moved, the rest untried and in their earlier folder, the stop line present, each name in exactly one of the two folders); `cancelledRunStopsBetweenMeetings` (the progress closure cancels the current task via `withUnsafeCurrentTask { $0?.cancel() }` after the first meeting: one moved, the rest in place, the "The rest were not moved." line); `aRunAfterAnInterruptedOneFinishesIt` (a meeting renamed into the current folder by hand, as if a run was cut after its rename, is not in the plan; the rest move; no name exists twice). |
| Several hundred meetings | Core: `movesThreeHundredMeetings` (300 `lightMeeting`s across two earlier folders: all moved, M = N = 300, 300 progress calls). There is no time bound, so it is not a scale test. |
| Same name in two earlier folders | Core: `sameNameInTwoEarlierFoldersMovesTheFirst` (the first in plan order moves; the second gets the nameTaken line). |
| Destination unreachable refuses the whole | Core: `destinationUnavailableRefusesTheWhole` (no renames; destinationUnavailable message). |
| Only the context's own earlier folders | Core: `otherContextAndTopLevelAreUntouched` (meetings in personal's folders and the meetings folder's top level stay). |
| One run at a time; Move to is refused meanwhile | App: `moveToIsRefusedWhileEarlierMoveRuns`. It is deterministic. It calls `library.setMovingEarlierForTesting(true)`, then asserts that `moveAndWaitForTesting` returns false with `library.message` == "This meeting is being changed. Try again in a moment.", and that `moveEarlierAndWaitForTesting("business")` returns that same text and moves nothing. |
| Selection follows | App: `selectionFollowsAMovedMeeting` (select an earlier meeting, run, `selectedKeysForTesting` == its new key). |
| Plan order and titles | Core: `planOrdersFoldersByLayoutAndMeetingsByName`; `planTitleIsTheRecordTitleElseTheFolderName`. |
| `followingSelection` | Core: `followingSelectionMapsMovedKeys`. |

For "one run at a time", the DEBUG seam is
`func setMovingEarlierForTesting(_ on: Bool)` on `MacLibraryModel`, which
sets the private flag. Add it to `EarlierMoveDebugSupport.swift`.

No existing test is edited. The existing `ContextFolderWiringTests` keep
passing: they construct `SettingsViewModel(services:onContextFoldersChanged:)`,
which still compiles because the new parameter is defaulted, and they read
only the old fields of `ContextFolderLine`. `load()` now also awaits a count,
and Remove starts a background recount. Neither changes a value those tests
read.

## 7. Verification

In the sandbox, from the repo root:

```sh
swift build --package-path apps/EarshotCore
swift test --package-path apps/EarshotCore --filter 'EarlierMeetings|MacEarlierMeetings'
swift test --package-path apps/EarshotCore --filter 'MacMeetingMove|ContextFolder|MeetingsLayout'   # 24k/24r unchanged
make check            # lint (incl. parse_swift.sh over the app files), CLI, core
grep -n "import EarshotCore" apps/macOS/Tests/EarlierMoveWiringTests.swift   # expect nothing
grep -n "logger" apps/EarshotCore/Sources/EarshotCore/MacEarlierMeetings.swift apps/EarshotCore/Sources/EarshotCore/EarlierMeetingsText.swift   # expect nothing
git diff --stat apps -- .github bin python tests etc install.sh apps/macOS/Support apps/iOS   # expect nothing
```

Read: the one new log line in `MacLibraryModel.moveEarlierMeetings`; every
`Text` that shows a title or folder name is `verbatim`; the iPhone build
sees only `#if os(macOS)` additions apart from the two `ContextFolderLine`
fields.

What CI's macOS job proves: the Mac and iPhone apps compile under Swift 6
strict concurrency with the new closures and sheet, and
`EarlierMoveWiringTests` plus every existing app test pass.

Device checks (the new "Step 24s" section of `apps/LIVE-CHECKLIST.md`, on a
TestFlight build made after this step, on the existing library):

- **S1. The sheet after a choice.** Business holds meetings in
  `~/Notes/meetings/business`. Choose a new empty folder `~/Work/Meetings`
  for Business. → A sheet: "Move N existing Business meetings to Meetings?"
  with Move and Not Now, saying meetings not moved stay in the library. Click
  Not Now. → Nothing moves, and the Business row shows "N meetings in
  earlier folders" and Move Meetings Here….
- **S2. Move.** Click Move Meetings Here…, then Move. → The row shows
  "Moving k of N meetings…". Then a sheet: "Moved N of N meetings to
  Meetings." Finder shows the folders in `~/Work/Meetings`, and
  `~/Notes/meetings/business` exists and is empty. The line and button are
  gone, the library lists every meeting once under Business, and an open
  meeting stays open.
- **S3. A large library, and quit.** With at least 200 meetings in an
  earlier folder, start Move. While it runs, scroll and search the library
  window. → The window keeps responding. Press Command-Q part way. → earshot
  quits. Relaunch. → The old and new folders together hold every meeting
  folder exactly once, the library lists each once, and the button shows
  what is left. Move again. → "Moved r of r…".
- **S4. A clash.** Copy one meeting folder from the earlier folder into the
  current one in Finder, then Move. → The result names that meeting's title
  with "A folder with the same name is already there. Neither folder was
  changed.", and both copies are untouched.
- **S5. Another disk.** Choose a Personal folder on an external drive, so
  `~/Notes/meetings/personal` becomes earlier. Move. → One line: "Earlier
  Personal folder ~/Notes/meetings/personal is on another disk, so earshot
  cannot move its meetings. Move them in Finder." There is no line per
  meeting, and nothing moved.
- **S6. Import.** Start importing a large bundle, and while it is writing
  click Move. → "earshot is importing a meeting. Try again when the import
  is finished." Nothing moved.
- **S7. A busy meeting.** Start a Transcribe Again or a Summarize on an
  earlier meeting, then Move. → It is listed as being transcribed or
  summarized and stays. Move again after it finishes. → It moves.
- **S8. An emptied chosen earlier folder.** After S2 with a chosen folder
  as the earlier one, Settings no longer counts it, and Finder shows it is
  still there.
- **S9. Logs.** In Console, filter the app's subsystem during S2 to S5. →
  Only "earlier meetings moved M of N, refused R, other disk F" lines. No
  path, folder name or title.

## 8. Deviations

- **A stop between meetings when an import starts during the run**, with
  one line instead of one per untried meeting. The brief asks only for a
  refusal of the whole while an import is writing. 24k checks only at the
  start, because its runs are short. A run of hundreds can outlast the
  start, so checking before each meeting keeps 4.4/4.15's rule true for the
  whole run. A task cancel stops the same way. Nothing in the app cancels it
  today; the cancel path exists for testability.
- **The Folders section's buttons are disabled while a run goes** (Choose…,
  Remove, Change…, Move Meetings Here…), so the layout the run planned
  against cannot change under it. The brief does not mention this.
- **Move to is refused while a bulk run goes** (one added guard in
  `MacLibraryModel.move(keys:to:)`), with 24k's "This meeting is being
  changed." text.
- **The button opens the same sheet** rather than moving at once. The "…"
  in its title promises a further step, and a misclick would otherwise move
  hundreds of folders.
- **N includes the meetings in an other-volume earlier folder**, so the
  button stays while such a folder holds meetings. The brief says the button
  shows "while any earlier folder … holds meetings". The folder line tells
  the user to use Finder.
- **"<folder name>"** is the current folder's last path component (for
  example "Meetings" for `~/Work/Meetings`), shown verbatim.
- 24r2 left "listing reachable earlier folders in Settings" to this step.
  The brief does not ask for it, and this plan shows only the count per
  context. It is left out of scope.
- `apps/DESIGN.md`: the additions in 5.9 are new contracts in 4.5 and 4.15,
  not changes to existing ones. Section 2 is untouched.

## 9. Out of scope

- Moving across volumes (the operator left it to Finder).
- Listing each reachable earlier folder in Settings, and Reveal in Finder
  for one.
- Delaying quit until a run finishes.
- Named contexts beyond Business and Personal.
- The iPhone and the CLI (unchanged).
