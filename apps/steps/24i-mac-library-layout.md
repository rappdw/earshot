# Step 24i: Mac library layout

No operator decision is needed. The step can be done as briefed. There is no
Apple SDK in this sandbox, so the causes below come from reading the code and
Apple's documentation, not from running the app. Each one carries a
confidence rating. The fixes hold whichever sub-cause is the real one, and a
macOS app test that CI runs on macOS 26 pins the layout bound. The operator's
check on the TestFlight build (LIVE-CHECKLIST "Step 24i") is the final proof.

## 1. Outcome

- The meeting pane has a small minimum height that does not depend on its
  text. The title, the date line and the status and notice lines are
  line-limited and no longer use `.fixedSize(horizontal: false, vertical: true)`.
  The pane is top-aligned, and the transcript or notes view takes the
  remaining height. With nothing in the window taller than the window, the
  content is no longer pushed up under the toolbar, and the window's minimum
  size stays at 820 x 520. The sidebar, the list, the meeting header and the
  player all start below the toolbar at 820 x 520 and at larger sizes.
- Each meeting row is the same height whatever its status says, so a
  transcription pass that sets or clears a status line no longer moves the
  rows below it.
- Selecting a meeting does not change the list's order or identity and does
  not start a rescan. A rescan while a meeting is open keeps the order, the
  selection and the open meeting. App tests and an EarshotCore test pin this.
- The meeting toolbar holds Summarize (or Summarize again) and one More
  menu ("..." icon) with Rename…, Copy Recording Pointer, Reveal in Finder, a
  divider, then Delete…. The menu is built from a `MeetingMoreAction` enum,
  so step 24k can add "Move to…" by adding one case. The row context menu is
  unchanged.
- PlainTextView reports a size that follows SwiftUI's proposal, and its
  NSScrollView does not add automatic toolbar insets.
- DESIGN 4.12 records the layout and toolbar rules. LIVE-CHECKLIST has a
  "Step 24i" section.

## 2. Findings

### 2.1 What was checked, and how

- **Window resizability (Apple documentation, fetched as JSON from
  developer.apple.com).** `WindowResizability.automatic` is the default.
  For `Window`, `WindowGroup` and `DocumentGroup` scenes it uses
  `contentMinSize`, which gives the window "a minimum size that matches the
  minimum size of the window's content" and no maximum size. So the library
  window's minimum size is the larger of the `.frame(minWidth: 820,
  minHeight: 520)` on RootView and the minimum size of the
  NavigationSplitView inside it. Each column can raise that minimum.
- **`NSViewRepresentable.sizeThatFits(_:nsView:context:)`** (documentation).
  It has existed since macOS 13: `func sizeThatFits(_ proposal: ProposedViewSize,
  nsView: Self.NSViewType, context: Self.Context) -> CGSize?`. The deployment
  target is macOS 26.0 (`apps/project.yml`), so it is available.
- **`NSHostingController.sizeThatFits(in: CGSize) -> CGSize`** (documentation,
  macOS 10.15+). The app tests use it to measure SwiftUI views without a
  window.
- **`NSScrollView.automaticallyAdjustsContentInsets`** (documentation, macOS
  10.10+). It is real and defaults to true.
- **macOS 26 SwiftUI** has `backgroundExtensionEffect()` and
  `scrollEdgeEffectStyle(_:for:)` (both 26.0). They confirm that content now
  extends under the glass toolbar by default and that SwiftUI insets it
  through the safe area. Neither is needed in this step. They are noted so
  the implementer does not reach for them as the fix.
- **List order (code).** `MeetingLibrary.newestFirst` is a total order:
  `startedAt` descending (nil last), then folder name descending by Unicode
  scalars, then the path. `MacLibraryRow.rows(from:section:)` filters and maps
  in that order. Nothing in it depends on the selection. `MacLibraryModel.rows`
  maps `libraryRows` one to one with stable ids (the meeting keys).
- **Selection path (code).** `select(key)` sets `selection` and starts
  `reloadDetail()`. `MacMeetingDetail.load` only reads files (meeting.json,
  transcript.json or .md, notes.md, and the audio file list). PlaybackModel's
  `load` opens AVAudioPlayers read-only. Neither writes, so neither makes an
  FSEvents event, and selection does not call `refresh()`.
- **Activation (code).** `NSApplication.didBecomeActiveNotification` makes
  the library rescan (`MacLibraryModel.installObservers`) and makes the
  transcription model run a pass (`MacTranscriptionModel.start`). Clicking a
  row while earshot is in the background does both. The rescan rebuilds
  `libraryRows` with the same order. The pass can change rows' transcription
  statuses.
- **The previous builds (git history).** Step 24e (fe2ca4c) added the about
  100 pt player between the header and the picker. Before that the
  non-shrinking part of the pane was smaller.

### 2.2 Cause of findings 1 and 2 (the window drawn above its viewport)

**Cause (medium confidence): the window's content was taller than the
window, so it overflowed at the top.** When a SwiftUI root view's minimum
height is more than the hosting view's height, the root is laid out at its
own height and centred. The top then goes under the toolbar and the title
bar, and the bottom goes off the window. Every column shifts by the same
amount, because the NavigationSplitView is one view. That matches the report:
the sidebar's first items are out of view, "Other" and "Pending" sit under
the traffic lights, the detail's header is hidden and the player shows
behind the toolbar buttons. The shift is about 120 to 130 pt, judged from
the sidebar rows.

**What makes the content's minimum height too large (medium-low confidence
on which part dominates).** Only the meeting pane has content that does not
shrink. The sidebar and the meeting list are `List`s, which are scroll views
with no minimum height. The Pending view is a `List` with a small header and
footer. In the meeting pane:

1. Every header line (`MeetingDetailView.header`) is
   `.fixedSize(horizontal: false, vertical: true)`. That is the title (title2,
   no line limit), the transcription line, every skip notice, the summary
   status and every failure line. Such a Text's height is its height wrapped
   to the proposed width, so it cannot shrink vertically. When SwiftUI works
   out a minimum size (for `contentMinSize`) it proposes a small or zero
   width. At that width each word, or each character, takes a line, so the
   header's "minimum" height grows to hundreds of points. Long skip notices
   on two-channel calls and long titles make it worse. Different meetings
   give different values.
2. The player (step 24e) adds about 100 pt that cannot shrink. The picker and
   the hint add about 40 pt more.
3. With the window at a normal size, or capped by the screen, the pane's
   minimum height went over the window's height. The window either could not
   grow to the new minimum (because of the screen) or had not grown yet. The
   overflow then went upward, as described above.

What was ruled out, by reading:

- **PlainTextView.** It does not implement `sizeThatFits`. An NSScrollView
  has no intrinsic content size, so SwiftUI should treat it as fully
  flexible (high confidence for earlier releases). This could not be checked
  for macOS 27 here. The plan therefore makes its sizing explicit, which
  costs little (section 5.3).
- **The toolbar overflow (finding 4).** It moves items into `>>` and has no
  vertical effect.
- **`.searchable(placement: .toolbar)`** and the column widths affect width
  only.

**Fix.** The meeting pane gets a minimum height that does not depend on its
text, and an app test asserts that bound (section 6). Line-limited Text with
no `fixedSize` shrinks to its line limit or fewer lines, and its height no
longer grows as the width shrinks. Top alignment keeps any remaining
overflow at the bottom of the pane, never under the toolbar.

### 2.3 Cause of finding 3 (the list "jumps" on a click)

**The list model is not the cause (high confidence).** Its order is a total
order over the files (section 2.1). Selecting a row does not rescan.
Rescanning gives the same ids in the same order. The new tests pin all
three.

**Main cause: finding 1 seen from the list (medium-high confidence).** The
overflow from section 2.2 depends on the open meeting's header height (title
length, notices, failure lines). It also changes on every click, because
the player goes from `.none`/`.loading` (EmptyView) to `.ready` (about
100 pt) or to "Audio removed". The whole window's content is centred, so each
change moves the list column up or down by half the change. The list does not
scroll; the whole window moves. The meeting's title is the part pushed under
the toolbar, so nothing on screen says which meeting is open. That is why it
"gets super confusing". Fixing section 2.2 removes both effects.

**Secondary contributor (low-medium confidence).** `MeetingRowView` shows its
status line only when `statusText` is not empty, and the line wraps freely
(`.fixedSize(horizontal: false, vertical: true)`). A click that activates the
app starts a transcription pass. A pass can set or clear rows' status lines
(for example "Uploading…", "Waiting for earmark…", failures). Each row whose
line appears or disappears changes height, and every row below it moves.
The fix is that rows always draw exactly one status line (section 5.2).

**Not causes:** the List's structural identity is stable (the `if` in
`MacLibraryView.list` only changes with search or the Pending section). The
`.contextMenu` per row does not rebuild rows. `MeetingDetailView`'s `@State
page` carrying over between meetings is cosmetic and is kept.

### 2.4 Dead ends to avoid

- Do not "fix" this by raising the window's minimum height, by adding
  `.windowResizability(.contentSize)`, or by wrapping RootView in a
  `ScrollView`. The window must work at 820 x 520.
- Do not add `.ignoresSafeArea`, `backgroundExtensionEffect()` or
  `.toolbarBackground` changes. The safe area is not the problem.
- Do not wrap the header in a `ScrollView` with `.fixedSize` to "hug" its
  content. How a ScrollView reports its ideal size inside `fixedSize` and
  `frame(maxHeight:)` could not be checked here. Line limits are
  deterministic.
- Do not use a `GeometryReader` to size the header. It cannot be tested here
  and is not needed.
- Do not give the detail `.id(detail.key)`. Rebuilding the view on each
  selection would restart `.task` and `.onDisappear`, and so playback, in a
  different order from step 24e's tested wiring.

## 3. Files

| File | Change |
|---|---|
| `apps/macOS/App/Library/MeetingDetailView.swift` | Header lines line-limited, no `fixedSize`, with `.help` tooltips. The outer stack is top-aligned and fills the pane. The toolbar is Summarize plus `MeetingMoreMenu`. |
| `apps/macOS/App/Library/MeetingMoreMenu.swift` (new) | `MeetingMoreAction` (the menu's items, in sections) and the `MeetingMoreMenu` view. |
| `apps/macOS/App/Library/MacLibraryView.swift` | `MeetingRowView` becomes internal (not `private`) so tests can measure it. Its status line is always one line. The context menu is unchanged. |
| `apps/macOS/App/Library/PlainTextView.swift` | `sizeThatFits` through a static `fittingSize(for:)`. The scroll view has `automaticallyAdjustsContentInsets = false` and zero `contentInsets`. |
| `apps/macOS/App/Library/LibraryDebugSupport.swift` | Adds `rowIDsForTesting` (DEBUG only). |
| `apps/macOS/Tests/LibraryLayoutTests.swift` (new) | Hosting-controller measurements of the meeting pane and of the rows. |
| `apps/macOS/Tests/MeetingMoreMenuTests.swift` (new) | The More menu's items and order. |
| `apps/macOS/Tests/LibraryWiringTests.swift` | Adds the selection and rescan test. `cliMeeting` gains `startedAt` and `title` parameters, with defaults that keep today's output. |
| `apps/macOS/Tests/PlainTextViewTests.swift` | Adds the insets test and the sizing test. |
| `apps/EarshotCore/Tests/EarshotCoreTests/MacLibraryRowTests.swift` | Adds `rowOrderIsTheSameOnEveryScan`. |
| `apps/DESIGN.md` | Already edited by the planner (4.12: Row status line, Layout, Toolbar). The implementer checks it matches what was built. |
| `apps/LIVE-CHECKLIST.md` | A "Step 24i: Mac library layout" section after "Step 24h". |
| `apps/PLAN.md` | The status row goes to `done` (the main session's job at merge, as usual). |

No change to `EarshotMacApp.swift`, `RootView.swift`, `PlaybackControls.swift`,
`MacLibraryModel.swift` or any EarshotCore source. New files are picked up by
`project.yml`'s folder sources. The Xcode project is generated and ignored by
git.

## 4. Interfaces

### 4.1 `MeetingMoreMenu.swift` (macOS app)

```swift
import SwiftUI

/// The open meeting's More menu items (toolbar "..."), in the order shown.
/// Step 24k adds its Move item here.
enum MeetingMoreAction: String, CaseIterable, Identifiable {
    case rename, copyRecordingPointer, revealInFinder, delete

    var id: String { rawValue }
    /// "Rename\u{2026}", "Copy Recording Pointer", "Reveal in Finder", "Delete\u{2026}".
    var title: String { get }
    /// "pencil", "doc.on.clipboard", "folder", "trash".
    var systemImage: String { get }
    /// True only for .delete.
    var isDestructive: Bool { get }

    /// The menu's groups, separated by dividers:
    /// [[.rename, .copyRecordingPointer, .revealInFinder], [.delete]].
    /// Every case appears exactly once.
    static let sections: [[MeetingMoreAction]]
}

/// The toolbar's "..." menu. Every item is enabled (as the toolbar buttons were).
struct MeetingMoreMenu: View {
    let perform: (MeetingMoreAction) -> Void
    var body: some View  // see 5.4
}
```

The titles are the exact strings of today's buttons. `"Rename\u{2026}"` and
`"Delete\u{2026}"` use U+2026, as MacLibraryView does.

### 4.2 `MeetingDetailView` (macOS app)

The public shape is unchanged: `init(model:detail:requestRename:requestDelete:)`.
It adds a private `perform(_ action: MeetingMoreAction)`:

| action | calls |
|---|---|
| `.rename` | `requestRename()` |
| `.copyRecordingPointer` | `model.copyRecordingPointer(key: detail.key)` |
| `.revealInFinder` | `model.revealInFinder(key: detail.key)` |
| `.delete` | `requestDelete()` |

It adds two layout constants, internal so the test can read them:

```swift
extension MeetingDetailView {
    /// Lines of the title before it is truncated.
    static let titleLineLimit = 2
    /// Lines of each status, notice and failure line before it is truncated.
    static let statusLineLimit = 2
}
```

### 4.3 `MeetingRowView` (macOS app, in MacLibraryView.swift)

`struct MeetingRowView: View { let row: MacLibraryModel.Row }`. It changes
from `private` to internal and keeps the same file. `MacLibraryModel.Row`'s
memberwise init takes only Foundation types, so tests can build rows.

### 4.4 `PlainTextView` (macOS app)

```swift
/// The size reported for a proposal: the proposal itself, with
/// unspecified dimensions taken from `idealSize`. Fully flexible, from zero up.
static let idealSize = CGSize(width: 320, height: 240)
static func fittingSize(for proposal: ProposedViewSize) -> CGSize   // proposal.replacingUnspecifiedDimensions(by: idealSize)

func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
    Self.fittingSize(for: proposal)
}
```

`makeScrollView()` also sets `scrollView.automaticallyAdjustsContentInsets = false`
and `scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)`.
Everything else is unchanged: the flags, `textContainerInset` 12 x 12, and
`set` only when the text differs.

### 4.5 `LibraryDebugSupport.swift` (DEBUG only)

```swift
/// The ids (meeting keys) of the list's rows, in order.
var rowIDsForTesting: [String] { rows.map(\.id) }
```

No other new seam. `selection`, `detail` and `openRefreshTask` are already
readable from tests.

## 5. Behaviour and edge cases

### 5.1 The meeting pane (`MeetingDetailView.body`)

The structure stays a `VStack(alignment: .leading, spacing: 8)` of header,
PlaybackControls (horizontal padding), picker, the optional hint, and
PlainTextView, in that order, with these changes:

- Add `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`
  on the VStack, before `.task`. The pane then fills its column, and any
  leftover height goes to the text view at the bottom. If anything ever
  overflows, it overflows downward.
- The header (`header(_:)`):
  - Title: `Text(verbatim:)` with `.font(.title2)`,
    `.lineLimit(Self.titleLineLimit)`, `.truncationMode(.tail)`, and
    `.help(Text(verbatim: shownTitle))`. Remove `.fixedSize`.
  - The date, duration and context line: `.lineLimit(1)`, plus
    `.help(Text(verbatim: summaryLine))`.
  - The transcription line's Text, every notice, the summary status and every
    failure line: `.lineLimit(Self.statusLineLimit)`, `.truncationMode(.tail)`,
    and `.help(Text(verbatim: <the same string>))`. Remove every `.fixedSize`.
    Keep the colours and the Retry button.
  - Tooltips use `Text(verbatim:)`. They are user and earmark strings
    (DESIGN 5: never parsed as Markdown or as a localization key).
- Do not change PlaybackControls (Shared). Its height is fixed and is part of
  the budget in 6.1. The brief allows changing it only if it causes the bug,
  and it does not.
- The hint "Click a time to play from there." keeps its condition.
- The full text of a truncated line is still available: in the tooltip, and
  in the row (transcription status) or the Notes page.

### 5.2 Rows (`MeetingRowView`)

- Always draw the status line:
  `Text(verbatim: row.statusText.isEmpty ? " " : row.statusText)`, with
  `.font(.caption)`, `.lineLimit(1)`, `.truncationMode(.tail)`, the same
  colour rule, and `.help(Text(verbatim: row.statusText))` only when it is not
  empty. Use a single space, not an empty string: an empty Text can be
  measured at zero height.
- Remove `.fixedSize(horizontal: false, vertical: true)` from the status line.
- The title Text gets `.lineLimit(1)` and `.truncationMode(.tail)` with
  `.help(Text(verbatim: title))`. The second line (date, length, context) gets
  `.lineLimit(1)`. Every row is then three lines high, whatever its texts.
- The context menu is unchanged: the same items, order, enablement and
  targets. SearchRowView is unchanged.

### 5.3 PlainTextView

- `sizeThatFits` returns the proposal. A zero proposal gives zero, which makes
  it the first thing to shrink. A nil proposal gives 320 x 240 as the ideal.
  An infinite proposal is returned as is, as `Color` does.
- Turning off automatic insets: SwiftUI already places this view below the
  picker, inside the safe area. AppKit's automatic insets apply only when the
  scroll view's frame overlaps the title bar or toolbar. They were one way the
  transcript's first lines could hide under the toolbar during the overflow.
  With them off, `textContainerInset` (12, 12) is the only inset.
- Do not touch the text-checking flags. PlainTextViewTests already pin them.

### 5.4 The toolbar and the More menu

```swift
.toolbar {
    ToolbarItemGroup {
        Button(panel.summarizeTitle) { model.summarize(key: detail.key) }
            .disabled(!model.canSummarize(detail))
        MeetingMoreMenu(perform: perform)
    }
}
```

`MeetingMoreMenu.body`:

```swift
Menu {
    ForEach(Array(MeetingMoreAction.sections.enumerated()), id: \.offset) { index, section in
        if index > 0 { Divider() }
        ForEach(section) { action in
            Button(role: action.isDestructive ? .destructive : nil) { perform(action) } label: {
                Text(verbatim: action.title)
            }
        }
    }
} label: {
    Label("More", systemImage: "ellipsis.circle")
}
.menuIndicator(.hidden)
.help("More")
```

- The label's accessibility name is "More". In the toolbar the label shows
  as the icon.
- Enablement is the same as today: the four items are always enabled. Delete…
  opens the window's existing confirmation through `requestDelete`. Rename…
  opens the existing sheet.
- To add an item in 24k: add a case, put it in `sections`, handle it in
  `MeetingDetailView.perform`. A submenu item (Move to ▸ Business / Personal /
  Meetings folder) can be special-cased in the inner `ForEach` with a
  `switch action`. The plan leaves that to 24k. Nothing in 24i needs it.
- The order follows the row context menu (Rename, Copy Recording Pointer,
  Reveal in Finder, divider, Delete), so the two menus read the same.

### 5.5 Selection and rescans (no code change, pinned by tests)

- `select(key)` must not call `refresh()`. Today it does not; the test pins
  that.
- While a new meeting loads, the old `detail` stays on screen until the new
  one arrives (no flash). That is kept. The test asserts that after the load
  `detail.key == selection`.

## 6. Tests

The app tests import `AppKit`, `Foundation`, `SwiftUI` and `Testing`, plus
`@testable import EarshotMac`, and never `EarshotCore`. They are `@MainActor`,
use no sockets (the existing `StubURLProtocol`), and do not sleep.

### 6.1 `apps/macOS/Tests/LibraryLayoutTests.swift` (new, `@MainActor @Suite(.serialized)`)

Shared set-up: a temporary meetings folder like LibraryWiringTests' `Folders`.
Copy the small struct, or move `Folders`, `wav(seconds:)` and `cliMeeting`
into a shared `macOS/Tests/LibraryTestFolders.swift` that both suites use.
The implementer chooses; no duplicated stub host names.

The worst-case meeting (`business/2026-11-20_140000_layout`):
- `meeting.json` with a 400-character title made of words of 3 to 12 letters
  (it must wrap, not be one long token).
- `transcript.json` with two segments and
  `"channels": {"transcribed": [], "skipped": {"near": <300-char reason>, "far": <300-char reason>}}`,
  which gives two skip notices.
- `far_remote.wav` (from `wav(seconds: 90)`) and notes.md.

Model: `MacLibraryModel.forTesting(...)`, then `refreshAndWaitForTesting()`
and `selectAndWaitForTesting(key)`. Playback:
`PlaybackModel.forTestingSilent(recordingInProgress: { false }, log: PlaybackSessionLog())`,
then `playback.load(key: key, files: library.detail!.playbackFiles)`. Expect
`availabilityNameForTesting == "ready"`. View:
`MeetingDetailView(model: library, detail: library.detail!, requestRename: {}, requestDelete: {}).environment(playback)`
in an `NSHostingController`.

Constant: `static let detailBudget: CGFloat = 520 - 80`. That is the window's
minimum height less a generous allowance for the toolbar.

| Test | Asserts |
|---|---|
| `detailMinimumHeightFitsTheMinimumWindow` | For widths 0, 200, 320 and 600: `controller.sizeThatFits(in: CGSize(width: w, height: 0)).height <= detailBudget`. This is the bound whose failure caused findings 1 to 3. |
| `detailMinimumHeightDoesNotGrowWithText` | The same measure at width 200 for the worst case and for a meeting with a 5-character title and no notices. The difference is at most 160 pt: one more title line plus two notices at two lines each. |
| `detailFillsAProposedHeight` | `sizeThatFits(in: CGSize(width: 600, height: 900)).height == 900` (± 0.5). The pane fills its column and the text view takes the rest. |
| `rowHeightIsTheSameWhateverTheStatus` | Build `MacLibraryModel.Row`s that differ only in `statusText`: `""`, `"Uploading…"`, a 400-character failure with `isFailure: true`, and a 400-character title variant. `NSHostingController(rootView: MeetingRowView(row:)).sizeThatFits(in: CGSize(width: 300, height: 10_000)).height` is equal for all four (± 0.5). |

If CI shows that `sizeThatFits(in:)` on a view with `@Environment` playback
does not lay out without a window, the implementer hosts the view in an
offscreen `NSWindow(contentRect:styleMask:backing:defer:)` with
`contentViewController = controller`, and measures `controller.view.fittingSize`
and `sizeThatFits` the same way. The implementer must not weaken the bound.

### 6.2 `apps/macOS/Tests/MeetingMoreMenuTests.swift` (new)

| Test | Asserts |
|---|---|
| `itemsAndOrder` | `MeetingMoreAction.sections.flatMap { $0 }.map(\.title) == ["Rename…", "Copy Recording Pointer", "Reveal in Finder", "Delete…"]` (written with `\u{2026}`). |
| `everyActionAppearsOnce` | The flattened sections equal `MeetingMoreAction.allCases`, as a set and by count. |
| `onlyDeleteIsDestructiveAndLast` | `isDestructive` is true only for `.delete`. The last section is `[.delete]`. |

### 6.3 `apps/macOS/Tests/LibraryWiringTests.swift` (added test)

`selectingMeetingsKeepsTheListAndStartsNoRescan`. Four meetings: two in
`business/` and `personal/` with the same `started_at` and different folder
names; one in the root (Other); one with `"started_at": null` and a dated
folder name. Then:
1. `refreshAndWaitForTesting()`, then `let order = library.rowIDsForTesting`.
   Expect 4 ids.
2. For each id in `order`, in reverse: `library.select(id)`. Immediately
   `#expect(library.openRefreshTask == nil)`, then `await
   library.openDetailTask?.value`. Expect `rowIDsForTesting == order`,
   `selection == id`, `detail?.key == id`, and `detail?.title ==` that row's
   title (from `rows`).
3. `refreshAndWaitForTesting()` (as on activation). Expect the order, the
   selection and `detail?.key` unchanged.
4. No request reached the stub host.

### 6.4 `apps/macOS/Tests/PlainTextViewTests.swift` (added tests)

| Test | Asserts |
|---|---|
| `scrollViewDoesNotAdjustInsetsForTheToolbar` | `!scroll.automaticallyAdjustsContentInsets`, and `contentInsets` is zero on all four edges. |
| `fittingSizeFollowsTheProposal` | `.zero` gives `.zero`. `ProposedViewSize(width: 300, height: 200)` gives 300 x 200. `.unspecified` gives `idealSize`. `ProposedViewSize(width: 300, height: nil)` gives 300 x 240. |

### 6.5 EarshotCore: `MacLibraryRowTests.rowOrderIsTheSameOnEveryScan`

Fixtures through `LibraryFixtures.meeting`/`record`:
- `business/2026-11-05_090000_b` and `personal/2026-11-05_090000_p`, both
  with `startedAt` `2026-11-05T09:00:00Z`.
- `business/2026-11-05_090000_same` and `personal/2026-11-05_090000_same`,
  both with the same `startedAt` and the same folder name, so the path
  breaks the tie.
- A root folder `2026-11-04_090000_r`, and a folder whose record has
  `startedAt: nil` and whose name has no date (`notes-only`).

Asserts that two `scan()`s give equal `MacLibraryRow.rows(from:section: .all).map(\.id)`.
It also asserts the explicit order: the 11-05 entries by folder name
descending (`same` before `p` before `b`), with `business/…_same` before
`personal/…_same` (path); then the root one; then `notes-only` last. Before
writing the literal, the implementer checks the expectation against
`newestFirst`'s rule: a folder-name date fallback can apply when the record's
`started_at` is null (LibraryScanTests `dateFallsBackToFolderName`).

### 6.6 Acceptance criteria mapped

| Criterion (brief) | Proved by |
|---|---|
| Cause of findings 1 and 2 identified and fixed; everything starts below the toolbar at 820 x 520 and larger | Section 2.2. `detailMinimumHeightFitsTheMinimumWindow`, `detailMinimumHeightDoesNotGrowWithText`, `detailFillsAProposedHeight`, `scrollViewDoesNotAdjustInsetsForTheToolbar`, `fittingSizeFollowsTheProposal` (CI, macOS 26). LIVE-CHECKLIST L1 to L3 (device, macOS 27). |
| Cause of finding 3 identified; order and scroll kept; the row stays visible and highlighted; the header shows the title | Section 2.3. `selectingMeetingsKeepsTheListAndStartsNoRescan`, `rowOrderIsTheSameOnEveryScan`, `rowHeightIsTheSameWhateverTheStatus`. LIVE-CHECKLIST L4 and L5. |
| Toolbar: Summarize plus one More menu with the four actions, same enablement; row menu unchanged | `MeetingMoreMenuTests`. Reading MeetingDetailView's toolbar (only the two items) and the unchanged `contextMenu` block (verifier diff). LIVE-CHECKLIST L6 and L7. |
| App test code does not import EarshotCore | `grep` in section 7. |
| LIVE-CHECKLIST "Step 24i" section | Section 7 grep, and the content in 6.7. |
| `make check`, `make check-apple`, CI pass | Section 7. |
| Added: a row's height does not change with its status | `rowHeightIsTheSameWhateverTheStatus`. |
| Added: the text view's sizing does not depend on AppKit's guesses | `fittingSizeFollowsTheProposal`. |

### 6.7 LIVE-CHECKLIST section (to add after "Step 24h")

```
## Step 24i: Mac library layout

Run with a TestFlight Mac build made after step 24i was merged. Have at least
ten meetings, including a two-channel call with a skipped-channel notice if
you have one.

- [ ] **L1.** Drag the library window to its smallest size. → The sidebar shows
      All meetings, Business, Personal (Other if you have any) and Pending, all
      below the window buttons; the list's first row is below the toolbar.
- [ ] **L2.** At that size, select a meeting. → Its title, date line and the
      player (bar, times, back 15, play, forward 15) are all visible below the
      toolbar, then Transcript / Notes and the text. A long title ends with "…";
      hover it to read it all.
- [ ] **L3.** Make the window large (full screen too), then small again. → At
      every size the same holds; nothing is under the toolbar.
- [ ] **L4.** Scroll the list partway down and click five meetings in turn,
      including the call with a notice and one with no audio. → The list does
      not move or re-sort, the clicked row stays highlighted where it was, and
      the title at the top of the right pane is the clicked row's title.
- [ ] **L5.** Switch to another app, then click a meeting in earshot's list. →
      Same as L4: nothing moves.
- [ ] **L6.** The toolbar of an open meeting. → Summarize (or Summarize again)
      and a "…" button, nothing hidden behind ">>" at the smallest width.
- [ ] **L7.** Click "…". → Rename…, Copy Recording Pointer, Reveal in Finder,
      a divider, Delete…. Rename… renames; Copy Recording Pointer then paste in
      TextEdit gives the `**Recording**: …/` line; Reveal in Finder selects the
      folder; Delete… asks before deleting (Cancel). Right-click a row. → the
      same menu as before this build.
```

## 7. Verification

In the sandbox (Linux, Swift 6.0):

```
make check
swift test --package-path apps/EarshotCore --filter MacLibraryRowTests
grep -rn "import EarshotCore" apps/macOS/Tests apps/Shared/Tests   # expect no output
grep -n "fixedSize" apps/macOS/App/Library/MeetingDetailView.swift  # expect no output
grep -n "fixedSize" apps/macOS/App/Library/MacLibraryView.swift     # expect no output
grep -n "Step 24i" apps/LIVE-CHECKLIST.md
git diff --stat main...HEAD -- bin python tests etc install.sh .github   # expect nothing
```

The verifier also reads the following:
- `MacLibraryView.list`'s `.contextMenu` block is byte-identical to before,
  apart from what moved with `MeetingRowView`'s visibility.
- MeetingDetailView's toolbar has exactly Summarize and `MeetingMoreMenu`.
- Every new user or earmark string is `Text(verbatim:)`, including the
  tooltips.

CI's macOS job (`apps/ci/check-apple.sh` on `macos-26`) builds both apps and
runs the new and changed app tests: LibraryLayoutTests, MeetingMoreMenuTests,
LibraryWiringTests and PlainTextViewTests. That proves the meeting pane's
minimum height stays under the window's minimum on macOS 26, and that the
model keeps order and selection. It does not prove what macOS 27 draws.

On a device (operator, macOS 27, TestFlight): LIVE-CHECKLIST "Step 24i", L1
to L7. If L1 to L3 still fail with this build, the cause in 2.2 is wrong or
incomplete. The operator then reports the window size, the screen and a
screenshot, and a follow-up step adds a DEBUG layout report (the window's
frame, `contentMinSize` and the screen's visible frame, logged as sizes only)
to measure it directly.

## 8. Deviations

1. **More menu order.** The brief lists "Rename..., Delete..., Reveal in
   Finder and Copy Recording Pointer". The plan uses the row context menu's
   order with Delete last after a divider (Rename…, Copy Recording Pointer,
   Reveal in Finder, —, Delete…). That is the Mac convention, and the two
   menus read the same.
2. **Truncation with tooltips.** The meeting header and the rows truncate
   long text (title 2 lines and status lines 2 lines in the pane; 1 line each
   in rows) with the full text in a tooltip. Before, they wrapped without a
   limit. That unlimited wrapping is what gave the pane its unbounded minimum
   height. DESIGN 4.12 is updated.
3. **Rows always have a status line** (blank when there is nothing to say),
   so their height does not change. DESIGN 4.12's Row bullet is updated.
4. **`MeetingRowView` becomes internal** so the test can measure it. This is
   not a behaviour change.

DESIGN.md edits (4.12, already made by the planner in this step):
- **Row**, append: "The status line is always one line (blank when empty),
  truncated with the full text as a tooltip, so a row's height never changes
  with its status (step 24i)."
- New **Layout** bullet: "(step 24i) The window's minimum is 820 x 520 and
  everything lays out within it: no column has a minimum height that depends
  on its text. The detail's title is at most 2 lines, each status, notice or
  failure line at most 2 lines, each truncated with a tooltip; the detail is
  top-aligned and the transcript or notes view takes the rest. Selecting a
  meeting never rescans and never changes the list's order."
- **Toolbar** bullet: "(step 24i) The open meeting's toolbar holds Summarize
  and a More ('…') menu: Rename…, Copy Recording Pointer, Reveal in Finder, a
  divider, Delete…. The row's context menu is separate and unchanged."

No operator decision (DESIGN section 2) is touched.

## 9. Out of scope

- Move a meeting to another context (step 24k). It adds a case to
  `MeetingMoreAction` and an item to the row context menu.
- Any change to PlaybackControls, the iPhone layout, search rows or the
  Pending view.
- A DEBUG layout report. It is only added if the device check fails (section 7).
- Restoring the list's scroll position across a section switch or a search.
  The brief covers selection only.
