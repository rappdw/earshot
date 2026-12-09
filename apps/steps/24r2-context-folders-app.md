# Step 24r2: Context folders, the Mac app

This is Part B of `apps/steps/24r-context-folders.md`, corrected for what step
24r (Part A, merged at 3e661e5) actually built. It can be built as briefed. It
needs nothing from the operator, and it changes none of the operator's
decisions of 2026-12-08: folders per context anywhere on the Mac, Business and
Personal only, meetings in an earlier folder stay in the library until moved,
and moves stay on one volume.

**Where this plan differs from Part B** (reasons in section 8):

1. EarshotCore is not untouched. It gains `MacRecordingNotice.waitingForContextFolder`,
   one approved entry in the existing `MacRecorderTextTests.noticeTextsAreExact`,
   and one new Core test. Nothing else in Core changes.
2. `ContextFolderAccess` takes an injectable bookmark seam (`FolderBookmarks`)
   and an id source. App tests run the real choose, resolve, prune and remove
   code over plain paths. This replaces Part B's `contextFolders: [String: URL]`
   and `unreachable: [String]` factory parameters: a folder is made unreachable
   in a test by removing its directory.
3. Choosing decides against `contextLayout()` (context folders resolved again,
   the meetings folder as held), not `usableLayout()`.
4. Library actions use the layout as last resolved (`services.layout()`), not a
   copy kept from the last scan.
5. A re-resolution that gives the same URL for a folder keeps the access
   already held, instead of starting and stopping access on every scan.
6. Delivery runs on app activation and on a volume mount only while a
   recording waits for a context folder, not whenever `waitingCount > 0`.
   Mount and unmount notifications are added so a reconnected drive is seen
   without waiting for activation.
7. No `switch` arm for `MacRecordingStartError.contextFolderUnavailable` is
   needed. Step 24r found that no app file switches over it, and this plan
   rechecked that (no file switches over `MacRecordingStartError`,
   `MacRecordingNotice`, `DeliveryOutcome`, `MacBundleImportFailure` or
   `MacMeetingMoveError`).
8. The step 24r section of `LIVE-CHECKLIST.md` already exists with R0. This
   step rewrites its introduction and R0's last sentence, then adds the device
   checks.

---

## 1. Outcome

The Mac app reaches everything step 24r built.

- **Settings.** A "Folders" section holds the meetings folder row, a "Business
  folder" row and a "Personal folder" row. Each row shows its current folder
  and has a Choose… button. Settings also shows one line, with Remove, for each
  earlier folder that cannot be reached.
- **Bookmarks.** A chosen folder is kept as a security-scoped bookmark in
  `earshot.context-folders`. Access is held for each reachable folder while the
  app runs.
- **Where things go.** Recordings, imports and Move to go to each context's
  current folder.
- **Earlier folders.** They stay in the library and work in place. One that is
  reachable and empty is dropped from the list after a scan.
- **The watcher.** It covers the meetings folder and every reachable chosen
  folder.
- **A missing current folder.** The library and the record panel show a line,
  and Record, import and Move to are refused for that context. A recording
  that finished while its folder was gone waits in staging, and is delivered
  when the folder comes back or another folder is chosen.

An install that never chooses a folder sees no change. Nothing is written to
`earshot.context-folders`, and every key, marker and file stays as it was.

## 2. Findings

### Checked in this sandbox

- **What step 24r built** (read from the code at 3e661e5, not from Part A):
  - `MeetingsLayout`, `ContextFolders`, `ChosenFolder`, `ContextFolderPlace`
    and `MeetingsTarget` are in `MeetingsLayout.swift`. The methods there:
    - `locations`, `location(forKey:)`, `target(for:)`, `currentLocationKey(for:)`
    - `earlierLocations(of:)`, `emptyEarlierIDs(in:)`, `unreachableFolders()`
    - `mappingFolders(_:)`, `recordingRefusal(for:)`
    - `isStandard`, `standardFolder(of:)`, `folders(of:)`
  - `ContextFolderList` (in `ContextFolderList.swift`) has:
    - `decode(_ data: Data?)`, `encoded()`, `entry(for:)`, `allIDs`
    - `choosing(_:for:)`, `reselecting(earlierID:for:)`, `settingStandard(for:)`
    - `removing(earlierID:)`, `pruning(emptyEarlierIDs:)`
    - `replacingBookmark(id:bookmark:path:)`, `newID(random:)`
    - `layout(meetingsFolder:resolved:)`

    `init(entries:)` is public. The `unknown` entries are private.
  - `ContextFolderChoice.decide(_:for:layout:hasMeetingMarker:)` returns
    `ContextFolderDecision` (`.unchanged`, `.standard`, `.reselect(earlierID:)`,
    `.new`, `.refused(ContextFolderRefusal)`).
    `ContextFolderChoice.meetingsFolderRefusal(_:layout:)` returns
    `ContextFolderRefusal?`. `ContextFolderRefusal.message(for: MeetingContext?)`
    holds every text, including `.notWritable` and `.notKept`, which the app
    raises.
  - `ContextFolderRows.rows(layout:home:)`,
    `ContextFolderRows.unreachableEarlier(layout:)`,
    `ContextFolderNotice.libraryLines(layout:)`,
    `ContextFolderNotice.recordLine(layout:destination:)` and the constant
    `ContextFolderNotice.waitingForContextFolder` are in
    `ContextFolderText.swift`.
  - Every action type has a `layout:` initializer and keeps its `root:` form:
    - `MacMeetingEditor`, `MacPendingActions`, `MacTranscribeAgainActions`
    - `MacMeetingMover(layout:staging:timeZone:clock:transcriber:summarizer:renameItem:writeRecord:)`
    - `MacBundleImporter(layout:timeZone:)`
  - The layout forms of the functions:
    - `MacMeetingDetail.load(key:layout:timeZone:)`
    - `MeetingSearchRows.search(_:layout:timeZone:isCancelled:)`
    - `MacMeetingsLocation.folder(key:in: MeetingsLayout)`
    - `MacMeetingsLocation.sweepDeletionLeftovers(in: MeetingsLayout)`
    - `MeetingMoveMenu.choices(forKeys:layout:)`
    - `LibraryChanges.from(_:locations:)`
  - The transcriber, locator and delivery:
    - `MacTranscriberEnvironment.init(layout:…)`, with the same other
      parameters as `init(root:…)`
    - `MeetingLocator.mac(layout:)`
    - `RecordingDelivery.deliverAll(from:to: MeetingsLayout?)`. It is
      `@_disfavoredOverload`, so pass a typed `MeetingsLayout?` value and
      never a bare `nil` literal. `DeliveryReport.unavailableContexts` is
      filled. `MacMeetingMover.destinationRefusal(_:)` exists.
  - `PreferenceKey.contextFolders == "earshot.context-folders"`, not in `all`.
  - `MacRecordingNotice` is still the 8 cases it was. Step 24r left
    `waitingForContextFolder` to this step. It is `String`-backed and
    `CaseIterable`, and `MacRecorderTextTests.noticeTextsAreExact`
    (`apps/EarshotCore/Tests/EarshotCoreTests/MacRecorderTextTests.swift:140`)
    asserts the full set of cases.
- **The app code as it is.** Every place the Mac app takes the meetings folder:
  - `MacLibraryModel`: the `root` and `usableRoot` providers; the scan, sweep,
    detail, search, editor, move, Transcribe Again, Finder and pasteboard
    calls; `meetingsRoot`, which is read by `MacPendingModel` and
    `MacBundleImportModel`; the watcher over one path; `handle(_:)` via
    `LibraryChanges.from(_:root:)`.
  - `MacTranscriptionModel`: `make(root:)`, `live` and `meetingOpened(key:root:)`.
  - `MacLibraryModel.makeSummarizer(root:)`, which uses `.mac(root:)`.
  - `MacRecorderModel`: `folderProvider` and `runDeliveryPass`.
  - The four `*DebugSupport.swift` factories.

  App tests reach only the factories: `MacLibraryModel.forTesting`,
  `MacTranscriptionModel.forTesting`, `MacRecorderModel.forTesting`, and
  `MacBundleImportModel.presetForTesting` and `writeBundleForTesting`. No app
  test calls `meetingOpened`, `makeSummarizer` or a model initializer.
- **Logging cannot leak a path by accident.** `LogMessage` interpolates only
  integers, `Double`, `Bool` and `RawRepresentable & CaseIterable` values
  (`AppLogger.swift:31-43`). A `String` or a `URL` does not compile in a log
  line. `ContextFolderRefusal` has no raw value, so it cannot be logged either.
- **Bookmark APIs are Apple-only.** A probe with `swiftc -typecheck` on Linux
  (Swift 6.0) shows that `URL.BookmarkResolutionOptions` is not a member of
  Foundation's `URL` there. So the bookmark code must stay in the app layer
  (`Shared/Sources`, macOS only), as `MeetingsFolderAccess` does.
- **The Xcode project is generated** by XcodeGen in `check-apple.sh` from
  `apps/project.yml`, whose sources are `macOS/App`, `Shared/Sources`,
  `macOS/Tests` and `Shared/Tests`. New files are picked up with no project
  edit. `Shared/Sources` is also compiled into the iPhone app, so every new
  file there is wrapped in `#if os(macOS)`.
- **`make lint` runs `apps/ci/parse_swift.sh`**, a `swiftc -parse` of every
  Swift file under `apps/`. That is the only check the sandbox can make on app
  code: syntax only.

### Apple documentation (the JSON behind developer.apple.com, fetched with `curl`)

- **`kFSEventStreamCreateFlagWatchRoot`**: "Request notifications of changes
  along the path to the path(s) you're watching… the path for the event is the
  original path you specified." **`kFSEventStreamEventFlagRootChanged`**: "the
  path corresponds to one of the paths you asked to watch (specifically, the
  one that changed)." So one stream over several paths reports a rename,
  removal or move of any of them as `rootChanged`. `FSEventStreamCreate` takes
  "A CFArray of CFStringRefs, each specifying a path to a directory".
- **`kFSEventStreamEventFlagUnmount`** is for "a volume is unmounted
  underneath one of the paths being monitored". It does not cover a watched
  folder that lives on the volume being unmounted. So the stream alone may not
  report an ejected drive.
- **`NSWorkspace.didMountNotification`**: "posts when a new device mounts".
  **`NSWorkspace.didUnmountNotification`**: "posts even if a volume becomes
  forcibly and immediately unavailable, such as when simply unplugging a
  drive". Both arrive on `NSWorkspace.shared.notificationCenter`. Their
  `userInfo` holds a device path, which this plan never reads.
- **`URL.BookmarkResolutionOptions`** (`NSURL.BookmarkResolutionOptions`) has
  `withSecurityScope`, `withoutUI`, `withoutMounting` and
  `withoutImplicitStartAccessing`. The last one "isn't applicable to
  security-scoped bookmarks", so resolution never starts access implicitly,
  and the app's explicit start and stop are the only ones.
- **`startAccessingSecurityScopedResource()`**: "You must balance each call…
  If you fail to relinquish your access… your app leaks kernel resources… until
  relaunched." This is why section 5.2 keeps the held access when a
  re-resolution gives the same URL, and stops exactly one access per start.
- **`NSOpenPanel`**: "When the user chooses a file to open, macOS adds that
  file to the app's sandbox." This is the same mechanism the meetings folder
  chooser already relies on.

### Could not be checked here, so planned from the documentation and the existing meetings-folder code

- Whether a security-scoped bookmark to a folder on an external volume resolves
  after a relaunch, with `.withoutMounting`, in the sandboxed app.
- Whether the sandboxed app receives the `NSWorkspace` mount and unmount
  notifications.
- How FSEvents reports an ejected drive that holds a watched folder.
- Anything that compiles the app. CI's macOS job is the first compiler.

These are device checks in section 7.

### Dead ends to avoid

- **Do not use a security-scoped bookmark in app tests.** The test host's
  signing is not something to rely on. Use `FolderBookmarks.plainPaths` (5.10).
- **Do not call `startAccessingSecurityScopedResource()` on a plain file URL in
  tests and expect `true`.** It returns false for a URL that did not come from
  a security-scoped bookmark or a panel. That is why `FolderBookmarks` carries
  `startAccess` and `stopAccess`.
- **Do not log or read `userInfo` of the mount notifications.** It holds a
  path.
- **Do not create a chosen folder that is missing.** Core never does, and the
  app must not either. The watcher, the panel and the tests all leave missing
  folders missing.
- **Do not put `#if os(macOS)` around stored properties of an `@Observable`
  class.** Declare them unconditionally, as `SettingsViewModel.meetingsFolderPath`
  already is, and keep only the methods under `#if`.

## 3. Files

### EarshotCore (sandbox-verified)

| File | Change |
|---|---|
| `Sources/EarshotCore/MacRecorderText.swift` | `MacRecordingNotice` gains `case waitingForContextFolder`. Its `message` returns `ContextFolderNotice.waitingForContextFolder`. |
| `Sources/EarshotCore/ContextFolderText.swift` | The doc comment on `waitingForContextFolder` says that `MacRecordingNotice.waitingForContextFolder` shows it. Text unchanged. |
| `Tests/EarshotCoreTests/MacRecorderTextTests.swift` | **Existing test edited, approved by the orchestrator:** in `noticeTextsAreExact`, one dictionary entry is added, `.waitingForContextFolder: "<the exact text>"`. No other line changes. Reason: the test asserts `Set(allCases) == Set(expected.keys)`. |
| `Tests/EarshotCoreTests/MacRecorderTextLayoutTests.swift` | One new `@Test`, `waitingForContextFolderNoticeUsesTheSharedText`. The existing three tests are unchanged. |

### App (CI-compiled, device-checked)

New:

| File | Purpose |
|---|---|
| `Shared/Sources/ContextFolderAccess.swift` (`#if os(macOS)`) | `FolderBookmarks`, `ContextFolderAccess`: the open panel, bookmarks, held access, the stored list and its writes, logging. |
| `Shared/Sources/ContextFoldersSection.swift` (`#if os(macOS)`) | The Business and Personal rows, the unreachable-earlier lines with Remove, and the section's message. |
| `macOS/Tests/ContextFolderWiringTests.swift` | App wiring tests (section 6). |

Changed:

| File | Change |
|---|---|
| `Shared/Sources/AppServices.swift` | macOS: `let contextFolders: ContextFolderAccess`; init parameter `contextFolders: ContextFolderAccess? = nil` (nil builds one on `preferences`); `layout()`, `contextLayout()`, `usableLayout()`. `live()` passes nothing new. |
| `Shared/Sources/AppModel.swift` | `launch()` calls `services.contextFolders.resolve()` when the meetings folder is `.available`, before `onMeetingsFolderAvailable`. New `onContextFoldersChanged` hook (macOS). `makeSettingsModel()` passes it on. |
| `Shared/Sources/SettingsViewModel.swift` | Context folder lines, choose, remove, the section message; the meetings folder overlap refusal; the `onContextFoldersChanged` closure. |
| `Shared/Sources/SettingsView.swift` | The macOS meetings folder `Section` becomes `Section("Folders")` with `MeetingsFolderRow` then `ContextFoldersSection(model:)`. |
| `Shared/Sources/MeetingsFolderAccess.swift` | DEBUG only: `useFolderForTesting(_ url: URL?)` sets `current`. |
| `Shared/Sources/DebugSupport.swift` | `AppServices.testing` gains `contextFolders: ContextFolderAccess? = nil` (macOS). Settings seams (5.10). |
| `macOS/App/Library/FolderWatcher.swift` | `init?(paths: [String], latency:handler:)`; `init?(path:…)` becomes a convenience init that calls it with `[path]`. The doc comment says "folders". |
| `macOS/App/Library/MacLibraryModel.swift` | Layout providers; scan, sweep, notices and prune; watcher over several paths; detail, search, warm, editor, move, Transcribe Again, Finder and pasteboard by layout; `currentLayout` replaces `meetingsRoot`; mount and unmount observers; `isDelivering` hook; `contextFoldersChanged()`. |
| `macOS/App/Library/MacLibraryView.swift` | The notice lines above the middle column's content. |
| `macOS/App/Library/MacPendingModel.swift` | `MacPendingActions(layout:…)` from `library.currentLayout`. |
| `macOS/App/Import/MacBundleImportModel.swift` | `MacBundleImporter(layout:…)` from `library.currentLayout`, through one static helper shared with the test seam. |
| `macOS/App/Transcription/MacTranscriptionModel.swift` | `make(layout:…)`; `live` passes `services.layout()`; `meetingOpened(key:layout:)`. |
| `macOS/App/Recorder/MacRecorderModel.swift` | Two layout providers; Start refusal; delivery by layout; `waitingForContextFolder` notice; `contextFolderNoticeText`; `isDelivering`; activation and mount triggers. |
| `macOS/App/Recorder/RecorderMenuView.swift` | The notice line under Save to. |
| `macOS/App/MacAppDelegate.swift` | Wires `app.onContextFoldersChanged` and `library.isDelivering`. |
| `macOS/App/Library/LibraryDebugSupport.swift`, `Transcription/TranscriptionDebugSupport.swift`, `Recorder/RecorderDebugSupport.swift`, `Import/ImportDebugSupport.swift` | Optional `contextFolders: ContextFolderAccess? = nil` on the factories; new seams (5.10). Existing parameters and behaviour unchanged. |
| `macOS/Tests/FolderWatcherTests.swift` | One new test. Existing tests unchanged. |
| `apps/DESIGN.md` | Section 4 only (section 8). |
| `apps/APPLE-SETUP.md` | Section 9: the warning is extended to context folders. |
| `apps/LIVE-CHECKLIST.md` | The "Step 24r: Context folders" section: new introduction, R0's last sentence, R1 to R15. |

Not touched:

- `apps/iOS/`, and the iPhone's behaviour. The shared files change only
  under `#if os(macOS)` or in the Mac branch of an existing `#if`.
- `bin/`, `python/`, `tests/`, `etc/`, `install.sh`
- `.github/workflows/`, `apps/ci/`
- the entitlements files, `project.yml`, `Package.swift`
- DESIGN section 2, `apps/PLAN.md`

## 4. Interfaces

### 4.1 EarshotCore

```swift
public enum MacRecordingNotice: String, Sendable, CaseIterable {
    case microphoneStopped, systemAudioStopped, fileFailed, macWentToSleep,
         waitingForMeetingsFolder, deliveryFailed, recoveredAfterClose, unfinishedCopyKept,
         waitingForContextFolder          // new, last
    // message: .waitingForContextFolder -> ContextFolderNotice.waitingForContextFolder
}
```

### 4.2 `Shared/Sources/ContextFolderAccess.swift` (`#if os(macOS)`)

```swift
/// How a folder is kept and opened again. The live value uses security-scoped
/// bookmarks; tests use plain paths (DEBUG only).
struct FolderBookmarks {
    /// Bookmark data for a folder the panel returned; throws when it cannot be made.
    var make: (URL) throws -> Data
    /// The folder a bookmark names now, and whether the bookmark is stale; nil when it does not resolve.
    var resolve: (Data) -> (url: URL, isStale: Bool)?
    var startAccess: (URL) -> Bool
    var stopAccess: (URL) -> Void

    /// make: url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    /// resolve: URL(resolvingBookmarkData:, options: [.withSecurityScope, .withoutUI, .withoutMounting],
    ///              relativeTo: nil, bookmarkDataIsStale:)
    /// startAccess / stopAccess: the URL's security-scoped resource calls.
    static let securityScoped: FolderBookmarks
    #if DEBUG
    /// Data is the path's UTF-8; resolve is URL(fileURLWithPath:isDirectory: true), never stale;
    /// startAccess returns true; stopAccess does nothing.
    static let plainPaths: FolderBookmarks
    #endif
}

@MainActor
final class ContextFolderAccess {
    enum Outcome: Equatable {
        case changed
        case unchanged
        /// The refusal's message, for the section.
        case refused(String)
    }

    /// Reads nothing and writes nothing until a call below.
    init(preferences: any PreferenceStore, bookmarks: FolderBookmarks = .securityScoped,
         newID: @escaping () -> String = { UUID().uuidString })

    /// id -> URL of the chosen folders that were reachable at the last resolve().
    private(set) var resolved: [String: URL]

    /// Reads the stored list and resolves every stored bookmark (5.2). With no
    /// stored data: no access held, nothing written, returns [:].
    @discardableResult func resolve() -> [String: URL]

    /// The stored list as last read or written, over `meetingsFolder`, with
    /// `resolved`. Resolves nothing. Before the first resolve() it is the
    /// standard layout.
    func layout(meetingsFolder: URL) -> MeetingsLayout

    /// The open panel (5.3). nil when cancelled.
    func pickFolder(for context: MeetingContext, layout: MeetingsLayout) -> URL?

    /// Checks `url` and applies the decision (5.3). Writes the list and
    /// calls resolve() only on .changed.
    func adopt(_ url: URL, for context: MeetingContext, layout: MeetingsLayout) -> Outcome

    /// Forgets an earlier folder; stops its access. True when the list changed.
    @discardableResult func remove(earlierID: String) -> Bool

    /// Forgets these earlier folders; stops their access. True when the list changed.
    @discardableResult func prune(emptyEarlierIDs: Set<String>) -> Bool
}
```

### 4.3 `AppServices` (macOS)

```swift
let contextFolders: ContextFolderAccess
init(transport:, tokenStore:, preferences:, meetingsFolder:, contextFolders: ContextFolderAccess? = nil)

/// meetingsFolder.current with the context folders as last resolved. Resolves nothing.
func layout() -> MeetingsLayout?
/// Resolves the context folders again (not the meetings folder), then layout().
func contextLayout() -> MeetingsLayout?
/// meetingsFolder.usableRoot() (which resolves the meetings folder again), then
/// contextFolders.resolve(), then the layout over that root. nil when the
/// meetings folder is not usable.
func usableLayout() -> MeetingsLayout?
```

### 4.4 `AppModel` (macOS)

```swift
/// Called after a context folder is chosen or removed in Settings.
@ObservationIgnored var onContextFoldersChanged: (@MainActor () -> Void)?
```

`makeSettingsModel()` builds
`SettingsViewModel(services:, earmarkTransport:, onContextFoldersChanged: { [weak self] in self?.onContextFoldersChanged?() })`.
The closure is set on the macOS build only; the iPhone passes nil.

### 4.5 `SettingsViewModel`

```swift
struct ContextFolderLine: Identifiable, Equatable {
    let id: String        // "business" or "personal"
    let title: String     // "Business folder"
    let path: String      // display path of the current folder
    let isMissing: Bool
}
struct EarlierFolderLine: Identifiable, Equatable {
    let id: String        // the chosen id
    let text: String      // ContextFolderRows.unreachableEarlier text
}
static let missingFolderText = "This folder cannot be found."
static let removeHelpText = "earshot forgets this folder. Nothing in it is changed or deleted."

init(services: AppServices, earmarkTransport: (any HTTPTransport)? = nil,
     onContextFoldersChanged: (@MainActor () -> Void)? = nil)

// Stored unconditionally (empty on the iPhone):
private(set) var contextFolderLines: [ContextFolderLine] = []
private(set) var earlierFolderLines: [EarlierFolderLine] = []
/// The last refusal from a context folder Choose…, shown in the Folders section.
private(set) var contextFolderMessage: String?

#if os(macOS)
func chooseContextFolder(_ contextName: String)   // panel, then applyContextFolder
func removeEarlierFolder(id: String)
/// After the panel: adopt, message, hook, reload. Internal, so the seam can call it.
func applyContextFolder(_ url: URL, contextName: String)
/// After the meetings folder panel: overlap check, then store. Internal.
func applyMeetingsFolder(_ choice: MeetingsFolderAccess.Choice)
#endif
```

`message` stays `editor.message ?? folderIssue?.message`, plus a new last
fallback, `meetingsFolderRefusalText`. That is a private stored `String?`,
set by the overlap refusal and cleared by `load()`, `revert()` and the next
choice.

### 4.6 `MacLibraryModel`

```swift
init(transcription:, summarizer:, relay:, support:, timeZone:, watches:, pasteboard:,
     layout: @escaping @MainActor () -> MeetingsLayout?,       // services.layout(): actions
     scanLayout: @escaping @MainActor () -> MeetingsLayout?,   // services.contextLayout(): each scan
     usableRoot: @escaping @MainActor () -> URL?,              // unchanged: rootChanged
     pruneEarlier: @escaping @MainActor (Set<String>) -> Bool,
     isReady:, folderLost:, onTokenRejected:)

/// One line per context whose current folder cannot be reached, from the last scan.
private(set) var folderNotices: [String] = []
/// True while the recorder runs a delivery pass; set by the app delegate.
@ObservationIgnored var isDelivering: @MainActor () -> Bool = { false }
/// The layout as last resolved; nil without a meetings folder. Replaces `meetingsRoot`.
var currentLayout: MeetingsLayout? { layoutProvider() }
/// A folder was chosen or removed: rebuild the watcher at the next scan, and rescan.
func contextFoldersChanged()

static func makeSummarizer(relay:, logger:, layout: @escaping @Sendable () async -> MeetingsLayout?,
                           makeClient:) -> PhoneSummarizer     // locator: .mac(layout:)
```

The private watcher state becomes `watchedPaths: [String]` (sorted) and
`watchedLayout: MeetingsLayout?` (the scan's layout through
`mappingFolders` with realpath). They replace `watchedPath`.

### 4.7 `MacTranscriptionModel`

```swift
static func make(relay:, support:, layout: @escaping @Sendable () async -> MeetingsLayout?, makeClient:, …)
    // MacTranscriberEnvironment(layout: layout, …): the other arguments unchanged
func meetingOpened(key: String, layout: MeetingsLayout)
    // warmer?.meetingOpened { MacMeetingsLocation.folder(key: key, in: layout) }
```

`live` passes `layout: { await MainActor.run { app.services.layout() } }`.

### 4.8 `MacRecorderModel`

```swift
init(recorder:, staging:, encoder:, preferences:, clock:, timeZone:, logger:,
     layoutProvider: @escaping @MainActor () -> MeetingsLayout?,        // usableLayout(): delivery, Start
     noticeLayoutProvider: @escaping @MainActor () -> MeetingsLayout?,  // contextLayout(): menu opened
     onFolderLost:, microphonePermission:, requestMicrophone:, devices:)

/// The layout the record panel's line is read from; set at menu open, Start and each delivery pass.
private(set) var noticeLayout: MeetingsLayout?
/// The record panel's line for the selected Save to destination, or nil.
var contextFolderNoticeText: String? {
    noticeLayout.flatMap { ContextFolderNotice.recordLine(layout: $0, destination: form.destination) }
}
/// The last delivery pass left a recording staged because its context folder cannot be reached.
private(set) var waitsForContextFolder = false
/// A delivery pass is running.
var isDelivering: Bool { deliveryTask != nil }
/// Runs a delivery pass when a recording waits for a context folder. Returns after it.
func deliverIfWaitingForContextFolder() async
```

`folderProvider` is removed. `live` passes `{ app.services.usableLayout() }` and
`{ app.services.contextLayout() }`.

### 4.9 `FolderWatcher`

```swift
init?(paths: [String], latency: Double = 1.0,
      handler: @escaping @Sendable ([(path: String, mustScanSubDirs: Bool, dropped: Bool, rootChanged: Bool)]) -> Void)
convenience init?(path: String, latency: Double = 1.0, handler: …)   // = init?(paths: [path], …)
```

`FSEventStreamCreate` gets `paths as CFArray`. Nothing else changes.

## 5. Behaviour and edge cases

### 5.1 Layout providers: which one where

| Caller | Provider | Resolves |
|---|---|---|
| Library scan (`scanOnce`) | `scanLayout` = `services.contextLayout()` | the context bookmarks |
| Library actions: detail, search, warm, editor, move, move choices, Transcribe Again, Finder, pasteboard; Pending; import | `layout` = `services.layout()` | nothing |
| Transcriber, summarizer | `services.layout()` on the main actor | nothing |
| Recorder delivery and Start | `services.usableLayout()` | both |
| Record panel line (`menuOpened`) | `services.contextLayout()` | the context bookmarks |
| Settings Choose… | `services.contextLayout()` | the context bookmarks |
| Settings rows | `services.layout()` | nothing |
| `rootChanged` | `usableRoot()`, as now | the meetings bookmark |

Keys are stable across resolutions: a chosen folder's id never changes. So
an action that uses the last resolution always reaches the meeting a row
names, or says it is gone. Today's `rootProvider()` is
`meetingsFolder.current` (no re-resolve), and `services.layout()` keeps that
property.

### 5.2 `ContextFolderAccess.resolve()`

1. Read `preferences.data(forKey: PreferenceKey.contextFolders)`.
2. If it is nil:
   - stop every held access
   - set `resolved = [:]` and the cached list to `.empty`
   - write nothing and return `[:]`

   This is the never-chose path.
3. Otherwise decode it leniently (`ContextFolderList.decode`) and cache it.
   For every stored folder, current and earlier, of every entry, in stored
   order:
   1. `bookmarks.resolve(data)`. nil means unreachable.
   2. If `MeetingsFolderLocation.isInTrash(url)`, it is unreachable.
   3. If this id is already held at the same `url.standardizedFileURL.path`,
      keep that access and start no new one. Otherwise, if
      `bookmarks.startAccess(url)` is false, the folder is unreachable.
   4. If it is not an existing directory (`fileExists(atPath:isDirectory:)`),
      it is unreachable. Stop the access started in step 3, if one was
      started there.
   5. If it is reachable and `isStale`, call `bookmarks.make(url)`. On success,
      `list = list.replacingBookmark(id:bookmark:path:)` with
      `MeetingsFolderLocation.displayPath(url, home: MeetingsFolderAccess.realHomeDirectory())`.
      Remember that the list changed.
4. Stop the access of every previously held id that is not held at the same
   path now: dropped, unreachable, or moved to a new path. A new access is
   always started before an old one is stopped. Each start is balanced by
   exactly one stop.
5. If the list changed, write `list.encoded()` once. This is the only write
   `resolve()` makes.
6. Log `"context folder unreachable \(count)"` only when the number of
   unreachable folders differs from the last resolve(). Return `resolved`.

`layout(meetingsFolder:)` is
`cachedList.layout(meetingsFolder:resolved:)`.

### 5.3 Choosing (Settings)

`SettingsViewModel.chooseContextFolder(name)`:

- `guard let context = MeetingContext(rawValue: name), let layout = services.contextLayout()`.
- `guard let url = services.contextFolders.pickFolder(for:layout:)`, else
  return. A cancel changes nothing and clears nothing.
- Then `applyContextFolder(url, contextName: name)`.

`pickFolder` sets up an `NSOpenPanel`:

- `canChooseDirectories = true`, `canChooseFiles = false`,
  `allowsMultipleSelection = false`, `canCreateDirectories = true`
- `prompt = "Choose"`
- `message = "Choose the folder for \(context.title) meetings."`
- `directoryURL` is the context's current chosen URL when reachable, else
  `layout.standardFolder(of:)` when it exists, else `layout.meetingsFolder`

`applyContextFolder` calls `services.contextFolders.adopt(url, for:, layout: services.contextLayout())`.
`adopt` does this, in order:

1. `let started = bookmarks.startAccess(url)`. `defer { if started { stopAccess(url) } }`.
   The held access comes from resolve() afterwards.
2. `FileManager.default.isWritableFile(atPath:)` false: `.refused(ContextFolderRefusal.notWritable.message(for: context))`.
3. `ContextFolderChoice.decide(url, for: context, layout: layout)`:
   - `.refused(r)`: `.refused(r.message(for: context))`.
   - `.unchanged`: `.unchanged`.
   - `.standard`: `list.settingStandard(for:)`.
   - `.reselect(id)`: `list.reselecting(earlierID: id, for:)`, then, if
     `bookmarks.make(url)` succeeds, `replacingBookmark(id:bookmark:path:)`.
     A failed bookmark keeps the old one, and the reselect still happens.
   - `.new`: `bookmarks.make(url)`. If it throws:
     `.refused(ContextFolderRefusal.notKept.message(for: context))`.
     Otherwise
     `list.choosing(StoredContextFolder(id: list.newID(random: newID), bookmark:, path: displayPath(url)), for:)`.
4. On a change:
   - write `list.encoded()`
   - `resolve()`
   - log `"context folder chosen"`
   - return `.changed`

   Every refusal logs `"context folder refused"` only.

`applyContextFolder` then sets
`contextFolderMessage = refused text or nil`. On `.changed` it calls
`onContextFoldersChanged?()`. In every case it reloads the lines.

`removeEarlierFolder(id)` calls `services.contextFolders.remove(earlierID:)`.
When it returns true it logs `"earlier folder removed"`, calls the hook and
reloads the lines. It touches no file.

The lines (`refreshStored()`, also called by `load()`):

- `services.layout()` gives the layout. When it is nil, both lists are empty.
- `contextFolderLines` comes from `ContextFolderRows.rows(layout:home:)`.
- `earlierFolderLines` comes from `ContextFolderRows.unreachableEarlier(layout:)`.

`load()` first calls `services.contextLayout()`, so an opened Settings window
shows reachability now.

**The meetings folder overlap.** `changeMeetingsFolder()` becomes
`guard let choice = services.meetingsFolder.choose() else { return }; applyMeetingsFolder(choice)`.
For `.chosen(url, _, bookmark)`, when `services.layout()` is non-nil and
`ContextFolderChoice.meetingsFolderRefusal(url, layout:)` is non-nil:

- set `meetingsFolderRefusalText = refusal.message(for: nil)`
- store nothing
- return

Otherwise the code runs as today. `.failed` runs as today. The first-run
chooser and the lost-folder chooser in `AppModel` are unchanged.

### 5.4 The Folders section (view)

Order inside `Section("Folders")`:

1. `MeetingsFolderRow`, as now.
2. For each `contextFolderLines` line: `LabeledContent(line.title)` with an
   `HStack` holding `Text(verbatim: line.path)` and `Button("Choose\u{2026}")`.
   When `isMissing`, a red `Text(SettingsViewModel.missingFolderText)` goes
   under it.
3. For each `earlierFolderLines` line: `Text(verbatim: line.text)` and
   `Button("Remove")`, with `.help(SettingsViewModel.removeHelpText)`.
4. `contextFolderMessage`, in red, when non-nil.

The section's error text and the overlap refusal never contain a path, apart
from the user's own display path in the lines.

### 5.5 Library

`scanOnce()`:

1. `guard let layout = scanLayoutProvider()`. Otherwise do what the nil-root
   branch does now, and also set `folderNotices = []`.
2. Detached:
   - `MacMeetingsLocation.sweepDeletionLeftovers(in: layout)`
   - `MeetingLibrary(layout: layout, timeZone:).scan(isCancelled:)`
   - the survey
3. On a result, everything existing, unchanged: rows, sidebar, `onScan`, the
   selection.
4. `folderNotices = ContextFolderNotice.libraryLines(layout: layout)`.
5. **Prune.** `let empty = layout.emptyEarlierIDs(in: result)`. When all of
   these hold, call `pruneEarlier(empty)`, and when it returns true call
   `refresh()`, which queues one more scan so the watcher drops the folder:
   - `empty` is not empty
   - `layout == layoutProvider()`
   - `busyKeys.isEmpty`
   - `!isImporting()`
   - `!isDelivering()`

   `ContextFolderAccess.prune` logs `"earlier folder dropped \(count)"`.
6. `startWatcherIfNeeded(layout:)`.

A scan error leaves rows, notices and the stored list as they were.

**The watcher.**

- `mapped = layout.mappingFolders { URL(fileURLWithPath: FolderWatcher.resolvedPath($0.path), isDirectory: true) }`.
- `paths` is `mapped.meetingsFolder.path` plus the `url.path` of each
  location in `mapped.locations` whose `locationKey` contains `"@"`. These
  are the reachable chosen folders, current and earlier. The list is sorted
  and has no duplicates.
- When `watcher != nil && watchedPaths == paths && !needsNewWatcher`, keep the
  watcher. Otherwise stop it and start `FolderWatcher(paths:)`, setting
  `watchedPaths` and `watchedLayout = mapped`. On failure, log
  `"folder watcher could not start"` as now. The 60-second poll covers it.

`handle(_:)`:

- `guard let watchedLayout`.
- `LibraryChanges.from(events, locations: watchedLayout.locations)`.
- The `rootChanged` branch is unchanged. If `usableRoot()` is nil, stop the
  watcher and call `folderLost()`. Otherwise set `needsNewWatcher = true` and
  call `refresh()`. The refresh's scan resolves the context folders again, so
  a renamed chosen folder is followed and an unplugged one becomes a notice.
  A chosen folder's root change never sends the user to the meetings-folder
  chooser.

**Observers** (added in `installObservers`, live only, since tests never call
`start()` with `watches`):

- `NSWorkspace.didMountNotification` and `NSWorkspace.didUnmountNotification`
  on `NSWorkspace.shared.notificationCenter` call `needsNewWatcher = true`
  and `refresh()`. The notification's `userInfo` is not read.

**Actions.** Each one uses `layoutProvider()` where it used `rootProvider()`:

- detail: `MacMeetingDetail.load(key:layout:timeZone:)`
- search: `MeetingSearchRows.search(_:layout:timeZone:isCancelled:)`
- warm: `transcription.meetingOpened(key:layout:)`
- editor: `MacMeetingEditor(layout:…)`
- Transcribe Again: `MacTranscribeAgainActions(layout:…)`
- Finder and pasteboard: `MacMeetingsLocation.folder(key:in: layout)`

A nil layout gives the same message as a nil root does now.

**Move.** In `move(keys:to:)`:

1. `isImporting` (as now).
2. `busyKeys` (as now).
3. `guard let layout = layoutProvider()` (the `notFound` message, as now).
4. New: `if let refusal = mover.destinationRefusal(destination) { message = refusal.message; return false }`.
   This refuses the whole move with nothing changed.

The mover is `MacMeetingMover(layout:…)`. `moveChoices(for:)` uses
`MeetingMoveMenu.choices(forKeys:layout:)` when `layoutProvider()` is
non-nil, else `choices(forKeys:)`.

**`contextFoldersChanged()`** sets `needsNewWatcher = true` and calls `refresh()`.

**The view.** In `MacLibraryView.list`, the content of all three branches
(search, Pending, list) is wrapped in a `VStack(spacing: 0)`. Each
`model.folderNotices` line comes first, as `Text(verbatim:)`, `.font(.callout)`,
`.foregroundStyle(.orange)`, `.fixedSize(horizontal: false, vertical: true)`,
`.padding(8)` and leading alignment. Nothing else in the window changes.

### 5.6 Recorder

**Start.** `performStart` runs:

1. `onWillStartRecording`
2. clear the texts
3. the microphone gate
4. new: `let layout = layoutProvider(); noticeLayout = layout ?? noticeLayout`.
   If `let refusal = layout?.recordingRefusal(for: form.destination)`, set
   `startErrorText = refusal.message`, log `"start refused: context folder"`,
   and return. `activity` stays `.idle`.
5. `activity = .starting` and the rest, as now.

A nil layout (no usable meetings folder) is not a refusal, as now. The
recording waits in staging.

**Delivery.** In `runDeliveryPass`:

- `let layout: MeetingsLayout? = layoutProvider()` (typed, for the
  overload), then `RecordingDelivery.deliverAll(from: staging, to: layout)`.
- Set `noticeLayout = layout` when it is non-nil.
- `waitsForContextFolder = !report.unavailableContexts.isEmpty`.
- The log line gains `", waiting for a context folder \(report.unavailableContexts.count)"`.
- `deliveryNotice` priority:
  1. `failedCount > 0`: `.deliveryFailed`
  2. `folderUnavailable`: `.waitingForMeetingsFolder`
  3. `waitsForContextFolder`: `.waitingForContextFolder`
  4. orphaned, once per run: `.unfinishedCopyKept`
  5. otherwise nil
- `onFolderLost()` is called only for `folderUnavailable`, as now. A context
  folder never routes to the chooser.

**`menuOpened()`** also sets `noticeLayout = noticeLayoutProvider()`.

**`deliverIfWaitingForContextFolder()`**: `guard waitsForContextFolder else { return }; await deliverPass()`.
`live` installs two observers, besides the sleep observer:

- `NSApplication.didBecomeActiveNotification` (default center)
- `NSWorkspace.didMountNotification` (workspace center)

Each runs `Task { await model.deliverIfWaitingForContextFolder() }`.

**`isDelivering`** reads `deliveryTask != nil`.

**The menu view.** Under the Save to picker, when
`recorder.contextFolderNoticeText` is non-nil, show
`Text(verbatim:)` with `.font(.footnote)`, `.foregroundStyle(.orange)` and
`.fixedSize(horizontal: false, vertical: true)`. Record stays enabled. A tap
gives the start refusal. "Choose Meetings Folder…" still shows only for
`folderUnavailable`.

### 5.7 Pending, import, transcription

- `MacPendingModel.makeActions()`: `guard let layout = library.currentLayout`,
  then `MacPendingActions(layout:…)`.
- `MacBundleImportModel`:
  - `advance()` and `runImport` read `library.currentLayout` where they read
    `library.meetingsRoot`.
  - The preview and the import both go through
    `static func makeImporter(layout: MeetingsLayout, timeZone: TimeZone) -> MacBundleImporter`.
  - `importForTesting` (5.10) uses the same `makeImporter` and the same
    `importBundle(_:to:onCollision:)` call.
  - A `.folderUnavailable(c)` failure is a plain failure (`offersCopy` is
    false), and its message comes from Core.
- `MacTranscriptionModel`:
  - The transcriber scans `MeetingLibrary(layout:)` (Core) through the layout
    closure.
  - Its row ids are `MacMeetingsLocation.key(for:)`, which on the standard
    layout are the old keys.

### 5.8 Launch and the hooks

- **`AppModel.launch()` (macOS):**
  1. `folder = services.meetingsFolder.restore()`
  2. if `.available`, `services.contextFolders.resolve()`
  3. route
  4. `onMeetingsFolderAvailable`, as now
- **`MacAppDelegate.init`**, after the models exist:
  - `library.isDelivering = { [weak recorder] in recorder?.isDelivering ?? false }`
  - `app.onContextFoldersChanged = { [weak recorder, weak library] in library?.contextFoldersChanged(); Task { await recorder?.deliverPass() } }`

  The pass's `onDeliveryPassFinished` already runs a transcription pass and a
  library refresh.

### 5.9 Logging

The new lines are fixed text plus counts only:

- `"context folder chosen"`
- `"context folder refused"`
- `"context folder unreachable \(n)"`
- `"earlier folder dropped \(n)"`
- `"earlier folder removed"`
- `"start refused: context folder"`
- the extended delivery line

`LogMessage` cannot interpolate a `String` or a `URL`, so a path cannot slip
in. No id, name, title or `userInfo` is logged.

### 5.10 Debug seams (`#if DEBUG`; tests name only app types and Foundation types)

- **`ContextFolderAccess`** (in its own file, DEBUG):
  - `static func forTesting(preferences: MemoryPreferenceStore = MemoryPreferenceStore()) -> ContextFolderAccess`
    uses `.plainPaths`. Its ids come from a counter, 1, 2, …, formatted
    `String(format: "%012x", n)`. So the first chosen folder is
    `"000000000001"` and the second is `"000000000002"`.
  - `func chooseForTesting(context: String, folder: URL, meetingsRoot: URL) -> String?`
    resolves, builds `layout(meetingsFolder: meetingsRoot)`, then calls
    `adopt`. It returns the refusal message, or nil for changed or unchanged.
  - `func currentIDForTesting(context: String) -> String?` and
    `func earlierIDsForTesting(context: String) -> [String]` read the cached
    list after a `resolve()`.
  - `var storedDataForTesting: Data?` is the raw preference.
  - `var heldCountForTesting: Int` is the number of held accesses.
- **`MeetingsFolderAccess.useFolderForTesting(_ url: URL?)`** sets `current`.
- **`AppServices.testing(protocolClasses:defaults:tokenStore:contextFolders: ContextFolderAccess? = nil)`** (macOS).
- **`SettingsViewModel`** (in `DebugSupport.swift`, macOS):
  - `func chooseContextFolderForTesting(_ contextName: String, folder: URL)`
    calls `applyContextFolder`.
  - `func chooseMeetingsFolderForTesting(url: URL, bookmark: Data)` calls
    `applyMeetingsFolder(.chosen(url: url, path: "", bookmark: bookmark))`.
- **`MacLibraryModel.forTesting(…, contextFolders: ContextFolderAccess? = nil, watches: Bool = false)`.**
  - nil means `ContextFolderAccess.forTesting()` with an empty store, which is
    the standard layout. Existing tests are unchanged.
  - `layout = { access.layout(meetingsFolder: meetingsRoot) }`.
  - `scanLayout = { access.resolve(); return access.layout(meetingsFolder: meetingsRoot) }`.
  - `pruneEarlier = { access.prune(emptyEarlierIDs: $0) }`.
  - It passes the same access to `MacTranscriptionModel.forTesting`.
  - New: `func setDeliveringForTesting(_ on: Bool)`.
- **`MacTranscriptionModel.forTesting(…, contextFolders: ContextFolderAccess? = nil)`**:
  `layout = { await MainActor.run { access.layout(meetingsFolder: meetingsRoot) } }`.
- **`MacRecorderModel.forTesting(staging:meetingsRoot:defaultContext:contextFolders: ContextFolderAccess? = nil)`**:
  both providers are
  `{ box.url.map { access.resolve(); return access.layout(meetingsFolder: $0) } }`.
- **`MacBundleImportModel.importForTesting(bundle: URL, meetingsRoot: URL, contextFolders: ContextFolderAccess, destination: String) -> String`**
  returns the new key on success, or the failure message.

## 6. Tests

### EarshotCore (`swift test` in the sandbox)

- `MacRecorderTextTests.noticeTextsAreExact`: one entry added (approved). It
  now covers 9 cases, the exact texts, no em-dash, and distinct messages.
- New `MacRecorderTextLayoutTests.waitingForContextFolderNoticeUsesTheSharedText`:
  `MacRecordingNotice.waitingForContextFolder.message == ContextFolderNotice.waitingForContextFolder`,
  and `MacRecordingNotice(rawValue: "waitingForContextFolder") == .waitingForContextFolder`.

Every Core rule this step relies on is already tested by step 24r: layout,
keys, list, refusals, delivery, move, import, text, prune, changes.

### App (CI's macOS job; `macOS/Tests/ContextFolderWiringTests.swift`, `@MainActor @Suite(.serialized)`)

Fixtures follow `MoveWiringTests`:

- a base temporary folder holding `Meetings/` (with `business/` and
  `personal/`), `AppSupport/` and `Staging/`
- chosen folders `WorkMeetings/`, `HomeMeetings/` and `Archive/` as siblings
  of `Meetings/` (never inside it, which would be refused)
- the same `meeting(...)` helper shape: `meeting.json`, a WAV, a transcript,
  and notes containing "Budget agreed"

The fakes are `StubURLProtocol` (existing, `Shared/Tests/Fakes`),
`MemoryPreferenceStore` and `FolderBookmarks.plainPaths` (app DEBUG code).
No test imports EarshotCore.

| Acceptance criterion (PLAN step 24r, "together") | Tests |
|---|---|
| Settings shows Business and Personal folders, each with Choose, defaulting to `business/` and `personal/` | `settingsShowsStandardFoldersByDefault` (SettingsViewModel on `AppServices.testing(…, contextFolders: .forTesting())` with `meetingsFolder.useFolderForTesting(root)`; after `load()`, the lines are `business` and `personal` with the display paths of `<root>/business` and `<root>/personal`, and `isMissing` is false). The Choose button is checked by reading (5.4) and on a device (R1). |
| An install that never chooses sees no change; nothing rewritten on upgrade; existing default-layout tests pass unchanged | `noContextFoldersMeansNothingWritten` (resolve on an empty store returns no ids, `storedDataForTesting == nil`, `heldCountForTesting == 0`; a library over it lists `business/x` and `personal/y` with exactly those keys, and the store is still empty after a scan). Every existing app test, unedited. |
| A chosen folder is kept as a bookmark, as the meetings folder is; no new entitlement | `choosingStoresTheListAndHoldsAccess` (after `chooseForTesting("business", WorkMeetings)`, `storedDataForTesting` is non-nil and holds `"name":"business"`, `currentIDForTesting("business") == "000000000001"`, `heldCountForTesting == 1`). Security-scoped bookmarks themselves are R2 and R12 on a device. `apple_config.py --check` (in `make check`) shows the entitlements unchanged. |
| After a choice, recordings, imports and Move to go to the current folder | `recordingToBusinessLandsInTheChosenFolder` (recorder with the access: record 1 s to Business, stop; one meeting folder in `WorkMeetings`, none in `Meetings/business`). `importToAChosenFolderReturnsItsKey` (the key starts `business@000000000001/`, and the folder is in `WorkMeetings`). `moveFromEarlierToBusinessLandsInChosenFolder` (a meeting in `Meetings/business` moves into `WorkMeetings`; `moveChoicesForTesting` for the new key shows Business disabled). |
| The previous folder becomes earlier and stays in the library; its meetings work in place; changing again keeps earlier folders that hold meetings | `standardBusinessMeetingStaysListedAsEarlier` (after the choice, `business/old` and `business@000000000001/new` are both rows; the sidebar Business count is 2). `earlierFolderMeetingWorksInPlace` (in an earlier chosen folder after a second choice: detail loads transcript, notes and playback files; search "budget" finds it; rename changes its title; Delete Recording removes its audio; `copyRecordingPointer` gives `**Recording**: <Archive path>/<name>/`; the folder is still in `Archive`). `changingAgainKeepsEarlierFoldersWithMeetings` (choose WorkMeetings, then HomeMeetings for Business, with a meeting in WorkMeetings; after a refresh, `earlierIDsForTesting("business") == ["000000000001"]` and its meeting is still a row). `transcriptionPassReachesAChosenFolderMeeting` (a pending meeting in the chosen folder, a stub that answers 503 to every request; after `runPassAndWaitForTesting`, `transcription.row(id: "business@000000000001/<name>") != nil`). |
| The library reloads on changes in a current or an earlier folder | `libraryWatchesAChosenFolder` (`watches: true`; after the first scan a new meeting folder is written into `WorkMeetings`; within 20 s, polling every 100 ms as `FolderWatcherTests` does, its key is a row). `FolderWatcherTests.reportsEventsUnderEitherOfTwoPaths` (new: one watcher on two folders reports an event under each). |
| An empty earlier folder is dropped by itself, no file touched; an unreachable earlier folder is not an error, and Settings shows one line with Remove that only forgets it | `emptyEarlierFolderIsDroppedAndNoFileTouched` (choose WorkMeetings, then HomeMeetings; WorkMeetings is empty; after `refreshAndWaitForTesting`, `earlierIDsForTesting("business")` is empty, and WorkMeetings exists with the same listing). `pruneWaitsWhileDelivering` (the same with `setDeliveringForTesting(true)`: the id is kept; after `false` and a refresh, it is dropped). `unreachableEarlierFolderIsSilentAndRemovable` (an earlier folder with a meeting is removed from disk; the library has no notice line and no error message, and its rows are gone; Settings `earlierFolderLines` has one line, `"Earlier Business folder <path> cannot be found."`; `removeEarlierFolder(id:)` empties it, and the hook fired once; recreating the folder afterwards brings nothing back). |
| Move: to the destination's current folder; an earlier-folder meeting to its own context's current; one `rename(2)`; another volume refused with a reason | `moveFromEarlierToBusinessLandsInChosenFolder` (above). `moveToAnUnreachableBusinessIsRefusedWhole` (WorkMeetings removed; the move gives the exact `destinationUnavailable` text and nothing moves). One `rename(2)` and EXDEV are proven in Core (24r `MacMeetingMoveLayoutTests`) and on a device (R6). |
| Same folder name in two folders: both shown, every action reaches the right one | `sameNamedMeetingsInBothFoldersAreBothRows` (`business/x` and `business@000000000001/x` are two rows; Delete on the chosen one leaves `Meetings/business/x` and its row). |
| Choosing is refused, with a message and nothing changed, for each refusal | `refusalsShowTheirMessageAndChangeNothing`. These choices, each giving its exact Core message with `storedDataForTesting` byte-equal before and after: the meetings folder; a meeting folder; a folder inside `Meetings`; `HomeMeetings` for Business after it was chosen for Personal; a folder inside WorkMeetings; the base folder (holds the meetings folder); a read-only folder (`notWritable`; permissions 0o555, restored in cleanup). `meetingsFolderChooserRefusesAnOverlap` (SettingsViewModel: `chooseMeetingsFolderForTesting(url: <base folder>, bookmark: Data("x".utf8))`, where the base folder holds the chosen WorkMeetings, gives the "overlaps the folder for Business meetings" text in `message`, and the meetings bookmark key stays absent). |
| A missing current folder: reported in the library and at Record; recording to it refused; the other context and the meetings folder keep working | `libraryShowsTheUnreachableFolderLine` (WorkMeetings removed; `folderNotices` is exactly `ContextFolderNotice`'s Business line, written out in the test as text; `Meetings/business` rows still listed). `recordRefusedWhenBusinessFolderIsUnreachable` (`startErrorText` is the exact `contextFolderUnavailable(.business)` text, activity idle, nothing staged; then Personal and Meetings folder each record and deliver). `recordPanelLineFollowsSaveTo` (after `menuOpened()`, `contextFolderNoticeText` is the exact Business line with Save to Business, nil for Personal). `deliveryWaitsForAnUnreachableBusinessFolderAndDeliversPersonal` (record Business while reachable, remove WorkMeetings, stop: `noticeText` contains the waiting text, `waitingCount == 1`, Personal recording delivered; recreate WorkMeetings; `deliverIfWaitingForContextFolder()` delivers it into WorkMeetings and the notice clears). |
| Contexts stored as a list | Core (24r). `choosingStoresTheListAndHoldsAccess` checks that the app writes that shape. |
| "Meetings folder" stays the third Save to choice; top-level meetings shown | Existing `RecorderContextTests` and `LibraryLayoutTests`, unedited. |
| iPhone unchanged; CLI unchanged | The iPhone test suite runs unedited in CI. `git diff --stat` (section 7). |
| No folder path is logged | By construction (5.9; `LogMessage` refuses `String`). Review grep (section 7). R14 on a device. |
| No new entitlement, no new dependency | `apple_config.py --check`; `git diff --stat` on `Package.swift`, `project.yml` and the entitlements files is empty. |
| App test code does not import EarshotCore | grep (section 7). |
| `make check` passes; LIVE-CHECKLIST has the section | `make check`; the section exists (R0 to R15). |

**Added criteria:**

- **Access is balanced.** `resolveTwiceHoldsOneAccessPerFolder`: two
  `resolve()` calls leave `heldCountForTesting == 1`. After the folder is
  removed and `resolve()` runs, it is 0. After `remove(earlierID:)`, the id
  is no longer held. Test the counting with a `FolderBookmarks` built in the
  test whose `startAccess` and `stopAccess` count calls. It is an app type,
  so the test can build one. Starts minus stops must equal the held count.
- **A rename of a chosen folder is followed.** This holds on a device with
  real bookmarks (R12b), not with plain paths.

Existing app tests: unedited. Existing Core tests: only the one approved entry.

## 7. Verification

In the sandbox (do not start a second `make check` while another runs in this
tree):

```sh
cd /home/sandy/dev/earshot && make check
cd apps/EarshotCore && swift test --filter 'MacRecorderText'
# Syntax of every app file (part of make check's lint; can run alone):
bash /home/sandy/dev/earshot/apps/ci/parse_swift.sh
cd /home/sandy/dev/earshot
# Nothing outside the step:
git diff --stat apps..HEAD -- bin python tests etc install.sh .github apps/iOS apps/ci \
  apps/macOS/Support apps/project.yml apps/EarshotCore/Package.swift            # empty
# EarshotCore changes are only the notice case, its doc line and the two test files:
git diff --stat apps..HEAD -- apps/EarshotCore
# The only edit to an existing Core test is one added dictionary line:
git diff apps..HEAD -- apps/EarshotCore/Tests/EarshotCoreTests/MacRecorderTextTests.swift
# App tests never import EarshotCore:
grep -rn 'import EarshotCore' apps/macOS/Tests apps/Shared/Tests apps/iOS/Tests       # empty
# New log lines are fixed text (inspect each hit):
git diff apps..HEAD -- apps | grep '^+' | grep -n 'logger\.\(info\|error\|debug\)'
# No em-dash in new text:
git diff apps..HEAD -- apps | grep '^+' | grep -n $'\xe2\x80\x94'                          # empty
# Mount notifications' userInfo is never read:
grep -n 'userInfo' apps/macOS/App/Library/MacLibraryModel.swift apps/macOS/App/Recorder/MacRecorderModel.swift  # empty
# Existing app tests unedited:
git diff --stat apps..HEAD -- apps/macOS/Tests apps/Shared/Tests   # only ContextFolderWiringTests.swift (new) and FolderWatcherTests.swift (added lines only)
```

**CI's macOS job** (`make check-apple`) proves:

- Both apps compile, and the Mac and iPhone tests pass, including
  `ContextFolderWiringTests` and the new `FolderWatcherTests` test.
- The entitlement allowlist and privacy manifests are unchanged.
- The Release build has none of the DEBUG seams.

This step needs no host action. `apps/ci/ci.yml` is unchanged.

**On a device** (the "Step 24r: Context folders" section of
`apps/LIVE-CHECKLIST.md`, on a TestFlight Mac build made after step 24r2).
The verifier lists these as UNVERIFIED. Each check is an action and its
expected result.

- **R0** (edited): as now, but the last sentence becomes "Settings shows
  Business folder `~/Notes/meetings/business` and Personal folder
  `~/Notes/meetings/personal`, each with Choose…".
- **R1.** On that upgraded install, open Settings, then in Terminal run
  `defaults read <bundle id> earshot.context-folders`.
  - Expected: the two rows show the standard folders.
  - Expected: Terminal says the key does not exist.
  - Expected: the library's counts are as before.
- **R2.** Choose a new empty `~/Work/Meetings` for Business, and record a
  30-second Business call.
  - Expected: it lands in `~/Work/Meetings`.
  - Expected: it is listed under Business with the older Business meetings
    from `~/Notes/meetings/business`.
- **R3.** On an old Business meeting, do each of these: Play, click a
  timestamp, Summarize, Rename, Transcribe Again (on a pre-mix call), Delete
  Recording (on a transcribed one), and search a word in it.
  - Expected: each works.
  - Expected: Finder shows the folder still in `~/Notes/meetings/business`.
- **R4.** Move an old Business meeting with Move to, Business.
  - Expected: it moves to `~/Work/Meetings` in one step.
  - Expected: Move to shows Business greyed for it afterwards.
- **R5.** Copy one meeting folder from `~/Notes/meetings/business` into
  `~/Work/Meetings` in Finder, then rename one of the two.
  - Expected: there are two rows, and only that one changes.
  - Delete the copy. Expected: the other remains.
- **R6.** Choose a folder on an external drive for Personal, and import a
  bundle to Personal.
  - Expected: it lands on the drive.
  - Then Move to Personal on a Business meeting from the boot disk. Expected:
    "That folder is on another disk, so earshot cannot move the meeting there
    safely. Nothing was changed."
- **R7.** Eject the drive.
  - Expected: within a few seconds the library shows "The Personal folder
    (…) cannot be found. Reconnect its disk, or choose the folder again in
    Settings. Recording to Personal is off until then."
  - Expected: the menu shows its line when Save to is Personal.
  - Expected: Record gives "The Personal folder cannot be found. …".
  - Expected: Business and Meetings folder still record.
  - Reconnect the drive. Expected: within a few seconds the line goes, and
    Personal records.
- **R8.** Start a Personal recording, eject the drive, then Stop.
  - Expected: "A recording is kept in earshot because its folder cannot be
    found. …".
  - Reconnect the drive. Expected: within a few seconds, or on clicking into
    earshot, it is delivered to the drive and the line goes.
- **R9.** Choose another folder for Personal, then eject the old drive.
  - Expected: Settings shows "Earlier Personal folder … cannot be found."
    with Remove, and its help text on hover.
  - Click Remove. Expected: the line goes, and the drive's files are
    untouched when it is reconnected.
- **R10.** Choose a new folder for Business, then move every meeting out of
  `~/Work/Meetings` one by one.
  - Expected: after the next rescan, `~/Work/Meetings` is no longer an
    earlier folder (`defaults read` shows no entry for it).
  - Expected: the empty folder is still in Finder.
- **R11.** In Choose…, try each of these:
  - the meetings folder
  - the Personal folder
  - a meeting folder
  - a folder inside `~/Notes/meetings`
  - `~/Notes`
  - a folder inside the Business folder

  Expected: each shows its message, and Settings is unchanged. Then choose
  `~/Notes/meetings/business`. Expected: Business shows the standard folder
  again, and the previous folder stays in the library while it holds
  meetings.
- **R12.** Quit and relaunch.
  - Expected: chosen folders are reachable without any question.
  - Expected: a file change in a chosen folder in Finder updates the library.
  - **R12b.** Rename a chosen folder in Finder. Expected: after a moment, or
    on clicking into earshot, Settings shows the new name and its meetings are
    still listed.
- **R13.** In Terminal, run `earshot list`. Expected: only the meetings folder
  and its two subfolders are listed, as before.
- **R14.** Stream earshot's log subsystem in Console during R2 to R11.
  Expected: no folder path, folder name, id or meeting title appears in
  earshot's lines.
- **R15.** Change the meetings folder in Settings to `~/Work` (which holds
  the chosen `~/Work/Meetings`). Expected: "This folder overlaps the folder
  for Business meetings. Choose another meetings folder.", and the meetings
  folder is unchanged.

## 8. Deviations

### From Part B of `apps/steps/24r-context-folders.md`

1. **EarshotCore changes** (approved by the orchestrator):
   - the `MacRecordingNotice` case, whose text was already pinned by step 24r
   - its doc line
   - one entry in `noticeTextsAreExact`
   - one new test

   Part B said the EarshotCore change was nil. Step 24r left the case to this
   step.
2. **The bookmark seam and the id counter** replace Part B's
   `contextFolders: [String: URL]` and `unreachable:` parameters, and
   `resolveForTesting(defaults:) -> Bool`. With them, app tests run the
   app's real choose, resolve, prune and remove code. Unreachable is a
   removed directory, which is what the live code sees for a deleted folder.
   Security-scoped bookmarks remain device checks.
3. **Choose decides against `contextLayout()`**, not `usableLayout()`.
   `usableLayout()` resolves the meetings bookmark again, which tests cannot
   provide. The meetings folder held now is what every other screen uses, and
   the library's `rootChanged` handling resolves it again when it moves.
4. **Actions use `services.layout()`** (the last resolution), not a layout
   kept from the last scan. A chosen id never changes, so keys resolve the
   same way. This is also how today's code reads `meetingsFolder.current`.
5. **Re-resolution keeps the held access when the URL is the same.**
   Starting and stopping on every scan is balanced but needless, and Apple
   warns that unbalanced access leaks until relaunch.
6. **Delivery on activation, and on a mount, only while a recording waits for
   a context folder.** Part B said "while `waitingCount > 0`". That would also
   run when the meetings folder is lost, which already routes to its chooser.
   The mount and unmount observers (library, recorder) are new. FSEvents does
   not reliably report a watched folder on an ejected volume (2), and the
   brief wants the missing folder reported.
7. **`MacRecorderModel` has two layout providers** (usable for delivery and
   Start; context-only for the menu), so opening the menu does not resolve the
   meetings bookmark again.
8. **LIVE-CHECKLIST:** R0's last sentence is edited, because after this step
   Settings shows the rows. R12b and R15 are added.

### `apps/DESIGN.md` edits (section 4 only)

- **4.5, "What is built and what is not":**
  - Replace the bullet with: step 24r built EarshotCore's side, and step
    24r2 wires the Mac app (Settings, bookmarks, access, the watcher, the
    notices, pruning).
  - Remove "The Mac app does not use any of it until step 24r2" and the list
    after it.
- **4.5, "Choosing":** add these points:
  - The panel's message.
  - The decision is made against the layout with the context folders
    resolved again and the meetings folder as held.
  - Access is held per folder, and a re-resolution to the same place keeps
    it.
  - A missing current folder's row says "This folder cannot be found."
  - Remove's help text.
- **4.5, "Earlier folders are dropped when empty":**
  - Replace "done by the app in 24r2" with "done by the app".
  - Add "and no rename, delete or move of the library window is running".
  - Add that a rescan follows a drop.
- **4.3, "More triggers":**
  - Replace with: after a context folder is chosen or removed in Settings,
    and when the app becomes active or a volume mounts while a recording
    waits for a context folder.
  - Add that the record panel's line is read when the menu opens and after
    each delivery pass.
- **4.12, "Changes on disk":**
  - Replace "(app, step 24r2: one stream over several paths)" with: one
    stream over the meetings folder and every reachable chosen folder,
    rebuilt when that set changes, and a rescan on a volume mount or unmount.
  - Add: a changed root that leaves the meetings folder usable resolves the
    context folders again at the rescan, and never opens the folder chooser.
- **4.12, "A chosen folder that cannot be reached":** remove "Until step
  24r2 the app shows neither line."

### `apps/APPLE-SETUP.md`, section 9

After the first paragraph, add:

> The same applies to a folder you choose for Business or Personal in
> earshot's Settings. It can be anywhere on the Mac, but not in iCloud Drive,
> and not in Desktop or Documents with that setting on. earshot does not
> check. A folder on another disk works, but Move to cannot move a meeting
> onto it from this disk. Use Finder for that.

No operator decision changes. No new entitlement and no new dependency.

## 9. Out of scope

- **Step 24s:**
  - the sheet after a choice
  - "Move Meetings Here…"
  - counts of earlier meetings in Settings
  - listing reachable earlier folders in Settings

  In this step, choosing a new folder only makes the previous one an earlier
  folder that stays in the library.
- Named contexts beyond Business and Personal, and any screen to add one.
- The iPhone (one folder, unchanged).
- The CLI (unchanged until step 25).
- Checking whether a chosen folder is in a synced place.
- Copying across volumes.
- Refusing an overlap in the first-run and lost-folder meetings choosers. Per
  DESIGN 4.5 they run only when no layout is usable, and they are unchanged.
- A rescan of the library after the meetings folder is changed in Settings.
  That is today's behaviour, unchanged here.

## Orchestrator additions (2026-12-09)

Sent back by the orchestrator after the first verification round, which
passed with notes. These three changes are approved scope:

1. `apps/Shared/Sources/SettingsViewModel.swift`: `meetingsFolderRefusalText`
   is a plain observed stored property, as section 4 of this plan says, not
   `@ObservationIgnored`. `meetingsFolderChooserRefusesAnOverlap` was
   extended to check that a reader of `message` is invalidated.
2. `apps/macOS/Tests/ContextFolderWiringTests.swift` (new in this step): four
   expectations build the displayed path with a local `display(_:)` helper
   that abbreviates the home folder to `~`, so they hold in an unsigned test
   host and in a signed, sandboxed one.
3. `apps/DESIGN.md` 4.5: one stray blank line removed.
