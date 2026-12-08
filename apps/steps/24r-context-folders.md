# Step 24r: Context folders on the Mac

## For the operator and the orchestrator: a proposed split

The step can be built as briefed, with every acceptance criterion kept, and it
needs nothing from the operator. It is wide. Every Mac type that finds a
meeting takes the meetings folder as one `URL` today. After this step it takes
a layout of several folders. The change touches about 20 EarshotCore files and
about 15 app files. The app files are compiled first by CI's macOS job.

**Recommendation: split it into two steps. Each one can be merged on its own.**

- **24r (Part A below): layout and keys in EarshotCore.** This part adds the
  layout type, the key format, the stored list and its rules, the refusals,
  the per-context delivery and the layout-taking forms of every Mac core type.
  The app keeps passing the meetings folder. Through the existing root-taking
  forms, that is the standard layout. So users see no change, and every
  existing test passes unchanged. All of Part A is proven by `make check` in
  the sandbox. Its one app-side edit is a `switch` arm for the new
  `MacRecordingStartError` case, which nothing raises yet.
- **24r2 (Part B below): the Mac app.** This part adds the bookmarks, the
  Settings section, the record-panel refusal, the library notice, the watcher
  over several folders, import and move wiring, the debug seams, the app tests,
  `APPLE-SETUP.md` and the `LIVE-CHECKLIST.md` section. Its EarshotCore change
  is nil.

If the orchestrator keeps it as one step, the implementer does Part A, runs
`make check`, and then does Part B. The plan is written so that either way
works. The DESIGN edits (section 4 only) go with Part A, because they describe
the contracts Part A pins. The brief's acceptance list is satisfied only when
both parts are in.

Step 24s builds on what Part A leaves: `MeetingsLayout.earlierLocations(of:)`,
`LibraryScan.listedCounts`, the `ContextFolderList` operations, and step 24k's
mover, which already takes a layout.

---

## 1. Outcome

On the Mac, Business and Personal each have a *current folder*. It is the
standard `business/` or `personal/` inside the meetings folder until the user
chooses another folder in Settings. The user can choose any folder on the Mac,
subject to the refusals in 5.4. A chosen folder is kept as a security-scoped
bookmark in a new preference, `earshot.context-folders`. That preference holds
a list of contexts. Each entry has a name, a current folder and its earlier
folders. New meetings of a context go to its current folder: recordings,
imports and Move to. When a context's folder changes, the previous folder
becomes an *earlier folder*. It stays in the library with its meetings, and
every action works on them in place.

A chosen earlier folder is dropped from the list by itself once a scan finds
no meetings in it. An earlier folder that cannot be reached is skipped
silently in the library. Settings shows it on one line with a Remove button.
A current folder that cannot be reached shows a notice in the library and on
the record panel. Recording to that context is refused, and the rest keeps
working.

The standard `business/` and `personal/` folders are always scanned, as they
are now and as the CLI does. An install that never chooses a folder sees no
change. It writes nothing new, and its keys, markers, preferences and files
are byte for byte what they are now.

## 2. Findings

Checked in this sandbox:

- **Every place that names `business/` or `personal/`.** `grep` over
  `apps/EarshotCore/Sources`, `apps/macOS/App` and `apps/Shared/Sources`. The
  full list is in section 3. Three code paths build keys or locations by hand,
  outside `MacMeetingsLocation`:
  - `MacTranscriptionItem.key(for:)` (`MacTranscriber.swift:22`)
  - `LibraryChanges.classify` (`MeetingContext(rawValue: first)`)
  - `MeetingLibrary.locations`

  Everything else that finds a meeting goes through
  `MacMeetingsLocation.folder(key:in:)` or
  `MeetingLibrary(roots: [MeetingsRoot(url: root)])`. These all need the
  layout:
  - Editor, Pending, Move, Transcribe Again and Detail
  - Search and Bundle import
  - the transcriber and `PhoneSummarizer`
  - delivery, through `MeetingsRoot`
- **Keys are never stored on disk.** Job state files are keyed by the request
  key (file names, sizes, mtimes). The deletion queue holds job ids. The warm
  stamp holds a time. `UploadTicket` is iPhone only. Meeting keys live only in
  memory: rows, reservations, held statuses and selection. So "existing job
  state, queues and reservations keep working without migration" holds if the
  default layout's keys keep their exact text. This plan keeps them.
- **The delivery marker is pinned by a test.**
  `RecordingDeliveryTests.theMarkerNamesTheFinalFolderBeforeTheSourceGoes`
  expects `"business\n<name>-2"`. The marker keeps that exact two-line form
  for the standard folders. A third line is added only for a chosen folder.
- **Swift probe** (`swiftc` on a scratch file, Swift 6.0, Linux):
  - `JSONEncoder` with `.sortedKeys` writes `Data` as base64 (`"AQID"`).
  - A `nil` optional is left out, not written as `null`.
  - `/` is escaped as `\/`. Decoding accepts both forms.
  - Decoding ignores unknown top-level keys.
  - `URL.resolvingSymlinksInPath()` resolves links only in parts that exist.
    A link above a missing leaf stays unresolved. So refusal checks resolve
    the candidate folder, which exists, and the known folders, which exist
    when reachable. Paths that do not exist are never compared.
  - `UUID().uuidString.lowercased()` with the dashes removed, then
    `prefix(12)`, gives 12 lowercase hex characters.
- **Apple documentation** (the JSON behind developer.apple.com, fetched with
  `curl`):
  - `URL.BookmarkResolutionOptions.withoutMounting`: "no volume should be
    mounted during resolution of the bookmark data".
  - `.withoutUI`: "no UI feedback should accompany resolution".
  - `.withSecurityScope`: "the security scope, applied to the bookmark when it
    was created, should be used".
  - `URL.resourceValues(forKeys:fromBookmarkData:)` exists, but the plan does
    not rely on it. It stores a display path instead (5.2), so an unreachable
    folder can be named without resolving anything.
- **Entitlements.** `macOS/Support/*.entitlements` already has
  `com.apple.security.files.user-selected.read-write`. The meetings folder
  already works as an app-scoped bookmark with no bookmarks entitlement
  (DESIGN 4.5, checked at gate G5). Bookmarks to more folders use the same
  mechanism. No new key is needed.
- **The Mac library does not show `LibraryScan.problems`.** `grep problems` in
  `macOS/App` finds only the capture spike. So an extra scan location that
  cannot be listed is never an error the user sees.
- **Tests construct no `LibraryScan(...)`.** Adding a field with a default is
  safe. No Core test uses `MeetingLocator(...)` or reads `locator.root`.

Could not be checked here, so these are planned from the documentation and
from the existing meetings-folder code:

- Whether the sandbox lets a bookmark to a folder on an external volume be
  resolved and accessed after a relaunch.
- How FSEvents reports an unmount of a watched volume.
- How resolution behaves for an unplugged drive with `.withoutMounting`.

These are device checks in section 7.

Dead ends for the implementer to avoid:

- **Do not key a chosen folder by its position** (`business@2`). Positions
  shift when an earlier folder is dropped, and then a reservation or a held
  status would point at another meeting.
- **Do not key by path.** That leaks paths into keys and changes when a folder
  is moved.
- **Do not put the standard `business/` and `personal/` folders in the stored
  list.** They are always scanned, so the CLI's recordings into them never
  disappear from the library.
- **Do not create a chosen folder that is missing.** Missing means unplugged
  or deleted, and creating it would scatter meetings onto the boot disk.

## 3. Files

### Part A: EarshotCore (sandbox-verified)

New:

- `Sources/EarshotCore/MeetingsLayout.swift`: `MeetingsLayout`,
  `ContextFolders`, `ChosenFolder`, `ContextFolderPlace`, `MeetingsTarget`.
  Where meetings are now, resolved.
- `Sources/EarshotCore/ContextFolderList.swift`: `ContextFolderList`,
  `StoredContextFolder`. The stored preference: codec, lenient read, and the
  choose, reselect, standard, remove and prune operations.
- `Sources/EarshotCore/ContextFolderChoice.swift`: `ContextFolderChoice`,
  `ContextFolderDecision`, `ContextFolderRefusal`. The refusal rules (5.4),
  and the meetings-folder overlap refusal.
- `Sources/EarshotCore/ContextFolderText.swift`: `ContextFolderRows` (the
  Settings lines), `ContextFolderNotice` (the library and record-panel
  lines).
- `Tests/EarshotCoreTests/Support/ContextLayoutFixtures.swift`: a temporary
  meetings folder plus chosen folders, a layout over them with fixed ids
  (`"0123456789ab"`, `"ba9876543210"`), and helpers to put meetings in each.
- The new test files listed in section 6.

Changed:

| File | Change |
|---|---|
| `LibraryEntry.swift` | `LibraryLocation.locationKey`, `LibraryLocation.id`, `LibraryEntry.locationKey`; defaults keep every current call site. |
| `MeetingLibrary.swift` | `init(locations:timeZone:)`, `init(layout:timeZone:)`; `LibraryScan.listedCounts`; root pass-over unchanged. |
| `MacMeetingsLocation.swift` | Key format for chosen folders, `parseKey`, `folder(key:in: MeetingsLayout)`, `sweepDeletionLeftovers(in: MeetingsLayout)`; existing root forms delegate to `.standard`. |
| `MeetingContext.swift` | Nothing changes in `MeetingsRoot`; a doc line points to `MeetingsLayout`. |
| `MacTranscriber.swift` | `MacTranscriptionItem.key(for:)` delegates to `MacMeetingsLocation.key(for:)`; `MacTranscriberEnvironment.layout`; the pass scans `MeetingLibrary(layout:)`. |
| `MeetingLocator.swift` | `layout` replaces `root`; `folder` takes a layout; `.phone(root:)`, `.mac(root:)` kept, `.mac(layout:)` added. |
| `PhoneSummarizer.swift` | Uses `locator.layout()` and `MeetingLibrary(layout:)` (lines 77, 161 to 164). |
| `LibraryChanges.swift` | `from(_:locations:)` by longest matching location; `from(_:root:)` delegates. |
| `RecordingDelivery.swift` | Layout forms of `deliver`, `deliverAll`, `cleanUpIncoming`, `isDelivering`; marker third line; `DeliveryReport.unavailableContexts`. |
| `MacMeetingMove.swift` | `MacMeetingMover(layout:…)`, destination is the current folder, `alreadyThere` by location, `destinationUnavailable`; `MeetingMoveMenu.choices(forKeys:layout:)`. |
| `MacMeetingEditor.swift`, `MacPending.swift`, `MacTranscribeAgain.swift`, `MacMeetingDetail.swift`, `MeetingSearchRows.swift` | `layout:` initializers or functions; `isDelivering` by location key; root forms delegate. |
| `MacBundleImport.swift`, `MeetingBundle.swift` | Import into the destination's current folder; collisions across every reachable location; `folderUnavailable` failure; sweep over the layout. |
| `MacRecorderText.swift` | `MacRecordingStartError.contextFolderUnavailable(MeetingContext)`, `MacRecordingNotice.waitingForContextFolder`. |
| `EarshotSettings.swift` | `PreferenceKey.contextFolders = "earshot.context-folders"` (not in `all`). |
| `macOS/App/Recorder/MacRecorderModel.swift` and any other app file that switches exhaustively over `MacRecordingStartError` | Add the arm (the message), so CI compiles. Check with `grep -rn "MacRecordingStartError" apps/macOS apps/Shared`. |
| `apps/DESIGN.md` | Section 4 only, as listed in section 8. |

### Part B: the Mac app (CI-compiled, device-checked)

New:

- `Shared/Sources/ContextFolderAccess.swift` (macOS only): the open panel, the
  bookmarks, the access held for each resolved chosen folder, the stored list.
- `Shared/Sources/ContextFoldersSection.swift` (macOS only): the Settings
  section view.
- `macOS/Tests/ContextFolderWiringTests.swift`: app tests through debug seams.

Changed:

| File | Change |
|---|---|
| `Shared/Sources/AppServices.swift` | `contextFolders: ContextFolderAccess`; `layout()` (no re-resolve) and `usableLayout()` (re-resolves both). |
| `Shared/Sources/AppModel.swift` | `launch()` resolves context folders after the meetings folder; `onContextFoldersChanged` hook. |
| `Shared/Sources/SettingsViewModel.swift` | Context folder rows, choose, remove, refusal message; meetings-folder overlap refusal. |
| `Shared/Sources/SettingsView.swift` | Shows the "Folders" section on the Mac (meetings folder row plus `ContextFoldersSection`). |
| `Shared/Sources/DebugSupport.swift` | `AppServices.testing` builds a `ContextFolderAccess` on the given defaults. |
| `macOS/App/Library/FolderWatcher.swift` | `init?(paths:)`; `init?(path:)` delegates. |
| `macOS/App/Library/MacLibraryModel.swift` | Layout provider; scan, detail, search, editor, move, Transcribe Again, Finder and pasteboard by layout; watcher over the meetings folder and the reachable chosen folders; prune; `folderNotices`. |
| `macOS/App/Library/MacLibraryView.swift` | The notice lines above the list. |
| `macOS/App/Library/MacPendingModel.swift` | `MacPendingActions(layout:…)`. |
| `macOS/App/Import/MacBundleImportModel.swift` | `MacBundleImporter(layout:…)`. |
| `macOS/App/Transcription/MacTranscriptionModel.swift` | `layout:` closure; `meetingOpened(key:layout:)`. |
| `macOS/App/Recorder/MacRecorderModel.swift` | Layout provider; Start refusal; delivery by layout; `waitingForContextFolder`; `contextFolderNoticeText`. |
| `macOS/App/Recorder/RecorderMenuView.swift` | The notice line under Save to. |
| `macOS/App/MacAppDelegate.swift` | Wires `onContextFoldersChanged` to a delivery pass and a library refresh with a new watcher. |
| `macOS/App/Library/LibraryDebugSupport.swift`, `Recorder/RecorderDebugSupport.swift`, `Transcription/TranscriptionDebugSupport.swift`, `Import/ImportDebugSupport.swift` | Optional `contextFolders: [String: URL]` seams (5.10). Existing parameters unchanged. |
| `macOS/Tests/FolderWatcherTests.swift` | One new test for two paths. Existing tests unchanged. |
| `apps/APPLE-SETUP.md` | Section 9: after the meetings-folder paragraph, add that the same applies to a folder chosen for Business or Personal in Settings (anywhere on the Mac, not iCloud Drive, not Desktop or Documents with that sync on), that earshot does not check, and that a folder on another disk works but Move to cannot move meetings onto it. |
| `apps/LIVE-CHECKLIST.md` | New "Step 24r" section. |

Not touched:

- `apps/iOS/`
- `bin/`, `python/`, `tests/`, `etc/`, `install.sh`
- `.github/workflows/`
- the entitlements files
- `apps/ci/`

## 4. Interfaces

All new EarshotCore types are `public`, `Sendable`, and `Equatable` where
shown. Foundation only.

### 4.1 Layout (`MeetingsLayout.swift`)

```swift
/// A folder the user chose for a context, as resolved now.
public struct ChosenFolder: Sendable, Equatable {
    /// 12 lowercase hex characters, unique in the stored list.
    public let id: String
    /// The resolved folder; nil when it cannot be reached (5.6).
    public let url: URL?
    /// What Settings and notices show: "~/Work/Meetings" style (MeetingsFolderLocation.displayPath).
    public let displayPath: String
    public init(id: String, url: URL?, displayPath: String)
}

public enum ContextFolderPlace: Sendable, Equatable {
    /// <meetings folder>/<context.rawValue>
    case standard
    case chosen(ChosenFolder)
}

public struct ContextFolders: Sendable, Equatable {
    public let context: MeetingContext
    public let current: ContextFolderPlace
    /// Chosen folders only, in stored order. The standard folder is an
    /// earlier folder implicitly whenever `current` is chosen.
    public let earlier: [ChosenFolder]
    public init(context: MeetingContext, current: ContextFolderPlace = .standard, earlier: [ChosenFolder] = [])
}

public enum MeetingsTarget: Sendable, Equatable {
    /// Where new meetings of a destination go. `create`: true only for the
    /// standard folders, which are made when missing as they are now.
    case folder(URL, locationKey: String?, create: Bool)
    /// The context's current folder is chosen and cannot be reached.
    case unavailable(MeetingContext)
}

public struct MeetingsLayout: Sendable, Equatable {
    public let meetingsFolder: URL
    /// One per MeetingContext.allCases, in that order (missing ones are filled
    /// with .standard and no earlier folders; duplicates keep the first).
    public let contexts: [ContextFolders]

    public init(meetingsFolder: URL, contexts: [ContextFolders] = [])
    public static func standard(_ meetingsFolder: URL) -> MeetingsLayout
    /// Every context .standard with no earlier folders.
    public var isStandard: Bool

    public func folders(of context: MeetingContext) -> ContextFolders
    /// <meetingsFolder>/<context.rawValue>
    public func standardFolder(of context: MeetingContext) -> URL

    /// Scan order (5.1): the meetings folder (isRoot), business/, personal/,
    /// then per context in allCases order its chosen current folder and its
    /// chosen earlier folders, each only when reachable (url != nil).
    public var locations: [LibraryLocation]
    /// The location with this key (nil = the meetings folder itself); nil
    /// when the key names no reachable location of this layout.
    public func location(forKey locationKey: String?) -> LibraryLocation?
    /// Where new meetings of `destination` go now.
    public func target(for destination: RecordingDestination) -> MeetingsTarget
    /// The location key of `destination`'s current folder (nil for the meetings folder).
    public func currentLocationKey(for destination: RecordingDestination) -> String?
    /// Earlier folders of `context` that can be reached, standard included
    /// when current is chosen. For step 24s and for pruning.
    public func earlierLocations(of context: MeetingContext) -> [LibraryLocation]
    /// Chosen earlier ids (reachable, listed in `scan`) with listedCounts == 0.
    /// Never a current folder, never a standard folder, never an unlisted one.
    public func emptyEarlierIDs(in scan: LibraryScan) -> Set<String>
    /// Every chosen folder (current or earlier) whose url is nil.
    public func unreachableFolders() -> [(context: MeetingContext, folder: ChosenFolder, isCurrent: Bool)]
    /// A copy with the meetings folder and every chosen url passed through
    /// `transform` (the app passes realpath for the watcher; 5.8). Standard
    /// folders follow the transformed meetings folder.
    public func mappingFolders(_ transform: (URL) -> URL) -> MeetingsLayout
    /// Nil, or the start refusal for a recording to `destination` (5.7).
    public func recordingRefusal(for destination: RecordingDestination) -> MacRecordingStartError?
}
```

### 4.2 Locations, entries, scans

```swift
public struct LibraryLocation {            // existing; new field and id
    public let locationKey: String?        // nil: meetings folder; "business"; "business@0123456789ab"
    public init(url: URL, context: MeetingContext?, isRoot: Bool, locationKey: String? = nil)
        // a nil locationKey with a context defaults to context.rawValue
    /// locationKey ?? "" (the meetings folder itself).
    public var id: String
}
public struct LibraryEntry {               // existing; one new field, last in init, defaulted
    public let locationKey: String?        // as its LibraryLocation; default context?.rawValue
}
public struct LibraryScan {               // existing; one new field, defaulted in init
    /// For each location that was listed, by LibraryLocation.id, the number of
    /// meetings found there. A location that is missing or cannot be listed is absent.
    public let listedCounts: [String: Int]
}
public struct MeetingLibrary {
    public init(roots: [MeetingsRoot], timeZone: TimeZone)            // unchanged behaviour
    public init(locations: [LibraryLocation], timeZone: TimeZone)
    public init(layout: MeetingsLayout, timeZone: TimeZone)           // = locations: layout.locations
    public var locations: [LibraryLocation]                            // stored now; same values for roots:
}
```

`MeetingLibrary.entry(for:context:)` gets a `locationKey: String? = nil`
parameter, passed through to the entry.

### 4.3 Keys (`MacMeetingsLocation.swift`)

```swift
public struct MacMeetingKey: Sendable, Equatable {
    public let locationKey: String?    // nil, "business", "personal", "business@<id>", "personal@<id>"
    public let context: MeetingContext?
    public let name: String
}
public enum MacMeetingsLocation {
    public static func key(for entry: LibraryEntry) -> String            // locationKey + "/" + name, or name
    public static func key(folderName: String, context: MeetingContext?) -> String   // unchanged (standard)
    public static func key(folderName: String, locationKey: String?) -> String
    public static func locationKey(context: MeetingContext, chosenID: String) -> String // "business@<id>"
    public static func isChosenID(_ id: String) -> Bool                  // ^[0-9a-f]{12}$
    public static func parseKey(_ key: String) -> MacMeetingKey?
    public static func parse(_ key: String) -> (context: MeetingContext?, name: String)?  // = parseKey mapped
    public static func folder(key: String, in layout: MeetingsLayout) -> MeetingFolder?
    public static func folder(key: String, in root: URL) -> MeetingFolder?               // = .standard(root)
    public static func sweepDeletionLeftovers(in layout: MeetingsLayout)  // every reachable location
    public static func sweepDeletionLeftovers(in root: URL)              // = .standard(root)
}
```

`parseKey` rules:

- No NUL.
- If the key contains `/`, the part before the first `/` is the location key
  and must be one of:
  - `business` or `personal`
  - `business@<id>` or `personal@<id>`, where `isChosenID(id)`
- The rest is the name. It is not empty, has no `/` and does not start with
  `.`.
- With no `/`, the whole key is a name in the meetings folder itself, and it
  is not `business` or `personal`.

Every key the existing tests refuse is still refused: `Business/x`,
`other/x`, `a/b`, `business/a/b` and the rest. `folder(key:in: layout)`
resolves the location through `layout.location(forKey:)`. A chosen id that
the layout does not have, or that cannot be reached, gives nil. Then the
existence and directory check runs as now.

### 4.4 Stored list (`ContextFolderList.swift`)

Preference `earshot.context-folders` (Data, UTF-8 JSON, Mac only). It is
written only by `ContextFolderAccess`, and absent until the first choice. Its
shape:

```json
{"contexts":[
  {"current":{"bookmark":"<base64>","id":"0123456789ab","path":"~/Work/Meetings"},
   "earlier":[{"bookmark":"<base64>","id":"ba9876543210","path":"/Volumes/Archive/meetings"}],
   "name":"business"},
  {"earlier":[],"name":"personal"}],
 "schema":1}
```

```swift
public struct StoredContextFolder: Sendable, Equatable {
    public let id: String
    public let bookmark: Data
    /// Display text only (5.2). Never logged.
    public let path: String
}
public struct ContextFolderList: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let name: String                 // "business", "personal"
        public let current: StoredContextFolder?   // nil: the standard folder
        public let earlier: [StoredContextFolder]
    }
    public static let schema = 1
    /// Known contexts' entries, in stored order.
    public let entries: [Entry]
    public static let empty: ContextFolderList

    /// Lenient: nil, unparseable JSON, a schema other than 1, or no "contexts"
    /// array gives .empty. Per entry: a non-object, or a name that is not a
    /// MeetingContext, is kept verbatim in `unknown` and otherwise ignored; a
    /// folder with a bad id (not isChosenID), bad base64 or a non-string path
    /// is dropped; an id seen twice keeps the first; a known name seen twice
    /// keeps the first.
    public static func decode(_ data: Data?) -> ContextFolderList
    /// Sorted keys, schema 1, known entries in allCases order, then the
    /// unknown entries verbatim.
    public func encoded() -> Data

    public func entry(for context: MeetingContext) -> Entry   // an empty entry when absent
    public var allIDs: Set<String>

    // Each returns a new list; none touches a file.
    public func choosing(_ folder: StoredContextFolder, for context: MeetingContext) -> ContextFolderList
    public func reselecting(earlierID: String, for context: MeetingContext) -> ContextFolderList
    public func settingStandard(for context: MeetingContext) -> ContextFolderList
    public func removing(earlierID: String) -> ContextFolderList       // earlier only; a current id is kept
    public func pruning(emptyEarlierIDs: Set<String>) -> ContextFolderList   // earlier only
    public func replacingBookmark(id: String, bookmark: Data, path: String) -> ContextFolderList
    /// A 12-hex id not in allIDs, from `random` (default: UUID text, lowercased, dashes removed, prefix 12).
    public func newID(random: () -> String = { … }) -> String

    /// The layout: `resolved[id]` is the reachable URL of a chosen folder (absent: unreachable).
    public func layout(meetingsFolder: URL, resolved: [String: URL]) -> MeetingsLayout
}
```

Operations:

- `choosing`: if the context's current is chosen, it is appended to that
  context's earlier folders. The new folder becomes current. An earlier entry
  with the same id is removed first.
- `reselecting`: the earlier entry with that id becomes current, keeping its
  id, so its meetings keep their keys. The old chosen current, if any, is
  appended to earlier.
- `settingStandard`: the old chosen current, if any, is appended to earlier,
  and current becomes nil.

The unknown entries are kept in a private
`unknown: [JSONValue]`, using EarshotCore's existing `JSONValue`, so a later
version's named contexts survive a write by this one.

### 4.5 Choosing (`ContextFolderChoice.swift`)

```swift
public enum ContextFolderRefusal: Sendable, Equatable {
    case notWritable, notKept, inTrash, meetingsFolder
    case otherContext(MeetingContext)
    case isMeeting, insideMeetingsFolder
    case insideContextFolder(MeetingContext)
    case holdsOtherFolders
    /// For the meetings folder chooser in Settings (5.4).
    case meetingsFolderOverlapsContext(MeetingContext)
    /// The plain message for choosing a folder for `context` (texts in 5.4).
    public func message(for context: MeetingContext?) -> String
}
public enum ContextFolderDecision: Sendable, Equatable {
    case unchanged
    case standard
    case reselect(earlierID: String)
    case new
    case refused(ContextFolderRefusal)
}
public enum ContextFolderChoice {
    /// `candidate` is the folder the panel returned (it exists). `layout` is
    /// resolved now. `hasMeetingMarker` defaults to a FileManager check of
    /// MeetingLibrary.meetingMarkerFiles as files in a folder.
    public static func decide(_ candidate: URL, for context: MeetingContext, layout: MeetingsLayout,
                              hasMeetingMarker: (URL) -> Bool = …) -> ContextFolderDecision
    public static func meetingsFolderRefusal(_ candidate: URL, layout: MeetingsLayout) -> ContextFolderRefusal?
}
```

### 4.6 Delivery, move, import, record

```swift
// RecordingDelivery
public static func deliver(_ staged: StagedRecording, to layout: MeetingsLayout,
                           copy: …, afterRename: …) -> DeliveryOutcome
public static func deliverAll(from staging: MacRecordingStaging, to layout: MeetingsLayout?,
                              copy: …) -> DeliveryReport
@discardableResult
public static func cleanUpIncoming(in layout: MeetingsLayout, staging: MacRecordingStaging) -> Int
public static func isDelivering(folderName: String, locationKey: String?, staging: MacRecordingStaging) -> Bool
// MeetingsRoot forms are kept and call the layout forms with .standard(root.url);
// isDelivering(folderName:destination:staging:) calls the new one with the
// destination's standard location key (context?.rawValue).

public enum DeliveryOutcome { …; case contextFolderUnavailable(MeetingContext) }   // new case
public struct DeliveryReport { …; public let unavailableContexts: [MeetingContext] }  // new, defaulted [] in init

// MacMeetingMoveError: new case destinationUnavailable (CaseIterable kept).
public init(layout: MeetingsLayout, staging:, timeZone:, clock:, transcriber:, summarizer:, renameItem:, writeRecord:)
public init(root: URL, …)   // kept, = layout: .standard(root)
public func destinationRefusal(_ destination: RecordingDestination) -> MacMeetingMoveError?
// MeetingMoveMenu
public static func choices(forKeys keys: [String], layout: MeetingsLayout) -> [MeetingMoveChoice]
public static func choices(forKeys keys: [String]) -> [MeetingMoveChoice]   // kept; standard rule

// MacBundleImporter
public init(layout: MeetingsLayout, timeZone: TimeZone)
public init(root: URL, timeZone: TimeZone)   // kept
public static func sweepImportLeftovers(in layout: MeetingsLayout)
// MacBundleImportFailure: new case folderUnavailable(MeetingContext) (offersCopy false)
// MeetingBundle
public static func importBundle(_ source: any ByteSource, into parent: URL, createParent: Bool,
                                collisionFolders: [URL], onCollision:, limits:) throws -> MeetingBundleImport
// the MeetingsRoot form calls it with parent = root.folder(for:) or root.url,
// createParent true, collisionFolders [root, business, personal]: unchanged behaviour.

// MacRecordingStartError: new case contextFolderUnavailable(MeetingContext)
// MacRecordingNotice: new case waitingForContextFolder
```

Layout forms of the other types:

- `MacMeetingEditor(layout:…)`
- `MacPendingActions(layout:…)`
- `MacTranscribeAgainActions(layout:…)`
- `MacMeetingDetail.load(key:layout:timeZone:)`
- `MeetingSearchRows.search(_:layout:timeZone:isCancelled:)`

The root forms of each are kept and delegate to `.standard(root)`.

### 4.7 Transcriber and locator

```swift
public struct MacTranscriberEnvironment {
    /// The layout as the app holds it now (no re-resolve); nil when the meetings folder is unavailable.
    public var layout: @Sendable () async -> MeetingsLayout?
    public init(root: …, …)     // kept: layout = { await root().map(MeetingsLayout.standard) }
    public init(layout: …, …)   // same other parameters
}
public struct MeetingLocator {
    public let layout: @Sendable () async -> MeetingsLayout?
    public let key: @Sendable (LibraryEntry) -> String
    public let folder: @Sendable (String, MeetingsLayout) -> MeetingFolder?
    public static func phone(root: URL) -> MeetingLocator   // layout .standard(root); folder by name in meetingsFolder
    public static func mac(root: @escaping @Sendable () async -> URL?) -> MeetingLocator     // kept
    public static func mac(layout: @escaping @Sendable () async -> MeetingsLayout?) -> MeetingLocator
}
```

The iPhone's summarizer scans the same locations it scans now (`.standard`
equals `MeetingsRoot`'s three).

### 4.8 Text (`ContextFolderText.swift`)

```swift
public struct ContextFolderRow: Sendable, Equatable {
    public let context: MeetingContext
    public let title: String          // "Business folder"
    public let path: String           // display path of the current folder
    public let isMissing: Bool        // current is chosen and unreachable
}
public struct UnreachableFolderRow: Sendable, Equatable, Identifiable {
    public let id: String             // the chosen id, for Remove
    public let text: String           // "Earlier Business folder ~/… cannot be found."
}
public enum ContextFolderRows {
    /// `home` for display paths of the standard folders.
    public static func rows(layout: MeetingsLayout, home: URL) -> [ContextFolderRow]
    public static func unreachableEarlier(layout: MeetingsLayout) -> [UnreachableFolderRow]
}
public enum ContextFolderNotice {
    /// One line per context whose current folder is chosen and unreachable, allCases order.
    public static func libraryLines(layout: MeetingsLayout) -> [String]
    /// The record panel's line for `destination`, or nil.
    public static func recordLine(layout: MeetingsLayout, destination: RecordingDestination) -> String?
}
```

### 4.9 App layer (Part B)

```swift
// Shared/Sources/ContextFolderAccess.swift (#if os(macOS))
@MainActor final class ContextFolderAccess {
    enum Choice { case changed; case unchanged; case failed(String) }   // failed: the message
    init(preferences: any PreferenceStore)
    /// Resolves every stored bookmark; holds access to each reachable one;
    /// returns id -> URL of the reachable ones. With no stored list: [:], nothing written.
    @discardableResult func resolve() -> [String: URL]
    /// The last resolution, as a layout over `meetingsFolder`.
    func layout(meetingsFolder: URL) -> MeetingsLayout
    func choose(for context: MeetingContext, layout: MeetingsLayout) -> Choice?   // nil: cancelled
    func remove(earlierID: String)
    /// Drops these earlier ids and stops access to them; writes only when the list changes.
    func prune(emptyEarlierIDs: Set<String>)
}
// AppServices: let contextFolders: ContextFolderAccess
//   func layout() -> MeetingsLayout?        // meetingsFolder.current + contextFolders.layout
//   func usableLayout() -> MeetingsLayout?  // meetingsFolder.usableRoot(), contextFolders.resolve(), then layout
// AppModel: @ObservationIgnored var onContextFoldersChanged: (@MainActor () -> Void)?
```

All app-test seams take Foundation types only (5.10).

## 5. Behaviour and edge cases

### 5.1 Scan, locations and keys

- **Where.** `MeetingsLayout.locations` lists:
  1. the meetings folder (`isRoot`)
  2. `<meetings>/business` and `<meetings>/personal`, always, as now
  3. for Business then Personal: the chosen current folder, then each chosen
     earlier folder in stored order, each only when reachable

  For the standard layout this is exactly `MeetingLibrary(roots:)`'s list,
  with equal `LibraryLocation` values. A unit test pins it.
- **The root pass-over is unchanged.** In the meetings folder itself,
  `business` and `personal` are passed over, and every other folder is
  reported as "not a meeting". A chosen folder is never inside the meetings
  folder (5.4), so nothing else needs passing over.
- **A chosen location that is missing at scan time** (unplugged after
  resolution) is skipped silently. This is the existing non-root rule. One
  that exists but cannot be listed gives a `locationUnreadable` problem, which
  the Mac does not show. It is never a route change and never an alert.
- **`listedCounts[location.id]`** is the number of entries found in each
  location that was listed, zeros included.
- **Context.** Meetings in any Business folder have `context == .business`,
  so sections, rows, Pending, search and the sidebar are unchanged.
  `recordContext` (from `meeting.json`) is unchanged.
- **Keys.**
  - Standard folders: `business/<name>`, `personal/<name>`.
  - The meetings folder: `<name>`.
  - Chosen folders: `business@<id>/<name>`, `personal@<id>/<name>`.

  A folder's key never changes when the user changes folders:
  - The standard folder keeps `business`, whether current or earlier.
  - A chosen folder keeps its id from current to earlier, and from earlier
    back to current through `reselecting`.

  So a running job, a reservation, a held status or a selection survives a
  folder change. `MacTranscriptionItem.key(for:)` returns
  `MacMeetingsLocation.key(for:)`, which is identical on the standard layout.
- **Duplicates.** Two meetings with the same folder name in different folders
  have different keys. The scan's `seen` set dedupes by path, so they are both
  listed. Every action resolves the key through the layout and reaches its
  own folder.

### 5.2 Stored list and resolution (Part B)

- **Absent key means the standard layout.** `resolve()` reads the key once. If
  it is absent, it starts no access and writes nothing. No existing preference
  key changes.
- **Resolution.** Each stored bookmark is resolved with `[.withSecurityScope,
  .withoutUI, .withoutMounting]`, relative to nothing. A folder is reachable
  when all of these hold:
  - the bookmark resolves
  - it is not in a Trash (`MeetingsFolderLocation.isInTrash`)
  - `startAccessingSecurityScopedResource()` returns true
  - the URL is an existing directory

  Otherwise it is unreachable, and its access is released.
- **Access is held for the process,** one per id. On a new resolution, access
  to the new URL is started before access to the old one is stopped, as
  `MeetingsFolderAccess.restore()` does. Pruning or removing an id stops its
  access.
- **A stale bookmark** that resolved and was accessed is replaced, along with
  its `path`. This is the only write `resolve()` makes, and it happens only for
  users who chose a folder.
- **`path`.**
  - At choose time it is `MeetingsFolderLocation.displayPath(url, home:
    realHomeDirectory())`.
  - It is refreshed with the bookmark.
  - It is shown for unreachable folders.
  - Reachable folders show the display path of their resolved URL.

  It is never logged.
- **The app's log lines** about context folders are fixed text plus counts:
  - "context folder chosen"
  - "context folder refused"
  - "context folder unreachable"
  - "earlier folder dropped"
  - "earlier folder removed"

  There is no path, id or name. `ContextFolderRefusal` has no `String`-backed
  `CaseIterable` form, so it cannot be interpolated by accident. Log only
  fixed text.

### 5.3 Choosing in Settings (Part B)

The Settings section "Folders" (Mac only) holds:

- The meetings folder row, unchanged.
- "Business folder" and "Personal folder" rows. Each has the display path of
  the current folder and a Choose… button. A chosen current that cannot be
  reached adds a red line "This folder cannot be found." under its path.
- One line per unreachable earlier folder,
  `UnreachableFolderRow.text`, with a Remove button. Remove calls
  `remove(earlierID:)` and touches no file. Its help text is "earshot forgets
  this folder. Nothing in it is changed or deleted."

The choose flow:

1. Choose… opens an `NSOpenPanel`:
   - folders only, New Folder allowed, prompt "Choose"
   - message "Choose the folder for <Business|Personal> meetings."
   - it starts at the current folder when reachable, else the meetings folder
2. Access to the picked URL is started.
3. Not writable gives `.notWritable`.
4. `ContextFolderChoice.decide` runs against `services.usableLayout()`.
5. The outcome:
   - `.refused` shows the message in the section and changes nothing.
   - `.unchanged` changes nothing.
   - `.standard` gives `settingStandard`.
   - `.reselect(id)` gives `reselecting`, and the bookmark is replaced with
     the fresh one.
   - `.new` makes a bookmark (failure gives `.notKept`) and calls
     `choosing(StoredContextFolder(id: newID(), …))`.
6. A changed list is written, `resolve()` runs, `onContextFoldersChanged`
   fires (a delivery pass, then a library refresh with a new watcher), and the
   rows reload.

The default-context picker and the Save to picker are unchanged.

### 5.4 Refusals (decided in EarshotCore, in this order)

Comparison: each URL is `resolvingSymlinksInPath().standardizedFileURL`, and
paths are compared by components with Unicode lowercasing. APFS is
case-insensitive by default. On a case-sensitive volume this can only refuse
more, never accept a duplicate.

"Known folders" are:

- the meetings folder
- the standard folders of both contexts
- every reachable chosen current and earlier folder of both contexts

Unreachable folders cannot be compared and are ignored. A unit test documents
this.

The app checks two things before `decide` runs:

| Refusal | When | Message |
|---|---|---|
| `notWritable` | not writable | earshot cannot write to this folder. Choose another folder. |
| `notKept` | bookmark creation failed | earshot could not keep access to this folder. Choose it again. |

Then `decide` checks, in this order:

1. `inTrash`: "This folder is in the Trash. Choose another folder."
2. `meetingsFolder` (equal to the meetings folder): "This is the meetings
   folder. Choose a folder of its own for Business meetings."
3. Equal to this context's standard folder: `.unchanged` if current is
   standard, else `.standard`.
4. Equal to this context's chosen current folder: `.unchanged`.
5. Equal to one of this context's chosen earlier folders: `.reselect(id)`.
6. `otherContext(c)`. The candidate equals the other context's standard
   folder, current folder, or any earlier folder: "This folder is used for
   Personal meetings. Choose a different folder for Business meetings."
7. `isMeeting`. The candidate, or one of its ancestors, has a meeting marker
   file:
   - `meeting.json`
   - `transcript.json`
   - `far_remote.wav`
   - `far_remote.flac`

   Ancestors are walked up to `/`, and a check that cannot read counts as no.
   Message: "This folder is a meeting, or is inside one. Choose the folder
   that holds your meetings."
8. `insideMeetingsFolder`: "This folder is inside the meetings folder. Choose
   a folder outside it, or the meetings folder's own business folder."
9. `insideContextFolder(c)`. The candidate is inside a known folder of either
   context, its own included: "This folder is inside the folder for Personal
   meetings. Choose a folder outside it." For Business it names Business.
10. `holdsOtherFolders`. The meetings folder or a known chosen folder is inside
    the candidate: "This folder holds the meetings folder or another folder
    earshot uses. Choose another folder."
11. Otherwise `.new`.

In the messages, "Business" and "Personal" are `MeetingContext.title`, and
"business" in rule 8 is `rawValue`.

**The meetings folder chooser in Settings** also runs
`meetingsFolderRefusal(candidate, layout:)`. It refuses a meetings folder that
equals, is inside, or holds a reachable chosen folder:
`meetingsFolderOverlapsContext(c)`, "This folder overlaps the folder for
Business meetings. Choose another meetings folder." The refusal is shown
through `folderIssue`'s message slot, and nothing is stored. The first-run
chooser and the lost-folder chooser are unchanged. They run only when no
layout is usable.

**Why these rules.** Every folder earshot scans is then disjoint from the
others, except the standard folders inside the meetings folder. That is what
keeps "one folder, one key" true and the root pass-over rule unchanged.

### 5.5 Earlier folders are dropped when empty (Part B decides when; Core decides what)

After each successful library scan, the library computes the chosen earlier
ids of the scan's own layout for which `listedCounts[id] == 0`.

It calls `prune` only when all of these hold:

- the scan's layout equals the layout now (no choice happened meanwhile)
- no delivery pass is running (`recorder.isDelivering`, a new read-only flag
  over `deliveryTask != nil`)
- no import is writing
- no move is running (`busyKeys` empty)

A folder whose listing failed, or that was not reachable, is never dropped.

The standard folders are never in the list, so they are never dropped. The
CLI keeps writing there, and the library keeps showing what it writes.

A dropped folder is only forgotten. Its files are not touched. Choosing it
again brings it back as a new folder.

### 5.6 Unreachable folders

- **Earlier folder:**
  - not scanned
  - no library message
  - one Settings line with Remove
  - keys into it resolve to nil, so an action on a stale row says the
    existing "no longer in the meetings folder" message
- **Current folder** (chosen and unreachable):
  - `ContextFolderNotice.libraryLines` shows above the list: "The Business
    folder (~/Work/Meetings) cannot be found. Reconnect its disk, or choose the
    folder again in Settings. Recording to Business is off until then."
  - The record panel shows `recordLine` for the selected Save to destination:
    the same first sentence plus "Choose another place in Save to, or
    reconnect the disk."
  - Record is refused with
    `MacRecordingStartError.contextFolderUnavailable(.business)`: "The
    Business folder cannot be found. Reconnect its disk, or choose another
    folder for Business in earshot's Settings. Nothing was recorded."
  - Record checks with `services.usableLayout()` before `activity =
    .starting`, after the microphone gate.
  - Move to that context is refused as a whole with `destinationUnavailable`:
    "The folder for that context cannot be found. Reconnect its disk, or
    choose the folder again in earshot's Settings. Nothing was changed."
  - Import to it fails with `folderUnavailable(c)`: "The Business folder
    cannot be found. Reconnect its disk, or choose the folder again in
    Settings. Nothing was added to the library."
  - The other context and the meetings folder are unaffected.
  - The app never sends the user to the meetings-folder chooser for a context
    folder.
- **The menu's notice** is re-read when the menu window opens: `menuOpened`
  calls `usableLayout()`. The library's lines are rebuilt at each scan
  (5.8).

### 5.7 Delivery

- **The target is decided at delivery time,** through
  `layout.target(for: staged.destination)`. A recording started while
  Business was A and delivered after Business became B goes to B, its current
  folder. The staging folder names stay `business`, `personal` and `root`.
- **Meetings folder unavailable** (nil layout or not a directory): the
  existing behaviour, `folderUnavailable` with the pass stopped.
- **Context current unavailable:**
  - That recording is skipped. Its outcome is `.contextFolderUnavailable(c)`
    and it stays staged.
  - Its context goes into `unavailableContexts`, and the pass continues with
    the others.
  - The model shows `MacRecordingNotice.waitingForContextFolder`: "A recording
    is kept in earshot because its folder cannot be found. earshot moves it
    there when the folder is back, or after you choose the folder again in
    Settings."
  - It does not call `onFolderLost`.
- **Delivery also runs** after a context folder is chosen or removed
  (`onContextFoldersChanged`), and when the app becomes active while
  `waitingCount > 0`. This is a new observer in `MacRecorderModel`, Part B.
- **Marker.**
  - For a standard folder or the meetings folder, the marker stays exactly
    `"<staging name>\n<final name>"`.
  - For a chosen folder it is `"<staging name>\n<final name>\n<location
    key>"`.

  A valid marker:
  - has 2 or 3 lines
  - has line 1 equal to the staged destination's staging name
  - has a valid final name
  - with 3 lines, has a location key whose context equals the destination's
    context and whose id is a chosen id

  Anything else is no marker. This is the existing rule.
- **`cleanUpIncoming(in layout:)`:**
  - It looks for `.earshot-incoming-*` in every location of
    `layout.locations` (all reachable folders, earlier ones included), so a
    copy cut short before a folder change is still cleaned.
  - For each staged source with a valid marker, it resolves the marker's
    location:
    - 2 lines: the destination's standard folder, or the meetings folder
    - 3 lines: `layout.location(forKey:)`
  - Then:
    - **Location found:** the existing check (real directory, not the source,
      same bytes) decides whether the source is removed or the marker is
      removed.
    - **The id is in the layout but unreachable:** leave both the marker and
      the source. `deliverAll` skips this recording and reports its context
      unavailable. Delivering again would make a duplicate.
    - **The id is unknown** (forgotten with Remove): remove the marker, so it
      is delivered again to the current folder.
- **`isDelivering(folderName:locationKey:staging:)`** is true when a staged
  recording's valid marker names that folder and its marker location key
  (`destination.context?.rawValue` for 2 lines) equals `locationKey`. The
  refusals in the editor, Pending, Move and Transcribe Again pass the
  meeting's parsed location key.
- **The sweeps of `.import-*` and `.deleting-*`** cover every location of the
  layout.

### 5.8 Library, watcher, search, detail (Part B; rules in Core)

- **The layout.** Every scan takes `usableContextLayout()`. That is
  `contextFolders.resolve()` (no meetings-folder re-resolve) plus
  `meetingsFolder.current`. So notices and reachability are current at each
  rescan. Scans are coalesced and come at most about once a second from
  FSEvents.
- **Detail, search, editor, move, Transcribe Again, Pending, Finder and
  pasteboard** use the layout of the last scan. The editor types re-check the
  disk themselves.
- **The watcher.** One `FolderWatcher(paths:)` over the realpath of the
  meetings folder and of each reachable chosen folder, current and earlier.
  `kFSEventStreamCreateFlagWatchRoot` applies to every path, so a renamed,
  removed or unmounted chosen folder reports `rootChanged`. Changes are
  decided by `LibraryChanges.from(events, locations:
  layout.mappingFolders(realpath).locations)`.
  - The longest location that the event's path equals or is under wins.
  - A path equal to a location: `listChanged`.
  - A first component that is hidden: nothing.
  - Otherwise `listChanged` plus the meeting key
    `key(folderName: first, locationKey:)`.
  - A path under no location: `everything`.
  - `rootChanged`, `mustScanSubDirs` and dropped events: as now.

  For the standard layout this equals today's rule. The existing
  `LibraryChangesTests` pass unchanged.
- **On `rootChanged`:**
  - If `usableRoot()` is nil: `folderLost`, as now.
  - Otherwise: resolve the context folders, `needsNewWatcher = true`, refresh.
- **The watcher is rebuilt** when the set of watched paths changes. The
  existing guard `watchedPath == path` becomes a comparison of the sorted path
  lists.
- **If the stream cannot start,** the 60-second poll applies, as now.
- **Copy Recording Pointer** for a meeting in a chosen folder gives that
  folder's absolute path. The `**Recording**: <path>/` format is unchanged.

### 5.9 Move and import

- **Move to Business** sends a meeting to Business's current folder. The
  refusals are, in order:
  - `destinationRefusal` first, for the whole move, checked by the model
    after `isImporting`.
  - Per meeting, as DESIGN 4.15 lists:
    - `notFound`
    - `alreadyThere`, now meaning the meeting's location key equals the
      destination's current location key, so a meeting in an earlier Business
      folder can move to Business
    - the rest unchanged, ending with `otherVolume` from `rename(2)`
  - The mover also checks `destinationUnavailable` per meeting, right after
    `notFound`, in case the folder vanished mid-move.
- **Creating the destination.** A standard destination folder is created when
  missing, as now. A chosen one is never created.
- **`newKey`** is `key(folderName:locationKey:)` of the current folder.
  `meeting.json`'s `context` is set as now: the destination's context, or
  removed for Other.
- **`MeetingMoveMenu.choices(forKeys:layout:)`.** A choice is disabled when
  every parseable key's location key equals that destination's current
  location key. Choice ids stay `business`, `personal` and `root`.
- **Import:**
  - The bundle goes to the destination's current folder.
  - The collision check covers every folder of `layout.locations`: the
    meetings folder, both standard folders, and every reachable chosen
    folder, current and earlier.
  - `MacBundleImported.key` uses the current location key.
  - The staging folder for the import sits beside the destination, as now.
  - A standard destination is created with intermediates, as now. A chosen
    one must already exist.

### 5.10 App test seams (Part B, `#if DEBUG`, Foundation types only)

These factories gain `contextFolders: [String: URL] = [:]`, keyed `"business"`
or `"personal"`. A value is that context's chosen current folder, with the
fixed id `"0123456789ab"` for business and `"ba9876543210"` for personal.
The standard folder then becomes its implicit earlier folder:

- `MacLibraryModel.forTesting`
- `MacTranscriptionModel.forTesting`
- `MacRecorderModel.forTesting`
- `MacBundleImportModel`'s `presetForTesting`, plus a new
  `importForTesting(bundle:meetingsRoot:contextFolders:destination:)` that
  returns the new key or the failure message

A second optional parameter, `unreachable: [String] = []`, marks those
contexts' current folders unreachable. This is how the app tests reach the
refusal paths without a real unplugged disk. Bookmarks are not exercised in
app tests: an unsigned test host cannot be relied on to make security-scoped
bookmarks. They are device checks.

## 6. Tests

Shared fakes:

- `Tests/EarshotCoreTests/Support/ContextLayoutFixtures.swift`, new.
- The existing `LibraryFixtures`, `MacLibraryFixtures`, `MacMoveFixtures`,
  `TranscribeAgainFixtures`, `BundleFixtures` and `MacTranscriberHarness`.
  The harness gains an optional `layout` builder; its `root` behaviour is
  unchanged.

No sockets and no sleeps: the transcriber and summarizer tests use the
existing fake transports and clocks.

**No existing test is edited.** Every root-taking API is kept with its
behaviour, and the delivery marker's two-line form is kept. If the implementer
finds one that must change, it is a plan deviation to report, not to make
quietly.

### Part A: EarshotCore (`swift test` in the sandbox)

| Acceptance criterion | Tests (file: name) |
|---|---|
| An install that never chooses sees no change; no migration; existing default-layout tests pass unchanged | All existing tests, unedited. `MeetingsLayoutTests`: `standardLayoutHasTheRootsLocations` (equal to `MeetingLibrary(roots:)`'s, element by element), `standardLayoutKeysAreTheOldKeys`, `standardTargetsAreTheOldFolders`. `ContextFolderListTests`: `absentPreferenceIsEmptyAndGivesTheStandardLayout`, `emptyListEncodesNothingUntilAChoice` (the app writes only on a change; Core: `ContextFolderList.empty.layout(…) .isStandard`). `RecordingDeliveryLayoutTests`: `standardMarkerIsUnchangedTwoLines` |
| Contexts stored as a list (name, current, earlier), more contexts need no migration | `ContextFolderListTests`: `encodesTheDocumentedShape` (exact bytes), `roundTrips`, `unknownContextEntriesSurviveARewrite`, `badEntriesAreDroppedOthersKept`, `badSchemaReadsEmpty`, `duplicateIDsKeepTheFirst` |
| After a choice, new meetings go to the current folder: recordings, imports, Move to | `RecordingDeliveryLayoutTests`: `deliversToTheChosenCurrentFolder`, `chosenMarkerHasTheLocationLine`, `afterAChangeTheNextDeliveryGoesToTheNewFolder`. `MacBundleImporterLayoutTests`: `importsIntoTheChosenCurrentFolder`, `keyNamesTheChosenLocation`. `MacMeetingMoveLayoutTests`: `movesToTheChosenCurrentFolder` |
| The previous folder becomes earlier and stays in the library; changing again keeps every earlier folder that holds meetings | `ContextFolderListTests`: `choosingPutsTheOldChosenCurrentInEarlier`, `choosingFromStandardAddsNoEarlierEntry`, `reselectingKeepsTheID`, `settingStandardPutsTheChosenInEarlier`. `MeetingsLayoutTests`: `standardFolderIsEarlierWhenCurrentIsChosen`, `earlierLocationsListStandardAndChosen` |
| Earlier-folder meetings listed under their context and work in place: read, search, pending/transcribe, Transcribe Again, Summarize, rename, delete, Delete Recording, playback | `MeetingLibraryLayoutTests`: `scanListsEarlierFolderMeetingsUnderTheirContext`, `listedCountsCountEachLocation`. `MacMeetingDetailLayoutTests`: `loadsAMeetingInAnEarlierFolder` (transcript, notes, playback files). `MeetingSearchRowsLayoutTests`: `searchFindsMeetingsInChosenFolders`. `MacPendingLayoutTests`: `pendingListsAndTranscribesAnEarlierFolderMeeting`. `MacTranscriberLayoutTests`: `passTranscribesAMacRecordingInAChosenFolder`, `transcribeAgainRequestInAnEarlierFolderIsTaken`. `MacTranscribeAgainLayoutTests`: `requestMarksAMeetingInAnEarlierFolder`. `PhoneSummarizerLayoutTests`: `summarizesByAChosenFolderKey`. `MacMeetingEditorLayoutTests`: `renameDeleteAndDeleteRecordingInAnEarlierFolder` |
| The library reloads on changes in current or earlier folders | `LibraryChangesLayoutTests`: `eventInAChosenFolderMeetingGivesItsKey`, `eventOnAChosenFolderItselfReloadsTheList`, `hiddenNamesInChosenFoldersAreIgnored`, `longestLocationWins`, `standardLocationsMatchTheRootRule`, `pathOutsideEveryLocationReloadsEverything` |
| An empty earlier folder is dropped by itself, no file touched | `ContextFolderListTests`: `pruningDropsOnlyEarlierIDs`, `pruningNeverDropsCurrent`. `MeetingsLayoutTests`: `emptyEarlierIDsFromAScan` (zero-count chosen earlier ids only; unlisted or unreachable never), via a Core helper `MeetingsLayout.emptyEarlierIDs(in: LibraryScan) -> Set<String>`, which the app uses. `ContextFolderPruneDiskTests`: `pruningTouchesNoFile` (directory listing before and after) |
| An unreachable earlier folder is not an error; Settings shows one line with Remove that only forgets it | `MeetingLibraryLayoutTests`: `unreachableChosenFolderIsNotScannedNorAProblem`, `missingChosenFolderAtScanTimeIsSkippedSilently`. `ContextFolderTextTests`: `unreachableEarlierGivesOneLineEach`, `rowsShowStandardDefaults`. `ContextFolderListTests`: `removingForgetsOnlyThatEarlierID` |
| Move: to the destination's current folder; an earlier-folder meeting to its own context's current; one `rename(2)`; another volume refused with a message naming the reason | `MacMeetingMoveLayoutTests`: `earlierFolderMeetingMovesToItsOwnContextsCurrent`, `alreadyThereMeansTheCurrentLocation`, `otherVolumeIsRefusedWithTheDiskMessage` (`renameItem` seam sets EXDEV), `chosenDestinationIsNeverCreated`, `destinationUnavailableRefusesTheMove`, `moveIsOneRename` (`renameItem` seam counts calls). `MeetingMoveMenuLayoutTests`: `earlierFolderMeetingHasItsContextEnabled` |
| Same folder name in two folders: both shown; every action reaches the right one | `MeetingLibraryLayoutTests`: `sameNameInTwoFoldersBothListedWithDistinctKeys`. `MacMeetingsLocationLayoutTests`: `folderForEachKeyIsItsOwn`. `MacMeetingEditorLayoutTests`: `deletingOneOfTwoSameNamedLeavesTheOther`. `MacMeetingMoveLayoutTests`: `movingOneOfTwoSameNamedReportsNameTaken` (moving the earlier `business/x` into a current folder holding `x` gives nameTaken, both unchanged). `RecordingDeliveryLayoutTests`: `isDeliveringMatchesOnlyTheMarkedLocation` |
| Keys keep existing state working without migration | `MacMeetingsLocationLayoutTests`: `parseKeyAcceptsChosenLocations`, `parseKeyRefusesBadIDsAndPrefixes` (`business@`, `business@XYZ…`, uppercase hex, 11 or 13 digits, `other@0123456789ab/x`), `chosenKeysSurviveAFolderChange` (key before and after `choosing` for the old current's meeting are equal), `transcriptionItemKeyEqualsLocationKey` |
| Choosing is refused, nothing changed, for each refusal | `ContextFolderChoiceTests`: `meetingsFolderItselfIsRefused`, `otherContextsCurrentIsRefused`, `otherContextsStandardIsRefused`, `otherContextsEarlierIsRefused`, `aMeetingFolderIsRefused`, `insideAMeetingIsRefused`, `insideTheMeetingsFolderIsRefused`, `ownStandardFolderResetsToStandard`, `ownCurrentIsUnchanged`, `ownEarlierIsReselected`, `insideAContextFolderIsRefused`, `insideOwnCurrentIsRefused`, `holdingTheMeetingsFolderIsRefused`, `holdingAChosenFolderIsRefused`, `trashIsRefused`, `symlinkToAKnownFolderIsTheSameFolder`, `caseDifferenceIsTheSameFolder`, `unreachableFoldersAreNotCompared`, `aPlainNewFolderIsAccepted`, `refusalMessagesNameTheContexts` (each `message(for:)` exact text, no em-dash), `meetingsFolderOverlappingAChosenFolderIsRefused` |
| A missing current folder: reported in the library and at Record; recording to it refused; the other context and the meetings folder keep working | `MeetingsLayoutTests`: `unreachableCurrentTargetIsUnavailable`, `recordingRefusalOnlyForThatContext`. `RecordingDeliveryLayoutTests`: `unavailableContextIsSkippedOthersDelivered`, `markerNamingAnUnreachableFolderIsLeftAlone`, `markerNamingAForgottenFolderIsDeliveredAgain`, `incomingCopyInAnEarlierFolderIsCleaned`. `ContextFolderTextTests`: `libraryLineForAnUnreachableCurrent`, `recordLineOnlyForTheSelectedDestination`. `MacRecorderTextTests` (new test in a new file `MacRecorderTextLayoutTests`): `contextFolderUnavailableMessage`, `waitingForContextFolderMessage` |
| "Meetings folder" stays the third Save to choice; top-level meetings shown | Existing `RecordingChoice` and `MacLibrarySection` tests, unedited. `MeetingsLayoutTests`: `meetingsFolderTargetIsTheRoot` |
| Import collisions | `MacBundleImporterLayoutTests`: `collisionInAnEarlierFolderIsReported`, `collisionInAChosenCurrentIsReported`, `importAsCopySkipsNamesInEveryFolder`, `unavailableDestinationFails`, `leftoversSweptInChosenFolders`. `MeetingBundleCollisionTests` (existing) unedited |
| No folder path is logged | `make check`'s logging check (existing) plus review: every new `logger.` call in the diff is fixed text (verification command below) |
| No new dependency | `Package.swift` unchanged (`git diff --stat`) |

Added criterion: **`MeetingLocator.phone` is unchanged for the iPhone.**
`MeetingLocatorTests.phoneLocatorScansWhatItScannedBefore` checks this:
locations equal `MeetingsRoot`'s three, and folder lookup is by name.

### Part B: app (CI's macOS job; app tests do not import EarshotCore)

`macOS/Tests/ContextFolderWiringTests.swift`, through the seams of 5.10:

- `chosenBusinessFolderMeetingIsListedUnderBusiness`
- `standardBusinessMeetingStaysListedAsEarlier`
- `sameNamedMeetingsInBothFoldersAreBothRows`. Two row ids; Delete on one
  leaves the other.
- `moveFromEarlierToBusinessLandsInChosenFolder`
- `recordRefusedWhenBusinessFolderIsUnreachable`. `startTapped` sets
  `startErrorText` to the message; Personal still records with the synthetic
  input.
- `deliveryWaitsForAnUnreachableBusinessFolderAndDeliversPersonal`
- `libraryShowsTheUnreachableFolderLine`
- `importToAChosenFolderReturnsItsKey`
- `noContextFoldersMeansNothingWritten`. A `ContextFolderAccess` on a fresh
  `UserDefaults(suiteName:)` resolves, and the key is still absent. This runs
  through a DEBUG factory `ContextFolderAccess.resolveForTesting(defaults:)
  -> Bool` that returns whether the key exists.

`macOS/Tests/FolderWatcherTests.swift`: new `reportsEventsUnderEitherOfTwoPaths`.

Existing app tests: unedited.

## 7. Verification

In the sandbox:

```sh
cd /home/sandy/dev/earshot && make check
cd apps/EarshotCore && swift build && swift test --filter 'Layout|ContextFolder|MeetingsLayout'
# Nothing outside the step:
git diff --stat apps..HEAD -- bin python tests etc install.sh .github apps/iOS apps/macOS/Support apps/ci   # empty
# No path in new log lines (inspect each hit: fixed text only):
git diff apps..HEAD -- apps | grep '^+' | grep -n 'logger\.\(info\|error\|debug\)'
# App tests do not import EarshotCore:
grep -rn 'import EarshotCore' apps/macOS/Tests apps/Shared/Tests apps/iOS/Tests   # empty
# No em-dash in new user text:
git diff apps..HEAD -- apps | grep '^+' | grep -n $'—'                       # empty
```

**CI's macOS job** (`make check-apple`) proves:

- Both apps compile with Part B, and their simulator and Mac tests pass,
  including `ContextFolderWiringTests` and the new FolderWatcher test.
- The entitlement allowlist is unchanged (`apple_config.py`).
- The Release build has no Debug-only code (the seams are `#if DEBUG`).

For Part A alone, CI proves that the app still compiles against the changed
EarshotCore.

**On a device** (the "Step 24r" section of `apps/LIVE-CHECKLIST.md`, on a
TestFlight Mac build made after the step). Each check is an action and its
expected result:

- **R1.** Upgrade an install that never chose a folder. Open Settings.
  - Expected: Business folder shows `~/Notes/meetings/business`, and Personal
    shows `.../personal`.
  - Expected: the library shows the same meetings and counts as before.
  - Expected: `defaults read <bundle id> earshot.context-folders` says the key
    does not exist.
- **R2.** Choose `~/Work/Meetings` (new, empty) for Business. Record a short
  Business call.
  - Expected: the folder lands in `~/Work/Meetings`.
  - Expected: it is listed under Business, and so are the older meetings in
    `~/Notes/meetings/business`.
- **R3.** Open an old Business meeting and do each of: Play, click a
  timestamp, Summarize, Rename, Transcribe Again (on a pre-mix call), Delete
  Recording on a transcribed one, search a word in it.
  - Expected: each works in place. Finder shows the folder still in
    `~/Notes/meetings/business`.
- **R4.** Move an old Business meeting with Move to, Business.
  - Expected: it moves to `~/Work/Meetings` in one step, and Business is
    disabled for the new meeting.
- **R5.** Put a meeting with the same folder name in both folders (copy one in
  Finder). Rename one.
  - Expected: two rows, and only the chosen one changes. Delete the copy, and
    the other stays.
- **R6.** Choose an external drive folder for Personal and import a bundle to
  Personal.
  - Expected: it lands on the drive.
  - Try Move to Personal for a Business meeting on the boot disk. Expected:
    "That folder is on another disk, so earshot cannot move the meeting there
    safely. Nothing was changed."
- **R7.** Eject the drive.
  - Expected: within a few seconds (or on activating the app) the library
    shows "The Personal folder (...) cannot be found. ...".
  - Expected: the menu shows the line when Save to is Personal, and Record
    gives "The Personal folder cannot be found. ...".
  - Expected: Business and Meetings folder still record.
  - Reconnect the drive. Expected: the line goes, and Personal records again.
- **R8.** Start a Personal recording, eject the drive, then stop.
  - Expected: "A recording is kept in earshot because its folder cannot be
    found. ..."
  - Reconnect and click into the app. Expected: it is delivered to the drive.
- **R9.** Choose another folder for Personal, then eject the old drive.
  - Expected: Settings shows "Earlier Personal folder ... cannot be found."
    with Remove.
  - Click Remove. Expected: the line goes, and the drive's files are untouched
    when it is reconnected.
- **R10.** Choose a new folder for Business again, and move every meeting out
  of the old chosen folder.
  - Expected: after the next rescan the old folder stops being listed
    anywhere, and its (empty) folder is still in Finder.
- **R11.** Try each refusal in Choose…:
  - the meetings folder
  - the Personal folder
  - a meeting folder
  - a folder inside `~/Notes/meetings`
  - `~/Notes`
  - a folder inside the Business folder

  Expected: each shows its message, and Settings is unchanged. Then choose
  `~/Notes/meetings/business`. Expected: Business shows the standard folder
  again, and the old chosen folder is listed as earlier while it holds
  meetings.
- **R12.** Quit and relaunch.
  - Expected: chosen folders are still reachable without asking (the
    bookmarks hold), and a Finder change in a chosen folder updates the
    library.
- **R13.** In Terminal, `earshot list`.
  - Expected: it lists the meetings folder and its two subfolders only, as
    before. Meetings in chosen folders are not listed by the CLI.
- **R14.** Run Console with the earshot subsystem during R2 to R9.
  - Expected: no folder path, folder name or title appears in earshot's
    lines.

## 8. Deviations

The DESIGN edits are section 4 only. The implementer makes them with Part A:

- **4.2** First paragraph: "under a context folder (4.6)". The `context`
  field: "On the Mac the folder decides" now means "the context of the folder
  the meeting is in".
- **4.3**
  - Context selector: the Mac recording goes to the destination's current
    folder at delivery time.
  - Delivery: the target is decided at delivery time; the third marker line;
    a context folder that cannot be reached keeps the recording staged
    without a route change; the extra delivery triggers.
  - Record refusal.
- **4.4** Collision: every folder the library scans. Import: the destination's
  current folder; `folderUnavailable`. Leftovers: every scanned folder.
- **4.5** New preference `earshot.context-folders` (shape, leniency, ids,
  `path` as display text, written only on a choice, removal, prune or stale
  bookmark). The Settings "Folders" section. Bookmark resolution options. The
  refusals (5.4). The meetings-folder overlap refusal in Settings.
- **4.6** Where: the standard folders always, then the reachable chosen
  folders. Unreachable or missing chosen folders are skipped silently.
  `listedCounts`. Earlier folders dropped when empty (5.5). "The CLI sees only
  the meetings folder and its two subfolders."
- **4.11** Which meetings: "as 4.6 scans them" (the layout).
- **4.12** Key: the chosen-folder form. Changes on disk: one stream over
  several paths, longest location. Sweeps: every scanned folder. The
  unreachable-folder notice.
- **4.13** Unchanged, apart from "the library scan" now covering the layout.
- **4.15** Destination: the context's current folder. `alreadyThere` by
  location. A chosen destination is never created. `destinationUnavailable`.
  The CLI paragraph: the CLI lists only the default roots, so it does not see
  a meeting moved into a chosen folder.

Departures from the brief and the design, with reasons:

1. **The standard `business/` and `personal/` folders are always scanned and
   never dropped, even when empty.** The brief says an empty earlier folder is
   "dropped from the list". The standard folders are not in the stored list,
   so there is nothing to drop. But the CLI (until step 25) and old archives
   write there, and dropping them would hide meetings the CLI records. For
   chosen earlier folders the brief's rule holds exactly.
2. **The missing current folder is reported "the way a missing meetings folder
   is now"** as a notice line in the library and the menu, plus a refusal at
   Record. It is not the folder-chooser screen, because the library and the
   other contexts must keep working (the brief's next sentence).
3. **Added refusals beyond the brief's three:**
   - in the Trash
   - not writable
   - bookmark not kept
   - the other context's earlier or standard folder
   - inside the meetings folder
   - inside any context folder
   - holding the meetings folder or a chosen folder

   Also a meetings-folder overlap refusal in Settings. These keep all scanned
   folders disjoint, which the one-key-per-meeting rule and the root
   pass-over rule depend on.
4. **A recording started before a folder change is delivered to the folder
   current at delivery time.** The brief does not say. This is the simpler
   and safer reading of "new meetings go to its current folder".
5. **Delivery also runs on app activation while a recording waits,** so a
   reconnected drive is picked up without a new recording.
6. **APPLE-SETUP.md is edited; DESIGN section 7's iCloud risk is not.** The
   brief limits DESIGN to section 4.

No operator decision changes. No new entitlement and no new dependency.

## 9. Out of scope

- The bulk move: the sheet after a choice, "Move Meetings Here…", counts in
  Settings (step 24s). This step leaves 24s:
  - `MeetingsLayout.earlierLocations(of:)`
  - `LibraryScan.listedCounts`
  - `MeetingsLayout.emptyEarlierIDs(in:)`
  - `ContextFolderList`
  - the layout-taking `MacMeetingMover`
- Listing reachable earlier folders with counts in Settings (step 24s).
- Named contexts beyond Business and Personal, and any screen to add one. The
  list shape is ready.
- The iPhone, which has one folder and is unchanged.
- The CLI, which is unchanged until step 25.
- Checking whether a chosen folder is in a synced place. APPLE-SETUP says not
  to choose one, and the app does not check.
- Copying across volumes. Moves stay one `rename(2)` (operator decision,
  2026-12-08).

## Orchestrator additions (2026-12-08)

- **Existing test edited, with approval:** `MeetingMoveMenuTests.messagesAreExact` in
  `apps/EarshotCore/Tests/EarshotCoreTests/MeetingMoveMenuTests.swift`. One dictionary
  entry was added for the new `MacMeetingMoveError.destinationUnavailable` case, with its
  exact message. No assertion was removed, loosened or reordered. Reason: the test asserts
  the full set of cases (`Set(allCases) == Set(expected.keys)`), so adding the case the plan
  requires makes it fail until the entry exists.
- **Test support edited, as the plan says:** `Support/MacTranscriberHarness.swift` gained an
  optional `layoutOverride`; its `root` behaviour is unchanged.

## Left for step 24r2

- Add `MacRecordingNotice.waitingForContextFolder` when the recorder model first uses it.
  Its text is already `ContextFolderNotice.waitingForContextFolder` (tested in
  `MacRecorderTextLayoutTests`); make the enum case return that text. Adding the case
  breaks `MacRecorderTextTests.noticeTextsAreExact` (it asserts the full set of cases), so
  that test needs one entry added, with approval from the orchestrator.
- The plan's app-side `switch` arm for `MacRecordingStartError.contextFolderUnavailable`
  was not needed in 24r: no app file switches over that enum (they use `.message`).
  Check again when 24r2 touches the recorder model.
