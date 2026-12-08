# Step 24p: Transcribe a call again

**For the operator: nothing blocks the step and no decision is needed.**

- **The Mac library already allows a multiple selection.** Step 24k made the
  section list `List(selection: Set<String>)` with
  `contextMenu(forSelectionType:)` (`apps/macOS/App/Library/MacLibraryView.swift`).
  So "Transcribe Again…" acts on every qualifying meeting of the selection,
  and Select All (Cmd-A) in a section followed by a right-click is the
  "transcribe all earlier calls" action. The brief's question to the operator
  (a separate "transcribe all" action) does not arise. The single-meeting
  action does not depend on it either way. If the operator still wants a
  one-click item (for example in the Pending view), that can be a later step.
- **Two choices are recorded in DESIGN section 8 (the agent's decisions):**
  - Transcribe Again runs **one job at a time**. Today the transcriber spawns
    every pending job at once. A backlog of 100 calls would then stage 100
    mixes (about 115 MB per hour of audio each) and decode 100 calls at the
    same moment.
  - A Transcribe Again result **posts no notification**, so a backlog does
    not raise one per meeting.

  Both are easy to reverse.
- **The old transcript is copied, not moved, at confirm.** It stays readable
  at `transcript.json` until the new one replaces it. This is how "a failure
  leaves the old transcript in place" and "no half-state after a quit" both
  hold (Deviation 1).

This plan has already written `apps/DESIGN.md` section 4.16, plus the
cross-references in 4.2, 4.4, 4.11, 4.12, 4.14, 4.15 and 8 (Deviation 7).
The implementer does not rewrite them, but corrects them if the code has to
differ and says so.

## 1. Outcome

On the Mac, a call whose transcript was made before step 24o offers
"Transcribe Again…". A qualifying call has:

- both channel files
- a readable `transcript.json` without `channels.near_audio: "mix"`
- no job state

The offer appears in the row's context menu (for one row or several
selected) and as a line with a button on the meeting screen.

After a confirmation that says what is kept and what is replaced, EarshotCore:

1. copies `transcript.json` and `transcript.md` byte for byte to
   `earlier-transcript.json` and `earlier-transcript.md` (`-2`, `-3` and so
   on, never overwriting)
2. writes `.earshot-transcribe-again`
3. runs a transcriber pass

The transcriber treats the meeting as a pending call. It sends it through
step 24o's mix route, one Transcribe Again job at a time. When earmark
answers, it replaces `transcript.json` and then `transcript.md`, but only
once a kept copy holds their exact bytes. It records which `notes.md` was
summarized from the earlier transcript, then removes the request.

Until then, the old transcript is shown with the usual status ("Uploading",
"Waiting", "Transcribing", or a failure with Retry). A failure leaves both
old files untouched.

`notes.md` is never touched. The meeting screen says the summary came from
the earlier transcript until `notes.md` changes (Summarize again).

The library, search, Pending, bundles, Delete Recording and the CLI read
only the exact file names, so the copies are never meeting content. They
move with the folder and go with Delete.

The iPhone, in-person meetings, the CLI and the contract are unchanged.
LIVE-CHECKLIST gains a "Step 24p" section.

## 2. Findings

### 2.1 The code as it is (read on branch `apps-step-24p-transcribe-again`, after 24o)

- **Selection.** The section list is multi-select (step 24k):
  - `MacLibraryModel.selectedKeys` and `selectMany(_:)`
  - `rowMenu(_ keys:)` shows the usual items for one row, and only Move to
    for several

  The search list is single-select and has no context menu. The Pending
  view is its own list (`MacPendingView`).
- **What decides "has a transcript".** Every check is a file test of the
  exact name `transcript.json`:
  - `MeetingLibrary.entry` (`hasTranscript: isFile(MeetingFolder.transcriptJSONFileName)`)
  - `LibraryPending.select`, `MacPendingActions.transcribeRefusal`
    (`.alreadyTranscribed`)
  - `MeetingAudioRemoval.refusal`
  - `MacTranscriber.process` (`facts.hasTranscript`)
  - `MacTranscriber.publish` (`.existing` when the file is there)

  The "is a meeting" markers are `meeting.json`, `transcript.json`,
  `far_remote.wav` and `far_remote.flac`. Other file names in a folder are
  never read.
- **Search** (`LibrarySearch`) reads `transcript.json` (through
  `readTranscript`) and `notes.md` on every query. There is no stored index.
- **Bundles.** `MeetingBundle.export` walks `MeetingBundleFile` cases
  (an allowlist of 8 names). Import refuses unknown names. A kept copy can
  never enter a bundle, and adding one would break the 4.4 contract and
  older importers.
- **Move** is one `rename(2)` of the folder (`MacMeetingMover.perform`), so
  everything in the folder goes with it. It refuses only when the
  transcriber or summarizer reservation fails, that is, while a task runs.
- **Delete Recording.** `MeetingAudioRemoval.removeAudio` removes only the
  scan's `audioFiles` (`far_remote`, `near_me`, `monitor_stereo`).
  `isOffered` and `refusal(for:)` both key on `.earmark.json`. Neither
  knows about a request file, so both need the new check (5.9).
- **The CLI** reads exact names only. In `python/meetings.py`, lines 38,
  73, 147 and 278 use `transcript.json`. `python/summarize.py` (lines 71
  and 75) uses `transcript.md` and `transcript.json`.
  `skills/meeting-narrative/SKILL.md` names `transcript.json` and
  `transcript.md`. Nothing globs `transcript*`. That is why the copies are
  named `earlier-transcript…` and not `transcript-…`.
- **The transcriber.**
  - `performPass` spawns a task for every meeting whose plan says upload or
    poll, with no limit (`process`, then `start`, then `spawn`).
  - For a meeting the Mac did not record, `isTaken` needs `requested`
    (in-memory) or a saved slot state with `started_at`. After a relaunch,
    a CLI call waiting to be transcribed again would not be taken without a
    durable request (5.4).
  - `if entry.hasTranscript, tasks[id] == nil { requested.remove(id) }`
    would drop it too.
- **`TranscriptionPlan.decide`** returns `.finish` or `.show(.done)` as soon
  as `hasTranscript` is true. With `hasTranscript` false, no saved state and
  a key, it returns `.upload`. A saved `done` state with the same key gives
  `.poll`, and `JobRunner.run` then fetches the transcript again
  (`case .done:` calls `spec.fetch`). A quit after earmark answered but
  before the files were written therefore re-fetches and stores again.
- **`storeDocument`/`publish`** are synchronous on the actor between the
  json and md writes (no `await`). A pass cannot interleave with a write.
- **`AtomicFile.write`** writes `.<name>.tmp-<UUID>` and calls `rename(2)`
  over the target. `ExclusiveFile.publish` (internal to EarshotCore) links a
  temporary file to the target and returns `.exists` instead of replacing.
- **Summary keys.** `SummaryPlan.decide` resumes a saved summary state only
  when its key equals the current key, which comes from the current
  transcript. After the transcript is replaced, an older saved summary
  state shows `.none` and is never resumed against the new transcript.
  `PhoneSummarizer.reserve(folderName:)` returns false while a summary task
  runs. The mover already uses it.
- **notes.md** ends with
  `_generated by earshot (earmark/<model>) <generatedAt>_` (`NotesFile.render`).
  A new summary therefore always changes its bytes: the time is to the
  second.
- **Rename** rewrites only `meeting.json`'s title. The apps have no speaker
  editing. `transcript.json`'s `title` is a copy of the title made at
  transcription time, and the new transcript takes the current one.
- **Detail and row.**
  - `MacMeetingDetail.load` already parses `transcript.json` (via
    `folder.readTranscript()`), so `isFromMix` costs nothing there.
  - `MacLibraryRow.rows(from:section:)` is built on the main actor in
    `rebuildRows()`, so it must not read files.
  - The scan runs in `Task.detached` in `scanOnce`, which is where the new
    survey goes.
- **`LibraryChanges`** ignores hidden names. Writing or removing a dotfile
  alone does not reload the list. The model refreshes explicitly after the
  action, and the transcriber's json replacement triggers a reload.
- **App tests that construct views.**
  - `LibraryLayoutTests.pane` calls
    `MeetingDetailView(model:detail:requestRename:requestDelete:)`, so the
    new closure parameter needs a default.
  - Its meetings have only `far_remote.wav`, so they never qualify, and the
    existing layout budgets are unaffected.
  - `MeetingMoreMenuTests` pins the More menu's items exactly. This plan
    adds nothing to that menu.
- **Transcript layout.** `transcript.json` is Python's
  `json.dump(indent=2, ensure_ascii=False)` layout in the apps and the CLI:
  - top-level keys at 2 spaces
  - `"channels": {` before `"segments": [`
  - `"near_audio": "mix"` on its own line at 4 spaces, last in `channels`

  Checked in `Tests/Fixtures/call-transcript/mix.transcript.json` (line 22)
  and `both.transcript.json`. Test meetings in the app tests use compact
  one-line JSON, which the head probe cannot decide; the whole-file parse
  must then decide (5.2).

### 2.2 Probe compiled in this sandbox (Swift 6.0.3, Linux, Swift 6 mode)

A scratch `main.swift` (deleted afterwards) showed:

- `FileHandle(forReadingFrom:)` and `read(upToCount:)` exist in
  Foundation on Linux.
- Splitting the head on `"\n"` and matching the exact line
  `    "near_audio": "mix"` works.
- `link(2)` onto an existing name returns -1 with `errno == EEXIST` on this
  tmpfs. `ExclusiveFile.publish`'s no-replace rule therefore holds in
  `swift test` here.

No Apple framework is new in this step.

### 2.3 Not checkable here

These are planned from the existing code (steps 24i, 24k and 24o use the
same SwiftUI APIs) and left to CI and the operator:

- the SwiftUI context menu and confirmation dialog on macOS
- the layout of the new detail lines
- AVFoundation decoding (step 24o's)

### 2.4 Dead ends to avoid

- **Renaming the old transcript away at confirm.** The meeting would then
  have no `transcript.json` while it waits. It would show "Not
  transcribed", enter Pending, drop out of search, and lose Delete
  Recording. A failure would need a rename back, which breaks "never
  overwrite".
- **Adding a field to `LibraryEntry`, or reading `transcript.json` in
  `MeetingLibrary.scan`.** Every transcriber pass and the scale tests pay
  for it. Use the separate survey (4.3).
- **Parsing every call's whole `transcript.json` on each library scan.**
  About 1 MB per hour of call, re-read on every folder event. Use the head
  probe (4.2).
- **Comparing the timestamps in `notes.md` and `transcript.json`** to decide
  the summary line. That parses user-editable text and depends on clocks.
  Use the recorded hash (5.8).
- **Writing `transcript.md` before `transcript.json`.** A quit in between
  would leave a mix `transcript.md` with an old `transcript.json`, and the
  next store would keep the new md as an "earlier" copy. Write json first
  (the json is the commit point) and repair the md (5.7).
- **Adding "Transcribe Again…" to `MeetingMoreAction`.** That breaks
  `MeetingMoreMenuTests`. Use a line and a button in the detail header.

## 3. Files

EarshotCore (`apps/EarshotCore/Sources/EarshotCore/`):

| File | Change |
|---|---|
| `TranscriptOrigin.swift` (new) | Whether `transcript.json` is missing, from the mix, earlier, or unreadable. Head probe plus whole-file fallback (4.2). |
| `TranscribeAgainFiles.swift` (new) | `MeetingFolder`: the request file, the kept copies, the earlier-notes record, settling (4.1). |
| `MacTranscribeAgain.swift` (new) | The offer rule, texts, displayed status, survey, errors, report, actions (4.3 to 4.5). |
| `MacTranscriber.swift` | Request handling in the pass, one at a time, replace path, settle, no notification, `MacTranscriptWriteStep.beforeReplace` (4.6). |
| `MacLibrary.swift` | `MacLibraryRow` gains the two flags, `canSummarize`, `offersDeleteRecording(transcriptionInFlight:)`, the "Waiting" rule; `rows(from:section:survey:)` (4.7). |
| `MacMeetingDetail.swift` | `transcribeAgain` state and `summaryIsFromEarlierTranscript` (4.7). |
| `MeetingAudioRemoval.swift` | `refusal(for:)` gives `.beingTranscribed` when `.earshot-transcribe-again` is a file, after the `.earmark.json` check (5.9). |

EarshotCore tests (`apps/EarshotCore/Tests/EarshotCoreTests/`), all new files:

- `TranscriptOriginTests.swift`
- `TranscribeAgainFilesTests.swift`
- `MacTranscribeAgainSurveyTests.swift`
- `MacTranscribeAgainTextTests.swift`
- `MacTranscribeAgainActionsTests.swift`
- `MacTranscriberTranscribeAgainTests.swift`
- `MacTranscriberTranscribeAgainRecoveryTests.swift`
- `MacLibraryRowTranscribeAgainTests.swift`
- `MacMeetingDetailTranscribeAgainTests.swift`
- `TranscribeAgainLibraryTests.swift` (library, search, pending, bundle, move and Delete Recording ignore or carry the files)
- `TranscribeAgainAudioRemovalTests.swift` (Delete Recording refused while a request waits)
- `Support/TranscribeAgainFixtures.swift` (helpers, 6.4)

App (`apps/macOS/App/Library/`):

| File | Change |
|---|---|
| `MacLibraryModel.swift` | Survey from the detached scan; `Row` and `Detail` fields; `transcribeAgainKeys(for:)`, `transcribeAgainPrompt(for:)`, `transcribeAgain(keys:)`; `transcriptionLine` and `canSummarize` use the core rules; `canDeleteRecording` uses `offersDeleteRecording`. |
| `MacLibraryView.swift` | Row menu items (one row, several rows); one more `confirmationDialog`; passes `requestTranscribeAgain` to the detail. |
| `MeetingDetailView.swift` | The offer line with its button, the waiting line, the earlier-summary line; `var requestTranscribeAgain: () -> Void = {}`. |
| `LibraryDebugSupport.swift` | DEBUG helpers for the wiring test: `transcribeAgainAndWaitForTesting(_ keys: [String]) async -> Bool`, `waitForTranscriptionIdleForTesting() async`, `rowFlagsForTesting(key:) -> (offered: Bool, requested: Bool, canSummarize: Bool, canDeleteRecording: Bool)?`, `detailLinesForTesting() -> [String]`. |

App tests (`apps/macOS/Tests/`):

- `TranscribeAgainWiringTests.swift` (new).
- `LibraryLayoutTests.swift`: one new `@Test` added; no existing test changed.

Docs:

- `apps/DESIGN.md`: already edited by this plan (Deviation 7).
- `apps/LIVE-CHECKLIST.md`: new "Step 24p" section after "Step 24o" (7.3).
- `apps/PLAN.md`: status of 24p to `done` (the loop does this).

Nothing changes under `apps/iOS`, `apps/Shared`, `apps/contract`, `bin/`, `python/`, `tests/`, `etc/`, `.github/`, `apps/ci/`, `apps/project.yml` or `Makefile`.

## 4. Interfaces

Names are binding where the tests or the app use them. Private helpers are the implementer's choice.

### 4.1 `TranscribeAgainFiles.swift`

```swift
public enum TranscribeAgainFileError: Error, Sendable, Equatable {
    case noTranscript      // transcript.json is not a file
    case noFreeName        // numbers up to keptTranscriptLimit all used
    case couldNotWrite
}

public struct KeptTranscript: Sendable, Equatable {
    public let number: Int            // 1 for the unnumbered pair
    public let jsonName: String
    public let markdownName: String?  // nil when there was no transcript.md
}

public enum TranscribeAgainSettlement: Sendable, Equatable {
    case none                         // no request file
    case pending                      // request stands: transcript.json missing, earlier or unreadable
    case finished(repairedMarkdown: Bool)
    case couldNotClear                // transcript is from the mix, the request file could not be removed
}

extension MeetingFolder {
    public static let transcribeAgainMarkerFileName = ".earshot-transcribe-again"
    public static let earlierNotesFileName = ".earshot-earlier-notes"
    public static let keptTranscriptBaseName = "earlier-transcript"
    public static let keptTranscriptLimit = 99

    /// 1 -> "earlier-transcript.json"; n >= 2 -> "earlier-transcript-<n>.json".
    public static func keptTranscriptJSONName(_ number: Int) -> String
    /// 1 -> "earlier-transcript.md"; n >= 2 -> "earlier-transcript-<n>.md".
    public static func keptTranscriptMarkdownName(_ number: Int) -> String
    /// Numbers n in 1...keptTranscriptLimit for which either name of pair n exists, ascending.
    public func keptTranscriptNumbers() -> [Int]

    /// .earshot-transcribe-again is a regular file (a directory of that name does not count).
    public var isTranscribeAgainRequested: Bool { get }
    /// Writes the empty file (AtomicFile). Throws when the folder is missing or unwritable.
    public func markTranscribeAgain() throws
    /// Removes the file when it is a regular file; no-op otherwise.
    public func clearTranscribeAgain() throws

    /// 5.3. Throws TranscribeAgainFileError.
    @discardableResult public func keepTranscript() throws -> KeptTranscript

    /// notes.md a file: writes PortableSHA256.hexDigest(bytes) + "\n" to .earshot-earlier-notes (AtomicFile).
    /// No notes.md: removes .earshot-earlier-notes if present.
    public func recordEarlierNotes() throws

    /// 5.8: transcript?.isFromMix == true, no request file, the record's trimmed text
    /// equals the SHA-256 hex of notes.md's current bytes. False on any read problem.
    public func summaryIsFromEarlierTranscript(_ transcript: TranscriptDocument?) -> Bool

    /// 5.7. Never throws; reports.
    public func settleTranscribeAgain() -> TranscribeAgainSettlement
}
```

### 4.2 `TranscriptOrigin.swift`

```swift
public enum TranscriptOrigin: Sendable, Equatable {
    case none        // transcript.json is not a file
    case mix         // channels.near_audio == "mix"
    case earlier     // readable, not from the mix
    case unreadable  // cannot be read or parsed

    public static let headLimit = 65_536

    /// For a parsed document: .mix when document.isFromMix, else .earlier.
    public init(_ document: TranscriptDocument)

    /// Reads at most headLimit bytes; probe; when undecided, the whole file
    /// with TranscriptDocument(data:). I/O: call off the main actor.
    public static func of(_ folder: MeetingFolder) -> TranscriptOrigin

    /// The head rule (5.2). nil when the bytes do not decide.
    public static func probe(head: Data) -> TranscriptOrigin?
}
```

### 4.3 `MacTranscribeAgain.swift`: rule, texts, status, survey

```swift
public enum MacTranscribeAgainState: Sendable, Equatable {
    case notOffered, offered, requested
    /// Summarize is allowed unless requested.
    public var allowsSummarize: Bool { get }
}

public enum MacTranscribeAgain {
    public static let menuTitle = "Transcribe Again\u{2026}"
    public static let buttonTitle = "Transcribe Again"
    public static let offeredText =
        "This transcript was made before earshot transcribed calls from the mix, so some words may appear twice."
    public static let requestedText =
        "Transcribing again from the mix. The earlier transcript is shown until the new one is ready."
    public static let earlierSummaryText =
        "This summary was written from the earlier transcript. Click Summarize again to update it."

    /// 5.1. `origin` is called at most once, last, and only when every other test passed
    /// (or the request file is there).
    public static func state(of entry: LibraryEntry,
                             origin: () -> TranscriptOrigin) -> MacTranscribeAgainState

    /// isRequested and status nil, .notNeeded or .done: .waiting. Otherwise status unchanged.
    public static func displayedStatus(_ status: TranscriptionStatus?,
                                       isRequested: Bool) -> TranscriptionStatus?

    /// 5.10.
    public static func confirmationTitle(titles: [String]) -> String
    public static func confirmationMessage(count: Int, anyNotes: Bool) -> String
}

public struct MacTranscribeAgainSurvey: Sendable, Equatable {
    public var offered: Set<String>    // MacMeetingsLocation keys
    public var requested: Set<String>
    public init(offered: Set<String> = [], requested: Set<String> = [])
    public static let empty: MacTranscribeAgainSurvey

    /// state(of:origin: { TranscriptOrigin.of(entry.folder) }) for every entry. I/O.
    public static func make(from scan: LibraryScan) -> MacTranscribeAgainSurvey
    public func state(forKey key: String) -> MacTranscribeAgainState
    /// The offered keys among `keys`, in the given order, each once.
    public func offeredKeys(_ keys: [String]) -> [String]
}
```

### 4.4 `MacTranscribeAgain.swift`: errors and report

```swift
public enum MacTranscribeAgainError: Error, Sendable, Equatable, CaseIterable {
    case notFound, stillRecording, beingDelivered, alreadyRequested, noTranscript, notACall,
         alreadyFromMix, unreadableTranscript, beingTranscribed, beingSummarized,
         couldNotKeep, couldNotStart
    public var message: String   // texts in 5.10
}

public struct MacTranscribeAgainRefusal: Sendable, Equatable {
    public let key: String
    public let title: String     // entry.title, else folder name, else key (user text)
    public let error: MacTranscribeAgainError
    public init(key: String, title: String, error: MacTranscribeAgainError)
}

public struct MacTranscribeAgainReport: Sendable, Equatable {
    public let requested: [String]               // in the order asked
    public let refused: [MacTranscribeAgainRefusal]
    public init(requested: [String] = [], refused: [MacTranscribeAgainRefusal] = [])
    public var total: Int { get }                // requested + refused
    /// nil when nothing was refused. total == 1: the refusal's message alone.
    /// Otherwise "Transcribing M of N meetings again." then one line per refusal:
    /// "\u{201C}<title>\u{201D}: <message>".
    public var message: String? { get }
}
```

### 4.5 `MacTranscribeAgain.swift`: actions

```swift
public struct MacTranscribeAgainActions: Sendable {
    public init(root: URL, staging: MacRecordingStaging, timeZone: TimeZone, clock: any Clock,
                transcriber: MacTranscriber, summarizer: PhoneSummarizer)

    /// Disk only, in order: notFound, stillRecording (unfinished or the CLI recording), beingDelivered.
    public func refusal(key: String) -> MacTranscribeAgainError?

    /// One meeting, no pass (5.4). Throws MacTranscribeAgainError.
    public func request(key: String) async throws

    /// Each key once, first position kept, one at a time; then one
    /// `await transcriber.runPass()` when at least one was requested.
    public func request(keys: [String]) async -> MacTranscribeAgainReport
}
```

### 4.6 `MacTranscriber.swift`

- `MacTranscriptWriteStep` gains `case beforeReplace`: after the earlier
  transcript is kept and the summary is recorded, before `transcript.json`
  is replaced. The existing cases are unchanged.
- `public static let transcribeAgainLimit = 1`.
- The private `Job` gains `let replaces: Bool`.
- The private state gains `againTasks: Set<String>`. An id is added when
  `start` spawns a job with `replaces == true`, and removed in `endTask`
  under the same token rule.
- New fixed log lines (`env.logger`):
  - info "transcript replaced from the mix"
  - info "a transcribe-again request was dropped"
  - info "transcript.md rewritten after transcribing again"
  - error "could not clear a transcribe-again request"

  None carries a name, title, path or words.
- No public signature changes.

### 4.7 Row and detail

`MacLibraryRow` (`MacLibrary.swift`):

```swift
public let canTranscribeAgain: Bool       // survey: offered
public let isTranscribingAgain: Bool      // survey: requested
// init gains trailing `canTranscribeAgain: Bool = false, isTranscribingAgain: Bool = false`
public static func rows(from scan: LibraryScan, section: MacLibrarySection,
                        survey: MacTranscribeAgainSurvey = .empty) -> [MacLibraryRow]
/// hasTranscript && !isTranscribingAgain
public var canSummarize: Bool { get }
/// MeetingAudioRemoval.isOffered(...) && !isTranscribingAgain
public func offersDeleteRecording(transcriptionInFlight: Bool) -> Bool
```

`statusText` and `statusIsFailure` first replace `transcription` with
`MacTranscribeAgain.displayedStatus(transcription, isRequested: isTranscribingAgain)`.
Everything else is unchanged.

`MacMeetingDetail` gains:

- `public let transcribeAgain: MacTranscribeAgainState`, from
  `MacTranscribeAgain.state(of: entry, origin: …)`. The origin is
  `TranscriptOrigin(document)` when `readTranscript()` parsed,
  `.unreadable` when it threw, and `.none` when there is no
  `transcript.json`.
- `public let summaryIsFromEarlierTranscript: Bool`, from
  `folder.summaryIsFromEarlierTranscript(document)`.
- `public var canSummarize: Bool { transcript.hasTranscript && transcribeAgain.allowsSummarize }`.

App `MacLibraryModel`:

- `Row` gains `canTranscribeAgain`, `isTranscribingAgain` and `canSummarize`.
  `canDeleteRecording` becomes `row.offersDeleteRecording(transcriptionInFlight:)`.
- `Detail` gains `transcribeAgain: MacTranscribeAgainState` and
  `summaryIsFromEarlierTranscript: Bool`.
- `private var survey = MacTranscribeAgainSurvey.empty`. The detached task
  in `scanOnce` returns `(LibraryScan, MacTranscribeAgainSurvey)`, with the
  survey made by `MacTranscribeAgainSurvey.make(from:)` inside the same
  task. `rebuildRows` passes `survey`.
- `func transcribeAgainKeys(for keys: Set<String>) -> [String]` returns
  `survey.offeredKeys(inListOrder(keys))`.
- `func transcribeAgainPrompt(for keys: [String]) -> (title: String, message: String)?`
  returns nil for no keys. Otherwise it returns `confirmationTitle(titles:)`
  over the rows' titles and `confirmationMessage(count: keys.count, anyNotes:)`,
  where `anyNotes` is true when any of those rows `hasNotes`.
- `func transcribeAgain(keys: [String]) async -> Bool` (5.11).
- `transcriptionLine(key:)` uses
  `MacTranscribeAgain.displayedStatus(row?.status, isRequested: <row or detail requested>)`.
  The status is shown unless it is nil, `.notNeeded` or `.done`.
- `canSummarize(_ detail:)` adds `&& detail.transcribeAgain.allowsSummarize`.

No settings keys, no preferences and no new file formats beyond the three
files of 4.1.

## 5. Behaviour and edge cases

### 5.1 The offer rule (`MacTranscribeAgain.state(of:origin:)`)

The first matching line wins:

1. `.earshot-transcribe-again` is a file:
   - `origin()` is `.mix`: `.notOffered`. The request is stale, and the
     next pass settles it.
   - Otherwise: `.requested`.
2. `!entry.hasTranscript`: `.notOffered`.
3. `entry.mode == .inPerson`: `.notOffered`. A nil mode, meaning a missing
   or unreadable record, counts as a call.
4. `MacTranscriptionRoute.choose(folder: entry.folder, isInPerson: false, userName: nil)`
   is not `.call`: `.notOffered`. Use the route function, not
   `usableChannelAudio`, so that the wav-before-flac rule and the
   1024-byte rule match the transcriber exactly.
5. `entry.hasTranscriptionJob`: `.notOffered`.
6. `origin()`: `.earlier` gives `.offered`. Anything else gives
   `.notOffered`.

`entry.isIgnored` is not consulted (5.4).

### 5.2 The head probe (`TranscriptOrigin.probe(head:)`)

The head is split on `\n`. When the head is shorter than `headLimit` it is
the whole file. When it is not, the bytes after the last `\n` are dropped
as a partial line. The lines are then walked in order:

- A line equal to `  "channels": {` sets `inChannels`.
- A line that starts with `  }` (two spaces, then `}`) clears `inChannels`.
- Inside channels, a line that starts with `    "near_audio": `:
  - equal to `    "near_audio": "mix"` or `    "near_audio": "mix",`:
    remember `sawMix`
  - any other value: return nil, and the whole-file parse decides
- A line that starts with `  "segments": ` returns `sawMix ? .mix : .earlier`.
- At the end of the lines, return nil.

`of(folder)`:

1. `transcript.json` is not a regular file: `.none`.
2. Read the head with `FileHandle.read(upToCount: headLimit)`. A read error
   gives `.unreadable`.
3. `probe` decided: that answer.
4. Otherwise read the whole file and parse it with
   `TranscriptDocument(data:)`. Success gives `TranscriptOrigin(document)`.
   An error gives `.unreadable`.

Strings in JSON cannot hold a raw newline. A line that starts with exactly
two spaces and a quote is therefore always a top-level key, and one with
four spaces inside `channels` is always a channels key, whatever the title
or warnings say.

### 5.3 Keeping the transcript (`keepTranscript()`)

1. Read the current `transcript.json` bytes `J`. A missing file throws
   `.noTranscript`, and a read failure throws `.couldNotWrite`. Read
   `transcript.md` as `M`, or nil when it is not a file.
2. Let `numbers = keptTranscriptNumbers()` and `h = numbers.max()`. If `h`
   exists, the json of pair `h` is a file whose bytes equal `J`, and the md
   of pair `h` either has bytes equal to `M` or is absent while `M` is nil:
   return that pair. Nothing is written.
3. Otherwise set `n = (h ?? 0) + 1`. While `n <= keptTranscriptLimit`:
   - `ExclusiveFile.publish(J, to: keptTranscriptJSONName(n))`
   - `.exists` (a race): `n += 1` and continue. Any throw raises
     `.couldNotWrite`.
4. `n > limit` throws `.noFreeName`.
5. If `M` is not nil, `ExclusiveFile.publish(M, to: keptTranscriptMarkdownName(n))`.
   `.exists` or a throw raises `.couldNotWrite`. The json copy just made
   stays. It is harmless, and the next attempt makes pair `n+1`.
6. Return `KeptTranscript(number: n, jsonName:, markdownName:)`.

A kept copy is never overwritten or removed by earshot. Gaps (a user
deleted pair 1) never cause reuse of a lower number.

### 5.4 Asking (`MacTranscribeAgainActions.request(key:)`)

1. `refusal(key:)`: throw it if it is not nil.
2. `transcriber.reserveForDeletion(id: key)`. False throws
   `.beingTranscribed`.
3. `summarizer.reserve(folderName: key)`. False ends the transcriber
   reservation and throws `.beingSummarized`.
4. With both reservations held, use the entry from
   `MeetingLibrary(...).entry(for:context:)`. A missing entry throws
   `.notFound`. Then the first matching rule wins:
   - The request file is there: `.alreadyRequested`.
   - `!hasTranscript`: `.noTranscript`.
   - `mode == .inPerson`, or the route is not `.call`: `.notACall`.
   - `hasTranscriptionJob`: `.beingTranscribed`.
   - `TranscriptOrigin.of(folder)`:
     - `.mix`: `.alreadyFromMix`
     - `.unreadable`: `.unreadableTranscript`
     - `.none`: `.noTranscript`
5. `folder.keepTranscript()`. Any error throws `.couldNotKeep`. Nothing
   else has changed.
6. `folder.markTranscribeAgain()`. An error throws `.couldNotStart`. The
   kept copy stays, and a later request reuses it under the rule in 5.3,
   step 2.
7. End both reservations in every path (`defer`-style, as `MacMeetingMover`
   does).

`request(keys:)` loops in the given order. It records `title` as the mover
does: `entry.title`, else the folder name, else the key. A
`MacTranscribeAgainError` goes to `refused`. Any other error is recorded
as `.couldNotStart`. If anything was requested, it then calls
`await transcriber.runPass()` once.

No `transcriber.transcribe(id:)` call is made. The request file makes the
meeting taken (5.5), and it survives a relaunch.

**The quit between steps 5 and 6** leaves a kept pair and no request. The
meeting is still offered, and asking again reuses the identical pair (5.3,
step 2). No half-state can be seen: `transcript.json` never moved.

### 5.5 The transcriber pass

`performPass`:

- In the non-Mac branch, `isTaken` returns true first when
  `entry.folder.isTranscribeAgainRequested`.
- The line `if entry.hasTranscript, tasks[id] == nil { requested.remove(id) }`
  becomes
  `if entry.hasTranscript, !entry.folder.isTranscribeAgainRequested, tasks[id] == nil { … }`.

`process(_:)`, before computing the route's key:

1. If `tasks[id] == nil` and the request file is there, call
   `folder.settleTranscribeAgain()` (5.7). `.finished(repairedMarkdown: true)`
   logs "transcript.md rewritten after transcribing again". `.couldNotClear`
   logs the error line.
2. Set `replaces = folder.isTranscribeAgainRequested && entry.hasTranscript`
   (read after settling). Then, if `replaces` and the route is not `.call`:
   remove the request file (`try? clearTranscribeAgain()`), log "a
   transcribe-again request was dropped", and set `replaces = false`. The
   meeting is then simply transcribed.
3. Use `effectiveHasTranscript = entry.hasTranscript && !replaces`
   everywhere `entry.hasTranscript` is used in `process`, including the
   `currentKey` guard and `facts.hasTranscript`. Set
   `facts.isIgnored = entry.isIgnored && !replaces`.
4. For `.upload`, `.poll` and `.awaitUpload` with `replaces`: if
   `againTasks` holds any id other than `id`, then:
   - `setStatus(id, .waiting)`
   - if `retryRequested`, `pendingRetries.insert(id)`, so a Retry clicked
     while another job runs is not lost
   - return without starting

   Otherwise start the `Job` with `replaces: true` (or false for ordinary
   jobs).
5. `.finish(state)` is never deferred.

A request on a meeting with **no** `transcript.json` (the user removed it
by hand) is an ordinary pending call. The request file is settled after the
store (5.6).

`runJob` returns `again` as now, OR'd with
`job.replaces && !(held[id] is .waitingForEarmark)`. A finished, failed or
refused Transcribe Again job therefore starts the next one. While earmark
is unreachable the queue waits for the 300 s retry instead of walking
through every meeting.

`.waiting` is the existing `TranscriptionStatus.waiting` ("Waiting").

### 5.6 Storing the result

In `storeDocument`, call `job.replaces ? replace(document, in: folder) : publish(document, in: folder)`.

`replace` is synchronous, like `publish`, and returns `Stored`:

1. If `transcript.json` is not a file, return `publish(document, in: folder)`.
2. Read `J`. A read failure gives `.failed`. If `TranscriptDocument(data: J)`
   parses and `isFromMix`, return `.existing`: someone already stored a mix
   transcript, so it is kept.
3. `try folder.keepTranscript()`. A throw gives `.failed`. Normally this
   reuses the pair made at confirm. If the user or the CLI changed a file
   since, a new pair holds those exact bytes.
4. `try folder.recordEarlierNotes()`. A throw gives `.failed`.
5. Call `env.writeHook?(.beforeReplace)`.
6. Read `transcript.json` again. If the bytes differ from `J`, return
   `.failed`, because something wrote it after step 3. Retry keeps that new
   file and then replaces it.
7. `AtomicFile.write(document.jsonText(), to: transcript.json)`. A throw
   gives `.failed`, and nothing has changed.
8. Call `env.writeHook?(.betweenFiles)`.
9. `AtomicFile.write(document.markdown(folderName:), to: transcript.md)`.
   A throw gives `.failed`. `transcript.json` is new, the request file
   stays, and the next pass's settle rewrites the md (5.7).
10. Return `.ours`.

After `publish` or `replace`, in `storeDocument`:

- `.failed`: `hold(id, .failed(.couldNotSave))`, as today. The old
  transcript is untouched unless it failed at step 9.
- `.existing` and `.ours`: as today, except for three changes:
  - First, if `folder.isTranscribeAgainRequested`, call
    `folder.settleTranscribeAgain()`, which clears the file because the
    json is now from the mix. Log on `.couldNotClear`. This also covers
    the plain-pending case above.
  - With `.ours` and `job.replaces`, log "transcript replaced from the mix".
  - **Do not** call `env.notify` when `job.replaces`.

  `end(...)` (other slots, DELETE, clear) runs as today.

The skip-notice notices are those of the new document, as today.

### 5.7 Settling (`settleTranscribeAgain()`)

1. No request file: `.none`.
2. `TranscriptOrigin.of(self)` is not `.mix`: `.pending`.
3. Parse `transcript.json` to `doc`. Let `wanted = Data(doc.markdown(folderName: name).utf8)`
   and `current` = the bytes of `transcript.md`, or nil.
4. Rewrite (`AtomicFile.write(wanted)`) only when `current != wanted` and
   either `current == nil` or `current` equals the bytes of the md of the
   highest-numbered kept pair. In that case `repairedMarkdown = true`. An md
   that matches neither was written by someone else and is left alone.
5. `clearTranscribeAgain()`. Success gives `.finished(repairedMarkdown:)`.
   A throw gives `.couldNotClear`.

This covers three cases:

- the quit between the json and md writes
- an md write failure
- a request file left over after a successful store

### 5.8 The summary line

The record is written at step 4 of 5.6, just before the json is replaced.
At that moment every byte of `notes.md` came from the earlier transcript,
because Summarize is disabled while a request waits and the request itself
refused while a summary task ran.

`summaryIsFromEarlierTranscript(doc)` is true only when all of these hold:

- `doc?.isFromMix == true`
- there is no request file
- `.earshot-earlier-notes` reads as UTF-8 and, trimmed of whitespace and
  newlines, equals `PortableSHA256.hexDigest` of the current bytes of
  `notes.md`, which must be a file

Summarize again rewrites `notes.md`, whose footer carries the time to the
second, so the line goes. A CLI `earshot summarize` does the same. The
record is never removed except by `recordEarlierNotes()` when there is no
`notes.md`. It is inert once the hash differs.

One narrow race is accepted and documented: a summary task that started
after the request (only the summarizer's own resumption of a saved job can
start one) and writes `notes.md` after the replacement. The line is then
missing although the notes came from the old transcript.

### 5.9 Delete Recording, Summarize, Move, Delete, Rename

- `MeetingAudioRemoval.refusal(for:)` adds
  `if isFile(folder.fileURL(MeetingFolder.transcribeAgainMarkerFileName)) { return .beingTranscribed }`
  right after the `.earmark.json` check. The iPhone never has the file.
- `MacLibraryRow.offersDeleteRecording` adds `!isTranscribingAgain`.
  `MeetingAudioRemoval.isOffered` itself is unchanged, because the iPhone
  menu uses it.
- Summarize is disabled through `canSummarize` while a request waits. It
  stays enabled when the request is only offered.
- Move: the folder rename carries everything. While a task runs, move is
  already refused (`beingTranscribed`). A queued (`Waiting`) meeting moves,
  and `MacTranscriber.moved(from:to:)` carries `held` and `pendingRetries`
  as today. The request file decides at the new key.
- Delete: removes the folder with its copies. It is refused while a task
  runs, as today.
- Rename: `meeting.json` only. The new transcript takes the current title.

### 5.10 Texts (exact)

`confirmationTitle(titles:)`:

- 1 title: `"Transcribe \u{201C}" + title + "\u{201D} again?"`
- n > 1 titles: `"Transcribe \(n) meetings again?"`
- 0 titles: `"Transcribe again?"` (never shown)

`confirmationMessage(count:anyNotes:)` builds one message as the
concatenation of a base text and, when `anyNotes` is true, a summary text.

For `count == 1`:

> earshot sends this call's two recordings to earmark again and makes a new transcript from them mixed together, so words both recordings caught appear once. The current transcript.json and transcript.md are kept in the meeting folder as earlier-transcript copies, and the new transcript replaces them when it is ready. Until then the current transcript is shown. Nothing is deleted. Changes made by hand to the transcript files stay only in the copies.

with, when `anyNotes`:

> ␣The summary (notes.md) is kept as it is. It was written from the earlier transcript, so click Summarize again afterwards.

For `count > 1`:

> earshot sends each call's two recordings to earmark again, one call at a time, and makes new transcripts from them mixed together, so words both recordings caught appear once. Each meeting's current transcript.json and transcript.md are kept in its folder as earlier-transcript copies, and the new transcript replaces them when it is ready. Until then the current transcripts are shown. Nothing is deleted. Changes made by hand to the transcript files stay only in the copies.

with, when `anyNotes`:

> ␣Summaries (notes.md) are kept as they are. They were written from the earlier transcripts, so summarize those meetings again afterwards.

(`␣` is one space.)

`MacTranscribeAgainError.message`:

| case | message |
|---|---|
| notFound | This meeting is no longer in the meetings folder. |
| stillRecording | This meeting is still being recorded. Try again when the recording has stopped. |
| beingDelivered | earshot is still moving this recording into the meetings folder. Try again in a moment. |
| alreadyRequested | This meeting is already waiting to be transcribed again. |
| noTranscript | This meeting has no transcript yet. Transcribe it from Pending. |
| notACall | Only a call with both of its recordings can be transcribed again. |
| alreadyFromMix | This meeting's transcript is already made from the mix. |
| unreadableTranscript | This meeting's transcript could not be read, so earshot did not change it. |
| beingTranscribed | This meeting is being transcribed. Try again when it is finished. |
| beingSummarized | This meeting is being summarized. Try again when it is finished. |
| couldNotKeep | earshot could not keep a copy of the transcript, so nothing was changed. |
| couldNotStart | earshot could not mark this meeting to be transcribed again. Its transcript was not changed. |

The detail and row texts are the constants in 4.3.

**What the operator could lose**, checked for the confirmation:

- **Hand edits to `transcript.json` or `transcript.md`.** These survive
  only in the copies. The confirmation says so.
- **The summary's match to the transcript.** The confirmation and the
  detail line say so.
- **Speaker labels.** They follow the user's name in Settings now, which
  is not a loss.
- **Title, glossary and language.** These come from `meeting.json` and
  Settings now, which is not a loss.
- **Search.** It is live, with no index.
- **Seek map, playback and skip notices.** They are recomputed from the
  new transcript.

Nothing else is derived from `transcript.json`.

### 5.11 App wiring

`MacLibraryModel.transcribeAgain(keys:)` follows the shape of `move`:

1. Refuse when any key is in `busyKeys` (`MacMeetingMoveError.beingChanged.message`).
   Refuse when there is no root (`MacTranscribeAgainError.notFound.message`).
2. Insert the keys into `busyKeys`.
3. Build `MacTranscribeAgainActions(root:staging:timeZone:clock: SystemClock(),
   transcriber: transcription.transcriber, summarizer: summarizer)`.
4. Run `let report = await Task.detached { await actions.request(keys: keys) }.value`.
5. Log one fixed line per key:
   - "meeting marked to transcribe again" for each requested key
   - "transcribe again refused" for each refused key
6. Set `message = report.message`.
7. If anything was requested, call `transcription.noteWorkStarted()`.
8. Call `refresh()`, then `reloadDetail()` if a selected key is among the
   keys. Remove the keys from `busyKeys`.
9. Return `report.refused.isEmpty`.

`MacLibraryView`:

- **One-row menu.** "Transcribe Again…" (`MacTranscribeAgain.menuTitle`)
  goes right after the Summarize button, shown only when
  `row.canTranscribeAgain`. Summarize becomes
  `.disabled(!row.canSummarize)`.
- **Several-row menu.** After Move to, when
  `!model.transcribeAgainKeys(for: keys).isEmpty`. The same applies in the
  "else" branch for one key not in `rows`.
- **Confirmation.** A new `@State private var transcribeAgainTarget:
  TranscribeAgainTarget?` (`keys: [String]`, `title`, `message`, filled
  from `transcribeAgainPrompt(for:)`). A `confirmationDialog` shows its
  `title` (a `String`) with these buttons:
  - `Button(MacTranscribeAgain.buttonTitle)`, not destructive, running
    `Task { _ = await model.transcribeAgain(keys: target.keys) }`
  - Cancel

  The message is `Text(verbatim: target.message)`.
- **Detail.** `MeetingDetailView(... requestTranscribeAgain: { … })` sets
  the same target for `[detail.key]`.

`MeetingDetailView` header, after the notices `ForEach`:

- `.offered`: an `HStack` with `Text(verbatim: MacTranscribeAgain.offeredText)`
  (secondary, `statusLineLimit`, tail truncation, tooltip) and
  `Button(MacTranscribeAgain.menuTitle) { requestTranscribeAgain() }`.
- `.requested`: `Text(verbatim: MacTranscribeAgain.requestedText)`, same
  style.
- `detail.summaryIsFromEarlierTranscript`:
  `Text(verbatim: MacTranscribeAgain.earlierSummaryText)`, same style.

The transcription status line (with Retry) is the existing one, which now
also shows "Waiting" for a request with no status.

### 5.12 Smaller cases

- **An imported iPhone meeting** is in person, so it is never offered. A
  request file put there by hand is dropped by the pass (5.5, step 2).
- **A CLI call** (48 kHz WAV, perhaps without `meeting.json`) qualifies.
  It is taken through the request file and converted by step 24o's
  `MixCallJob` with the converter (`converts: true`). Its WAVs are not
  modified (24o).
- **`.earshot-ignore` on a transcribed meeting** has no effect on a
  request. The file stays.
- **Settings change while waiting.** A changed key restarts the job, as in
  4.11.
- **The kept copies' temporary files** (`.earlier-transcript.json.tmp-*`)
  exist only if earshot crashes inside `ExclusiveFile.publish`. They are
  hidden and harmless, and are not swept (out of scope).
- **Logs.** Only the fixed lines of 4.6 and 5.11.

## 6. Tests

All EarshotCore tests use `MacTranscriberHarness`, `FakeTransport`,
`FakeClock`, `FakeCallAudio`, `GatedTransport` and the scripts that
already exist. There are no sockets and no sleeps.

### 6.1 Acceptance criteria and the tests that prove them

1. **The offer.** A qualifying call offers Transcribe Again in its row
   menu and on its meeting screen. Other meetings do not.
   - In `MacTranscribeAgainSurveyTests`:
     - `offeredForAnOldMacCall`
     - `offeredForACLICallWithoutRecord`
     - `notOfferedForAMixTranscript`
     - `notOfferedInPerson`
     - `notOfferedWithOneUsableChannel` (near 1000 bytes)
     - `notOfferedWithoutTranscript`
     - `notOfferedWithAnEarmarkJob`
     - `notOfferedForAnUnreadableTranscript`
     - `requestedIsNotOffered`
     - `staleRequestWithMixIsNotOffered`
   - `MacLibraryRowTranscribeAgainTests.rowsCarryTheSurvey`
   - In `MacMeetingDetailTranscribeAgainTests`:
     - `offeredForAnOldCall`
     - `notOfferedForAMixCall`
     - `requestedState`
   - In `TranscribeAgainWiringTests` (app):
     - `rowAndDetailOfferIt`
     - `inPersonMeetingIsNotOffered`
2. **A multiple selection.** The action applies to every qualifying
   meeting in it.
   - `MacTranscribeAgainSurveyTests.offeredKeysKeepOrderAndDropOthers`
   - In `MacTranscribeAgainActionsTests`:
     - `severalAreRequestedInOrder` (the report lists the keys in the
       order asked, and every request file exists before the first POST,
       which a `GatedTransport` holds)
     - `reportSaysMOfNWithOneLinePerRefusal`
   - `TranscribeAgainWiringTests.severalSelectedActOnQualifyingOnly`
3. **The confirmation** says in plain words what is kept and what is
   replaced. In `MacTranscribeAgainTextTests`:
   - `titleForOneAndSeveral`
   - `messageForOneWithAndWithoutNotes`
   - `messageForSeveralWithAndWithoutNotes`
   - `everyErrorHasItsMessage`

   Each pins the exact text of 5.10.
4. **The kept copies** have names the library ignores and never overwrite
   an earlier copy.
   - In `TranscribeAgainFilesTests`:
     - `keepCopiesBothFilesByteForByte`
     - `secondKeepNeverOverwrites` (pair 1 present with other bytes gives
       pair 2, and pair 1 is unchanged)
     - `identicalNewestPairIsReused`
     - `keepWithoutMarkdown`
     - `numbersFollowTheHighest` (pairs 1 and 3 present give 4)
     - `noFreeNameAfter99`
     - `markdownDifferenceMakesANewPair`
   - In `TranscribeAgainLibraryTests`:
     - `scanCountsAndFlagsAreUnchanged`
     - `searchIgnoresKeptCopies` (a word only in `earlier-transcript.md`
       and `.json` gives 0 hits)
     - `pendingIgnoresAWaitingMeeting`
     - `bundleLeavesThemOut` (the export's entry names are the
       allowlist only)
     - `moveCarriesThem` (`MacMeetingMover` moves the copies, the request
       file and the record, and the transcriber later replaces at the new
       key)
     - `deleteRecordingKeepsThemAfterwards`
5. **The meeting goes through step 24o's route** like a pending call. In
   `MacTranscriberTranscribeAgainTests`:
   - `requestSendsTheMixAndReplaces`. The calls equal the mix sequence
     (`whoami`, `POST /v1/calls`, poll, transcript, `DELETE`). `harmonize`
     is `false`. The `near` part is the mix (as in
     `MacTranscriberMixTests.macCallSendsTheMix`). Afterwards
     `transcript.json` `isFromMix`, `earlier-transcript.json` equals the
     old bytes, `earlier-transcript.md` equals the old md, the request
     file and `.earmark.json` are gone, and the listing gains exactly the
     two copies (plus the record when `notes.md` exists).
   - `cliCallIsTakenThroughTheRequestFile`. A fresh transcriber (no
     `transcribe(id:)`) handles a CLI call with a request, converting it.
6. **The usual transcribing status** shows until the new transcript
   arrives.
   - `MacTranscriberTranscribeAgainTests.statusesUntilDone` (uploading,
     then waiting or transcribing, then done)
   - In `MacLibraryRowTranscribeAgainTests`:
     - `requestedShowsWaitingWithoutAStatus`
     - `requestedShowsTheTranscriberStatus`
     - `requestedFailureIsAFailureLine`
   - `TranscribeAgainWiringTests.requestThenFailureKeepsTheTranscript`
     shows the failure line.
7. **A failure leaves the old transcript in place and readable.** In
   `MacTranscriberTranscribeAgainTests`:
   - `failedJobKeepsTheOldTranscript` (earmark `failed`). Both files are
     byte-identical, the request stays, the status is `.failed`, and
     Retry then replaces.
   - `couldNotKeepFailsBeforeReplacing` (99 pairs present gives
     `.failed(.couldNotSave)`, with json and md unchanged)
   - `changedBeforeReplaceIsKeptThenReplacedOnRetry` (the `.beforeReplace`
     hook rewrites `transcript.json`, giving a failure. Retry then gives
     pair 2 with the hook's bytes, and the new transcript.)
   - `MacMeetingDetailTranscribeAgainTests.failedRequestStillShowsTheOldTranscript`
8. **No half-state after a quit.** In
   `MacTranscriberTranscribeAgainRecoveryTests`:
   - `quitWhileWaitingResumesWithoutResubmitting` (a saved `waiting`
     state with the mix key and a request: no POST, then replace)
   - `quitAfterAnswerFetchesAgain` (a saved `done` state: fetch, replace,
     DELETE)
   - `quitBetweenJSONAndMarkdownIsRepaired` (json from the mix, old md
     equal to the kept md, a request and a saved `done` state: the md is
     rewritten to `doc.markdown`, the request is cleared, DELETE is sent,
     and no new pair appears)
   - `foreignMarkdownIsNotRepaired`
   - `staleRequestIsCleared`

   `MacTranscribeAgainActionsTests.quitBetweenCopyAndMarkReusesTheCopy`
   covers the quit between the copy and the request file.
9. **`notes.md` is not deleted**, and the meeting screen says the summary
   came from the earlier transcript until Summarize is run again.
   - `MacTranscriberTranscribeAgainTests.notesKeptAndRecorded`.
     `notes.md` is byte-identical and the record equals its hash.
   - In `TranscribeAgainFilesTests`:
     - `earlierSummaryNeedsMixTranscript`
     - `earlierSummaryNeedsNoRequest`
     - `earlierSummaryGoesWhenNotesChange`
     - `noNotesRemovesTheRecord`
   - `MacMeetingDetailTranscribeAgainTests.summaryLineUntilSummarizedAgain`
     (with `PhoneSummarizer` and the `JobScript` summary, as
     `MacSummarizerTests` do)
10. **What else hangs off the old transcript.**
    - `MacTranscriberTranscribeAgainTests.titleComesFromMeetingJSONNow`
      (rename while waiting, and the new transcript has the new title)
    - `TranscribeAgainLibraryTests.searchFindsTheNewWordsAtOnce`
    - the confirmation tests of 3
11. **No audio leaves the Mac except to earmark.**
    `MacTranscriberTranscribeAgainTests.onlyEarmarkIsReached`. Every
    recorded request's URL has the configured endpoint's scheme, host and
    port. The test also checks that no file was written outside the
    meeting folder and the staging folder, and that staging is empty
    afterwards.
12. **The iPhone and in-person meetings are unchanged.**
    - `MacTranscriberTranscribeAgainTests.inPersonRequestIsDropped`
    - the survey test `notOfferedInPerson`
    - the existing iPhone and in-person suites, unchanged
    - `git diff` over `apps/iOS` and `apps/Shared` is empty (7.1)
13. **App test code does not import EarshotCore.** The `grep` in 7.1.
14. **`make check` passes** and the LIVE-CHECKLIST section exists. See
    7.1.

### 6.2 Criteria added by this plan

- **One at a time.**
  `MacTranscriberTranscribeAgainTests.oneJobAtATime`, with three requests
  and a `GatedTransport` holding the first POST. Only one POST arrives, and
  the other two rows are `.waiting`. After the gate opens, the second POST
  follows the first DELETE. All three end replaced.
  `retryWhileAnotherRunsIsKept` covers the `pendingRetries` re-insert.
- **The queue waits while earmark is unreachable.**
  `unreachableDoesNotWalkTheQueue`: two requests and a failing transport
  give one POST attempt series, and the second stays `.waiting`.
- **No notification for a Transcribe Again result.**
  `noNoticeForTranscribeAgain`: `h.notices` is empty after the replace. An
  ordinary call in the same harness still posts one.
- **Delete Recording.**
  - `TranscribeAgainAudioRemovalTests.refusedWhileRequested` checks that
    `refusal(for:)` is `.beingTranscribed`.
  - `MacLibraryRowTranscribeAgainTests.deleteRecordingNotOfferedWhileRequested`.
  - In the app, `TranscribeAgainWiringTests.rowAndDetailOfferIt` checks
    that it is not offered after the request.
- **Summarize disabled while requested.**
  `MacLibraryRowTranscribeAgainTests.summarizeDisabledWhileRequested` and
  `MacMeetingDetailTranscribeAgainTests.canSummarizeFollowsTheState`.
- **Refusals.** `MacTranscribeAgainActionsTests` has one test each:
  - `refusedWhenGone`
  - `refusedWhileUnfinished`
  - `refusedWhenAlreadyRequested`
  - `refusedWithoutTranscript`
  - `refusedInPerson`
  - `refusedForMix`
  - `refusedForUnreadable`
  - `refusedWhileTranscribing` (`GatedTransport`, as
    `MacMeetingMoveJobsTests`)
  - `refusedWhileSummarizing` (`GatedTransport`, as
    `MacMeetingMoveJobsTests`)
  - `couldNotKeepChangesNothing`

  Each asserts that the request file is absent and the transcript bytes are
  unchanged.
- **The ignore file has no effect.** `ignoredMeetingIsStillTranscribed`.
- **The head probe agrees with the parser.** In `TranscriptOriginTests`:
  - `fixturesDecideFromTheHead` (the three `call-transcript` fixtures:
    `probe` gives the same answer as `TranscriptOrigin(document)`)
  - `compactJSONFallsBackToTheParser`
  - `titleQuotingNearAudioIsNotMix`
  - `headWithoutSegmentsFallsBack` (a 70 KiB title)
  - `otherNearAudioValueFallsBack`
  - `missingIsNone`
  - `brokenJSONIsUnreadable`
- **Logs carry no words.** `MacTranscriberTranscribeAgainTests.logsCarryNoWordsOrNames`.
  The `MemoryLogSink` lines contain neither the title nor any transcript
  word, and the new lines are exactly those of 4.6.

### 6.3 App tests (`apps/macOS/Tests/TranscribeAgainWiringTests.swift`, CI macOS job)

Use the `MoveWiringTests` pattern: real files under a temporary folder,
`MacLibraryModel.forTesting`, a `StubURLProtocol` host per test, and no
`import EarshotCore`.

The meeting is a CLI call with no `profile`. It has:

- `meeting.json` with mode `call`
- `far_remote.wav` and `near_me.wav` of 90 s each (the `wav(seconds:)`
  helper)
- the compact `transcript.json` and `transcript.md` of `MoveWiringTests`
- `notes.md`

The stub answers `GET /v1/whoami` with contract version `1.1` (no calls),
in the shape `TranscriptionWiringTests` uses. The pass then fails at once
with "callsUnsupported", having uploaded nothing.

- `rowAndDetailOfferIt`. After a refresh the row's
  `canTranscribeAgain` is true and `detailLinesForTesting()` contains the
  offered text. After `transcribeAgainAndWaitForTesting([key])`:
  - `earlier-transcript.json` and `.md` equal the originals byte for byte
  - `.earshot-transcribe-again` exists
  - `transcript.json` is unchanged
  - the row is requested, cannot summarize and does not offer Delete
    Recording
- `requestThenFailureKeepsTheTranscript`. After
  `waitForTranscriptionIdleForTesting()`:
  - the detail's transcript text is the old one
  - the transcription line is a failure
  - no `POST` was recorded
- `severalSelectedActOnQualifyingOnly`. Two qualifying calls and one
  in-person meeting: `transcribeAgainKeys(for:)` gives the two, and the
  prompt title is "Transcribe 2 meetings again?".
- `inPersonMeetingIsNotOffered`.

`LibraryLayoutTests` gains `detailWithTranscribeAgainLineFitsTheMinimumWindow`.
It uses the existing worst-case meeting plus a `near_me.wav`, so the offer
line shows, and expects the same `detailBudget` at widths 0, 200, 320 and
600. No existing test function is changed.

### 6.4 Fakes and support

- No new fake. `FakeCallAudio` (24o) supplies the reader.
- `Support/TranscribeAgainFixtures.swift` adds helpers on
  `MacTranscriberHarness`:
  - `oldCallTranscript(_ folder:)` writes `makeCallTranscript` of a
    two-line answer and returns the json and md bytes
  - `requestTranscribeAgain(_ folder:)` keeps the transcript and writes the
    request file, as the actions do
  - `keptNames(_ folder:)` lists the `earlier-transcript*` names
- The LibraryEntry for survey tests comes from `MeetingLibrary.scan` over
  the harness root.

### 6.5 Existing tests: which pin neighbouring behaviour and stay unchanged

No existing test is edited. These pin behaviour next to this step and
must still pass unchanged:

- `MacTranscriberMixTests.transcribedCallIsLeftAlone`: a transcribed old
  call **without** a request is never touched. This step keeps that.
- `MacTranscriberRaceTests` (all): the never-replace rule for ordinary
  writes. `publish` is unchanged.
- `MeetingAudioRemovalTests.refusalOrder`, `isOfferedRule` and `messages`.
  No case is added, and the request check sits after the `.earmark.json`
  check.
- `MacLibraryRowTests` (all), because the new rule applies only when
  `isTranscribingAgain`.
- `MacMeetingDetailTests` (all).
- `MeetingMoreMenuTests` (app), because the More menu is unchanged.
- `LibraryLayoutTests` (existing three detail tests), because their
  meetings never qualify.
- `LibraryWiringTests.deleteRecordingOfferedOnlyWithTranscriptAndAudio`.
- `LibraryScaleTests`, because the survey is separate from the scan.
- `MacPendingRowTests`, `LibraryPendingTests` and
  `MacPendingActionsTests`.

If one of these fails, the implementation is wrong, not the test.

## 7. Verification

### 7.1 In the sandbox

```sh
make check
make lint
cd apps/EarshotCore && swift test --filter 'TranscriptOrigin|TranscribeAgain|MacTranscribeAgain|MacTranscriberTranscribeAgain|MacLibraryRowTranscribeAgain|MacMeetingDetailTranscribeAgain|MacTranscriberMix|MacTranscriberRace|MeetingAudioRemoval|MacLibraryRow|MacMeetingDetail'
cd ../..   # back to the repo root for the rest
git diff --stat origin/apps...HEAD -- apps/iOS apps/Shared apps/contract apps/project.yml apps/ci Makefile .github bin python tests etc install.sh   # expect nothing
grep -rn "import EarshotCore" apps/macOS/Tests apps/iOS/Tests apps/Shared/Tests   # expect nothing
git diff origin/apps...HEAD -- apps/EarshotCore/Tests | grep -E '^-[^-]' | head   # no removed lines in existing tests (new files and additions only)
grep -rn 'logger\.\(info\|error\)' apps/EarshotCore/Sources/EarshotCore/MacTranscriber.swift   # the new lines are exactly those of 4.6
grep -n "transcribe again" apps/macOS/App/Library/MacLibraryModel.swift   # the two fixed app lines of 5.11
grep -n "Step 24p" apps/LIVE-CHECKLIST.md
grep -n "4.16\|earlier-transcript\|earshot-transcribe-again" apps/DESIGN.md
git diff -U0 origin/apps...HEAD -- apps/DESIGN.md | grep '^@@'   # no hunk inside section 2
```

The verifier also reads:

- **`MacTranscriber.process`.** Check the settle call (only with no task),
  `replaces`, `effectiveHasTranscript` used in every place, and the
  deferral with the `pendingRetries` re-insert.
- **`replace`.** Steps 1 to 10 in that order, with no `await` inside.
  `transcript.json` is replaced only after `keepTranscript()` and the
  re-read compare.
- **`storeDocument`.** No `notify` when `job.replaces`, and settle after
  `.ours` and `.existing`.
- **`keepTranscript`** uses `ExclusiveFile.publish`, never `AtomicFile`,
  for copies.
- **The probe's line rules** against 5.2.

### 7.2 CI's macOS job (`make check-apple`)

It proves:

- the app files compile against the macOS SDK
- `TranscribeAgainWiringTests` and the new layout test pass with real
  SwiftUI hosting
- `MeetingMoreMenuTests` and the existing layout tests still pass

It does not reach earmark or decode a real call. The Linux job reruns
`make check`. No workflow change, so no host action.

### 7.3 Operator checks on a Mac (new `apps/LIVE-CHECKLIST.md` section)

The implementer adds this after "Step 24o":

```
## Step 24p: Transcribe a call again

Run with a TestFlight Mac build made after step 24p was merged, against the
Spark, on the Mac that holds calls transcribed before step 24o. Before you
start, copy one such meeting folder to the Desktop as a reference
(Finder, Option-drag). Console open with a filter on subsystem `earshot`.

- [ ] **P1.** Open an older call (before step 24o) in the library. → The
      meeting shows "This transcript was made before earshot transcribed
      calls from the mix, so some words may appear twice." with a
      Transcribe Again… button, and its row's context menu has Transcribe
      Again… after Summarize. A call recorded after step 24o, an in-person
      recording and an iPhone meeting show neither.
- [ ] **P2.** Click Transcribe Again… then Cancel. → Nothing in the folder
      changes (Reveal in Finder: no `earlier-transcript` files).
- [ ] **P3.** Click Transcribe Again… and read the dialog. → It names the
      meeting, says the current transcript.json and transcript.md are kept
      as earlier-transcript copies and replaced when the new one is ready,
      that nothing is deleted, and (when it has a summary) that the summary
      was written from the earlier transcript. Click Transcribe Again.
      → The row shows Uploading, then Waiting or Transcribing; the meeting
      still shows the old transcript and "Transcribing again from the mix.";
      Summarize is greyed out and the row menu has no Delete Recording.
- [ ] **P4.** Wait for Done. → The transcript reads once (no repeated
      sentences), your words under your name, the others under REMOTE.
      In Finder the folder has `earlier-transcript.json` and
      `earlier-transcript.md`; in Terminal `cmp` each against
      `transcript.json` / `transcript.md` of the Desktop reference → no
      output (identical). `notes.md` is unchanged (`cmp` again). No
      notification was shown.
- [ ] **P5.** The same meeting, Notes. → "This summary was written from
      the earlier transcript. Click Summarize again to update it." Click
      Summarize again and wait. → The line is gone.
- [ ] **P6.** The library ignores the copies: the sidebar counts and the
      Pending count are the same as before P3; a search for a word of the
      meeting finds it once, in that meeting; `earshot list` and
      `earshot grep <word>` in Terminal show the meeting once.
- [ ] **P7.** Several: in All meetings select three older calls
      (Command-click) and one in-person meeting, right-click, Transcribe
      Again…. → The dialog says "Transcribe 3 meetings again?". After
      confirming, one row is Uploading or Transcribing and the other two say
      Waiting; they finish one after another. Activity Monitor shows earshot
      under 500 MB throughout.
- [ ] **P8.** Quit mid-way: start Transcribe Again on an older call of at
      least 10 minutes; when the row says Transcribing, quit (Cmd-Q) and
      open earshot again. → The old transcript is still shown, the row
      goes on to Done without Uploading again, and the folder has one
      `earlier-transcript.json` (no `-2`).
- [ ] **P9.** Failure: turn Wi-Fi off, then Transcribe Again an older call.
      → The row says "Waiting for earmark…"; the meeting still shows the
      old transcript and it can be read and searched. Turn Wi-Fi on and
      click the meeting (or wait five minutes). → It reaches Done.
- [ ] **P10.** Move while waiting: with two meetings queued (P7), move a
      Waiting one to Personal. → It moves; later it reaches Done in
      Personal, and its `earlier-transcript` files are in its new folder.
- [ ] **P11.** A command-line call from the archive (48 kHz WAVs). → Offered;
      Transcribe Again reaches Done; the WAVs' modification dates in Finder
      are unchanged.
- [ ] **P12.** Export a redone meeting as a bundle (or AirDrop it to the
      iPhone) and list it (`unzip -l`). → No `earlier-transcript` or
      `.earshot-` entries.
- [ ] **P13.** Console, over the whole sitting. → The new lines are only
      "meeting marked to transcribe again", "transcript replaced from the
      mix" and their fixed siblings; no title, name or transcript words.
```

Afterwards the operator may delete the Desktop reference copy.

## 8. Deviations

1. **The old transcript is copied at confirm, not moved.** The brief says
   the old files "are kept … under names the library ignores". They are
   kept that way, as exact copies made at confirm. The originals stay at
   `transcript.json` and `transcript.md` until the new transcript replaces
   them. This is the only arrangement in which the meeting always has a
   readable transcript, a failure needs no restore, and a quit at any point
   shows no half-state (2.4).
2. **A meeting waiting to be transcribed again is not listed in Pending.**
   It has a transcript, and Pending is "recordings without a transcript"
   (4.13). Its status shows on its row, in its detail and in the menu
   bar's list.
3. **One Transcribe Again job at a time.** This is new. The others show
   "Waiting" (DESIGN section 8).
4. **No notification for a Transcribe Again result** (DESIGN section 8).
   An ordinary transcription still notifies.
5. **On the meeting screen the action is a line with a button**, not a
   More-menu item. That keeps `MeetingMoreMenuTests` and the 4.12 toolbar
   contract as they are, and tells the operator why it is offered.
6. **Bundles do not carry the copies or the two dotfiles.** The brief says
   they "travel with the meeting folder". They do for Move and Delete (the
   folder itself). A bundle is an allowlist contract (4.4) that older
   importers, and the iPhone, refuse to extend.
7. **`apps/DESIGN.md` edited by this plan.**
   - The 4.11 Results rule "one path that never replaces a file" gains the
     Transcribe Again exception.
   - Section 4.16 is new.
   - 4.2's table gains three rows.
   - 4.4, 4.12, 4.14 and 4.15 gain cross-references.
   - Section 8 gains one decision.

   Section 2 is not touched.
8. **The `.earshot-ignore` file is ignored for a Transcribe Again.**
   Otherwise an ignored, transcribed meeting would wait for ever. The
   Pending view, the only place that offers Stop Ignoring, never lists it.
9. **There is no "cancel Transcribe Again".** A request that keeps failing
   shows the failure with Retry, and the old transcript stays readable.
   Removing `.earshot-transcribe-again` in Finder ends it. A cancel item
   can be a later step.

## 9. Out of scope

- A separate "transcribe all earlier calls" item. The multiple selection
  covers it (top of this plan).
- Cancelling a request. Showing, opening, comparing or deleting the kept
  copies in the app.
- Sweeping `.earlier-transcript*.tmp-*` leftovers of a crash.
- The iPhone, in-person recordings, the CLI, the contract and earmark.
- Carrying the copies in bundles.
- Re-summarizing automatically after a Transcribe Again.
