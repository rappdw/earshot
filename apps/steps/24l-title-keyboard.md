# Step 24l: iPhone title keyboard

No operator decision is needed and no agreed design decision changes. The
step is planned as briefed and kept small: three view modifiers and one
line in `PhoneHomeView.swift`, two iOS tests that guard the title rules
around it, a bullet in `apps/DESIGN.md` 4.3 and a checklist section. No
EarshotCore change, no `project.yml`, entitlement, Info.plist, workflow or
`apps/ci/` change, no host action. Nothing on the Mac changes.

The shapes that matter most:

- **`PhoneHomeView` gains `@FocusState private var titleFocused: Bool`**,
  bound to the title field with `.focused($titleFocused)`.
- **`perform(_ control: RecordControl)` sets `titleFocused = false` as its
  first statement**, before it calls or schedules the model. That covers
  Record, Pause, Resume and Stop in the panel, and nothing else.
- **The title field gets `.submitLabel(.done)`.** Return still ends editing
  as it does now (a one-line `TextField` resigns on Return); no `.onSubmit`.
- **The `List` gets `.scrollDismissesKeyboard(.immediately)`.**
- **`RecorderModel` does not change.** Lowering the keyboard never touches
  `titleText`, so the step 24a title rules hold unchanged.

## 1. Outcome

On the iPhone main screen, tapping Record, Pause, Resume or Stop lowers the
title field's keyboard, so it no longer covers the recordings list while a
recording runs. The keyboard's Return key reads "Done" and lowers it, as
Return does today, keeping the typed text. Dragging the list lowers it as
soon as the drag starts. A title typed before Record, or while recording,
still becomes the meeting's title, and Stop still empties the field (step
24a). `apps/DESIGN.md` 4.3 describes this, and `apps/LIVE-CHECKLIST.md` has a
"Step 24l" section with the device checks.

## 2. Findings

### 2.1 The code as it is (read)

- `apps/iOS/App/Recording/PhoneHomeView.swift`: the title field is
  `TextField("Title", text: $bindable.titleText)` with
  `.textInputAutocapitalization(.sentences)` and
  `.onChange(of: model.titleText) { model.titleEdited() }`. It has no focus
  binding and no submit label. The `List` has `.searchable(...)` and no
  keyboard modifier. The panel's buttons all go through
  `private func perform(_ control: RecordControl)`, which calls
  `Task { await model.startTapped() }`, `model.pauseTapped()`,
  `model.resumeTapped()` or `Task { await model.stopTapped() }`. Note that a
  second, unrelated `perform(_ item: RowMenuItem, on row:)` exists for the row
  menu; it is not touched.
- `RecorderModel.titleEdited()` calls `recorder.setTitle(titleText)` on every
  change of the field, so the model has every keystroke as it is typed.
  Losing focus does not need to "commit" anything. `stopTapped()` empties
  `titleText` right after `recorder.stop()` returns `.saved` or `.discarded`
  (step 24a), and `MeetingRecorder.setTitle` is a no-op while idle.
- `RecordingBanner` (shown by `RootView` on the token screen) has its own
  Stop button. The home screen and its title field are not on screen there,
  so it needs nothing.
- `apps/project.yml`: iOS deployment target 26.0. Every API below is far
  older.
- `apps/iOS/Tests/RecorderModelTests.swift` imports `Foundation`, `Testing`
  and `@testable import EarshotiOS`, and uses the DEBUG seams
  `RecorderModel.forTesting(root:freeBytes:permission:)` and
  `deliverForTesting(seconds:)`. It already has `titleTypedDuringRecordingIsSaved`,
  `stopEmptiesTitleAndSavesIt`, `stopWhenIdleKeepsTitle`,
  `discardedRecordingEmptiesTitle` and `nextRecordingStartsUntitled`. No app
  test file imports EarshotCore (checked with grep over `apps/iOS/Tests`,
  `apps/macOS/Tests`, `apps/Shared/Tests`).
- Issue #50 (read with `gh issue view 50`) proposes the same three changes:
  `.submitLabel(.done)`, `.scrollDismissesKeyboard(.interactively)` "(or
  `.immediately`)", and lowering the keyboard on Record.

### 2.2 Apple documentation (fetched, DocC JSON under `developer.apple.com/tutorials/data/documentation/swiftui/`)

- `View.scrollDismissesKeyboard(_:)`, iOS 16+. "By default, a `TextEditor` is
  interactive while other kinds of scrollable content always dismiss the
  keyboard on a scroll when linked against iOS 16 or later."
  `ScrollDismissesKeyboardMode`: `.automatic`, `.immediately` ("Dismiss the
  keyboard as soon as scrolling starts"), `.interactively`, `.never`.
  So by the documentation the `List` may already dismiss on scroll under
  `.automatic`; the operator did not find that. The plan states
  `.immediately` explicitly so the behaviour does not depend on what
  `.automatic` decides inside a `List` with `.searchable`.
- `View.submitLabel(_:)`, iOS 15+.
- `FocusState`, iOS 15+: "Set the focus binding to false or nil as
  appropriate to remove focus from all bound fields. You can also use this
  to remove focus from a `TextField` and thereby dismiss the keyboard."
  `View.focused(_:)` (Boolean form), iOS 15+.

### 2.3 Probes

None. No EarshotCore code changes, and SwiftUI cannot be compiled on Linux.

### 2.4 Dead ends

- **Do not lower the keyboard from `RecorderModel`** (for example a
  `titleFocused` property synced to `@FocusState` with two `onChange`s). It
  would make the keyboard drop on a stop the user did not ask for (low
  storage, recorder exit, the banner), and the two-way sync is easy to get
  wrong. The decision "every panel button lowers it" has no logic to test.
- **Do not use `UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), ...)`.**
  `@FocusState` is the documented SwiftUI way and touches only the title
  field.
- **Do not add `.onSubmit { titleFocused = false }` or change `titleText` on
  submit.** Return already ends editing; the field keeps its text.
- **Do not wrap the `List` in a tap-to-dismiss gesture.** It would steal taps
  from rows, swipe actions and the context menu.
- **Do not clear or trim `titleText` when focus leaves.** Step 24a's rules
  are the only place the field is emptied.

### 2.5 Not checkable here

That the keyboard actually lowers on each tap and on a drag, that the key
reads "Done", and how a pending autocorrection behaves when the field loses
focus. Planned from Apple's documentation (2.2) and the code; checked by the
operator on a device (section 7).

## 3. Files

| File | Change |
|---|---|
| `apps/iOS/App/Recording/PhoneHomeView.swift` | `@FocusState private var titleFocused: Bool`; on the title field `.submitLabel(.done)` and `.focused($titleFocused)`; on the `List` `.scrollDismissesKeyboard(.immediately)`; `titleFocused = false` as the first line of `perform(_ control: RecordControl)`. A one-line doc comment on `perform(_ control:)` saying every panel button lowers the title keyboard. |
| `apps/iOS/Tests/RecorderModelTests.swift` | Two new tests (section 6). Existing tests unchanged. |
| `apps/DESIGN.md` | 4.3: one new bullet after "Record panel" (text in 5.5). |
| `apps/LIVE-CHECKLIST.md` | New section "Step 24l: iPhone title keyboard" after the "Step 24k" section (text in 5.6). Nothing else in the file changes. |

No change to `RecorderModel.swift`, `RecordingBanner.swift`, EarshotCore,
`apps/macOS`, `apps/Shared`, `project.yml`, `Makefile`, `apps/ci/`,
`.github/`, or the command-line tool. `apps/PLAN.md` only gets the loop's
status flip.

## 4. Interfaces

No public type or signature changes. Inside `PhoneHomeView`:

```swift
@FocusState private var titleFocused: Bool

TextField("Title", text: $bindable.titleText)
    .textInputAutocapitalization(.sentences)
    .submitLabel(.done)
    .focused($titleFocused)
    .onChange(of: model.titleText) { model.titleEdited() }

List { ... }
    .scrollDismissesKeyboard(.immediately)
    .searchable(...)          // existing modifiers keep their order

/// Every panel button lowers the title keyboard first.
private func perform(_ control: RecordControl) {
    titleFocused = false
    switch control { ... }    // unchanged
}
```

Modifier order on the field is not significant; keep `.onChange` where it
is. Put `.scrollDismissesKeyboard` directly on the `List`, before
`.searchable`.

No settings keys, file formats or data shapes change.

## 5. Behaviour and edge cases

### 5.1 Which taps lower the keyboard

Only the four panel controls, through `perform(_ control:)`, and only when
the tap reaches the action (a disabled Record does nothing, focus stays).
The Business / Personal selector, Open Settings, row taps, swipe actions
and the context menu do not lower it by this step (a row tap navigates
away, which lowers it anyway). The banner's Stop on the token screen is
unaffected.

### 5.2 The title is never lost

Every keystroke already reaches the model through `.onChange` →
`titleEdited()`. Setting `titleFocused = false` only moves focus. Because it
runs before `Task { await model.startTapped() }` is created, the title the
recording starts with is the text in the field at the tap, as today.

### 5.3 Text that changes as focus leaves

iOS may apply a pending autocorrection (or end an input-method composition)
when the field loses focus, after the tap's action has begun. The field's
binding then changes once more, `.onChange` calls `titleEdited()`, and:

- after Record, Pause or Resume the recording is in progress, so
  `recorder.setTitle` takes the corrected text: the meeting gets it;
- after Stop, if the change lands after `stopTapped()` emptied the field,
  `setTitle` is a no-op (idle), and the field could show the corrected text
  instead of being empty. The meeting keeps the title it had at Stop.

The second case cannot be ordered from the view without a sleep or a second
hop, and is rare (the keyboard is usually down by Stop because Record
lowered it). The plan does not add machinery for it. The device check S4
in 5.6 exercises Stop with the keyboard up; if the field is not empty
afterwards, that is a G4a finding for a later step, not a reason to change
this one. Test `titleChangedAfterStartIsSaved` pins the first case.

### 5.4 Scrolling and the search field

`.immediately` lowers whichever keyboard is up when the list starts
scrolling, including the search field's. That is the standard iOS
behaviour for a searchable list and the search text and results stay.
Tapping a panel button while the search field has focus does not lower the
search keyboard (only the title field is bound); out of scope.

### 5.5 `apps/DESIGN.md` 4.3 text

Insert after the "Record panel (step 24d)" bullet and before "Context
selector":

```
- **Title keyboard** (step 24l, iPhone). The title field's Return key reads
  Done and lowers the keyboard, keeping the text. Tapping Record, Pause,
  Resume or Stop lowers it first, and so does starting to drag the list.
  Lowering the keyboard never changes the title: what was typed, before or
  during the recording, is the meeting's title, and Stop empties the field
  as before.
```

### 5.6 `apps/LIVE-CHECKLIST.md` section

Append after the "Step 24k" section (the end of the step sections):

```
## Step 24l: iPhone title keyboard

Run on the iPhone with a TestFlight build made after step 24l was merged,
at the G4a sitting. Delete the meetings these make afterwards.

- [ ] **S1.** Tap the title field, type "Keyboard test". → The keyboard's
      Return key reads "Done". Tap Done. → The keyboard goes down; the field
      still says "Keyboard test".
- [ ] **S2.** Tap the title field so the keyboard is up, then tap Record. →
      The keyboard goes down at once and the recording starts; the
      recordings list is visible below the panel.
- [ ] **S3.** While it records, tap the title field and change the title to
      "Keyboard test two", then tap Pause. → The keyboard goes down. Tap the
      field again, then Resume. → It goes down again.
- [ ] **S4.** Tap the title field (keyboard up), then tap Stop. → The keyboard
      goes down, the title field is empty, and the row is titled "Keyboard
      test two".
- [ ] **S5.** Tap the title field, then drag the recordings list down (or
      up). → The keyboard goes down as soon as the list moves; the field
      keeps its text.
- [ ] **S6.** iPhone item 23's first part (type "Call test" while
      recording, then a call). → It passes as written; the row is "Call test".
```

## 6. Tests

| Acceptance criterion | Proof |
|---|---|
| Tapping Record (and Pause, Resume, Stop) lowers the keyboard. | Not unit-testable (focus is view state on a device). Proven by reading: `titleFocused = false` is the first statement of `perform(_ control:)`, which is the only action of every panel button. Device checks S2, S3, S4. |
| Return reads "Done" and lowers the keyboard; the typed title is kept. | Reading: `.submitLabel(.done)` on the field, no `onSubmit`. Device S1. |
| Dragging the list lowers the keyboard. | Reading: `.scrollDismissesKeyboard(.immediately)` on the `List`. Device S5. |
| A title typed while recording still becomes the row's title; nothing else about the title rules changes. | Existing `titleTypedDuringRecordingIsSaved`, `stopEmptiesTitleAndSavesIt`, `stopWhenIdleKeepsTitle`, `discardedRecordingEmptiesTitle`, `nextRecordingStartsUntitled` pass unchanged. New `titleChangedAfterStartIsSaved` and `pauseAndResumeKeepTitle`. Device S4, S6. |
| The Mac is unchanged. | `git diff --stat` touches nothing under `apps/macOS`, `apps/Shared` or `apps/EarshotCore`. |
| App test code does not import EarshotCore (DEBUG seams only). | The new tests live in `RecorderModelTests.swift` (imports unchanged) and use only `forTesting`/`deliverForTesting`. Grep in section 7. |
| `make check` passes; LIVE-CHECKLIST gains a "Step 24l" section. | Section 7. |
| (Added) DESIGN.md says what the screen does. | 4.3 bullet of 5.5 present. |

New tests in `apps/iOS/Tests/RecorderModelTests.swift` (same pattern as
`titleTypedDuringRecordingIsSaved`: `makeRoot`, `forTesting(... permission:
"granted")`, set `titleText` then call `titleEdited()` as the view does):

- **`titleChangedAfterStartIsSaved`.** Set "Weekly synk", `titleEdited()`,
  `startTapped()`, `deliverForTesting(seconds: 1)`, then set "Weekly sync"
  and `titleEdited()` (the field changing as focus leaves after the tap),
  `deliverForTesting(seconds: 1)`, `stopTapped()`. Expect `titleText == ""`
  and the one folder's `meeting.json` `title == "Weekly sync"`.
- **`pauseAndResumeKeepTitle`.** Set "Keep me", `titleEdited()`,
  `startTapped()`, `deliverForTesting(seconds: 1)`, `pauseTapped()`; expect
  `titleText == "Keep me"`; `resumeTapped()`; expect `titleText ==
  "Keep me"`; `deliverForTesting(seconds: 1)`, `stopTapped()`; expect the
  meeting's `title == "Keep me"`. This fails if anyone later clears the
  field on Pause or Resume along with the keyboard.

No new fakes. Both tests run in CI's iOS simulator job; neither needs a
device.

## 7. Verification

In the sandbox:

```
make check
git diff --stat origin/apps...HEAD        # only the four files of section 3 (plus apps/PLAN.md, apps/steps/)
grep -rn "import EarshotCore" apps/iOS/Tests apps/macOS/Tests apps/Shared/Tests   # no output
grep -n "FocusState\|focused(\$titleFocused)\|submitLabel(.done)\|scrollDismissesKeyboard(.immediately)\|titleFocused = false" apps/iOS/App/Recording/PhoneHomeView.swift
```

The last grep shows each of the five, and reading `perform(_ control:
RecordControl)` shows `titleFocused = false` before the `switch`. The
verifier also reads that `RecorderModel.swift` is unchanged and that the
row-menu `perform(_:on:)` is untouched.

CI's macOS job (`make check-apple`): compiles the iOS app with the new
modifiers and runs `RecorderModelTests`, including the two new tests, in
the simulator. The Mac build and tests are unaffected.

On a device (operator; the verifier lists these as UNVERIFIED): checks S1
to S6 of the new "Step 24l" section, each written there as an action and an
expected result.

## 8. Deviations

- The brief allows `.interactively` or `.immediately` (issue #50); the plan
  picks `.immediately`, because "dragging the list lowers the keyboard"
  should not require dragging into the keyboard, which is what
  `.interactively` needs.
- The keyboard-lowering itself has no automated test: it is view focus state
  with no logic to move into EarshotCore, and the repository has no UI test
  target. It is covered by reading and device checks; the two new tests
  guard the title rules the change sits next to.
- `apps/DESIGN.md` gains one bullet (5.5), written by the implementer as the
  brief's Build names it. No contract or section 2 decision changes.

## 9. Out of scope

- Lowering the search field's keyboard on a panel tap, or the title keyboard
  on taps elsewhere (selector, rows).
- Ordering an autocorrection that lands after Stop (5.3).
- The Mac's title field.
- Issues #48, #49, #51 to #53 and the rest of G4a.
