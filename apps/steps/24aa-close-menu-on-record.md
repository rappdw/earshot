# Step 24aa: Mac: close the menu window on Record

No operator decision is needed. No decision in `apps/DESIGN.md` section 2
changes. No new entitlement, Info.plist key, permission prompt or dependency.
The iPhone app does not change.

The decisions the brief left open:

- **When it closes: on the click.** A click on Record (or Return in the form)
  closes the menu window as soon as it begins a start, before any permission
  prompt and before capture starts. This is what the operator asked for, and
  waiting for success would not help: today's checklist (item 23) already
  records that "The menu window may close when a prompt appears", so a
  failure after a prompt can already land in a closed window.
- **How a failed start is shown: an alert.** An app-modal `NSAlert` titled
  "Recording did not start" whose text is the failure's existing message. It
  needs no permission. A notification cannot carry this: the app asks for
  notification permission only after the first saved recording, so the most
  likely failures (permissions on a first start) come before any answer, and
  the user may have refused. Reopening the menu window cannot be done through
  SwiftUI (see Findings). The red text in the menu window stays as today, so
  reopening the window also shows the reason. This is a deviation from the
  brief's two named options; see section 8.
- **Where it is decided:** EarshotCore's new `MacRecordStart`: a click closes
  the window exactly when it begins a start, and every failure maps to one
  alert. The model, the view and a small AppKit presenter carry it out.

## 1. Outcome

On the Mac, a click on Record in the menu-bar window, or Return in its form,
closes the window when that click begins a start. The recording goes on; the
menu-bar item shows "Starting", then the time, as now. Clicking the item
again opens the window on the starting or recording state as now. Nothing
else closes the window from code. A start that fails shows an alert with the
reason the window would have shown, and the window shows that reason in red
when it is opened next, as today.

## 2. Findings

### 2.1 Closing a MenuBarExtra window from code (Apple's documentation)

Fetched on 2026-12-09 from Apple's documentation JSON
(`developer.apple.com/tutorials/data/documentation/<path>.json`, the data
behind the documentation pages):

- The app uses `MenuBarExtra { RecorderMenuView(...) } label: {...}` with
  `.menuBarExtraStyle(.window)` (`apps/macOS/App/EarshotMacApp.swift`).
  `RecorderMenuView` is the root view of that window.
- `swiftui/menubarextrastyle/window`: "A menu bar extra style that renders its
  contents in a popover-like window." `swiftui/menubarextra` lists only the
  initialisers; the topics have no presentation binding. The `isInserted`
  variants: "The item will be displayed in the system menu bar when the
  specified binding is set to `true`. If the user removes the item from the
  menu bar, the binding will be set to `false`." That inserts or removes the
  item itself, not the window. Not used.
- `swiftui/dismissaction` (macOS 12+): "if the `DetailView` is the root view
  of a window, the dismiss action closes the window instead", and "The
  dismiss action has no effect on a view that isn't currently presented."
  An aside says "While the dismiss action can be used to a close window that
  you create with `WindowGroup` or `Window`, prefer `DismissWindowAction` for
  that use case instead." The menu-bar window is neither, so the aside does
  not apply; the root-view sentence does.
- `swiftui/dismisswindowaction/callasfunction()` (macOS 14+): "Dismisses the
  current window." This is the first fallback.
- `swiftui/openwindowaction`: `openWindow(id:)` targets "either a
  `WindowGroup` or a `Window` scene". There is no way to name a MenuBarExtra,
  so SwiftUI cannot reopen the menu window. The status item behind it is not
  exposed; finding it means walking `NSApp.windows` for private AppKit class
  names. Dead end: do not plan around reopening the window.
- `appkit/nswindow/close()`: "Removes the window from the screen." For an
  `NSPanel` "the default is not to be released". `appkit/nswindow/orderout(_:)`:
  "Removes the window from the screen list, which hides the window", and
  does not release it. These are the AppKit fallback.
- `appkit/nsalert`: "to display one as an app-modal dialog, use the
  `runModal()` method." `appkit/nsapplication/activate()` (macOS 14+):
  "calling this method doesn't guarantee app activation."

**Chosen:** `@Environment(\.dismiss)` in `RecorderMenuView`, called from the
Record button's action. It is the documented way to close the window a root
view is in.

**Fallbacks, in order, each a one-line change inside the view's
`closeMenuWindow()` (section 4.4):**

1. `@Environment(\.dismissWindow)` and `dismissWindow()` (no id).
2. AppKit: a `MenuWindowReader` (an `NSViewRepresentable` whose `NSView`
   subclass reports `window` in `viewDidMoveToWindow`) placed in the menu
   view's `.background`, holding the window weakly; `closeMenuWindow()` calls
   `window?.orderOut(nil)`. If the next click on the menu-bar item then does
   not open the window, use `window?.close()` instead.

Do not use `NSApp.keyWindow?.close()`: when the menu window is not key it
would close the library window.

Nothing in this sandbox or in CI can show a menu-bar window closing. It is the
first item of the device checklist (AA1).

### 2.2 Every way a start fails today

Read from `MacRecorderModel.performStart()` (the only place that sets
`startErrorText` to non-nil), `MacAudioInput.startError(for:)`,
`MacRecorder.start` and `MicrophoneChoice`. Every failure is a
`MacRecordingStartError`, so the texts exist already (`MacRecorderText.swift`):

| Brief's words | Where | Error |
|---|---|---|
| microphone permission refused | `MicrophoneGate` after `requestMicrophone`, or already denied | `.microphoneDenied` |
| microphone permission not answered | `AVCaptureDevice.requestAccess` waits for the answer; nothing fails, the start waits | none (see 5.5) |
| no microphone | `MicrophoneChoice` resolve | `.noMicrophone` |
| chosen microphone not connected | `MicrophoneChoice` resolve | `.microphoneNotConnected(name:)` |
| the folder unavailable | `layout.recordingRefusal(for:)`, a chosen context folder cannot be reached | `.contextFolderUnavailable(context)` |
| the recording folder in staging cannot be made | `MacRecorder.start` | `.couldNotCreateFolder` |
| system audio permission refused or not answered (the prompt blocks about 60 s, `AudioCapture.start`) | `MacAudioInput.startError` | `.systemAudioDenied` |
| a capture error | `MacAudioInput.startError` | `.couldNotStartCapture(status:)` |
| model and recorder disagree | `MacRecorder.start` | `.alreadyRecording` |

A meetings folder that is unavailable is not a start failure: the recording
is made in staging and waits (4.3, Delivery). `noticeText` is about stops and
delivery, never about a start; it is not part of this step.

### 2.3 Notifications today

`MacNotifications` posts only when `authorizationStatus` is `.authorized` or
`.provisional`, and `askOnce()` is called only from
`MacTranscriptionModel.recordingSaved()` ("A recording was saved: ask once
about notifications"). So before the first saved recording no notification
can be shown, which is exactly when permission failures happen. This is why
the plan uses an alert and not a notification.

### 2.4 Checked in the sandbox

`swift --version`: 6.0.3. The EarshotCore part is a pure function over
existing types and needs no probe beyond `make check`. SwiftUI, AppKit and
the alert cannot be compiled here; CI's macOS job is their first compiler.

## 3. Files

- `apps/EarshotCore/Sources/EarshotCore/MacRecordStart.swift` (new):
  `MacRecordStart` and `MacStartFailureAlert`.
- `apps/EarshotCore/Tests/EarshotCoreTests/MacRecordStartTests.swift` (new).
- `apps/macOS/App/Recorder/MacRecorderModel.swift`: `recordTapped()`, the
  `onStartFailed` hook, one private `fail(_:)` used by every failure path,
  `startTask` becomes `private(set)`.
- `apps/macOS/App/Recorder/RecorderMenuView.swift`: the Record button calls
  `recordTapped()` and closes the window when it returns true.
- `apps/macOS/App/Recorder/StartFailureAlertPresenter.swift` (new): shows the
  alert, one at a time.
- `apps/macOS/App/Recorder/RecorderDebugSupport.swift`: `StartFailureBox`,
  `MicrophonePermissionBox` (both top level, not nested), the test model's
  wiring, and the testing accessors.
- `apps/macOS/Tests/RecorderWiringTests.swift`: new tests (section 6).
- `apps/macOS/Tests/ContextFolderWiringTests.swift`: one added expectation.
- `apps/DESIGN.md`: the bullet in section 7 below.
- `apps/LIVE-CHECKLIST.md`: a "Step 24aa" section (section 7).

`EarshotMacApp.swift` and `MacAppDelegate.swift` do not change: the scene
declaration stays as it is, and the model's `live` sets its own hook.

## 4. Interfaces

### 4.1 EarshotCore

```swift
/// What the Mac shows for a start that failed (step 24aa).
public struct MacStartFailureAlert: Sendable, Equatable {
    public let title: String
    public let message: String
    public init(title: String, message: String)
}

/// Step 24aa: when the menu window closes on Record, and what a failed start shows.
public enum MacRecordStart {
    /// "Recording did not start"
    public static let failureTitle: String
    /// A Record click, or Return in the form, begins a start and closes the
    /// menu window exactly when Record can start and no start is running.
    public static func closesMenuWindow(canStart: Bool, startInProgress: Bool) -> Bool
    /// Every failure is shown. The message is the failure's own text, the one
    /// the menu window shows in red.
    public static func failureAlert(for error: MacRecordingStartError) -> MacStartFailureAlert
}
```

`closesMenuWindow` is `canStart && !startInProgress`. `failureAlert` is
`MacStartFailureAlert(title: failureTitle, message: error.message)` for every
case, `.alreadyRecording` included ("never silent").

### 4.2 MacRecorderModel

```swift
@ObservationIgnored private(set) var startTask: Task<Void, Never>?   // was private
/// Called on the main actor after a start failed, once per failure, after
/// startErrorText is set and activity is idle. Set by live() and forTesting().
@ObservationIgnored var onStartFailed: (@MainActor (MacStartFailureAlert) -> Void)?

/// The Record button and Return in the form. Begins a start when
/// MacRecordStart.closesMenuWindow says so and returns true; the menu window
/// closes only then. Returns false and does nothing otherwise.
@discardableResult func recordTapped() -> Bool

/// Unchanged meaning: begins a start as recordTapped() does, and returns after
/// it has started or failed. Returns at once when recordTapped() returns false.
func startTapped() async
```

`recordTapped()` holds today's body of `startTapped()` up to `startTask =
task` (guard replaced by the decider; the task is created and stored
synchronously). `startTapped()` becomes:

```swift
func startTapped() async {
    guard recordTapped(), let task = startTask else { return }
    await task.value
}
```

`performStart()` routes each failure through one private function:

```swift
private func fail(_ error: MacRecordingStartError) {
    startErrorText = error.message
    activity = .idle
    onStartFailed?(MacRecordStart.failureAlert(for: error))
}
```

used at the microphone gate (`fail(.microphoneDenied)` then `return`), the
context folder refusal (keep the existing log line, then `fail(refusal)`),
and the `.failure` case of the start outcome. `activity = .idle` is a no-op in
the first two (it is still idle there), so behaviour is unchanged.

In `live(app:)`, after `relay.set(model)`:
`model.onStartFailed = { StartFailureAlertPresenter.show($0) }`.

### 4.3 StartFailureAlertPresenter (app layer)

```swift
import AppKit
import EarshotCore

/// Shows a failed start as an app-modal alert (step 24aa). One at a time.
@MainActor
enum StartFailureAlertPresenter {
    private static var isShowing = false

    static func show(_ failure: MacStartFailureAlert) {
        guard !isShowing else { return }
        isShowing = true
        Task { @MainActor in
            NSApp.activate()
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = failure.title
            alert.informativeText = failure.message
            _ = alert.runModal()   // no buttons added: the system's OK
            isShowing = false
        }
    }
}
```

The alert runs in its own task so `startTapped()` and `performStart()` return
first. No button title is written, so the only new visible text is
`MacRecordStart.failureTitle`, in EarshotCore.

### 4.4 RecorderMenuView

```swift
@Environment(\.dismiss) private var dismiss

Button("Record") {
    if recorder.recordTapped() { closeMenuWindow() }
}
.keyboardShortcut(.defaultAction)
.disabled(!recorder.canStart)

/// Closes the menu-bar window (step 24aa). The fallbacks of the plan's 2.1
/// replace only this body.
private func closeMenuWindow() { dismiss() }
```

`recordTapped()` is called first, so the start task exists before the view
closes. `closeMenuWindow()` has exactly one caller. Return in the Title field
fires the default-action button, so it takes the same path; no `onSubmit` is
added.

### 4.5 Debug support (`RecorderDebugSupport.swift`, `#if DEBUG`)

```swift
/// The failed starts a test model recorded instead of showing an alert.
@MainActor final class StartFailureBox {
    private(set) var titles: [String] = []
    private(set) var messages: [String] = []
    func add(_ failure: MacStartFailureAlert)
}

/// The microphone permission of a test model: granted until denied.
@MainActor final class MicrophonePermissionBox {
    var denied = false
}
```

Both are top-level types (not nested in a test suite, so their isolation is
their own). `MacRecorderModel` gains `@ObservationIgnored var
startFailureBox: StartFailureBox?` and `@ObservationIgnored var
microphonePermissionBox: MicrophonePermissionBox?` beside the other test
seams. In `forTesting`: create both boxes, pass `microphonePermission: {
permissionBox.denied ? .denied : .granted }` instead of `{ .granted }`, set
`model.onStartFailed = { failureBox.add($0) }`, and store both boxes.
Accessors:

```swift
var startFailureTitlesForTesting: [String]     // startFailureBox?.titles ?? []
var startFailureMessagesForTesting: [String]   // startFailureBox?.messages ?? []
func denyMicrophoneForTesting()                // microphonePermissionBox?.denied = true
func settleStartForTesting() async             // await startTask?.value
```

The app tests cannot name EarshotCore types, so the accessors return strings.

## 5. Behaviour and edge cases

1. **Which clicks close.** Only a Record click (or Return) that begins a
   start. A disabled Record (launch recovery running, or not idle) does
   nothing and the window stays. A click while a start is already running
   (the window was reopened during the microphone prompt, where activity is
   still idle and Record is enabled) begins nothing and leaves the window
   open, as `startTapped()`'s guard does today.
2. **Nothing else closes it.** Stop, the end-of-call Stop and Keep
   Recording, "Switch to", the Title field, the mode and Save to pickers,
   "Choose Meetings Folder…", "Open SoundMargin", Settings and Quit keep
   today's code. Whatever macOS does to the window when another window comes
   forward is unchanged.
3. **Order on the click.** `recordTapped()` first (it stores the task
   synchronously), then `closeMenuWindow()`. The start does not depend on the
   view: the task belongs to the model, so closing the window cannot cancel
   it.
4. **Reopening during a start or a recording.** The view switches on
   `activity` and calls `menuOpened()` on appear, as now: "Starting. macOS
   may ask for permission; answer within a minute." while starting, the
   recording state while recording. The "Starting" line stays.
5. **Permission prompts.** The microphone prompt (`requestAccess`) and the
   system audio prompt (raised inside `AudioCapture.start`, off the main
   actor) belong to macOS, not to the menu window, so they appear and are
   answered with the window closed. During the microphone prompt the
   activity is still idle, so the menu-bar item shows the idle waveform until
   the answer; this is today's behaviour, and the prompt itself is on screen.
   An unanswered microphone prompt leaves the start waiting, as today; it is
   not a failure. An unanswered system audio prompt fails after about 60 s
   with `.systemAudioDenied` and shows the alert.
6. **Failure.** In this order: `startErrorText` set, activity idle, the hook
   called once. The presenter shows one alert at a time: a second failure
   while one is open shows no second alert (the window's red text holds the
   latest). The window's red text clears at the next start, as now.
7. **Text.** The alert's message is `error.message` verbatim: no earmark
   text, and a microphone or context name is the only variable part. The
   title is never in it. No new log line; the existing "start refused:
   context folder" stays. No title is logged.
8. **Quit during an alert.** The alert is app-modal; `prepareForQuit` is
   unchanged.

## 6. Tests

### 6.1 Acceptance criteria to tests

| Criterion | Proof |
|---|---|
| Record (or Return) closes the window; how, and the fallback | Decision rule: `MacRecordStartTests.closesWhenRecordCanStart`, `.staysOpenWhenRecordCannotStart`, `.staysOpenWhileAStartRuns`. Model: `RecorderWiringTests.recordClickBeginsAStartOnlyWhenItCan`. The closing itself and Return: device AA1, AA2. Mechanism and fallback: section 2.1. |
| A failed start reaches the user without reopening | `MacRecordStartTests.everyFailureHasAnAlertWithItsOwnMessage`, `.failureTitle`; `RecorderWiringTests.refusedStartShowsItsMessageAndLeavesNothing` (extended), `.deniedMicrophoneShowsTheAlert`, `.startedRecordingShowsNoAlert`; `ContextFolderWiringTests.recordRefusedWhenBusinessFolderIsUnreachable` (extended). Device AA4, AA5, AA6. |
| Prompts appear and can be answered with the window closed | Device AA5, AA6 (cannot be tested off a device). |
| Nothing else closes the window; reopening shows the recording | By reading: `closeMenuWindow()` has one caller, the Record button. Device AA3. |
| Decision in EarshotCore with tests | `MacRecordStartTests`. |
| No new entitlement; no earmark text or title logged | Verification 7.1 greps. |
| DESIGN.md says when the window closes and how a failure shows | Verification 7.1. |
| LIVE-CHECKLIST gains "Step 24aa" | Verification 7.1. |
| `make check` passes | Verification 7.1. |

### 6.2 EarshotCore: `MacRecordStartTests` (no fakes)

- `closesWhenRecordCanStart`: `closesMenuWindow(canStart: true,
  startInProgress: false)` is true.
- `staysOpenWhenRecordCannotStart`: `canStart: false` with either
  `startInProgress` is false.
- `staysOpenWhileAStartRuns`: `canStart: true, startInProgress: true` is false.
- `failureTitle`: `MacRecordStart.failureTitle == "Recording did not
  start"`.
- `everyFailureHasAnAlertWithItsOwnMessage`: for each of `.alreadyRecording`,
  `.microphoneDenied`, `.noMicrophone`, `.microphoneNotConnected(name: "USB
  Camera")`, `.systemAudioDenied`, `.couldNotStartCapture(status: -50)`,
  `.couldNotCreateFolder`, `.contextFolderUnavailable(.business)`: the alert's
  title is `failureTitle` and its message equals `error.message`. Also assert
  one literal: `.microphoneDenied` gives "SoundMargin is not allowed to use
  the microphone. Allow it in System Settings, Privacy and Security,
  Microphone."

### 6.3 Mac app tests (CI's macOS job; fakes in `RecorderDebugSupport.swift`)

In `RecorderWiringTests` (already `@MainActor @Suite(.serialized)`); every
test awaits the model, no sleeps:

- `recordClickBeginsAStartOnlyWhenItCan`: a `forTesting` model before
  `launch()`: `recordTapped()` is false and `activityName == "idle"`. After
  `await model.launch()`: `recordTapped()` is true; called again at once it
  is false (the start task exists); `await model.settleStartForTesting()`;
  `activityName == "recording"`; `recordTapped()` is false;
  `pushForTesting(seconds: 1)`; `await stopTapped()`.
- `refusedStartShowsItsMessageAndLeavesNothing` (existing, extended): after
  the failed start, `startFailureTitlesForTesting == ["Recording did not
  start"]` and `startFailureMessagesForTesting == [<the existing expected
  microphone-not-connected text>]`; after the second, successful start the
  arrays are unchanged (one entry each).
- `deniedMicrophoneShowsTheAlert`: `launch()`, `denyMicrophoneForTesting()`,
  `await startTapped()`: `activityName == "idle"`, `startErrorText` and
  `startFailureMessagesForTesting == [ ... ]` both equal "SoundMargin is not
  allowed to use the microphone. Allow it in System Settings, Privacy and
  Security, Microphone.", nothing staged.
- `startedRecordingShowsNoAlert`: a start that succeeds, then stop:
  `startFailureMessagesForTesting` is empty.

In `ContextFolderWiringTests.recordRefusedWhenBusinessFolderIsUnreachable`:
add `#expect(model.startFailureMessagesForTesting == [<the Business folder
text already asserted there>])`.

Each asserted string is one the code produces from `MacRecordingStartError`
and `failureTitle`; none is invented.

## 7. Verification

### 7.1 In the sandbox

```sh
make check
swift test --package-path apps/EarshotCore --filter MacRecordStartTests
python3 -I apps/ci/app_name.py --check
grep -n "closeMenuWindow\|dismiss" apps/macOS/App/Recorder/RecorderMenuView.swift
grep -rn "NSAlert" apps/macOS/App
grep -n "24aa" apps/DESIGN.md apps/LIVE-CHECKLIST.md
git diff --stat main...HEAD
```

Expected: all pass; `closeMenuWindow()` is defined once and called once, in
the Record button's action, and `dismiss` appears only there; `NSAlert` only
in `StartFailureAlertPresenter.swift`; the DESIGN bullet and the checklist
section exist; the diff touches only the files of section 3 and this plan,
nothing under `apps/iOS`, `.github`, `apps/ci`, the entitlements or
Info.plists. The verifier reads `StartFailureAlertPresenter.swift` for: no
log call, plain `messageText`/`informativeText`, the `isShowing` guard.

### 7.2 CI's macOS job

Compiles the app (the first compiler for `apps/macOS`) and runs the tests of
6.3. It cannot show that the window closes or that the alert appears.

### 7.3 DESIGN.md edit (implementer makes it)

In 4.3, in the "Pinned by step 19 (Mac recording)" list, after the bullet
**End-of-call question (Mac, step 24t)** (it ends "EarshotCore's
`CallEndWatch` decides it."), add:

```markdown
- **Record closes the menu window (Mac, step 24aa).** A click on Record, or
  Return in the menu window's form, closes the menu window when it begins a
  start (Record is enabled and no start is running); a click that begins
  nothing leaves it open. The recording carries on and the menu-bar item
  shows Starting, then the time; clicking the item opens the window on that
  state. Nothing else closes it from code: Stop, the end-of-call question's
  buttons, the Switch to button and the form's other controls leave it as
  before. macOS's permission prompts appear and are answered with the window
  closed. A start that fails (the microphone refused, no microphone or the
  chosen one not connected, the context folder unreachable, system audio
  refused or not answered within about a minute, the recording folder or the
  capture failing) shows an app-modal alert titled "Recording did not start"
  whose text is the failure's own message, the text the menu window shows in
  red when opened next. One alert at a time. It is an alert, not a
  notification, because notification permission is asked only after the
  first saved recording and may be refused, and SwiftUI cannot reopen a
  menu-bar window. EarshotCore's `MacRecordStart` decides both.
```

Section 2 is not touched.

### 7.4 LIVE-CHECKLIST.md (implementer adds at the end)

A section `## Step 24aa: Record closes the menu window`, run with a
TestFlight Mac build made after step 24aa was merged, Console filtered on
the app's subsystem with Info messages, with these items (use `<prefix>` for
the bundle prefix, as items 4 and X-M7 do):

- **AA1. Call.** Click the menu-bar item, title "Close test", Call, click
  Record. → The window closes at once; the menu-bar item shows Starting,
  then a counting time. Click the item. → The window opens on the recording
  state with "Close test". Click Stop. → The window stays open and shows
  Saving, then the idle form. If the window did not close on Record, report
  it: the fallback of the plan's 2.1 is then used.
- **AA2. In person, with Return.** Open the window, type a title, choose In
  person, press Return in the Title field. → The window closes; the
  recording runs; Stop as in AA1.
- **AA3. Nothing else closes it.** During a Call recording, open the window.
  Click the window's empty area and, if shown, Keep Recording or Switch to.
  → The window stays open. Stop. → It stays open. On the idle form, change
  Mode and Save to and type in Title. → It stays open.
- **AA4. Microphone refused.** System Settings > Privacy & Security >
  Microphone: turn SoundMargin off. Record. → The window closes, then an
  alert "Recording did not start" with "SoundMargin is not allowed to use the
  microphone. Allow it in System Settings, Privacy and Security,
  Microphone." Click OK. → The menu-bar item shows the waveform. Open the
  window. → The same text in red. Turn the permission back on.
- **AA5. Microphone not asked yet.** `tccutil reset Microphone
  <prefix>.earshot.mac`. Record. → The window closes and the microphone
  prompt appears; click Don't Allow. → The alert of AA4. Reset again,
  Record, Allow, then answer the system audio prompt if it comes. → The
  recording runs; stop it.
- **AA6. System audio not granted yet.** `tccutil reset AudioCapture
  <prefix>.earshot.mac` (if it refuses the service name, remove SoundMargin
  from Privacy & Security > Screen & System Audio Recording instead, and
  report). Record a Call. → The window closes; the system audio prompt
  appears and can be answered. Don't Allow. → An alert "Recording did not
  start" with "SoundMargin is not allowed to record system audio. Allow it
  in System Settings, Privacy and Security, Screen and System Audio
  Recording, then try again." Reset again, Record a Call and leave the
  prompt unanswered for over a minute. → An alert; report its text. Report
  whether each alert came in front of other apps' windows.
- **AA7. Logs.** Over AA1 to AA6: no title and no earmark text in Console.

### 7.5 Device results that change the code

- AA1 fails (window stays): switch `closeMenuWindow()` to fallback 1, then 2
  (section 2.1). Nothing else changes.
- An alert in AA4 to AA6 appears behind other windows: in the presenter, set
  `alert.window.level = .floating` before `runModal()`.

## 8. Deviations

- **An alert, not a notification or a reopened window.** The brief names
  those two. Reopening is not possible through SwiftUI (2.1), and a
  notification cannot reach a user who has not yet been asked (2.3) or has
  refused. The alert needs no permission and stays until dismissed, which
  fits "never silent" for a meeting that is not being recorded. The window's
  red text is kept, so reopening also shows it.
- **One new visible text**, "Recording did not start", as the alert's title,
  in EarshotCore. The reasons are the existing texts.
- `EarshotMacApp.swift` (named in the brief as "the app's scene") does not
  change; the close happens in the view, which is the documented scope of
  `dismiss`.

## 9. Out of scope

- Showing "Starting" on the menu-bar item during the microphone prompt
  (activity is idle then, as today).
- Disabling Record while a start waits on the microphone prompt.
- Any change to the iPhone app, notifications, or the end-of-call and
  silence notifications.
- Rewording older LIVE-CHECKLIST items (item 23 describes the window during
  a start); the new section supersedes them for this behaviour.

## Orchestrator additions

- Approved by the orchestrator: the deviation in section 8 stands. A failed
  start shows an app-modal alert titled "Recording did not start" with the
  error's existing message, instead of a notification or a reopened window.
- Verifier finding fixed: `runModal()` inside `Task { @MainActor in }` blocked
  the serial main dispatch queue for as long as the alert was up. The presenter
  now schedules the alert with `RunLoop.main.perform(inModes: [.common])` and
  re-enters the main actor with `MainActor.assumeIsolated`; the closure
  captures only the Sendable `MacStartFailureAlert`. The `isShowing` guard is
  still set synchronously in `show(_:)`. Checklist item AA8 added.
