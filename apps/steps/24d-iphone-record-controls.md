# Step 24d: iPhone record controls that fit

No operator decision is needed. The step can be done as briefed. The only
departure is a small value type added to EarshotCore (see Deviations).

## 1. Outcome

The iPhone's record panel shows only the controls that apply to the
recorder's state. While idle it shows one Record button. While recording it
shows Pause and Stop. While paused or interrupted it shows Resume and Stop.
Which controls show, and whether each is enabled, comes from a plain value,
`RecordPanel`, in EarshotCore. The view reads it through
`RecorderModel.panel`. The enabled rules (`canStart`, `canPause`, `canResume`,
`canStop`) stay as they are in `RecorderModel`, and the panel only places them.

Button words never wrap. A `ViewThatFits(in: .horizontal)` tries three
layouts in turn: side by side, stacked, then icons only. Every label is held
to one line, and each button keeps its word as its accessibility label. The
level bar shows only while a recording is in progress (recording, paused or
interrupted). The elapsed time, the level bar and the buttons sit in one
`List` row whose separator starts at the row's leading edge, so the short
stray separator under the elapsed time is gone.

EarshotCore tests cover the rule exhaustively. iOS tests check that the model
gives the right panel when idle, recording, paused, resumed, finishing and
back to idle. `apps/LIVE-CHECKLIST.md` gets a "Step 24d" section, and item 10
is updated. `apps/DESIGN.md` 4.3 now has a "Record panel" bullet (the planner
has already added it).

## 2. Findings

**What I checked:**

- **The code as it is.** I read `apps/iOS/App/Recording/PhoneHomeView.swift`
  and `RecorderModel.swift`.
  - `controls` is an `HStack` of three `.bordered` buttons, each a `Label`.
    Pause and Resume swap on `canResume`. All three are always present.
  - The panel is spread over separate `List` rows: the title field, the
    elapsed `Text`, the `ProgressView` level bar, the controls `HStack`,
    then the optional error, Open Settings and notice rows.
  - The phases are `RecordingPhaseName` in
    `EarshotCore/RecordingTypes.swift`: `idle`, `recording`, `paused`,
    `interrupted`. `RecorderModel.phaseName` stores the raw value as a
    `String`.
  - After Stop, `refreshStatus()` sets the phase to `idle` before
    `finish(_:)` sets `isFinishing = true`. There is no suspension between
    the two, because `await finish(folder)` runs synchronously up to its
    first `await`. So "finishing" means phase `idle` with `canStart == false`.
    Launch recovery is the same, with `isRecovering`.
  - `levelFraction` is already 0 while idle.
  - `RecordingBanner` uses `canStop` and is unaffected.
- **Where the stray separator comes from.** It comes from SwiftUI's default
  separator inset. A `List` row's bottom separator starts at the row's
  `.listRowSeparatorLeading` guide, which defaults to the leading edge of the
  row's text. The elapsed `Text` is centred, so its row's separator starts
  under the digits, which gives a short line. I took the guide from Apple's
  documentation (JSON endpoint
  `developer.apple.com/tutorials/data/documentation/swiftui/horizontalalignment/listrowseparatorleading.json`):
  iOS 16+. "Use this guide to align the leading end of the bottom `List`
  row separator with any other horizontal guide of a view that is part of
  the cell content." The fix is to put elapsed, level and controls in one
  row and set that guide to the row's own leading edge. I did not check this
  on a device. The operator checks it in the step 24d section.
- **`ViewThatFits`** (Apple docs JSON, iOS 16+): `init(in: Axis.Set, content:)`.
  "It selects the first child whose ideal size on the constrained axes fits
  within the proposed size … By default, `ViewThatFits` constrains in both
  the horizontal and vertical axes."
  - Use `in: .horizontal`. Constraining both axes would reject the stacked
    layout for its height in a list row.
  - The ideal size of a `Text` under a nil proposal is its one-line width.
    So the side-by-side layout is chosen only when every word fits on one
    line.
  - A `.frame(maxWidth: .infinity)` reports its child's ideal size under a
    nil proposal, so full-width labels do not break the measurement.
- **`LabelStyle.iconOnly`** (Apple docs JSON, iOS 14+): "The title of the
  label is still used for non-visual descriptions, such as VoiceOver." The
  plan still sets `.accessibilityLabel` explicitly, so the reader can confirm
  it by reading.
- **Swift 6.0.3 on Linux.** I built and tested a throwaway package in the
  scratchpad (Swift 6 language mode, tools 6.0) with the `RecordPanel` shape
  below: a nested `Identifiable` item whose `id` is the enum, `Equatable`
  synthesis, and a swift-testing `@Test` comparing arrays of items. It built
  and passed. Nothing named `RecordPanel` or `RecordControl` exists in
  `apps/` today.
- **Test setup.**
  - `RecorderModel.make(root:input:encoder:access:freeSpace:logger:timeZone:)`
    is internal, so the iOS tests can reach it through
    `@testable import EarshotiOS`, and it takes any `FLACEncoding`.
  - `FLACEncoding.encodeFLAC(from:to:)` is a synchronous `throws -> Int64`.
    `RecorderModel.finish` calls it inside `Task.detached`.
  - `TestRecordingInput` and `RecorderModel.forTesting` are `#if DEBUG` in
    `RecordingDebugSupport.swift`. The iOS tests run in Debug on the
    simulator (`apps/ci/check-apple.sh`).
- **CI.** The macOS job runs `bash apps/ci/check-apple.sh`. It tests
  EarshotiOS on a simulator and builds a Release device build. `make check`
  includes `apps/ci/parse_swift.sh`, which runs `swiftc -parse` on every
  `apps/**/*.swift`. That catches syntax errors in the iOS files in the
  sandbox, but not wrong API names.

**What could not be checked here:** the sandbox has no Apple SDK, so I could
not compile or render any SwiftUI. The SwiftUI part is planned from Apple's
current documentation (above) and from APIs that have been stable since
iOS 16. The deployment target is iOS 26.0 (`apps/project.yml`). CI's macOS
job is the first compile. The operator's step 24d checklist items are the
first visual check.

**Dead ends to avoid:**

- **Keep the button styles explicit.** Several buttons in one `List` row
  with the default (`.automatic`) button style make the whole row one tap
  target, and every button fires. Keep `.bordered` or `.borderedProminent`
  on each button. The current code relies on this already.
- **Do not fix wrapping with `.minimumScaleFactor` or a capped
  `.dynamicTypeSize(...)`.** The brief requires every size up to the
  accessibility sizes.
- **Do not use `ViewThatFits` without `in: .horizontal`.**
- **Do not hide controls by `opacity(0)`.** Hidden controls must not be in
  the view tree, or VoiceOver still finds them.
- **Do not move the enabled rules into EarshotCore.** The brief says the
  enabled rules are unchanged. `RecordPanel` takes them as inputs.
- **Do not change the Mac app.** It is out of scope.

## 3. Files

| File | Change |
|---|---|
| `apps/EarshotCore/Sources/EarshotCore/RecordPanel.swift` | New. `RecordControl` and `RecordPanel` (section 4). |
| `apps/EarshotCore/Tests/EarshotCoreTests/RecordPanelTests.swift` | New. The rule tests (section 6). |
| `apps/iOS/App/Recording/RecorderModel.swift` | Add `var panel: RecordPanel` (computed). Nothing else changes. |
| `apps/iOS/App/Recording/PhoneHomeView.swift` | Restructure the first `Section` and rewrite `controls` (section 5). Everything below the first `Section` is untouched. |
| `apps/iOS/Tests/RecorderModelTests.swift` | Add the panel wiring tests and the gated encoder (section 6). Existing tests are untouched. |
| `apps/LIVE-CHECKLIST.md` | Item 10's expected result, plus a new "## Step 24d: iPhone record controls" section at the end (section 5). |
| `apps/DESIGN.md` | Already edited by the planner: a "Record panel (step 24d)" bullet at the end of "Pinned by step 13" in 4.3. The implementer changes it only if the built behaviour differs, and then says so. |
| `apps/PLAN.md` | The status row goes to `done` only as the loop does it. The brief text is left alone. |

## 4. Interfaces

`apps/EarshotCore/Sources/EarshotCore/RecordPanel.swift`. It uses no
imports beyond what the file needs (none, or `Foundation`).

```swift
/// A button of the iPhone record panel.
public enum RecordControl: String, Sendable, CaseIterable, Identifiable {
    case record, pause, resume, stop
    public var id: String { rawValue }
    /// The word on the button and its accessibility label.
    public var title: String        // "Record", "Pause", "Resume", "Stop"
    /// The SF Symbol (unchanged from the current view).
    public var systemImage: String  // "record.circle", "pause.fill", "play.fill", "stop.fill"
}

/// What the iPhone record panel shows. The enabled rules are the recorder
/// model's; this decides only which controls appear and whether the level
/// bar shows.
public struct RecordPanel: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public let control: RecordControl
        public let isEnabled: Bool
        public var id: RecordControl { control }
        public init(_ control: RecordControl, isEnabled: Bool)
    }
    /// In display order.
    public let items: [Item]
    /// The input level bar is shown.
    public let showsLevel: Bool

    public init(phase: RecordingPhaseName, canStart: Bool, canPause: Bool,
                canResume: Bool, canStop: Bool)
}
```

The rule is the whole of `init`:

| phase | items | showsLevel |
|---|---|---|
| `.idle` | `[Item(.record, isEnabled: canStart)]` | false |
| `.recording` | `[Item(.pause, isEnabled: canPause), Item(.stop, isEnabled: canStop)]` | true |
| `.paused`, `.interrupted` | `[Item(.resume, isEnabled: canResume), Item(.stop, isEnabled: canStop)]` | true |

The flags that do not apply to a phase are ignored. Use an exhaustive
`switch` over `phase` with no `default`, so a new phase fails to compile.

`RecorderModel` (iOS):

```swift
/// What the record panel shows now.
var panel: RecordPanel {
    RecordPanel(phase: RecordingPhaseName(rawValue: phaseName) ?? .idle,
                canStart: canStart, canPause: canPause, canResume: canResume, canStop: canStop)
}
```

`panel` reads only observed stored properties (through the `canX`
properties), so SwiftUI's observation tracks it. Do not mark it
`@ObservationIgnored`.

There are no new settings keys, files or formats.

## 5. Behaviour and edge cases

**First `Section` of `PhoneHomeView.body`.** Keep this order. Rows 1, 3, 4
and 5 are byte-for-byte the same views and modifiers as today:

1. The `TextField("Title", …)` row, unchanged (autocapitalization,
   `onChange` → `model.titleEdited()`).
2. **One panel row:** `panelRow`, which is a `VStack(spacing: 12)` holding:
   - `Text(model.elapsedText)` with the current font, `.frame(maxWidth: .infinity)`
     and `.accessibilityLabel("Elapsed time")`, all unchanged.
   - `if panel.showsLevel { ProgressView(value: model.levelFraction).accessibilityLabel("Input level") }`.
   - `controls`.

   Apply `.alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }` to the
   `VStack`, so the separator under this row (shown when an error or notice
   row follows) starts at the row's leading edge.
3. `if let text = model.startErrorText { Text(verbatim: text).foregroundStyle(.red) }`,
   unchanged.
4. `if model.microphoneDenied { Button("Open Settings") { … } }`, unchanged.
   This is a single-button row, so its default style is correct. Do not
   restyle it.
5. `if let text = model.noticeText { Text(verbatim: text).foregroundStyle(.secondary) }`,
   unchanged.

Read `let panel = model.panel` once in `body` (or in `panelRow`) and pass it
down. Do not compute it twice per render with different results.

**`controls`.** Signature: `controls(_ panel: RecordPanel) -> some View`.

```swift
ViewThatFits(in: .horizontal) {
    HStack(spacing: 12) { ForEach(panel.items) { button(for: $0, iconOnly: false) } }
    VStack(spacing: 12) { ForEach(panel.items) { button(for: $0, iconOnly: false) } }
    HStack(spacing: 12) { ForEach(panel.items) { button(for: $0, iconOnly: true) } }
}
```

**`button(for:iconOnly:)`.** A `@ViewBuilder` helper.

- **Label.** `Label(item.control.title, systemImage: item.control.systemImage)`
  with `.lineLimit(1)`, `.frame(maxWidth: .infinity)` and, when `iconOnly`,
  `.labelStyle(.iconOnly)`. The flexible frame makes buttons equal width
  side by side and full width when stacked.
- **Action**, the same calls as today:

  | Control | Action |
  |---|---|
  | `.record` | `Task { await model.startTapped() }` |
  | `.pause` | `model.pauseTapped()` |
  | `.resume` | `model.resumeTapped()` |
  | `.stop` | `Task { await model.stopTapped() }` |

  `.stop` is a `Button(role: .destructive)`.
- **Modifiers on every button:**
  - `.disabled(!item.isEnabled)`
  - `.accessibilityLabel(Text(item.control.title))`
  - `.controlSize(.large)`
- **Style.**
  - `.record` uses `.buttonStyle(.borderedProminent)` with `.tint(.red)`.
    Its disabled form (finishing, recovering) is a grey fill. That is the
    brief's "visibly disabled".
  - The others use `.buttonStyle(.bordered)`. Stop's destructive role gives
    it red text.
  - Write the two styles as two branches of an `if`/`switch`, because
    `buttonStyle` takes different types.
- **Strings.** Use the `String` `Label`/`Text` initializers, which are not
  localized lookups. This matches the existing literals in practice, because
  the app has no string catalog. Do not use `Text(verbatim:)` for the
  accessibility label. `Text(item.control.title)` with a `String` argument
  is already verbatim.

**Edge cases the rule settles:**

- **Finishing** (after Stop, while the FLAC is encoded): the phase is idle
  and `canStart` is false, so one Record button shows, disabled, with no
  level bar. The row's "Saving" status in the list is unchanged.
- **Launch recovery:** the same as finishing.
- **Interrupted** (a call): Resume and Stop, as when paused. Resume is
  enabled for both kinds of interruption, unchanged from today's `canResume`.
  When the system resumes on its own, the phase becomes `recording` and the
  panel shows Pause again on the next 200 ms poll.
- **Microphone denied:** the phase stays idle, so Record stays. The red text
  and Open Settings show below the panel row, as today.
- **Low storage refused at start:** Record stays, and the red text shows.
- The **elapsed time** shows in every state, as today (`0:00` while idle).
- **The swap between layouts is automatic.** At the default size on any
  iPhone the side-by-side layout fits, because there are at most two short
  words. At accessibility sizes the layout stacks. Icon-only is the last
  resort for very narrow widths at the largest sizes.
- **`ForEach(panel.items)`** is keyed by the control. When Pause becomes
  Resume, the identity changes and the button is replaced. That is fine.
- **The `.disabled` state still exists.** "Only usable controls shown" is the
  rule for each phase, but within a phase the model's flags still decide
  enabled. Disabled controls appear only while finishing or recovering.
  Recording, paused and interrupted always have their controls enabled.
  `canStop` is true in every non-idle phase.

**`apps/LIVE-CHECKLIST.md`.**

- **Item 10's expected result:** replace "the main screen: a title field,
  Record, "No recordings yet." and a Settings button" with "the main screen:
  a title field, 0:00, one Record button (no Pause, Stop or level bar), "No
  recordings yet." and a Settings button". Append `24d` to its `Covers:`
  line, so it reads `Covers: D3, P2 (container), 24d.`
- **Items 21, 23 and 28** already name only Record, Pause, Resume, Stop and
  "the meter moves", which all still match. Leave them unchanged.
- **New section**, appended after "## Step 24c", in the style of the 24a to
  24c sections (items as `- [ ]` with the result after `→`, continuation
  lines indented six spaces). Its content:

  ```
  ## Step 24d: iPhone record controls

  Run on the iPhone with a TestFlight build made after step 24d was merged,
  before or at the start of the G4 sitting.

  - [ ] Text at the default size (Settings > Accessibility > Display & Text
        Size > Larger Text, slider in the middle, Larger Accessibility Sizes
        off). Open earshot. → The panel shows the title field, 0:00 and one
        red Record button; no Pause, no Stop, no level bar, no short line
        under 0:00. "Record" is on one line.
  - [ ] Tap Record. → Pause and Stop side by side, each word on one line; the
        level bar moves when you talk; no Record button. Tap Pause. → Resume
        and Stop; elapsed stops. Tap Resume, then Stop. → for a moment a
        greyed Record button (Saving), then the red Record button; the level
        bar is gone.
  - [ ] Larger Accessibility Sizes on, slider at the largest size. Open
        earshot and repeat the last two items (idle, recording, paused). →
        No word breaks across lines anywhere in the panel: the buttons stand
        one above the other with their words, or show only their icons. Each
        button still does what it did. Set the text size back.
  - [ ] VoiceOver on (Settings > Accessibility > VoiceOver). Swipe through
        the panel idle, recording and paused. → It reads "Record, button",
        "Pause, button", "Resume, button" and "Stop, button" for the buttons
        shown, and nothing for buttons not shown. Turn VoiceOver off.
  - [ ] iPhone items 10, 18, 21 and 28 of the G4 sitting. → They pass as
        written (title field, microphone-denied text and Open Settings,
        Pause and Resume, the meter while recording).
  ```

## 6. Tests

**Fakes:** `GatedEncoder`, private to `apps/iOS/Tests/RecorderModelTests.swift`.

- It is a `final class GatedEncoder: FLACEncoding, @unchecked Sendable`
  wrapping a real `FLACFileEncoder`.
- `encodeFLAC` first calls `started.yield(())`
  (`AsyncStream<Void>.Continuation`), then `gate.wait()`
  (`DispatchSemaphore(value: 0)`), then returns
  `try inner.encodeFLAC(from:to:)`.
- This holds the model in "finishing" with no sleep. The wait blocks one
  detached task's thread, not the main actor.

There are no other new fakes. The EarshotCore tests need none.

**Acceptance criteria mapped to tests:**

| Acceptance criterion | Proved by |
|---|---|
| Idle shows one Record and no Pause, Resume or Stop | `RecordPanelTests.idleShowsOnlyRecord`. `RecorderModelTests.panelFollowsRecorderStates` (the first state). |
| Recording shows Pause and Stop; paused shows Resume and Stop; Record is not shown while a recording is in progress | `RecordPanelTests.recordingShowsPauseAndStop`, `pausedAndInterruptedShowResumeAndStop`, `everyStateFollowsTheRule`. `RecorderModelTests.panelFollowsRecorderStates`. |
| The enabled rules are unchanged, and a shown control that cannot be used is disabled (finishing) | `RecordPanelTests.finishingShowsDisabledRecord`, `everyStateFollowsTheRule` (enabled mirrors the flag). `RecorderModelTests.panelWhileFinishingShowsDisabledRecord`. The existing `RecorderModelTests` still pass unchanged. "Visibly": the `.borderedProminent` grey disabled fill, checked by reading and by checklist item 2. |
| No label wraps inside a word; layouts stack or go icon-only; VoiceOver reads the words | By reading: `ViewThatFits(in: .horizontal)`, `.lineLimit(1)`, `.accessibilityLabel`. `RecordPanelTests.titlesAndImages` pins the words. Device: checklist items 1, 3 and 4. |
| The level bar shows only while recording or paused | `RecordPanelTests.everyStateFollowsTheRule` (`showsLevel == (phase != .idle)`). `RecorderModelTests.panelFollowsRecorderStates`. By reading: the view's `if panel.showsLevel`. |
| The stray separator is gone | By reading: one panel row with the `.listRowSeparatorLeading` guide. Device: checklist item 1. |
| Existing behaviour unchanged (title field, microphone-denied text and Open Settings, notice text, actions) | The existing `RecorderModelTests` (`deniedMicrophoneShowsSettingsHint`, title tests, pause/resume tests) pass unchanged. By reading: rows 1, 3, 4 and 5 are identical. Device: checklist item 5. |
| A unit test covers the shown controls per state, from a value the view reads | `RecordPanelTests` (EarshotCore, runs in the sandbox) and `RecorderModelTests.panelFollowsRecorderStates` / `panelWhileFinishingShowsDisabledRecord` (iOS, on `model.panel`, which the view reads). |
| LIVE-CHECKLIST 24d section; iPhone items naming buttons still match | By reading (section 5). |
| `make check`, `make check-apple` and CI pass | Section 7. |

**EarshotCore, `RecordPanelTests.swift`** (`import Testing`, `import EarshotCore`):

- `idleShowsOnlyRecord`: idle with `canStart: true` gives
  `[Item(.record, isEnabled: true)]` and `showsLevel == false`.
- `finishingShowsDisabledRecord`: idle with every flag false gives
  `[Item(.record, isEnabled: false)]` and no level.
- `recordingShowsPauseAndStop`: recording with `canPause` and `canStop` true
  gives `[pause(true), stop(true)]` and shows the level.
- `pausedAndInterruptedShowResumeAndStop`: for both `.paused` and
  `.interrupted`, gives `[resume(true), stop(true)]` and shows the level.
- `everyStateFollowsTheRule`: for every `RecordingPhaseName.allCases` × all
  16 combinations of the four flags:
  - Idle gives exactly one item, `.record`, with `isEnabled == canStart`.
  - Any other phase has no `.record`. Its last item is `.stop` with
    `isEnabled == canStop`. Its first item is `.pause` (recording, enabled
    `== canPause`) or `.resume` (paused or interrupted, enabled
    `== canResume`).
  - `showsLevel == (phase != .idle)`.
  - Items never repeat a control.
- `titlesAndImages`: the titles are exactly "Record", "Pause", "Resume",
  "Stop". The images are exactly `record.circle`, `pause.fill`, `play.fill`,
  `stop.fill`.

**iOS, added to `RecorderModelTests`** (the suite is already
`@Suite(.serialized) @MainActor`):

- `panelFollowsRecorderStates`:
  1. Build the model with `forTesting` (granted, 10 GB) and check
     `model.panel` at each point:

     | Point | Expected `model.panel` |
     |---|---|
     | Before start | `[record(true)]`, no level |
     | After `await startTapped()` | `[pause(true), stop(true)]`, level shown |
     | After `pauseTapped()` | `[resume(true), stop(true)]`, level shown |
     | After `resumeTapped()` | `[pause(true), stop(true)]` |

  2. Call `deliverForTesting(seconds: 1)`, then `await stopTapped()`. The
     panel is `[record(true)]` again with no level.
  3. Remove the temp root in `defer`, like the other tests.
- `panelWhileFinishingShowsDisabledRecord`:
  1. Make the root as `forTesting` does (create it, then
     `DeviceFileProtection.protectFolder`). Build the model with
     `RecorderModel.make(root:input: TestRecordingInput(), encoder: gated, access: MicrophoneAccess(current: { .granted }, request: {}), freeSpace: FreeSpaceReader(source: { 10_000_000_000 }), logger: AppLogger.app("recording"))`.
  2. Call `await startTapped()`, then `deliverForTesting(seconds: 1)`.
  3. Start `let stopping = Task { await model.stopTapped() }`, then await
     the first element of the `started` stream.
  4. Expect `model.isFinishing` and
     `model.panel == RecordPanel(phase: .idle, canStart: false, canPause: false, canResume: false, canStop: false)`.
  5. Then `gate.signal()` and `await stopping.value`. Expect
     `model.panel.items == [.init(.record, isEnabled: true)]`.
  6. Put `defer { gate.signal() }` straight after creating the gate, so a
     failed expectation cannot leave the encode blocked. An extra signal is
     harmless.

  One second of audio guarantees the encode runs, because a recording with
  no frames is discarded without encoding.

## 7. Verification

**In the sandbox:**

```
make check
swift test --package-path apps/EarshotCore --filter EarshotCoreTests.RecordPanelTests
git diff --stat origin/apps -- bin python tests etc install.sh .github apps/macOS
```

- `make check` includes `parse_swift.sh`, which syntax-checks the changed
  iOS files.
- The `RecordPanelTests` filter must report 6 tests passed.
- The last command must print nothing: no CLI, CI or Mac files changed.

**By reading:**

- `PhoneHomeView` matches section 5: one panel row with the separator
  guide, `ViewThatFits(in: .horizontal)` with three children, `.lineLimit(1)`
  and `.accessibilityLabel` on every button, explicit button styles, the
  level bar behind `panel.showsLevel`.
- Rows 1, 3, 4 and 5 are unchanged in the diff.
- `RecorderModel` only gains `panel`.

**CI's macOS job** (`apps/ci/check-apple.sh`, and `make check-apple` on the
operator's Mac):

- The new SwiftUI compiles for iOS 26.
- `RecorderModelTests.panelFollowsRecorderStates` and
  `panelWhileFinishingShowsDisabledRecord` pass on the simulator, along with
  every existing iOS and Mac test.
- The Release device build succeeds.

**Operator, on the iPhone** (TestFlight build after this step): the "Step
24d" checklist section.

- At the default text size, idle shows one red Record button with no level
  bar and no short line under 0:00.
- While recording, Pause and Stop show on one line each.
- While paused, Resume and Stop show.
- While saving, Record shows greyed.
- At the largest accessibility size, no word breaks across lines: the
  buttons stack or show icons.
- VoiceOver reads Record, Pause, Resume and Stop.
- Items 10, 18, 21 and 28 pass as written.

## 8. Deviations

- **A new EarshotCore file** (`RecordPanel.swift` and its tests). The brief's
  Build list names only iOS files. The repository rule is "if a behaviour
  can be decided without a platform API, plan it in EarshotCore with a test",
  and the rule then runs in the sandbox and on Linux CI as well as in the
  iOS tests. The brief's iOS test is still added, on `model.panel`.
- **The interrupted phase.** The brief names idle, recording, paused and
  finishing. The recorder also has `interrupted`. It is treated as paused
  (Resume and Stop, level shown), matching today's `canResume`.
- **Recovery.** Launch recovery shows a disabled Record, the same as
  finishing. The brief does not mention it, and this follows from the
  unchanged `canStart`.
- **`apps/DESIGN.md`.** The planner added the "Record panel (step 24d)"
  bullet to 4.3 now, because no existing text described the iPhone record
  panel. This adds a description and changes no contract.
- **Visual changes beyond the brief.** Record is styled `.borderedProminent`
  red and all buttons use `.controlSize(.large)`, so the one primary action
  stands out and a disabled Record reads as disabled. Neither is an operator
  decision.

## 9. Out of scope

- The Mac app's recorder menu and window.
- The elapsed time's fixed 48 pt font, which does not scale with Dynamic
  Type. It does not wrap, and the brief does not ask for a change.
- Any change to the enabled rules, recorder behaviour, the recordings list,
  search, or the rows' status text.
- Running G4, which the operator does on a build made after this step.

## Orchestrator additions

- `RecorderModelTests.panelWhileFinishingShowsDisabledRecord` carries
  `.timeLimit(.minutes(1))` (as `macOS/Tests/FolderWatcherTests.swift` does),
  so an encoder that is never reached fails the test instead of hanging CI.
- Verify round 2: DESIGN.md's rule (app test code does not import
  EarshotCore) overrides section 6's `import EarshotCore` in the iOS tests.
  `RecorderModelTests` imports no EarshotCore. `RecordingDebugSupport.swift`
  (`#if DEBUG`) gains `PanelSnapshot`, `RecorderModel.panelForTesting`
  (titles, enabled flags and level flag as Foundation values), `EncodeGate`
  (the gated encoder, replacing the test file's `GatedEncoder`) and
  `RecorderModel.forTesting(root:gate:)`. The test helper `level` is renamed
  `expectPanel`. Both tests keep their coverage and the one-minute time limit.
