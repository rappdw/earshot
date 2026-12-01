# Step 21: Mac library window

No operator decision is needed and no section 2 decision changes. **No
entitlement, Info.plist key, privacy manifest entry, `project.yml` or
`apps/ci/` change** (no host action). Open questions were settled with the
recommended option and are listed under "Orchestrator decisions (dark mode,
2026-12-01)" at the end. `apps/DESIGN.md` changed: a new section 4.12 pins
this step, and one sentence of 4.11 changed (section 8 lists both).

The shapes that matter most:

- **Logic is in EarshotCore**: keys, sections, rows, the detail text, the
  recording pointer, the FSEvents path classifier, and rename/delete with
  every refusal. The app holds an FSEvents wrapper, an `NSTextView` wrapper,
  the views and a thin `@Observable` model.
- **Summaries reuse `PhoneSummarizer`**, generalised with a `MeetingLocator`
  so it works by key over a meetings folder with contexts.
- **Delete never races a transcription**: `MacTranscriber` gets a reservation
  that is checked and taken atomically on the actor.
- **Changes on disk arrive through FSEvents** (not `NSFilePresenter`, which
  Apple documents as blind to uncoordinated writes such as the CLI's).

## 1. Outcome

The Mac app's main window is a library. A sidebar lists All meetings,
Business, Personal and (only when the meetings folder has meetings of its own)
Other, each with a count. The middle column lists that section's meetings,
newest first, each with title, date, duration, context and one status line
(transcribing, summarizing, failed, "Not transcribed", "Summarized"). A search
field searches every meeting's transcript and notes, whatever the sidebar
shows. The detail shows the meeting's transcript and its notes as plain,
selectable, read-only text, plus the transcription status with Retry and the
step 08 skip notices. The detail's toolbar and the row's context menu offer
Summarize (or Summarize again), Rename, Delete (after a confirmation), Reveal
in Finder and Copy Recording Pointer, which copies `**Recording**: <folder>/`
exactly as `earshot rec` prints it. CLI meetings (`.wav` audio, old
`transcript.json` files with `REMOTE-1` style labels, or only `transcript.md`)
display correctly. A change another program makes in the meetings folder
shows up within a couple of seconds without a relaunch. Step 20's
`TranscriptionListView` is gone; its row view and the menu section stay.

## 2. Findings

### 2.1 The code as it is (read)

- `MeetingLibrary.scan()` (step 06) already scans the meetings folder, then
  `business/`, then `personal/`, skipping hidden names, and gives each
  `LibraryEntry` its `context` (nil for the meetings folder itself). It reads
  `.wav` and `.flac`, and fills `durationSeconds` from the audio header when
  `meeting.json` has none. `entry(for:context:)` inspects one folder.
- `MacTranscriptionItem.key(for:)` (step 20) is `"<context>/<folder>"` or
  `"<folder>"`. `MacTranscriptionModel` keeps rows in a dictionary by that key.
  This step uses the same key everywhere, so the library can show a meeting's
  transcription row by lookup.
- `MacTranscriber` (step 20) has no way to stop or exclude a meeting. Its
  pass calls `process` per entry; `process` and `start` await
  (`setStatus`) before they call the synchronous `spawn`. Actor reentrancy
  means a check made at the top of `process` can be stale by the time
  `spawn` runs. The reservation in this plan is therefore checked inside the
  synchronous path immediately before `spawn` (5.6).
- `PhoneSummarizer` (step 15) keys everything by folder name, finds a folder
  with `PhoneMeetingsLocation.folder(named:in:)` (root level only), and scans
  `MeetingsRoot(url: env.root)`. On the Mac that would miss context folders on
  Summarize and would mix two meetings of the same folder name in `business/`
  and `personal/`. `PhoneSummarizerEnvironment.root` is read only inside
  `PhoneSummarizer` (grep: the iOS app passes it to the initializer and never
  reads it back; no test reads it).
- `MeetingRename` and `MeetingDeletion` (step 15) are platform neutral except
  the messages: `MeetingEditError.notFound` says "on this iPhone", and
  `MeetingRenameTests` pins `MeetingEditError.allCases.count`, so new cases
  cannot be added to that enum without editing an existing test. This plan
  adds a separate `MacMeetingEditError`.
- `MeetingDeletion.delete` moves the folder to `.deleting-<UUID>` in the same
  parent (the parent exists, so Darwin's `moveItem` is fine) and removes it;
  `sweepLeftovers(in:)` looks at one directory only.
- `MeetingSearchRow.id` is the folder name (step 15); unique on the phone,
  not on the Mac. `MeetingSearchRowsTests` constructs rows with the current
  initializer, so new fields must have defaulted parameters.
- `SummaryStatus.text`, `SummaryProblem.hint` and `SummaryFailureReason.hint`
  say "tap" and "when you open it"; `TranscriptionStatus` already has
  `text(for: AppPlatform)` (step 20) as the pattern to follow.
- Step 19's delivery (`RecordingDelivery`): a meeting becomes visible only by
  the final rename, and the marker `.earshot-delivering` (text
  `"<destination staging name>\n<final name>"`) is written into the staged
  source before that rename and removed after the source's files. While the
  marker exists, `cleanUpIncoming` re-delivers if the named folder is missing,
  so deleting the meeting in that window would bring it back. `markedName` is
  private; this plan adds a public query.
- `LibraryPending.isStillRecording(entry, now:, recording: [])` is the CLI's
  "still recording" rule (no finished `meeting.json` and audio modified less
  than 600 s ago). The CLI writes `meeting.json` only at stop
  (`bin/earshot` around line 860), so a CLI recording in progress has no
  `meeting.json`.
- `JobRunner` writes `started_at` on every state it creates; the CLI's
  `.earmark-summary.json` is `{"key", "job_id"}` only. A decoded CLI state has
  `phase` `.waiting` and `startedAt == nil`. That is how the Mac summarizer
  tells an app's job from the CLI's (decision 4).
- `MacAppDelegate` builds `AppModel`, `MacRecorderModel` and
  `MacTranscriptionModel`; `MacTranscriptionModel.connect(recorder:)` sets
  `recorder.onDeliveryPassFinished`; `AppModel.onMeetingsFolderAvailable` is
  owned by the recorder. `RootView` (Shared) shows `TranscriptionListView()`
  in the Mac's ready branch. `MeetingsFolderAccess.current` is the resolved
  folder with access held; `usableRoot()` resolves the bookmark again
  (starting new access before stopping the old) and returns nil when gone;
  `AppModel.meetingsFolderLost()` routes to the folder chooser.
- App tests (`macOS/Tests`) `@testable import EarshotMac` and cannot name
  EarshotCore types; step 20 uses a `#if DEBUG` `forTesting` factory with
  Foundation-typed parameters and `URLSessionTransport(protocolClasses:)`
  with `StubURLProtocol`.

### 2.2 The CLI's pointer line (read `bin/earshot`)

`cmd_rec` ends with:

```
echo "to pair hand-taken notes, add this line to the notes file header:"
echo "**Recording**: ${MEET_DIR}/"
```

`MEET_DIR` is `${OUT_ROOT}/${STAMP}[_${SLUG}]` with `OUT_ROOT` an absolute
path (`${HOME}/Notes/meetings`, the context's folder, or `--out`), so the line
is `**Recording**: ` + absolute folder path + `/`. `skills/meeting-narrative`
matches the pointer on the folder's basename and accepts absolute or relative
paths with or without the trailing slash. The app copies the line with no
trailing newline (it is pasted into a header).

### 2.3 Watching the folder (Apple documentation, DocC JSON, fetched 2026-12-01)

Fetched from `developer.apple.com/tutorials/data/documentation/...json`:

- **`NSFilePresenter`**: "Your presenter objects are not notified about
  changes made directly using low-level read and write calls to the file.
  Only changes that go through a file coordinator result in notifications."
  The CLI (bash and Python), Finder-less tools and editors do not coordinate.
  Rejected.
- **`DispatchSource.makeFileSystemObjectSource`** watches one open file
  descriptor; a directory source reports changes to that directory's own
  entries, not inside subfolders. Watching every meeting folder would need
  one descriptor per meeting (thousands). Rejected.
- **FSEvents** (`FSEventStreamCreate`, macOS 10.5+): "a CFArray of
  CFStringRefs, each specifying a path to a directory, signifying the root of
  a filesystem hierarchy to be watched"; latency is "the number of seconds the
  service should wait ... larger value may result in more effective temporal
  coalescing". Swift signature:
  `FSEventStreamCreate(_ allocator: CFAllocator?, _ callback: FSEventStreamCallback, _ context: UnsafeMutablePointer<FSEventStreamContext>?, _ pathsToWatch: CFArray, _ sinceWhen: FSEventStreamEventId, _ latency: CFTimeInterval, _ flags: FSEventStreamCreateFlags) -> FSEventStreamRef?`.
  `FSEventStreamCallback` is
  `(ConstFSEventStreamRef, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer, UnsafePointer<FSEventStreamEventFlags>, UnsafePointer<FSEventStreamEventId>) -> Void`;
  with `kFSEventStreamCreateFlagUseCFTypes` the paths argument is a `CFArray`
  of `CFString`. `FSEventStreamScheduleWithRunLoop` is **deprecated since
  macOS 13** ("Use FSEventStreamSetDispatchQueue instead"); use
  `FSEventStreamSetDispatchQueue` before `FSEventStreamStart`, and stop with
  `FSEventStreamStop`, `FSEventStreamInvalidate` (only after the queue was
  set; do not set the queue to nil first), `FSEventStreamRelease`.
  `FSEventStreamStart` returns false on failure: "your code should fall back
  to performing recursive scans". `kFSEventStreamEventFlagMustScanSubDirs`:
  rescan the whole subtree (also with `UserDropped`/`KernelDropped`).
  `kFSEventStreamCreateFlagWatchRoot` delivers `RootChanged` (event id 0,
  path the watched path) when the watched folder or a parent is renamed or
  deleted. The Swift constants are `Int` (`var kFSEventStreamCreateFlagFileEvents: Int`),
  so they are converted: `FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)`
  and `flags[i] & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0`.
- **Sandbox.** Apple's forum thread 778846 (a sandboxed app watching a
  user-selected folder with FSEvents; DTS replied) shows FSEvents in use on a
  security-scoped folder; the caveats raised are that FSEvents is path-based,
  so after the root is renamed the stream must be recreated on the newly
  resolved path, and the security scope is tied to the path. Apple's
  sandbox documentation says a granted folder extends to its contents
  recursively. Nothing found says FSEvents needs an entitlement; none is
  added. The app holds access to the folder for the life of the process
  (step 12), which covers the stream.

**Chosen: FSEvents**, directory-level (no `FileEvents` flag: one event per
changed directory is all the library needs, and it is far fewer events),
latency 1.0 s, flags `UseCFTypes | WatchRoot`, on a private serial queue, the
watched path being the resolved meetings folder with symlinks resolved. A
`RootChanged` event re-resolves the bookmark and recreates the stream. If the
stream cannot be created or started, the library falls back to polling (a
rescan every 60 s), and it always rescans when the app becomes active.

### 2.4 Probes (Swift 6.0.3, Linux, `-swift-version 6`)

- `URL(fileURLWithPath: "/a/b/x", isDirectory: true).standardizedFileURL.path`
  is `/a/b/x` (no trailing slash), while `absoluteString` ends in `/`. The
  pointer line therefore appends `/` to `.path`.
- `URL(fileURLWithPath: "/a/b/x/").standardizedFileURL.pathComponents` is
  `["/", "a", "b", "x"]`: a trailing slash in an FSEvents path disappears in
  `pathComponents`, so the classifier compares components.
- `FileManager.moveItem` to a path whose parent does not exist fails
  (`NSCocoaErrorDomain` 4) on Linux as on Darwin. Nothing in this step moves
  into a new parent: deletion renames within the meeting's own parent.

### 2.5 Dead ends

- `NSFilePresenter`, per-folder dispatch sources: see 2.3.
- Adding cases to `MeetingEditError`: breaks `MeetingRenameTests`'
  `allCases.count` check (an existing test). Use `MacMeetingEditError`.
- Changing `MeetingSearchRow.id` to the key: `MeetingSearchRowsTests` and the
  iPhone use it as the folder name. Add `key` instead.
- Checking "is it transcribing" with `items()` or `hasWork` and then deleting:
  a pass can spawn a job between the two. The reservation must be one actor
  call (5.6).
- SwiftUI `Text` with a string literal parses Markdown; `Text(verbatim:)` and
  the `NSTextView` wrapper are the only ways user or earmark text is shown.
- `NSTextView` with default settings in a text view created by Interface
  Builder or `NSTextView.scrollableTextView()` may have automatic link
  detection or data detection depending on user defaults; set every flag
  explicitly (5.9).

### 2.6 Not checkable here

Everything under `apps/macOS` and `apps/Shared` compiles only on CI's macOS
job. FSEvents behaviour in the App Sandbox on a security-scoped folder, the
Finder reveal, the pasteboard and the look of the window are device checks
(section 7). The FSEvents API shapes above come from Apple's DocC JSON, not
from a compiler.

## 3. Files

### EarshotCore, `Sources/EarshotCore/`

| File | Change |
|---|---|
| `MacMeetingsLocation.swift` | New. Keys, key parsing, key to folder, leftover sweep over the three locations. |
| `MacLibrary.swift` | New. `MacLibrarySection`, `MacLibrarySidebarItem`, `MacLibraryRow`. |
| `MacMeetingDetail.swift` | New. `MacMeetingDetail`, `TranscriptContent`, `NotesContent`. |
| `RecordingPointer.swift` | New. The `**Recording**:` line. |
| `LibraryChanges.swift` | New. `LibraryEvent`, `LibraryEventFlags`, `LibraryChanges.from(_:root:)`. |
| `MacMeetingEditor.swift` | New. `MacMeetingEditError`, `MacMeetingEditor` (rename, delete, refusals). |
| `MeetingLocator.swift` | New. `MeetingLocator` with `.phone(root:)` and `.mac(root:)`. |
| `PhoneSummarizer.swift` | Change. Environment holds a `MeetingLocator` and `passResumesOnlyAppJobs`; the summarizer works by key. Existing initializer unchanged in signature. |
| `SummaryStatus.swift` | Change. `SummaryStatus.text(for:)`, `rowText(hasNotes:platform:)`, `SummaryProblem.hint(for:)`, `displayLines(for:)`, `SummaryPanel.init(status:hasNotes:platform:)`. Existing members unchanged. |
| `SummaryFailure.swift` | Change. `SummaryFailureReason.hint(for:)`. |
| `MacTranscriber.swift` | Change. `reserveForDeletion(id:)`, `endReservation(id:)`, and the pass and spawn paths honour reservations. |
| `RecordingDelivery.swift` | Change. Public `isDelivering(folderName:destination:staging:)`. |
| `MeetingSearchRows.swift` | Change. `MeetingSearchRow` gains `key` and `context` (defaulted init parameters); `rows(from:)` fills them. |

### EarshotCore tests, `Tests/EarshotCoreTests/` (all new; no existing test file is edited)

`MacMeetingsLocationTests.swift`, `MacLibrarySectionTests.swift`,
`MacLibraryRowTests.swift`, `MacMeetingDetailTests.swift`,
`RecordingPointerTests.swift`, `LibraryChangesTests.swift`,
`MacMeetingRenameTests.swift`, `MacMeetingDeleteTests.swift`,
`MacTranscriberReservationTests.swift`, `MacSummarizerTests.swift`,
`MacSearchRowsTests.swift`, and `Support/MacLibraryFixtures.swift` (shared
builders: a CLI call meeting with `.wav` audio and an old transcript, a
`transcript.md`-only meeting, a staged recording with a delivery marker, a
`PhoneSummarizer` over a Mac root with a recording status log). Reuse
`FakeTransport`, `FakeClock`, `MemoryLogSink`, `LibraryFixtures`,
`MacTranscriberHarness`, `RepoFiles`, `TestEnv` as they are.

### Mac app (CI compiles), `apps/macOS/App/`

| File | Change |
|---|---|
| `Library/MacLibraryModel.swift` | New. `@MainActor @Observable` wiring: scan, sections, rows, selection, detail, search, summarizer, editor, watcher, pasteboard, Finder. |
| `Library/MacLibraryView.swift` | New. `NavigationSplitView`: sidebar, list (with `.searchable`), detail. |
| `Library/MeetingDetailView.swift` | New. Header, status, Transcript/Notes picker, toolbar, confirmation, rename sheet. |
| `Library/RenameMeetingSheet.swift` | New. Title field, Save enabled only for a valid title. |
| `Library/PlainTextView.swift` | New. `NSViewRepresentable` read-only plain `NSTextView`. |
| `Library/FolderWatcher.swift` | New. FSEvents stream wrapper; the only file that imports CoreServices. |
| `Library/LibraryDebugSupport.swift` | New, `#if DEBUG`. Foundation-typed `forTesting` factory and test accessors. |
| `Transcription/TranscriptionListView.swift` | Change. Remove `TranscriptionListView`; keep `TranscriptionRowView` and `TranscriptionMenuSection`. |
| `Transcription/MacTranscriptionModel.swift` | Change. `row(id:)`, `deletions` exposed, `onRowDone` hook. |
| `MacAppDelegate.swift` | Change. Owns `library: MacLibraryModel`, wires it after the transcription model. |
| `EarshotMacApp.swift` | Change. Injects the library into the environment; window minimum 820 x 520. |

### Shared (CI compiles)

| File | Change |
|---|---|
| `Shared/Sources/RootView.swift` | Change. The Mac ready branch shows `MacLibraryView()` instead of `TranscriptionListView()`. |

### Mac tests (CI), `apps/macOS/Tests/`

`LibraryWiringTests.swift`, `PlainTextViewTests.swift`,
`FolderWatcherTests.swift` (new).

### Docs

`apps/DESIGN.md`: new 4.12; 4.11's last status sentence (done by the
planner, see section 8). `apps/PLAN.md` status is the orchestrator's.

## 4. Interfaces

All new EarshotCore types are `public`, `Sendable`, Foundation only.

### 4.1 `MacMeetingsLocation.swift`

```swift
public enum MacMeetingsLocation {
    /// MacTranscriptionItem.key(for:): "business/<name>", "personal/<name>" or "<name>".
    public static func key(for entry: LibraryEntry) -> String
    public static func key(folderName: String, context: MeetingContext?) -> String

    /// nil unless: an optional "business/" or "personal/" prefix, then a name that is
    /// not empty, has no "/" and no NUL, does not start with ".", and (with no prefix)
    /// is not "business" or "personal".
    public static func parse(_ key: String) -> (context: MeetingContext?, name: String)?

    /// root[/context]/name as a MeetingFolder when parse succeeds and it is an existing directory.
    public static func folder(key: String, in root: URL) -> MeetingFolder?

    /// MeetingDeletion.sweepLeftovers in root, root/business and root/personal.
    public static func sweepDeletionLeftovers(in root: URL)
}
```

### 4.2 `MacLibrary.swift`

```swift
public enum MacLibrarySection: String, Sendable, Hashable, CaseIterable {
    case all, business, personal, other
    /// "All meetings", "Business", "Personal", "Other".
    public var title: String
    /// all: any; business/personal: that context; other: context == nil.
    public func contains(_ entry: LibraryEntry) -> Bool
}

public struct MacLibrarySidebarItem: Sendable, Equatable, Identifiable {
    public let section: MacLibrarySection
    public let count: Int
    public var id: MacLibrarySection { section }
    /// all, business, personal always; other only when its count > 0. In that order.
    public static func items(for scan: LibraryScan) -> [MacLibrarySidebarItem]
}

public struct MacLibraryRow: Sendable, Equatable, Identifiable {
    public let id: String              // MacMeetingsLocation.key
    public let folderName: String
    public let title: String           // entry.title ?? folderName (user text, verbatim)
    public let context: MeetingContext?
    public let startedAt: Date?
    public let durationText: String    // RecordingTimeText.elapsed, "" when unknown
    public let hasTranscript: Bool     // transcript.json is a file
    public let hasNotes: Bool

    /// Scan order (newest first), entries of `section` only.
    public static func rows(from scan: LibraryScan, section: MacLibrarySection) -> [MacLibraryRow]

    /// The row's one status line (5.3).
    public func statusText(transcription: TranscriptionStatus?, summary: SummaryStatus) -> String
    /// True when the line comes from a .failed status.
    public func statusIsFailure(transcription: TranscriptionStatus?, summary: SummaryStatus) -> Bool

    public static let notTranscribedText = "Not transcribed"
}
```

### 4.3 `MacMeetingDetail.swift`

```swift
public enum TranscriptContent: Sendable, Equatable {
    case none
    case page(TranscriptPage)
    /// transcript.md verbatim (transcript.json missing or unreadable).
    case markdown(String)
    case unreadable
    /// page: TranscriptPage.plainText; markdown: the text; none: noTranscriptText;
    /// unreadable: unreadableText.
    public var displayText: String
    public static let noTranscriptText = "There is no transcript yet."
    public static let unreadableText = "The transcript could not be read."
    public var hasTranscript: Bool    // page or markdown
}

public enum NotesContent: Sendable, Equatable {
    case none, text(String), unreadable
    public static let noNotesText = "There is no summary yet."
    public static let unreadableText = "The summary could not be read."
    public var displayText: String
    public var hasNotes: Bool          // text
}

public struct MacMeetingDetail: Sendable, Equatable {
    public let key: String
    public let folderName: String
    public let title: String           // entry.title ?? folderName
    public let context: MeetingContext?
    public let startedAt: Date?
    public let durationText: String
    public let transcript: TranscriptContent
    public let notes: NotesContent
    /// transcript.json's channelSkipNotices messages; [] otherwise.
    public let notices: [String]
    public let recordingPointer: String
    public let folderURL: URL

    /// nil when the key does not parse or the folder is not a meeting directory.
    public static func load(key: String, root: URL, timeZone: TimeZone) -> MacMeetingDetail?
}
```

### 4.4 `RecordingPointer.swift`

```swift
public enum RecordingPointer {
    public static let prefix = "**Recording**: "
    /// prefix + folder.standardizedFileURL.path + "/". No newline.
    public static func line(for folder: URL) -> String
}
```

### 4.5 `LibraryChanges.swift`

```swift
public struct LibraryEventFlags: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int)
    public static let mustScanSubDirs = LibraryEventFlags(rawValue: 1 << 0)
    public static let eventsDropped   = LibraryEventFlags(rawValue: 1 << 1)  // user or kernel dropped
    public static let rootChanged     = LibraryEventFlags(rawValue: 1 << 2)
}

public struct LibraryEvent: Sendable, Equatable {
    public let path: String
    public let flags: LibraryEventFlags
    public init(path: String, flags: LibraryEventFlags = [])
}

public struct LibraryChanges: Sendable, Equatable {
    public var rootChanged: Bool      // resolve the bookmark again, new stream
    public var everything: Bool       // rescan and reload whichever meeting is open
    public var listChanged: Bool      // rescan
    public var meetings: Set<String>  // keys whose folders changed
    public init(rootChanged: Bool = false, everything: Bool = false, listChanged: Bool = false,
                meetings: Set<String> = [])
    public static let none: LibraryChanges
    public var isEmpty: Bool          // nothing set
    public func affects(key: String) -> Bool   // everything || meetings.contains(key)
    /// Rules in 5.8; results of all events merged.
    public static func from(_ events: [LibraryEvent], root: URL) -> LibraryChanges
}
```

### 4.6 `MacMeetingEditor.swift`

```swift
public enum MacMeetingEditError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, beingTranscribed,
         noRecord, emptyTitle, couldNotSave, couldNotDelete
    public var message: String              // texts in 5.7
    public init(_ error: MeetingEditError)  // same-named case
}

public struct MacMeetingEditor: Sendable {
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer,
                deletions: EarmarkDeletionQueue)

    /// Refusals that read only the disk, in the order of 5.6 (no transcription check).
    public func deletionRefusal(key: String) -> MacMeetingEditError?
    /// Rename (5.5). Returns the stored title. Throws MacMeetingEditError.
    @discardableResult public func rename(key: String, to title: String) throws -> String
    /// Delete (5.6). Returns the queued job ids. Throws MacMeetingEditError.
    @discardableResult public func delete(key: String) async throws -> [JobID]
}
```

### 4.7 `MeetingLocator.swift` and `PhoneSummarizer` changes

```swift
public struct MeetingLocator: Sendable {
    public let root: @Sendable () async -> URL?
    public let key: @Sendable (LibraryEntry) -> String
    public let folder: @Sendable (String, URL) -> MeetingFolder?
    public init(root: @escaping @Sendable () async -> URL?,
                key: @escaping @Sendable (LibraryEntry) -> String,
                folder: @escaping @Sendable (String, URL) -> MeetingFolder?)
    /// root fixed; key = entry.folder.name; folder = PhoneMeetingsLocation.folder(named:in:).
    public static func phone(root: URL) -> MeetingLocator
    /// key = MacMeetingsLocation.key(for:); folder = MacMeetingsLocation.folder(key:in:).
    public static func mac(root: @escaping @Sendable () async -> URL?) -> MeetingLocator
}
```

`PhoneSummarizerEnvironment`:

- The stored `root: URL` is replaced by `public var locator: MeetingLocator`
  and `public var passResumesOnlyAppJobs: Bool`.
- The existing `init(root: URL, clock:, timeZone:, policy:, logger:, makeClient:, statusChanged:, notesWritten:)`
  keeps its exact signature and sets `locator = .phone(root: root)`,
  `passResumesOnlyAppJobs = false`. The iOS app and `SummaryHarness` compile
  unchanged.
- A new `init(locator: MeetingLocator, passResumesOnlyAppJobs: Bool, clock:, timeZone:, policy: = JobRunnerPolicy(), logger:, makeClient:, statusChanged:, notesWritten:)`.

`PhoneSummarizer`: the `folderName` parameters and the `String` in
`statusChanged`/`notesWritten`/`statuses()` are now "the meeting's key" (the
folder name on the iPhone); labels stay (`summarize(folderName:)`,
`forget(folderName:)`), doc comments say "key". Add
`public typealias MeetingSummarizer = PhoneSummarizer` for the Mac's
readability (optional).

### 4.8 `MacTranscriber` additions

```swift
/// False when a job, finish or retry task runs for `id`; else marks it reserved
/// (passes leave it alone) and returns true. Idempotent while reserved.
public func reserveForDeletion(id: String) -> Bool
/// Removes the reservation. A no-op when there is none.
public func endReservation(id: String)
```

### 4.9 `RecordingDelivery` addition

```swift
/// True when a staged recording of `destination` holds a `.earshot-delivering`
/// marker naming `folderName` (markedName's rules): the meeting has been placed
/// but its staged source is not yet removed.
public static func isDelivering(folderName: String, destination: RecordingDestination,
                                staging: MacRecordingStaging) -> Bool
```

Every staged recording counts, finished or not (`staging.recordings()`
filtered by `destination`).

### 4.10 `MeetingSearchRow`

Adds `public let key: String` and `public let context: MeetingContext?`. The
initializer gains `key: String? = nil, context: MeetingContext? = nil` at the
end (`key ?? folderName`). `rows(from:)` passes
`MacMeetingsLocation.key(for: entry)` and `entry.context`. `id` stays the
folder name.

### 4.11 Summary wording (`SummaryStatus.swift`, `SummaryFailure.swift`)

- `SummaryFailureReason.hint(for platform: AppPlatform) -> String`: iPhone is
  `hint`; Mac: `.cutOff` "Ask the person who runs earmark to raise the summary
  length limit, then click Summarize again."; `.other` "Click Summarize to try
  again. If it keeps failing, tell the person who runs earmark."; others as
  `hint`.
- `SummaryProblem.hint(for:)`: `.earmark(f)` gives `f.reason.hint(for:)`;
  Mac `.transcriptUnreadable` and `.unexpected` "Click Summarize to try
  again."; Mac `.couldNotSave` "Free some space and click Summarize again.";
  `.transcriptEmpty` as `hint`. `displayLines(for:)` as `displayLines` with
  `hint(for:)`.
- `SummaryStatus.text(for:)`: Mac `.waitingForEarmark(.unreachable)` is
  "Summary waiting for earmark. earshot tries again every few minutes.";
  everything else as `text`. `rowText(hasNotes:platform:)` likewise.
- `SummaryPanel.init(status:hasNotes:platform:)`; the existing
  `init(status:hasNotes:)` calls it with `.iPhone`. `statusText` uses
  `text(for:)`, `failureLines` uses `displayLines(for:)`.

### 4.12 App layer

`MacLibraryModel` (`@MainActor @Observable final class`), read by the views:

```swift
var sidebar: [SidebarEntry]            // title, count, section raw value
var section: String                    // selected section raw value, default "all"
var rows: [Row]                        // id, title, contextName, dateText, durationText, statusText, isFailure
var searchText: String
var isSearching: Bool
var searchRows: [SearchRow]            // id (key), title, contextName, dateText, snippet, countText
var searchSummary: String
var selection: String?                 // key
var detail: Detail?                    // Foundation-typed copy of MacMeetingDetail + panel fields
var message: String?                   // the last refusal or failure, shown in an alert
func start()                           // observers, first refresh, first summary pass, watcher
func refresh()                         // coalesced rescan
func search() async
func select(_ key: String?)
func summarize(key: String)
func retryTranscription(key: String)
func rename(key: String, to title: String) async -> Bool
func delete(key: String) async -> Bool
func revealInFinder(key: String)
func copyRecordingPointer(key: String)
func canRename(_ text: String) -> Bool  // MeetingRename.validated != nil
```

`FolderWatcher`:

```swift
final class FolderWatcher: @unchecked Sendable {
    /// nil when the stream cannot be created or started.
    init?(path: String, latency: Double = 1.0,
          handler: @escaping @Sendable ([(path: String, mustScanSubDirs: Bool, dropped: Bool, rootChanged: Bool)]) -> Void)
    func stop()      // Stop, Invalidate, Release; idempotent; also from deinit
}
```

The handler is called on the watcher's private serial queue with
Foundation-only values; the model converts them to `LibraryEvent` and hops to
the main actor. The context's `info` is `Unmanaged.passUnretained(self)`; the
callback is a non-capturing closure literal that recovers the watcher and
calls its handler; the paths come from
`Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray`
cast to `[String]`.

`MacTranscriptionModel` additions: `func row(id: String) -> Row?`;
`let deletions: EarmarkDeletionQueue` (the queue `make` builds, now stored);
`@ObservationIgnored var onRowDone: (@MainActor (String) -> Void)?`, called
from `apply` when an item becomes `.done`.

`LibraryDebugSupport.swift` (`#if DEBUG`), Foundation-typed:

```swift
static func forTesting(meetingsRoot: URL, applicationSupport: URL, host: String,
                       protocolClasses: [AnyClass], token: String,
                       pasteboardName: String) -> MacLibraryModel
func refreshAndWaitForTesting() async
func waitForSummariesForTesting() async
var rowTitlesForTesting: [String]
var detailTranscriptForTesting: String?
var detailNotesForTesting: String?
var pasteboardStringForTesting: String?
```

The test model has its own `MacTranscriber` (from
`MacTranscriptionModel.forTesting`) and summarizer, `isReady` always true, no
watcher (the watcher is tested on its own).

## 5. Behaviour and edge cases

### 5.1 Keys

`parse("business/2026-11-28_090000_x")` is `(.business, "2026-...")`;
`parse("2026-11-28_090000_x")` is `(nil, ...)`. Refused: `""`, `"business/"`,
`"business"`, `"personal"`, `".x"`, `"business/.x"`, `"a/b"`,
`"business/a/b"`, `"other/x"`, any NUL. `folder(key:in:)` also needs an
existing directory (a file of that name gives nil). Every key from the views
goes through `folder(key:in:)` or `MacMeetingDetail.load`, never string
concatenation.

### 5.2 Sections

`items(for:)` counts entries per section; `all` counts every entry. `other`
appears only when some entry has `context == nil`. If the selected section
disappears (Other emptied), the model selects `all`.

### 5.3 Row status line (first rule wins)

1. A transcription status that is not nil, `.notNeeded` or `.done`:
   `status.text(for: .mac)`; failure when `.failed`.
2. A summary status other than `.none`: `summary.text(for: .mac)`; failure
   when `.failed`.
3. `!hasTranscript`: "Not transcribed".
4. `hasNotes`: "Summarized".
5. `""`.

### 5.4 Detail

`load(key:root:timeZone:)`: `folder(key:in:)`, then
`MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone:).entry(for:context:)`;
nil when either fails. Transcript: `readTranscript()` gives `.page(TranscriptPage(document:folderName:))`;
nil (no `transcript.json`) or a throw falls back to `transcript.md` read as
UTF-8 (`String(decoding:as:)` only when it is valid UTF-8; otherwise
`.unreadable`) giving `.markdown(text)`; no `transcript.md` gives `.none` when
there was no json and `.unreadable` when the json was unreadable. Notes:
`readNotes()` gives `.text`, nil `.none`, a throw `.unreadable`. Notices only
from a readable `transcript.json`. Title comes from `meeting.json` (the
entry), not from the transcript, so a renamed meeting shows its new title.
Speakers are shown by `TranscriptPage`'s rule (more than one distinct
speaker), labels verbatim (`REMOTE-1`, `REMOTE-2`, `YOU`, names the CLI's
`attribute` wrote). Nothing is parsed as Markdown, HTML or links in Core;
text is passed through byte for byte.

### 5.5 Rename

`rename(key:to:)`: `folder(key:in:)` nil gives `.notFound`; the entry is
inspected and `LibraryPending.isStillRecording(entry, now: clock.now(), recording: [])`
gives `.stillRecording`; then `MeetingRename.rename(folder, to:)` with its
errors mapped by `MacMeetingEditError.init(_:)`. It writes only
`meeting.json` (atomically, every other field in place). It does not touch
`.earmark.json`, the folder name, `transcript.*` or `notes.md`. Rename is
allowed while a job runs: `MacTranscriber` reads `profile` from the rewritten
file (kept) and the request key reads only the audio files' names, sizes and
mtimes. After a rename the model refreshes and, if searching, searches again.

### 5.6 Delete

`deletionRefusal(key:)`, first match:

1. `folder(key:in:)` nil: `.notFound`.
2. `RecordingFinisher.isUnfinished(folder)`: `.stillRecording`.
3. The entry is still recording by 4.6's rule: `.stillRecording`.
4. `RecordingDelivery.isDelivering(folderName:destination: RecordingDestination(context), staging:)`:
   `.beingDelivered`.

`delete(key:)`:

1. `deletionRefusal` (throw it).
2. `await transcriber.reserveForDeletion(id: key)`; false gives
   `.beingTranscribed`.
3. From here every exit (success or throw) calls
   `await transcriber.endReservation(id: key)` (explicit calls on each path;
   no `defer` with `await`).
4. `await summarizer.forget(folderName: key)` (cancels its task, drops its
   status).
5. `try await MeetingDeletion.delete(folder, queue: deletions)`;
   `MeetingEditError` mapped; anything else `.couldNotDelete`.
6. End the reservation; return the ids.

The app then runs a transcription pass (it drains the queue, 4.11) and a
library refresh. The reservation is released after the folder is gone, so the
next pass does not see it and removes any row it had. A delete refused at
step 2 or 4 leaves nothing changed. The model asks for confirmation before
calling it: title "Delete “<title>”?" (title verbatim via
`Text(verbatim:)`), message "The meeting folder, with its audio, transcript
and notes, is removed. This cannot be undone.", buttons Delete (destructive)
and Cancel.

### 5.7 Mac messages (`MacMeetingEditError.message`)

| Case | Text |
|---|---|
| notFound | This meeting is no longer in the meetings folder. |
| stillRecording | This meeting is still being recorded. Try again when the recording has stopped. |
| beingDelivered | earshot is still moving this recording into the meetings folder. Try again in a moment. |
| beingTranscribed | This meeting is being transcribed. Try again when it is finished. |
| noRecord | This meeting's details could not be read, so it cannot be renamed. |
| emptyTitle | Enter a title. |
| couldNotSave | earshot could not save the new title. |
| couldNotDelete | earshot could not delete the meeting. |

`init(_ e: MeetingEditError)` maps same-named cases one to one.

### 5.8 `LibraryChanges.from(_:root:)`

Root components are `root.standardizedFileURL.pathComponents`; each event
path is `URL(fileURLWithPath: path).standardizedFileURL.pathComponents`. Per
event, first rule wins; the results are merged (booleans or'ed, meeting sets
united):

1. `.rootChanged`: `rootChanged`, `everything`.
2. `.mustScanSubDirs` or `.eventsDropped`: `everything`.
3. Path not equal to or under the root: `everything`.
4. Relative components `[]` (the root): `listChanged`.
5. First relative component starts with `.`: nothing.
6. First is `business` or `personal`: with one component, `listChanged`; a
   second that starts with `.`: nothing; else key `"<ctx>/<second>"` into
   `meetings` and `listChanged`.
7. Else key = first component into `meetings`, and `listChanged`.

Deeper paths map to their meeting (first one or two components). The app
passes the watched path with symlinks resolved as `root`, so a `/private/var`
style prefix matches.

### 5.9 Plain text (`PlainTextView`)

An `NSScrollView` holding an `NSTextView` made in code with: `isEditable =
false`, `isSelectable = true`, `isRichText = false`, `importsGraphics =
false`, `allowsImageEditing = false`, `isAutomaticLinkDetectionEnabled =
false`, `isAutomaticDataDetectionEnabled = false`,
`isAutomaticTextReplacementEnabled = false`, `isAutomaticQuoteSubstitutionEnabled = false`,
`isAutomaticDashSubstitutionEnabled = false`, `isAutomaticSpellingCorrectionEnabled = false`,
`isContinuousSpellCheckingEnabled = false`, `isGrammarCheckingEnabled = false`,
`enabledTextCheckingTypes = 0`, `usesFindBar = true`, the system body font,
`textContainerInset` 12 pt, width tracking the scroll view. The text is set
only with `textView.string = text` when it differs (keeps the scroll position
on an unchanged reload). No `NSAttributedString`, no `.link` attribute, no
Markdown, HTML or `AttributedString(markdown:)` anywhere in the library.

### 5.10 The model

- **Refresh** (`refresh()`): if a scan is running, set a rerun flag and
  return. Otherwise, with `root = app.services.meetingsFolder.current`
  (nil: clear rows, return): in a detached task, sweep `.deleting-*`
  leftovers (`MacMeetingsLocation.sweepDeletionLeftovers`), then `scan()`
  (with `isCancelled`). Back on the main actor: sidebar, rows of the section,
  drop the selection if its key is gone (detail shows "This meeting is no
  longer in the meetings folder."), reload the detail if its key is still
  present; if `rootChanged` or the watched path differs from
  `root.resolvingSymlinksInPath().path`, restart the watcher. Then run again
  once if the flag was set. A scan error leaves the rows as they were.
- **Triggers**: `start()` (when `app.screen == .ready`), app activation,
  the recorder's delivery pass (chained after the transcription model's hook:
  `let previous = recorder.onDeliveryPassFinished; recorder.onDeliveryPassFinished = { previous?(); library?.refresh() }`),
  `transcription.onRowDone`, the summarizer's `notesWritten`, after rename and
  delete, watcher events, and the 60 s fallback timer only while no watcher
  runs.
- **Watcher events**: build `LibraryChanges`; empty: nothing. `rootChanged`:
  `app.services.meetingsFolder.usableRoot()`; nil calls
  `app.meetingsFolderLost()` and stops the watcher; else refresh (which
  starts a new stream). Otherwise `listChanged || everything`: refresh;
  `affects(selection)`: reload the detail. Reloading the detail is a detached
  `MacMeetingDetail.load`.
- **Search**: as the iPhone's `LibraryModel.search()` (250 ms pause that the
  next keystroke cancels, detached `MeetingSearchRows.search(text, root:, timeZone:, isCancelled:)`),
  rows by `key`. Selecting a search row selects that key; the detail opens.
- **Summaries**: one `PhoneSummarizer` with
  `MeetingLocator.mac(root: { await MainActor.run { app.services.meetingsFolder.current } })`,
  `passResumesOnlyAppJobs: true`, `SystemClock()`, `.current`, and a
  `makeClient` like `MacTranscriptionModel.live`'s (its own
  `TokenRejectionWatch` over `URLSessionTransport()` whose handler calls
  `app.tokenRejected()` on the main actor). Statuses come back through a
  `LibraryRelay` (`@unchecked Sendable`, lock-protected weak model, as
  `TranscriptionRelay`). Passes: in `start()`, on activation, on
  `NSWorkspace.didWakeNotification`, and every 300 s (a loop with
  `Task.sleep`, app layer) when any status is
  `.waitingForEarmark(.unreachable)`. Summarize is enabled when the detail
  has a transcript and `SummaryPanel(..., platform: .mac).showsSummarize`.
- **Transcription**: rows and detail read `transcription.row(id:)`; Retry
  calls `transcription.retry(id:)`.
- **Editor**: one `MacMeetingEditor` built per call with the current root,
  `MacRecordingStaging(applicationSupport:)`, `transcription.transcriber`,
  the summarizer and `transcription.deletions`; `rename`/`delete` run in a
  detached task; a thrown `MacMeetingEditError` sets `message` (shown in an
  alert with OK); on success the model refreshes, searches again if
  searching, and after a delete calls `transcription.runPass()` and clears the
  selection.
- **Reveal**: `NSWorkspace.shared.activateFileViewerSelecting([detail.folderURL])`
  for the key's folder (resolved through `folder(key:in:)`).
- **Copy pointer**: `pasteboard.clearContents()`,
  `pasteboard.setString(RecordingPointer.line(for: folder.url), forType: .string)`.
  `pasteboard` is `NSPasteboard.general` in the app and a named pasteboard in
  tests, set at init.
- **Logging**: only `AppLogger.app("library")`, fixed text and counts
  ("library scan found N meetings", "folder watcher could not start"); never
  a path, title, key, query or text.

### 5.11 Views

- `MacLibraryView`: `NavigationSplitView` with the sidebar
  (`List(selection:)` of sections: title and count), the content column (a
  `List(selection:)` of rows, or of search rows while searching, with the
  search summary above them; `.searchable(text:placement: .toolbar)`), and the
  detail (`MeetingDetailView`, or "Select a meeting." when nothing is
  selected). Each row: title (`Text(verbatim:)`, "Untitled" when empty), date
  and duration, context name, status line (red when failure). Context menu
  per row: Summarize, Rename…, Copy Recording Pointer, Reveal in Finder,
  Delete…. Above the list, step 19's recorder notices are not repeated.
- `MeetingDetailView`: header (title, date, duration, context, the
  transcription status line with Retry when it can retry, the skip notices,
  the summary status or failure lines), a segmented `Picker` Transcript /
  Notes, then `PlainTextView` with `transcript.displayText` or
  `notes.displayText`. Toolbar: Summarize (title from `SummaryPanel`,
  disabled while working or without a transcript), Rename…, Delete…, Reveal
  in Finder, Copy Recording Pointer. Delete uses `.confirmationDialog`;
  Rename opens `RenameMeetingSheet` (text field prefilled with the title,
  Save disabled while `!model.canRename(text)`, Cancel).
- Every string that comes from a file or earmark is `Text(verbatim:)` or
  `PlainTextView`. Fixed labels may be literals.

### 5.12 Things not to do

- No `try` inside `#require`/`#expect` (assign first, then expect).
- No string interpolation in test trait comments (`.disabled("...")`,
  `.timeLimit` reasons).
- No captured `var` in a `@Sendable` closure (copy to a `let`).
- No `@MainActor static let` and no default-argument closure that awaits a
  nonisolated async function.
- No symbol unavailable on macOS; no `FSEventStreamScheduleWithRunLoop`
  (deprecated), no `NSFilePresenter`.
- Logging only through `AppLogger`; no `print`, `NSLog`, `os_log`, `Logger(`.
- Never write the words the config scan forbids (see
  `apps/ci/apple_config.py`, `FORBIDDEN_CONFIG_WORDS`) in any file, comments
  included.
- Tests wait for asynchronously recorded state (status logs, `waitForIdle`,
  `waitForStatus`), never assume the order of a progress stream.
- No sleeps or sockets in EarshotCore tests; time is `FakeClock`.
- No change under `bin/`, `python/`, `tests/`, `etc/`, `install.sh`,
  `.github/`, entitlements or `PrivacyInfo.xcprivacy`.

## 6. Tests

Shared fakes stay in `Tests/EarshotCoreTests/Fakes`; new builders go in
`Support/MacLibraryFixtures.swift`. Every Core test below uses temporary
directories, `FakeTransport` and `FakeClock`.

### 6.1 Brief criteria

| Criterion | Tests |
|---|---|
| Sidebar of contexts, list, detail with transcript and notes | `MacLibrarySectionTests`: `itemsListAllBusinessPersonalInOrder`, `otherAppearsOnlyWithRootMeetings`, `countsEachSection`, `sectionFiltersEntries`. `MacLibraryRowTests`: `rowsFollowScanOrderWithinSection`, `titleFallsBackToFolderName`. `MacMeetingDetailTests`: `transcriptFromJSONAsPlainLines`, `notesVerbatim`, `titleComesFromMeetingJSON`. App: `LibraryWiringTests.cliMeetingAppearsWithTranscriptAndNotes`. |
| Search across all meetings | `MacSearchRowsTests`: `searchFindsMeetingsInEveryContext`, `rowsCarryKeyAndContext`, `sameFolderNameInTwoContextsGivesTwoKeys`. |
| Summarize | `MacSummarizerTests`: `summarizeFindsAContextMeetingByKey`, `sameFolderNameInTwoContextsKeptApart`, `noRootMeansNoPass`, `macPassLeavesCLISummaryStateAlone`, `phonePassStillResumesCLISummaryState`, `macPassResumesAppSummaryState`, `clickWordingOnMac`. App: `LibraryWiringTests.summarizeWritesNotesShownInTheDetail`. |
| Rename | `MacMeetingRenameTests`: `renameRewritesTitleOnly`, `renameOfMissingFolderIsNotFound`, `renameRefusedWhileCLIStillRecording`, `renameWithoutMeetingJSONIsNoRecord`, `renameKeepsTheRunningTranscriptionJob` (MacTranscriberHarness: a `call` slot saved `waiting` with a job id; rename; pass; the next request is `GET /v1/jobs/<id>`, no `POST`, and the job state's key is unchanged). App: `LibraryWiringTests.renameChangesTheListTitle`. |
| Delete with confirmation, rules of step 15 | `MacMeetingDeleteTests`: `deleteQueuesJobIDsThenRemovesFolder`, `deleteOfMissingFolderIsNotFound`, `deleteRefusedWhileUnfinishedMarkerExists`, `deleteRefusedWhileCLIStillRecording`, `deleteRefusedWhileDelivering`, `deleteAllowedWhenMarkerNamesAnotherFolder`, `deleteAllowedWhenMarkerIsForAnotherDestination`, `deleteRefusedWhileTranscribing`, `deleteForgetsTheSummaryJob` (a summary task waiting on the clock; after delete its job id is in the queue and no status remains), `refusedDeleteEndsTheReservation`, `successfulDeleteEndsTheReservation`. `MacTranscriberReservationTests`: `reserveFailsWhileAJobRuns`, `passLeavesAReservedMeetingAlone`, `endReservationLetsThePassStartIt`, `reserveTakenDuringAnAwaitStopsTheSpawn` (reserve from the `itemChanged` callback of the `.uploading` status, which `start` awaits before `spawn`; no `POST` follows). `RecordingDeliveryTests` is not edited; `MacMeetingDeleteTests.isDeliveringReadsTheMarker` covers the new query. App: `LibraryWiringTests.deleteRemovesTheFolder`; the confirmation is a device check. |
| Reveal in Finder | Device check (7.3). |
| Copy recording pointer | `RecordingPointerTests`: `lineIsPrefixPathAndSlash`, `contextFolderIsInThePath`, `spacesAndUnicodeKeptVerbatim`, `noTrailingNewline`, `cliPrintsTheSameLine` (reads `bin/earshot` through `RepoFiles` and expects the exact text `echo "**Recording**: ${MEET_DIR}/"`). `MacMeetingDetailTests.detailCarriesThePointer`. App: `LibraryWiringTests.copyPointerPutsTheLineOnThePasteboard`. |
| CLI meetings: `.wav`, older transcripts, `REMOTE-N` | `MacLibraryRowTests.cliWavMeetingShowsDurationFromHeader`, `cliMeetingWithoutMeetingJSONUsesFolderName`. `MacMeetingDetailTests`: `remoteNumberedSpeakersShownVerbatim` (an old whisperx-style `transcript.json` with `REMOTE-1`, `REMOTE-2`, `YOU`, `words`, `diarization`, no `channels`), `markdownOnlyMeetingShowsTranscriptMarkdown`, `unreadableJSONFallsBackToMarkdown`, `unreadableJSONWithoutMarkdownIsUnreadable`, `noTranscriptSaysSo`. App: `LibraryWiringTests.cliMeetingAppearsWithTranscriptAndNotes` uses the same CLI fixture (`.wav`, `REMOTE-1`). |
| Changes on disk appear without a relaunch | `LibraryChangesTests`: `eventInMeetingFolderNamesItsKey`, `eventInContextMeetingNamesContextKey`, `eventInContextFolderChangesTheList`, `eventAtRootChangesTheList`, `deeperPathMapsToItsMeeting`, `hiddenRootEntryIgnored`, `hiddenContextEntryIgnored`, `trailingSlashIgnored`, `pathOutsideRootReloadsEverything`, `mustScanSubDirsReloadsEverything`, `droppedEventsReloadEverything`, `rootChangedAsksForTheFolderAgain`, `eventsMerge`, `affectsSelectedKey`. App: `FolderWatcherTests.reportsAFolderCreatedInside` (real FSEvents on a temporary folder, waits on a continuation, `.timeLimit(.minutes(1))`, no sleep). Device check 7.3 for another program's change. |
| Text shown as text, nothing executable or a link | `MacMeetingDetailTests.linksMarkdownAndHTMLPassThroughVerbatim` (transcript and notes holding `[x](https://earmark.example.invalid)`, `<script>`, `https://192.0.2.1` come back byte for byte in `displayText`). App: `PlainTextViewTests.textViewIsPlainAndDetectsNothing` (every flag of 5.9), `PlainTextViewTests.urlTextHasNoLinkAttribute` (after setting a string with a URL, the text storage has no `.link` attribute anywhere). Device check: clicking a URL in a transcript does nothing. |

### 6.2 Criteria added by this plan

| Criterion | Tests |
|---|---|
| Keys from the screen cannot reach outside a meeting folder | `MacMeetingsLocationTests`: `keyForEachContext`, `parseAcceptsContextAndRootKeys`, `parseRefusesHiddenSlashNulEmpty`, `parseRefusesContextNamesAtTopLevel`, `parseRefusesUnknownPrefix`, `folderNeedsAnExistingDirectory`. |
| `.deleting-*` leftovers are cleared in all three locations | `MacMeetingsLocationTests.sweepClearsLeftoversInRootAndContexts`, `sweepLeavesOtherHiddenFolders` (`.earshot-incoming-*` stays). |
| Row status precedence | `MacLibraryRowTests`: `activeTranscriptionWins`, `doneTranscriptionFallsThrough`, `summaryStatusWhenNoTranscription`, `notTranscribedWithoutTranscript`, `summarizedWithNotes`, `emptyOtherwise`, `failureFlagFollowsTheChosenStatus`, `macWordingForTranscriptionWait`. |
| Skip notices in the detail | `MacMeetingDetailTests.skipNoticesFromCallTranscript`, `detailIsNilWhenFolderGone`. |
| Mac messages and wording | `MacMeetingDeleteTests.macMessagesForEveryCase` (table of 5.7, `allCases.count == 8`), `mapsEveryMeetingEditError`. `MacSummarizerTests.clickWordingOnMac`, `iPhoneWordingUnchanged`. |
| Existing iPhone behaviour unchanged | The existing suites (`PhoneSummarizer*Tests`, `MeetingSearchRowsTests`, `MeetingRenameTests`, `MeetingDeletionTests`, `SummaryStatusTests`) pass unedited. |

### 6.3 App tests (CI), `apps/macOS/Tests/`

`LibraryWiringTests` (`@MainActor @Suite(.serialized)`), each with its own
temporary meetings folder and application support folder, the step 20 stub
earmark pattern (`StubURLProtocol`, host `earmark.example.invalid`, token
`test-token-not-real-0002`), and a uniquely named pasteboard
(released with `releaseGlobally()` at the end):
`cliMeetingAppearsWithTranscriptAndNotes`, `copyPointerPutsTheLineOnThePasteboard`,
`renameChangesTheListTitle`, `deleteRemovesTheFolder`,
`summarizeWritesNotesShownInTheDetail`. `PlainTextViewTests` and
`FolderWatcherTests` as in 6.1.

## 7. Verification

### 7.1 Sandbox

```
make check
swift build --package-path apps/EarshotCore
swift test --package-path apps/EarshotCore --filter 'MacMeetingsLocationTests|MacLibrarySectionTests|MacLibraryRowTests|MacMeetingDetailTests|RecordingPointerTests|LibraryChangesTests|MacMeetingRenameTests|MacMeetingDeleteTests|MacTranscriberReservationTests|MacSummarizerTests|MacSearchRowsTests'
python3 -I apps/ci/apple_config.py --check
git diff --name-only apps... -- bin python tests etc install.sh .github apps/macOS/Support apps/ci apps/project.yml   # expect nothing
grep -rn "AttributedString(markdown\|NSFilePresenter\|FSEventStreamScheduleWithRunLoop" apps/macOS apps/Shared   # expect nothing
```

The verifier also reads: every view string from a file or earmark goes
through `Text(verbatim:)` or `PlainTextView`; `FolderWatcher.swift` is the
only CoreServices user; no new entitlement; `PrivacyInfo.xcprivacy`
unchanged.

### 7.2 CI's macOS job

`make check-apple` compiles both apps with the new library and runs
`LibraryWiringTests`, `PlainTextViewTests`, `FolderWatcherTests` and the
existing Mac and iPhone suites (the iPhone app is rebuilt against the changed
`PhoneSummarizer` and `MeetingSearchRow`).

### 7.3 Operator, on a Mac (UNVERIFIED until then)

1. Open the earshot window with the existing CLI archive chosen as the
   meetings folder. Expected: the sidebar shows All meetings, Business,
   Personal (and Other only if `~/Notes/meetings` has meetings of its own)
   with counts; the list matches `earshot list`.
2. Open an old CLI call meeting with `.wav` audio and `REMOTE-1` labels.
   Expected: duration shown; transcript lines show `REMOTE-1`, `REMOTE-2`,
   `YOU` verbatim; the notes show as Markdown source.
3. Search a word you know is in an old personal meeting while Business is
   selected. Expected: the personal meeting is found; clicking it opens it.
4. Summarize a transcribed meeting. Expected: "Sending for a summary", then
   the notes appear without a relaunch; quitting during it and reopening
   resumes it.
5. Rename a meeting. Expected: the new title in the list and in
   `meeting.json`; the folder name and `transcript.md` unchanged.
6. Rename a meeting while its transcription shows Waiting or Transcribing.
   Expected: it finishes normally, with no second upload.
7. Try Delete on a meeting while it shows Uploading or Transcribing.
   Expected: refused with "This meeting is being transcribed...".
8. Delete a finished meeting. Expected: a confirmation naming it; after
   Delete the folder is gone from Finder and the list.
9. Start `earshot rec` from Terminal and try to delete its folder in the app
   while it records. Expected: refused with "This meeting is still being
   recorded...".
10. Reveal in Finder. Expected: Finder opens with the meeting folder
    selected.
11. Copy Recording Pointer and paste into a text editor. Expected:
    `**Recording**: /Users/<you>/Notes/meetings/<context>/<folder>/`, the same
    as `earshot rec` prints for that folder, with no extra line.
12. With the window open, create a meeting folder from Terminal (copy an old
    one under a new name), edit its `notes.md` in another editor, then delete
    it in Finder. Expected: each change shows within a few seconds, without
    clicking anything; the open meeting's notes update in place.
13. Rename the meetings folder in Finder while the app runs. Expected: the
    library follows it (or, if it was moved to the Trash, the folder chooser
    appears).
14. A transcript or notes line holding a URL or `<b>tags</b>`. Expected: shown
    as typed; clicking the URL does nothing; no link styling.
15. Watch Little Snitch or `nettop` during steps 1 to 12. Expected: traffic
    only to the earmark host.

## 8. Deviations

- **`apps/DESIGN.md` 4.12 added** (Mac library), pinning keys, rows, detail,
  plain text, search, Mac summaries, rename, delete refusals, the pointer line
  and FSEvents. Not an operator decision.
- **`apps/DESIGN.md` 4.11**: "the main window lists every row of this run"
  became "the library window (4.12) shows each meeting's status in its row and
  its detail, with Retry", since this step replaces that list.
- **Summaries on the Mac resume only app-written jobs** (4.12), where 4.2 says
  the CLI and the apps resume each other's jobs: the CLI's in-flight summary
  is left to the CLI unless the user clicks Summarize, which then resumes it
  (same key, same job). This matches step 20's decision not to race a running
  CLI.
- **Delete removes the folder**, as on the iPhone (4.9), rather than moving
  it to the Trash.
- **`PhoneSummarizerEnvironment.root` is replaced by `locator`.** A public
  stored property goes; nothing outside `PhoneSummarizer` read it. The
  initializer the iPhone uses is unchanged.

## 9. Out of scope

- The pending view, Transcribe for CLI recordings, Ignore, `.wav` to FLAC
  conversion, bundle import and the document type (step 22). A CLI meeting
  without a transcript shows "Not transcribed" and nothing more.
- Audio playback, export or share from the Mac, editing transcripts or
  notes, moving a meeting between contexts.
- An "open library" item in the menu-bar menu.
- The release runbook and checklist entries (step 23 gathers 7.3).

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option. No
entitlement was added.

1. **Change detection: FSEvents.** Options: (a) FSEvents on the meetings
   folder, (b) `NSFilePresenter`, (c) dispatch sources per folder, (d)
   polling. (b) misses uncoordinated writes (Apple's documentation says so),
   which are exactly the CLI's; (c) needs a descriptor per meeting and sees
   no nested change; (d) costs a full scan every few seconds. Chosen (a), with
   a rescan on activation always and a 60 s poll only when the stream cannot
   start.
2. **Delete while transcribing: refused**, not cancelled. Options: (a) refuse
   while `MacTranscriber` has a task, with an atomic reservation; (b) add
   cancel to `MacTranscriber` and delete anyway. (b) would need cancellation
   through `JobRunner` mid-upload and a new orphan path; the brief says such a
   meeting is never deleted. Chosen (a).
3. **"Mid-delivery" is the delivery marker.** A delivered meeting is visible
   only after its rename, but until the staged source is removed its marker
   would make a later delivery pass bring a deleted folder back. Refusing
   while a marker names the folder closes that window. Chosen over refusing
   while any delivery pass runs (coarser, and blind to a source left by a
   kill).
4. **Mac summary pass resumes only app-written states** (see Deviations).
   Options: (a) as the iPhone, resume every saved state; (b) only states with
   `started_at`; (c) only jobs started in this process. (a) races a running
   CLI; (c) leaves the app's own job after a relaunch until a click. Chosen
   (b).
5. **Keys** are `MacTranscriptionItem`'s, so library rows and transcription
   rows match by lookup, and two meetings of the same folder name in
   `business/` and `personal/` stay apart.
6. **Generalise, not copy, the summarizer**: `MeetingLocator` on
   `PhoneSummarizer`; a separate Mac error enum instead of new
   `MeetingEditError` cases (an existing test pins its case count).
7. **"Other" section** for meetings directly in the meetings folder, shown
   only when there are any.
8. **Pointer line without a newline**, path as the app resolved the folder
   (no further symlink resolution), matching the CLI for the default
   `~/Notes/meetings`.

## Orchestrator decisions after verification (dark mode, 2026-12-01)

- Accepted on the first verify round. The orchestrator asked the implementer
  to add the Mac device checks (L1 to L15) to `apps/LIVE-CHECKLIST.md` now,
  and approves rewording T9 because this step replaces that list; step 23
  still assembles the Mac sitting.
- Section 5.12's "no try inside #require/#expect" is superseded by the
  project convention: every throwing call inside them has its own inner
  `try` (Xcode 26.6 requires it).


## Orchestrator additions

- CI fix: `apps/macOS/Tests/LibraryWiringTests.swift` line 24 had a raw string
  closed early by `"#` in `"text":"## Summary`. A `##"..."##` delimiter fails
  too, since the content holds `"##`. It now uses `###"..."###` with
  `\###(jobID)` interpolation; the summary text is unchanged. Every other
  single-`#` raw string under `apps/` was checked: none holds `"#` in its
  content.
- Syntax lint (approved): `apps/ci/parse_swift.sh`, called from `make lint`,
  runs `swiftc -parse` over every tracked and untracked (non-ignored) `.swift` file under `apps/` and skips
  with a message when `swiftc` is absent. It checks syntax only, because
  `make check` never parsed `apps/Shared`, `apps/iOS` or `apps/macOS`.
- CI fix: `FolderWatcherTests` timed out at 1 minute. Leading hypothesis
  (not confirmable without a Mac): the tests and the model compared event paths
  with `URL.resolvingSymlinksInPath().path`, which drops a leading `/private`
  (so `/private/var/...` becomes `/var/...`), while FSEvents reports real paths
  (`/private/var/...`), so the expected path never matched. `FolderWatcher.resolvedPath`
  now uses `realpath(3)`, and the model watches and compares that path.
  `LibraryChanges` is unchanged: it compares standardized components of both
  sides, and its Core tests do not depend on the path form. The tests now wait
  at most about 20 s, make a new change every second in case an early event was
  missed (events start at "now"), and on failure list every path and flag that
  arrived. The assertion is unchanged: the expected path is reported. Apple's
  documentation pages fetched for `FSEventStreamCreate` and
  `resolvingSymlinksInPath()` do not state the path form, so this rests on
  known behaviour, not a quote.
