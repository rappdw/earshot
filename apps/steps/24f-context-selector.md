# Step 24f: Context selector

Settled. The operator answered the plan's question on 2026-12-03 (option A,
see "Operator answers" at the end): the Mac keeps its three-way "Save to"
picker (Business, Personal, Meetings folder), and the choice becomes sticky
and locked while recording. The iPhone gets a Business / Personal selector.
No decision is open.

## 1. Outcome

Both apps choose where the next recording goes on the main screen, with
the same rules. On the iPhone a Business / Personal segmented selector sits
in its own row under the title field. On the Mac the menu window's idle form
keeps its "Save to" picker with Business, Personal and Meetings folder. At
launch the choice starts on the settings' default context (a nil default
means the meetings folder itself on the Mac, and Business on the iPhone,
which has no such choice). Until the user picks a value, it follows the
settings' default. After a pick it keeps the choice for the rest of the
process, so Stop clears the title and keeps the choice. While a recording is
in progress it cannot be changed and does not follow the settings. It is not
stored.

- **Mac.** The recording is delivered into `business/`, `personal/` or the
  meetings folder itself, as today. What changes is that the choice no
  longer resets after Stop, and is locked while recording. The recording
  view shows the destination next to the mode.
- **iPhone.** The meeting stays in the one meetings folder. Its
  `meeting.json` gets `"context": "business"` or `"personal"` as the last
  key. The row shows "Business" or "Personal". The shared bundle carries the
  field, because the bundle copies `meeting.json` byte for byte.
- **Readers.** EarshotCore reads the field as optional: it is absent, null
  or unknown on every older meeting, and those behave as today. The CLI
  already tolerates the field, as checked below, so the CLI is unchanged.
- **Mac import.** A bundle whose `meeting.json` names a context presets
  "Save to" to that context. A bundle without one keeps today's preset (the
  settings' default).

All the rules live in EarshotCore: the new generic `RecordingChoice`, the
per-platform starts and choices in `RecordingChoices`, the reworked
`RecorderForm`, `MeetingRecord.context`, `MeetingRecorder.start`, the
library entry and row, and the import preset. The app layer holds a picker,
a few model members and the DEBUG seams.

## 2. Findings

**The code as it is (read on branch `apps-step-24f-context-selector`,
after 24e):**

- `apps/macOS/App/Recorder/RecorderMenuView.swift` `idleForm` has
  `Picker("Save to")` with `RecordingDestination.context(.business)`,
  `.context(.personal)` and `.meetingsFolder`. It is bound to
  `recorder.form.destination` and `form.choose(_:)`.
  `EarshotCore/MacRecorderText.swift` `RecorderForm` has three behaviours:
  `initial(settings:)` starts on the settings' default, `refresh(settings:)`
  makes an unedited destination follow the settings, and
  `reset(settings:)` puts the destination back to the settings' default
  after every recording. `MacRecorderModel.menuOpened()` calls refresh and
  `performStop` calls reset. Four tests pin this in
  `MacRecorderTextTests` (`formStartsFromSettingsContext`,
  `untouchedFormFollowsSettings`, `chosenContextIsKept`,
  `resetClearsTitleAndChoice`). One app test, `RecorderWiringTests.meetingsFolderItselfIsADestination`,
  records into the root. The brief reverses only the reset after Stop, so
  `resetClearsTitleAndChoice` is replaced, the other three Form tests get the
  new `locked:` argument and nothing else, and the wiring test stays
  unchanged (see Deviations 2).
- `MacRecordingRequest.destination: RecordingDestination` drives staging
  (`Recordings/<business|personal|root>/`) and delivery. None of that
  changes; all three destinations stay reachable from the menu.
- iPhone: `RecorderModel.startTapped()` calls `recorder.start(title:)`.
  `MeetingRecorder.start` writes `MeetingRecord.newRecording(...)` and
  keeps the record in memory. `stop()` applies `setTitle`, `setEnded` and
  `setFiles` to that record. `RecordingFinisher` reads the record from
  disk and rewrites it with the same setters. `MeetingRecord` keeps every
  field it does not know, in place (`JSONObject` replaces a key where it
  is and appends a new key at the end). So a `context` key written at start
  survives stop, finish, launch recovery and rename without any change to
  those paths.
- The iPhone model never reads settings. Settings reach the phone's code
  through `PhoneEarmarkAccess.currentSettings()`, which is nonisolated and
  reads `PhonePreferences.shared`. The iPhone's Settings is a sheet in
  `Shared/Sources/RootView.swift` `ReadyView`, so closing it does not
  re-run `PhoneHomeView`'s `.task`.
- `MeetingBundle.export` and `importBundle` copy every file byte for byte,
  and `MeetingBundleContents.record` is the parsed `meeting.json`. So the
  bundle carries the field with no change to the bundle code. The preview
  can read the field from `contents.record`.
- `MacBundleImportModel.previewed` sets
  `destination = MacBundleImporter.defaultDestination(settings).stagingFolderName`.
  That is the one line the preset changes.
- `LibraryEntry.context` is the folder's context (4.6). The Mac sections,
  rows, keys and pending view all depend on it, so the meeting.json field
  goes into a new field, `recordContext`, and does not replace it.
- The display word already exists: `MacLibrarySection.title` gives
  "Business" and "Personal". There is no `MeetingContext.title` yet.

**Probes run in the sandbox (Swift 6.0.3, aarch64 Linux):**

- I built a scratch executable against `apps/EarshotCore` that made a
  `newRecording(...)`, set `r[field: "context"] = .string("personal")`,
  then called `setEnded` and `setFiles` and printed `encoded()`. The output
  ended:
  ```
    "files": {
      "far_remote": "far_remote.flac",
      "near_me": null,
      "monitor_stereo": null
    },
    "context": "personal"
  }
  ```
  So the key goes last, stays last through the setters, and is laid out
  like Python's `json.dump(indent=2)`.
- **CLI tolerance** (checked with `python/meetings.py` as it is). I made two
  meeting folders under a scratch root, one with `"context": "personal"` in
  `meeting.json` and one without, each with a 4096-byte `far_remote.flac`,
  and ran `EARSHOT_ROOTS=<root> python3 python/meetings.py list` and then
  `pending`. Both listed both meetings, with mode and length read from
  `meeting.json`, and exited 0. By reading the code: `meetings.py`,
  `transcribe.py` (`meeting_mode`, `write_outputs`) and `summarize.py` read
  `meeting.json` only through `json.load(...).get(...)`. `bin/earshot` only
  tests whether the file exists, and writes it only at record time.
  Nothing in the CLI rewrites an existing `meeting.json`. **No CLI change
  is needed, and the plan makes none.**
- **The generic choice.** A scratch executable against `apps/EarshotCore`
  declared `RecordingChoice<Value: Sendable & Equatable>: Sendable, Equatable`
  as in 4.1, held a `RecordingChoice<RecordingDestination>` inside a
  `Sendable, Equatable` struct (as `RecorderForm` will), and a
  `RecordingChoice<MeetingContext>`. It compiled in Swift 6 mode with no
  warning and printed: an untouched refresh moved nil-start `.meetingsFolder`
  to `.context(personal)`; after `choose(.meetingsFolder)` a refresh to
  business left `meetingsFolder` with `isChosen` true; a locked `choose`
  returned false and kept `business`.

**Not checkable here.** SwiftUI's segmented `Picker` on iOS 26, the Mac
"Save to" picker's new setter, the sheet's `onDismiss`, and every app-layer
compile. Those calls
(`Picker(...).pickerStyle(.segmented)`, `.disabled(_:)`,
`.sheet(isPresented:onDismiss:content:)`) are long-standing SwiftUI API
that other app files already use (24d uses `ViewThatFits`, and both apps use
segmented pickers). CI's macOS job is the first compile.

**Dead ends to avoid:**

- On the iPhone, do not use `RecordingDestination` as the selector's value.
  Its `.meetingsFolder` case would come back through `refresh` whenever the
  settings' default is nil, and the iPhone picker has no tag for it. A
  SwiftUI `Picker` whose selection matches no tag shows blank (and logs a
  warning). The iPhone's start maps nil to Business for this reason. The
  Mac picker has a tag for every `RecordingDestination`, so the Mac keeps
  `RecordingDestination` as its value.
- Do not write two copies of the sticky and lock rules. Both platforms use
  the one generic `RecordingChoice<Value>`; only the start value and the
  list of choices differ (`RecordingChoices`).
- Do not refresh the selector from settings inside `startTapped`. The
  recording must use the value the user sees.
- Do not rewrite `meeting.json` on import to match the chosen folder. Import
  writes the bundle's bytes unchanged (4.4), and on the Mac the folder
  decides.
- Do not store the selection in preferences. The brief says it starts on
  the settings' default at launch.
- Do not add tests under `tests/` or change `python/`. Tolerance holds
  already, and the brief does not name `tests/`.
- App tests drive the models only, never views. A UIKit or AppKit view
  carries its own gesture recognizers and other framework state, so no
  test may inspect a view hierarchy or assume a clean view.

## 3. Files

**EarshotCore (sandbox-tested)**

| File | Change |
|---|---|
| `Sources/EarshotCore/MeetingContext.swift` | Add `MeetingContext.title` ("Business", "Personal"). |
| `Sources/EarshotCore/RecordingDelivery.swift` | Add `RecordingDestination.title` ("Business", "Personal", "Meetings folder"). |
| `Sources/EarshotCore/RecordingChoice.swift` | **New.** The generic sticky, lockable choice `RecordingChoice<Value>`, and `RecordingChoices` (each platform's start value and list). |
| `Sources/EarshotCore/MeetingRecord.swift` | `contextKey`, the typed read `context`, and `newRecording(..., context:)`. |
| `Sources/EarshotCore/MeetingRecorder.swift` | `start(title:context:)` writes the context into the record. |
| `Sources/EarshotCore/MacRecorderText.swift` | `RecorderForm` holds a `RecordingChoice<RecordingDestination>`. `destination` and `destinationEdited` become computed. `choose(_:locked:)`, `refresh(settings:locked:)` and `recordingEnded()` replace `choose(_:)`, `refresh(settings:)` and `reset(settings:)`. |
| `Sources/EarshotCore/LibraryEntry.swift` | `recordContext`. |
| `Sources/EarshotCore/MeetingLibrary.swift` | Fill `recordContext` from the record. |
| `Sources/EarshotCore/MeetingListRow.swift` | `context` and `contextText`. |
| `Sources/EarshotCore/MacBundleImport.swift` | `MacBundlePreview.context`, and `defaultDestination(_:bundleContext:)`. |
| `Tests/EarshotCoreTests/RecordingChoiceTests.swift` | **New.** |
| `Tests/EarshotCoreTests/MeetingRecordContextTests.swift` | **New.** |
| `Tests/EarshotCoreTests/MeetingRecorderContextTests.swift` | **New.** Uses the existing `RecorderHarness` and `FakeRecordingInput`. |
| `Tests/EarshotCoreTests/MeetingListRowContextTests.swift` | **New.** |
| `Tests/EarshotCoreTests/MeetingBundleContextTests.swift` | **New.** Bundle carry, preview and preset. |
| `Tests/EarshotCoreTests/MacRecorderTextTests.swift` | In the "Form" tests: add `locked: false` to the `choose` and `refresh` calls of `untouchedFormFollowsSettings` and `chosenContextIsKept`; replace `resetClearsTitleAndChoice` with `recordingEndedClearsTitleKeepsChoice`; add `lockedFormKeepsDestination`, `meetingsFolderChoiceSurvivesRecording` and `destinationTitles` (Deviations 2). `formStartsFromSettingsContext` and every other test stay as they are. |

**Shared (app layer)**

| File | Change |
|---|---|
| `Shared/Sources/AppModel.swift` | `onSettingsSheetClosed` hook and `settingsSheetClosed()`. |
| `Shared/Sources/RootView.swift` | iOS `ReadyView` sheet gets `onDismiss: { app.settingsSheetClosed() }`. |
| `Shared/Tests/AppModelTests.swift` | Add `settingsSheetClosedCallsHook`. |

**iPhone**

| File | Change |
|---|---|
| `iOS/App/Recording/ContextChoiceItem.swift` | **New.** `struct ContextChoiceItem` (Foundation-typed) and its list, from `RecordingChoices.phone`. iPhone only: the Mac picker binds `RecordingDestination` directly. |
| `iOS/App/Recording/RecorderModel.swift` | Settings source, `contextChoice`, `contextName`, `canChooseContext`, `contextChoices`, `chooseContext(named:)`, `refreshContext()`. Start passes the context. `RecordingRow.contextText`. |
| `iOS/App/Recording/PhoneHomeView.swift` | The selector row under the title. The context on each row. `refreshContext()` in `.task`. |
| `iOS/App/Recording/RecordingDebugSupport.swift` | `DefaultContextBox`, a `defaultContext:` parameter on both `forTesting` factories, and `setDefaultContextForTesting(_:)`. |
| `iOS/App/EarshotiOSApp.swift` | `app.onSettingsSheetClosed = { [weak recorder] in recorder?.refreshContext() }`. |
| `iOS/Tests/ContextSelectorTests.swift` | **New.** |

**Mac**

| File | Change |
|---|---|
| `macOS/App/Recorder/MacRecorderModel.swift` | `canChooseDestination` and `chooseDestination(_:)`. `menuOpened` refreshes with the lock. `performStop` calls `form.recordingEnded()` instead of `form.reset(settings:)`. DEBUG `testPreferences`. |
| `macOS/App/Recorder/RecorderMenuView.swift` | The "Save to" picker keeps its three tags; its setter becomes `recorder.chooseDestination($0)`. The recording view's caption shows mode and destination ("Call, Business"). |
| `macOS/App/Recorder/RecorderDebugSupport.swift` | `forTesting` keeps the preference store in `testPreferences`. `setFormForTesting(mode:title:context:)` keeps its signature (`context: String?`, nil = the meetings folder itself) and goes through `chooseDestination(_:)`. Add `chooseDestinationForTesting(_:) -> Bool`, `setDefaultContextForTesting(_:)` and `destinationNameForTesting`. |
| `macOS/App/Import/MacBundleImportModel.swift` | `static func preset(for:settings:) -> String`, used by `previewed`. |
| `macOS/App/Import/ImportDebugSupport.swift` | **New**, `#if DEBUG`. `writeBundleForTesting` and `presetForTesting`. |
| `macOS/Tests/RecorderContextTests.swift` | **New.** |
| `macOS/Tests/ImportPresetTests.swift` | **New.** |
| `macOS/Tests/RecorderWiringTests.swift` | Unchanged. `meetingsFolderItselfIsADestination` still holds as written. |

**Docs**

| File | Change |
|---|---|
| `apps/DESIGN.md` | **Already edited by the planner** (Deviations 1): 4.2 `meeting.json`'s `context`, 4.3 iPhone `meeting.json` and the new "Context selector" bullet, 4.4 the import preset, 4.5 the default context, 4.6 `recordContext`, and 4.9 the row's context. The implementer changes these only if the built behaviour differs, and says so. |
| `apps/LIVE-CHECKLIST.md` | A "Step 24f" section, and edits to the existing items listed in section 5.8. |
| `apps/PLAN.md` | Status of 24f to `done` (the orchestrator does this, not the implementer). |

Nothing under `bin/`, `python/`, `tests/`, `etc/`, `install.sh` or
`.github/` changes.

## 4. Interfaces

### 4.1 EarshotCore

```swift
// MeetingContext.swift
extension MeetingContext {
    /// "Business" or "Personal".
    public var title: String { get }
}

// RecordingDelivery.swift
extension RecordingDestination {
    /// "Business", "Personal" or "Meetings folder".
    public var title: String { get }
}
```

```swift
// RecordingChoice.swift
/// Where the next recording goes, as the record panel shows it (step 24f,
/// DESIGN 4.3). Sticky: a pick holds until relaunch. Locked while recording.
public struct RecordingChoice<Value: Sendable & Equatable>: Sendable, Equatable {
    public private(set) var value: Value
    /// The user picked a value in this process (even the one already shown).
    public private(set) var isChosen: Bool

    /// value = start, isChosen = false.
    public init(start: Value)

    /// Locked: returns false and changes nothing. Otherwise sets value,
    /// isChosen = true, returns true.
    @discardableResult
    public mutating func choose(_ value: Value, locked: Bool) -> Bool

    /// Locked or isChosen: nothing. Otherwise value = start.
    public mutating func refresh(start: Value, locked: Bool)
}

/// Each platform's start value and list of choices.
public enum RecordingChoices {
    /// iPhone, in display order: [.business, .personal].
    public static let phone: [MeetingContext]
    /// settings.defaultContext, or .business when it is nil (the iPhone has
    /// no meetings-folder choice).
    public static func phoneStart(_ settings: EarshotSettings) -> MeetingContext

    /// Mac, in display order: RecordingDestination.allCases
    /// (business, personal, meetings folder).
    public static let mac: [RecordingDestination]
    /// RecordingDestination(settings.defaultContext): nil is .meetingsFolder, as today.
    public static func macStart(_ settings: EarshotSettings) -> RecordingDestination
}
```

```swift
// MeetingRecord.swift
extension MeetingRecord {
    /// "context"
    public static let contextKey: String
    /// .business or .personal when meeting.json's "context" is exactly the
    /// string "business" or "personal"; nil when it is missing, null, another
    /// string (any case), or not a string.
    public var context: MeetingContext? { get }
}

// newRecording gains a last parameter, defaulted, so every existing call compiles:
public static func newRecording(title: String?, mode: MeetingMode, profile: String,
                                farDevice: String, nearDevice: String?,
                                sampleRate: Int, farChannels: Int, nearChannels: Int?,
                                startedAt: Date, endedAt: Date?, durationSeconds: Int?,
                                stopReason: String?, files: Files,
                                timeZone: TimeZone,
                                context: MeetingContext? = nil) -> MeetingRecord
// nil: exactly today's object (no "context" key).
// non-nil: "context": .string(context.rawValue) appended after "files".
```

```swift
// MeetingRecorder.swift
/// Throws RecordingStartError. Returns the new folder. `context` goes into
/// meeting.json (nil writes no key, as before).
public func start(title: String, context: MeetingContext? = nil) throws -> MeetingFolder
```

```swift
// MacRecorderText.swift
/// The menu's fields (step 24f): the destination is a sticky
/// RecordingChoice and survives a recording; only the title is cleared.
public struct RecorderForm: Sendable, Equatable {
    public var title: String
    public var mode: CaptureMode
    public private(set) var destinationChoice: RecordingChoice<RecordingDestination>

    /// destinationChoice.value: business, personal or the meetings folder itself.
    public var destination: RecordingDestination { get }
    /// destinationChoice.isChosen (kept so the existing tests read it).
    public var destinationEdited: Bool { get }

    /// title "", mode .call, destination RecordingChoices.macStart(settings), not chosen.
    public static func initial(settings: EarshotSettings) -> RecorderForm
    @discardableResult
    public mutating func choose(_ destination: RecordingDestination, locked: Bool) -> Bool
    /// destinationChoice.refresh(start: RecordingChoices.macStart(settings), locked:)
    public mutating func refresh(settings: EarshotSettings, locked: Bool)
    /// After a recording: title "", mode and destination (and whether it was chosen) kept.
    public mutating func recordingEnded()
}
```

Remove `RecorderForm.choose(_:)` without `locked:`, `refresh(settings:)`
without `locked:` and `reset(settings:)`. Their only callers are the Mac
model, the menu view, its DEBUG support and the Form tests. `locked:` has no
default, so every caller states it.

```swift
// LibraryEntry.swift: one new stored property and a defaulted init parameter, last.
/// meeting.json's "context" (MeetingRecord.context); nil without a readable record.
public let recordContext: MeetingContext?
public init(..., hasTranscriptionJob: Bool, hasSummaryJob: Bool,
            recordContext: MeetingContext? = nil)
```

`MeetingLibrary.inspect` passes `recordContext: record?.context`.

```swift
// MeetingListRow.swift
/// The folder's context, else meeting.json's (entry.context ?? entry.recordContext).
public let context: MeetingContext?
/// context?.title ?? "".
public var contextText: String { get }
// init gains `context: MeetingContext? = nil` as its last parameter.
```

```swift
// MacBundleImport.swift
// MacBundlePreview gains, last, with a defaulted init parameter:
/// The bundle's meeting.json "context" (MeetingRecord.context).
public let context: MeetingContext?

/// The destination the sheet starts on: the bundle's context when it names
/// one, else RecordingDestination(settings.defaultContext) (as before).
public static func defaultDestination(_ settings: EarshotSettings,
                                      bundleContext: MeetingContext? = nil) -> RecordingDestination
```

`MacBundleImporter.preview` sets `context: contents.record.context`.

### 4.2 Shared

```swift
// AppModel
/// iPhone: called when the Settings sheet closes (the record panel's
/// selector reads the default context again).
@ObservationIgnored var onSettingsSheetClosed: (@MainActor () -> Void)?
func settingsSheetClosed() { onSettingsSheetClosed?() }
```

### 4.3 iPhone `RecorderModel`

```swift
// iOS/App/Recording/ContextChoiceItem.swift
/// One segment of the context selector, as Foundation values.
struct ContextChoiceItem: Identifiable, Equatable {
    /// MeetingContext raw value: "business" or "personal".
    let id: String
    /// "Business" or "Personal".
    let title: String

    /// RecordingChoices.phone, in order.
    static let all: [ContextChoiceItem]
}
```

```swift
struct RecordingRow { ...; /// "Business", "Personal" or "".
                      let contextText: String }

// new stored state
private var contextChoice: RecordingChoice<MeetingContext>   // observed
@ObservationIgnored private let settings: @Sendable () -> EarshotSettings

/// "business" or "personal".
var contextName: String { contextChoice.value.rawValue }
/// The selector can be used: the recorder is idle.
var canChooseContext: Bool { phaseName == RecordingPhaseName.idle.rawValue }
var contextChoices: [ContextChoiceItem] { ContextChoiceItem.all }
/// Ignored for an unknown name, or while a recording is in progress.
func chooseContext(named name: String)
/// An untouched selector follows the settings; nothing while recording.
func refreshContext()   // contextChoice.refresh(start: RecordingChoices.phoneStart(settings()), locked: !canChooseContext)

init(root:recorder:encoder:access:freeSpace:timeZone:logger:settings:)
static func make(root:input:encoder:access:freeSpace:logger:timeZone:settings:)
```

`live()` passes `settings: { PhoneEarmarkAccess.currentSettings() }`.
`init` sets
`contextChoice = RecordingChoice(start: RecordingChoices.phoneStart(settings()))`.
`startTapped` calls
`recorder.start(title: titleText, context: contextChoice.value)`.
`refreshList` passes `contextText: row.contextText`.

DEBUG (`RecordingDebugSupport.swift`):

```swift
/// The test model's stored default context ("business", "personal" or nil).
final class DefaultContextBox: @unchecked Sendable {   // NSLock-guarded String?
    init(_ name: String?)
    var name: String? { get set }
}
extension RecorderModel {
    // Both existing factories gain a last parameter `defaultContext: String? = "business"`
    // and pass settings: { EarshotSettings(defaultContext: box.name.flatMap(MeetingContext.init(rawValue:))) }.
    static func forTesting(root: URL, freeBytes: Int64?, permission: String,
                           defaultContext: String? = "business") -> RecorderModel
    static func forTesting(root: URL, gate: EncodeGate,
                           defaultContext: String? = "business") -> RecorderModel
    /// Changes what the model's settings source returns; call refreshContext() to apply.
    func setDefaultContextForTesting(_ name: String?)
}
```

The model keeps the box in `#if DEBUG @ObservationIgnored var
defaultContextBox: DefaultContextBox?`, the same way the Mac keeps
`meetingsRootBox`.

### 4.4 Mac `MacRecorderModel`

```swift
/// The menu's "Save to" can be used: no recording is starting, running or saving.
var canChooseDestination: Bool { activity == .idle }
/// form.choose(destination, locked: !canChooseDestination); ignored while not idle.
@discardableResult
func chooseDestination(_ destination: RecordingDestination) -> Bool
```

`menuOpened()` calls
`form.refresh(settings: settings(), locked: !canChooseDestination)`.
`performStop` calls `form.recordingEnded()` where it called
`form.reset(settings:)`. The app layer may name `RecordingDestination`
(only app tests may not), so the view binds it directly, as today.

DEBUG: `#if DEBUG @ObservationIgnored var testPreferences:
MemoryPreferenceStore?`, set by `forTesting`. Seams:

```swift
/// Writes EarshotSettings(defaultContext:) into the test preferences; call menuOpened() to apply.
func setDefaultContextForTesting(_ name: String?)
/// "business", "personal" or "root" (RecordingDestination.stagingFolderName of the form).
var destinationNameForTesting: String { get }
/// chooseDestination(RecordingDestination(stagingFolderName: name)); false for an unknown name or when locked.
@discardableResult
func chooseDestinationForTesting(_ name: String) -> Bool
// unchanged signature (context nil = the meetings folder itself); now goes through chooseDestination(_:)
func setFormForTesting(mode: String, title: String, context: String?)
```

### 4.5 Mac import

```swift
// MacBundleImportModel
/// "business", "personal" or "root": the bundle's context, else the settings' default.
static func preset(for preview: MacBundlePreview, settings: EarshotSettings) -> String {
    MacBundleImporter.defaultDestination(settings, bundleContext: preview.context).stagingFolderName
}
// previewed(...): destination = Self.preset(for: preview, settings: settings)
```

```swift
// ImportDebugSupport.swift (#if DEBUG)
extension MacBundleImportModel {
    /// MeetingBundle.export of the folder at `meetingFolder`, without audio, to `destination`.
    static func writeBundleForTesting(meetingFolder: URL, to destination: URL) throws
    /// preview(bundle) with MacBundleImporter(root: meetingsRoot, timeZone: .current), then
    /// preset(for:settings:) with EarshotSettings(defaultContext: defaultContext's context);
    /// nil when the preview fails.
    static func presetForTesting(bundle: URL, meetingsRoot: URL, defaultContext: String?) -> String?
}
```

### 4.6 File format

`meeting.json`, iPhone only: `"context": "business" | "personal"`, the last
key, after `files`. The layout is unchanged (`pythonDump` with indent 2, and
a trailing newline). No new preference key. No change to the bundle format.

## 5. Behaviour and edge cases

1. **Start.** Each model builds its choice from the settings when it is
   created (the iPhone in `RecorderModel.init` with
   `RecordingChoices.phoneStart`, the Mac in `MacRecorderModel.init` through
   `RecorderForm.initial`, which uses `RecordingChoices.macStart`). A nil
   default starts the iPhone on Business and the Mac on Meetings folder (as
   today).
2. **Following the settings.** While `isChosen` is false and no recording
   is in progress, `refresh` moves the choice to the current default.
   Triggers: on the iPhone, `PhoneHomeView`'s `.task` (every time the list
   appears) and the Settings sheet's `onDismiss`. On the Mac, `menuOpened()`
   (as today). Once the user picks, settings changes no longer move it,
   until the app is relaunched. Picking the value already shown also counts
   as a pick. A SwiftUI picker usually calls its setter only on a change, so
   this matters only to tests.
3. **Stop keeps it.** Nothing in the stop path touches the choice. On the
   iPhone, `stopTapped` empties only `titleText`, as today. On the Mac,
   `recordingEnded()` empties only the title; the mode stays as today, and
   the destination and its `isChosen` stay. `recordingEnded()` does not read
   the settings: an untouched choice catches up at the next `menuOpened()`.
   This is the one behaviour change on the Mac besides the lock: today
   `reset(settings:)` put the destination back to the settings' default.
4. **The lock.**
   - iPhone: locked while `phaseName != "idle"` (recording, paused,
     interrupted). The picker is `.disabled(!model.canChooseContext)` and
     still shows the value in use. `chooseContext` and `refreshContext`
     re-check the lock, because the view's disabled state is not the guard.
     While a stopped recording is finishing, the phase is already idle, so
     the selector can be changed. That is harmless, because the finished
     recording's context was written at start.
   - Mac: locked while `activity != .idle` (starting, recording, saving). The
     idle form is not shown then anyway. `chooseDestination` and the
     `menuOpened` refresh re-check the lock. `setFormForTesting` goes
     through `chooseDestination`, so it too is ignored while recording (no
     existing caller uses it then).
5. **What a recording uses.** The iPhone reads `contextChoice.value` once,
   in `startTapped`, after the microphone gate and just before
   `recorder.start`. The Mac reads `form.destination` once, in
   `performStart`, when it builds `MacRecordingRequest`, as today. Neither
   refreshes from settings at start (Findings, dead ends).
6. **iPhone meeting.json.** `MeetingRecorder.start(title:context:)` passes
   `context` to `newRecording`. The key goes last and is kept by `stop()`,
   by `RecordingFinisher.finish` and `.recover`, and by rename
   (`MeetingEdits`). None of those paths change. If `start` fails, the
   folder is removed as today. The context is never edited after start,
   so no setter is needed.
7. **Reading the field.** Only the exact strings `"business"` and
   `"personal"` count. `"Business"`, `"moon"`, `""`, `null`, a number and
   a missing key all read as nil, and nil behaves as today: no row text, the
   import preset from settings. A `meeting.json` that cannot be read gives
   nil, as its other fields do.
8. **Rows.** iPhone: `contextText` is shown in the footnote `HStack` after
   the duration, as `Text(verbatim:)`, only when it is not empty. The folder's
   context wins over the field. The iPhone never makes context folders, but
   the scan would see them. The Mac library rows, sections and pending rows
   are unchanged: the folder decides there.
9. **Mac menu.** In the idle form, the "Save to" picker keeps its label,
   style, place and three tags (`.context(.business)`, `.context(.personal)`,
   `.meetingsFolder`, in `RecordingChoices.mac` order). The tag texts may come
   from `RecordingDestination.title`. Its binding becomes
   `Binding(get: { recorder.form.destination }, set: { recorder.chooseDestination($0) })`.
   In the recording view, the caption line becomes
   `(mode == .call ? "Call" : "In person") + ", " + recorder.form.destination.title`,
   for example "Call, Business" or "In person, Meetings folder". Use no
   em-dash.
10. **iPhone panel.** In the first `Section`, directly after the title
    `TextField` and before `panelRow`, add a segmented `Picker("Context", ...)`
    over `model.contextChoices` (`Text(item.title).tag(item.id)`), bound with
    `get: { model.contextName }, set: { model.chooseContext(named: $0) }`,
    `.labelsHidden()` and `.disabled(!model.canChooseContext)`, in its own
    list row (the brief's "next to the title"). Two short words in a
    segmented control fit at every Dynamic Type size that the 24d controls
    handle, so it needs no `ViewThatFits`. VoiceOver reads the segment
    titles.
11. **Mac import preset.** `defaultDestination(settings, bundleContext:)`
    returns `.context(bundleContext)` whatever the settings' default is, and
    otherwise today's value. The user can still pick any of the three. A
    meeting saved somewhere other than its field's context keeps the field
    unchanged on disk. The import sheet's picker is separate from the
    recorder's choice: importing does not change the recorder's choice, and
    the recorder's choice does not preset the import.
12. **Mac staging `root`.** `RecordingDestination.meetingsFolder`, the
    `root` staging folder, recovery and delivery all stay, and the form
    still produces `.meetingsFolder` when the user chooses Meetings folder
    or the default is nil.
13. **Settings screen.** Unchanged on both apps. "Meetings folder itself"
    stays an option. On the iPhone it starts the selector on Business.
14. **Privacy.** No new log line carries a context, title or path. If a log
    line is added, it uses `AppLogger` with fixed text or the
    `MeetingContext` raw value. `MeetingContext` is a String-backed
    `CaseIterable`, so `LogMessage` accepts it, but none is required.
    Nothing new leaves the device: the field travels only inside the bundle
    the user shares.

### 5.8 LIVE-CHECKLIST

Add a section `## Step 24f: Context selector` after "Step 24e", with this
lead: "Run with TestFlight builds made after step 24f was merged, before or
at the start of the G4 and G5 sittings." Add these items:

iPhone
- **F1.** Settings > Default context Business, Save, Done. → The panel
  shows the title field, then Business / Personal with Business selected,
  then 0:00 and Record.
- **F2.** Choose Personal, title "Context test", record 10 s, Stop. → The
  title field is empty, Personal is still selected, and the row reads
  "Personal" next to its date and length. Record 10 s untitled, Stop. →
  that row also reads "Personal".
- **F3.** Record, then try to tap Business while recording and while
  paused. → The selector is greyed and stays on Personal. Stop.
- **F4.** Settings > Default context Personal, Save, Done (the selector
  was chosen, so it stays). Swipe earshot away and reopen. → Personal is
  selected (from Settings). Set Default context back to Business, Done. →
  the selector moves to Business (nothing was chosen since launch).
- **F5.** A meeting recorded before this build. → Its row shows no
  context; it opens, plays and shares as before.

Mac
- **F6.** Settings > Default context Business. Open the menu. → Call / In
  person, then Save to Business; the Save to menu offers Business, Personal
  and Meetings folder.
- **F7.** iPhone: share "Context test" (Personal), Send to earshot on a Mac,
  AirDrop. → The Import sheet presets Save to Personal. Import. → It lands
  in `personal/`, and its `meeting.json` ends with `"context": "personal"`.
  Share an iPhone meeting recorded before this build. → The preset is
  Business (the default).
- **F8.** Choose Save to Personal, In person, title "Mac context", record
  10 s. While recording, the menu reads "In person, Personal" and shows no
  Save to. Stop. → `personal/<date>_mac-context/`; the idle form shows an
  empty title, In person and Save to Personal. Record again without
  choosing. → also `personal/`.
- **F9.** Choose Save to Meetings folder, title "Root test", record 10 s,
  Stop. → `~/Notes/meetings/<date>_root-test/` (directly in the meetings
  folder; the library lists it under Other); the idle form still shows
  Save to Meetings folder. Choose Save to Business.
- **F10.** Settings > Default context Meetings folder itself, then quit and
  reopen earshot. Open the menu. → Save to Meetings folder. Set Default
  context back to Business, then open the menu again. → Save to Business
  (nothing was chosen since launch).
- **F11.** In a terminal: `EARSHOT_ROOTS=~/Notes/meetings/personal earshot
  list` (or `earshot pending`). → "Mac context" and the imported "Context
  test" are listed, with no error.

Existing items to bring in line (keep their numbers; change only what is
stated):

- iPhone **10**: "a title field, 0:00, one Record button" becomes "a title
  field, a Business / Personal selector with Business selected, 0:00, one
  Record button".
- Step 24d section, first item: "The panel shows the title field, 0:00 and
  one red Record button" becomes "...the title field, the Business /
  Personal selector, 0:00 and one red Record button".
- Mac section D: the "Starts with" line and items **22** and **23** stay
  as they are (Save to Business is still right). Item **24** adds "Save to
  stays on Personal for the next recording". Item **25** becomes "Choose
  Call (it was In person) and Save to Business (it was Personal)", so that
  items 27 and 28 still find their folders in `business/`.
- Mac **30** and **52**: "Save to Business" becomes "Save to Business (the
  context the iPhone recorded it under; record these with Business chosen
  on the iPhone)".
- Read the rest of both sections for any other item that records twice on
  the Mac and expects Save to to have gone back to the default after Stop,
  and say the choice now stays. Say in the PR which items changed.

## 6. Tests

All EarshotCore tests use Swift Testing and the existing harnesses: real
files in a temporary folder, `RecorderHarness` with `FakeRecordingInput` and
`FakeClock`, and `BundleFixtures` and `LibraryFixtures` where they fit. No
sockets, no sleeps. No new fakes are needed in EarshotCore. The app fakes
are `DefaultContextBox` (iPhone, `RecordingDebugSupport.swift`) and the
existing `MemoryPreferenceStore` (Mac). Both are `#if DEBUG`. App tests
name only Foundation types and the app's own DEBUG seams, and never import
EarshotCore.

| Criterion (brief, or *added*) | Tests |
|---|---|
| Selector starts on the settings' default at launch | `RecordingChoiceTests.phoneStartsOnSettingsDefault` (business, personal; nil gives business); `.macStartsOnSettingsDefault` (business, personal; nil gives `.meetingsFolder`); `.startsUnchosen`; `MacRecorderTextTests.formStartsFromSettingsContext` (unchanged: nil gives `.meetingsFolder`); iOS `ContextSelectorTests.startsOnSettingsDefault` ("personal" box gives "personal", nil gives "business"); Mac `RecorderContextTests.startsOnSettingsDefault` ("personal" gives `destinationNameForTesting` "personal", nil gives "root") |
| Keeps the last choice after Stop (unlike the title) | `MacRecorderTextTests.recordingEndedClearsTitleKeepsChoice` (replaces `resetClearsTitleAndChoice`: choose personal, `recordingEnded()`: title "", destination personal, `destinationEdited` true, mode kept; a later `refresh(settings: business, locked: false)` leaves personal); `.meetingsFolderChoiceSurvivesRecording` (default business, choose `.meetingsFolder`, `recordingEnded()`: still `.meetingsFolder`); iOS `ContextSelectorTests.choiceKeptAcrossRecordings` (choose Personal, record 1 s, stop: title "", `contextName` "personal"; record again without choosing: both `meeting.json` have "personal"); Mac `RecorderContextTests.choiceKeptAcrossRecordings` (default business, `chooseDestinationForTesting("personal")`, record twice: both delivered under `personal/`, `destinationNameForTesting` "personal", title empty); Mac `RecorderContextTests.meetingsFolderChoiceKeptAcrossRecordings` (default business, choose "root", record twice: both directly in the meetings folder, `business/` empty, name still "root") |
| Cannot be changed while a recording is in progress | `RecordingChoiceTests.lockedChooseChangesNothing` (returns false, value and `isChosen` unchanged), `.lockedRefreshChangesNothing`; `MacRecorderTextTests.lockedFormKeepsDestination`; iOS `ContextSelectorTests.lockedWhileRecording` (start: `canChooseContext` false, `chooseContext(named: "personal")` and a settings change plus `refreshContext()` leave "business"; pause: still locked; stop: `meeting.json` "business", `canChooseContext` true); Mac `RecorderContextTests.lockedWhileRecording` (start; `chooseDestinationForTesting("personal")` returns false; `setDefaultContextForTesting("personal")` plus `menuOpened()` change nothing; stop: delivered under `business/`) |
| *Untouched choice follows the settings; a pick holds* | `RecordingChoiceTests.untouchedFollowsSettings`, `.chosenIsKept`, `.choosingSameValueCountsAsChosen`; `MacRecorderTextTests.untouchedFormFollowsSettings`, `.chosenContextIsKept` (only `locked: false` added); iOS `ContextSelectorTests.untouchedFollowsSettings`; Mac `RecorderContextTests.untouchedFollowsSettingsAtMenuOpen` (default business, set "personal", `menuOpened()`: "personal"; set nil, `menuOpened()`: "root"; record and stop untouched, set "business", `menuOpened()`: "business") |
| Mac: the recording goes to the chosen folder, as the default routes it today | Mac `RecorderContextTests.choiceKeptAcrossRecordings` and `.meetingsFolderChoiceKeptAcrossRecordings` (above); the existing `RecorderWiringTests.callRecordingLandsInContextFolder`, `inPersonRecordingHasFarOnly` and `meetingsFolderItselfIsADestination` (all unchanged) |
| *Mac keeps three choices; the iPhone offers two* | `RecordingChoiceTests.choicesPerPlatform` (`RecordingChoices.phone == [.business, .personal]`; `RecordingChoices.mac == RecordingDestination.allCases`, which is business, personal, meetings folder); iOS `ContextSelectorTests.choicesAreBusinessThenPersonal` (`contextChoices` ids "business", "personal" and titles "Business", "Personal"); the Mac picker's three tags by reading |
| iPhone: context written to `meeting.json` as an optional field | `MeetingRecordContextTests.newRecordingAppendsContextLast` (exact bytes of the tail, as the probe printed); `.newRecordingWithoutContextIsUnchanged` (`newRecording(..., context: nil)` `encoded()` equals the call without the parameter, and has no "context" key); `MeetingRecorderContextTests.startWritesContext` (`start(title:context: .personal)`: the file has "personal" right after start and after `stop()`); iOS `ContextSelectorTests.choiceKeptAcrossRecordings` (the real model's files) |
| Field round trip | `MeetingRecordContextTests.roundTripKeepsContextInPlace` (parse a record with "context" in the middle, `setTitle`, `setEnded`, `setFiles`, encode: the key stays in its position and value); `MeetingRecorderContextTests.finishAndRecoveryKeepContext` (`RecordingFinisher.finish` after stop, and `RecordingFinisher.recover` after an abandoned recording, both keep "personal"); `MeetingRecorderContextTests.renameKeepsContext` (`MeetingEdits.rename` keeps it) |
| Readers tolerate presence and absence (EarshotCore) | `MeetingRecordContextTests.contextReadsOnlyExactValues` ("business", "personal" give values; missing, null, "Business", "moon", "", 5 and `{}` give nil); `MeetingListRowContextTests.oldMeetingHasNoContext` (a folder whose `meeting.json` has no field: `recordContext` nil, `contextText` "", every other row field as before); `MeetingRecorderContextTests.startWithoutContextWritesNoKey` |
| Readers tolerate presence and absence (CLI) | No code change. The verifier runs the command in section 7 (Findings record the same check). `make check`'s `check-cli` stays green. |
| Shown on its row | `MeetingListRowContextTests.rowShowsRecordContext` ("Personal"); `.folderContextWins` (a meeting under `business/` whose field says personal reads "Business"); iOS `ContextSelectorTests.rowShowsContext` (after a recording, `rowForTesting(folderName:)?.contextText == "Personal"`; a folder the test writes with a plain `meeting.json` reads "") |
| Carried in a shared bundle | `MeetingBundleContextTests.bundleCarriesContext` (export a folder whose `meeting.json` has "personal": `inspect` gives `record.context == .personal`; `importBundle` into a root under `business/` writes `meeting.json` byte-identical to the source) |
| Mac import presets the bundle's context; a bundle without one keeps today's preset | `MeetingBundleContextTests.previewCarriesContext` (`MacBundleImporter.preview` gives `.personal`, and nil for a bundle without the field); `.presetPrefersBundleContext` (for each settings default business, personal and nil, `defaultDestination(settings, bundleContext: .personal) == .context(.personal)`, and `bundleContext: nil` gives `RecordingDestination(settings.defaultContext)`); the existing `MacBundleImporterTests.defaultDestinationFollowsSettings` (unchanged, single-argument call); Mac `ImportPresetTests.presetFollowsBundleContext` (write a folder with "personal" and default "business": "personal"; without the field, default nil: "root"; default "personal": "personal") |
| Settings' Default context keeps its meaning (the selector's start) | The "starts" rows above, plus the existing `MacBundleImporterTests.defaultDestinationFollowsSettings` |
| *Settings sheet closing refreshes the iPhone selector* | `Shared/Tests/AppModelTests.settingsSheetClosedCallsHook` (sets the hook, calls `settingsSheetClosed()`, sees one call). The `onDismiss` line and the `EarshotiOSApp` wiring are right by reading. |
| *Titles* | `RecordingChoiceTests.titles` (`MeetingContext.business.title == "Business"`, `.personal` "Personal"); `MacRecorderTextTests.destinationTitles` (`RecordingDestination` titles "Business", "Personal", "Meetings folder") |
| App test code does not import EarshotCore | By reading the new test files: each imports only `Foundation`, `Testing` and `@testable import EarshotiOS` or `EarshotMac`, and names no EarshotCore type. No automated check exists for this, so the verifier reads them. |
| LIVE-CHECKLIST | Section 5.8; the verifier reads it |
| `make check`, `make check-apple`, CI | Section 7 |

In `MacRecorderTextTests`, `formStartsFromSettingsContext` is unchanged.
`untouchedFormFollowsSettings` and `chosenContextIsKept` keep their names
and expectations; only `locked: false` is added to their `choose` and
`refresh` calls. `resetClearsTitleAndChoice` is replaced by
`recordingEndedClearsTitleKeepsChoice`, because its behaviour is reversed.
`lockedFormKeepsDestination`, `meetingsFolderChoiceSurvivesRecording` and
`destinationTitles` are new in the same suite.

## 7. Verification

In the sandbox:

```
make check
cd apps/EarshotCore && swift test --filter 'RecordingChoiceTests|MeetingRecordContextTests|MeetingRecorderContextTests|MeetingListRowContextTests|MeetingBundleContextTests|MacRecorderTextTests|MacBundleImporterTests'
```

CLI tolerance (from the repo root; nothing is written outside the
temporary folder):

```
T=$(mktemp -d) && mkdir -p "$T/2026-12-01_090000_a" "$T/2026-12-02_090000_b" \
 && printf '{"title":"A","mode":"in-person","duration_sec":5,"context":"personal"}\n' > "$T/2026-12-01_090000_a/meeting.json" \
 && printf '{"title":"B","mode":"in-person","duration_sec":5}\n' > "$T/2026-12-02_090000_b/meeting.json" \
 && head -c 4096 /dev/zero > "$T/2026-12-01_090000_a/far_remote.flac" \
 && head -c 4096 /dev/zero > "$T/2026-12-02_090000_b/far_remote.flac" \
 && EARSHOT_ROOTS="$T" python3 python/meetings.py list \
 && EARSHOT_ROOTS="$T" python3 python/meetings.py pending; echo "exit $?"; rm -rf "$T"
```

Expected: both meetings in both listings, and `exit 0`.

By reading:

- `git diff --stat` touches nothing under `bin/`, `python/`, `tests/`,
  `etc/`, `install.sh` or `.github/`, and does not change
  `apps/macOS/Tests/RecorderWiringTests.swift`.
- The new app test files do not import EarshotCore. The DEBUG seams are
  under `#if DEBUG`.
- The Mac recorder's "Save to" picker still has the three tags, and its
  setter is `recorder.chooseDestination($0)`; nothing in the Mac model or
  view assigns the form's destination except through
  `chooseDestination`, `refresh(settings:locked:)` and `initial`.
  `BundleImportSheet` still offers all three.
- `grep -n "reset(settings" apps/macOS` finds nothing.
- `grep -n "context:" apps/iOS/App/Recording/RecorderModel.swift` shows
  `recorder.start(title: titleText, context: contextChoice.value)`.

CI's macOS job (`make check-apple`) proves:

- Both apps compile against iOS 26 and macOS 26 with the new picker, sheet
  `onDismiss` and model members.
- iOS simulator: `ContextSelectorTests`, the existing `RecorderModelTests`
  (unchanged, now through the defaulted `defaultContext:`) and
  `AppModelTests.settingsSheetClosedCallsHook`.
- macOS: `RecorderContextTests`, `ImportPresetTests`, and the unchanged
  `RecorderWiringTests`, including `meetingsFolderItselfIsADestination`.

The operator must check on a device (the verifier lists these as
UNVERIFIED): LIVE-CHECKLIST "Step 24f" items F1 to F11. In short:

- iPhone: the selector shows under the title, starts on the default, stays
  after Stop, is greyed while recording or paused, and the row reads the
  context.
- Mac: Save to still offers Business, Personal and Meetings folder, starts
  on the default (Meetings folder when the default is the meetings folder
  itself), the recording lands in the chosen folder, and the choice stays
  after Stop.
- AirDrop: an iPhone Personal meeting presets the Import sheet to
  Personal; an older meeting presets the default.
- The CLI lists the new meetings without error.

## 8. Deviations

1. **DESIGN.md edited by the planner.** The edits are in 4.2 (the
   `context` field, optional, iPhone-only, CLI-tolerant, the folder
   decides on the Mac), 4.3 (the iPhone `meeting.json` field and a new
   "Context selector" bullet: the iPhone's two-way selector, the Mac's
   three-way "Save to", the shared sticky and lock rules), 4.4 (the import
   preset), 4.5 (what the default context now means on each app), 4.6
   (`recordContext`) and 4.9 (the row's context). None of them touches
   section 2. The step 19 staging bullet is unchanged.
2. **Existing tests edited.** The brief reverses one pinned behaviour: the
   Mac's destination now survives Stop instead of going back to the
   settings' default. So `MacRecorderTextTests.resetClearsTitleAndChoice`
   is replaced by `recordingEndedClearsTitleKeepsChoice`. The lock adds a
   required `locked:` argument, so `untouchedFormFollowsSettings` and
   `chosenContextIsKept` gain `locked: false` and nothing else. No other
   existing test changes; `RecorderWiringTests` and the
   `setFormForTesting` signature are untouched.
3. **The iPhone starts on Business when the default is the meetings folder
   itself.** The iPhone selector has no "no context" value, and the brief
   does not cover this case. The Mac starts on Meetings folder, as today
   and as the operator decided.
4. **The Mac does not write `context` into `meeting.json`.** The brief asks
   for the field only on the iPhone, and on the Mac the folder already
   records the context. Writing it there too would add a second source of
   truth that could disagree after a move.
5. **No change to `python/meetings.py`.** The brief names it only to
   tolerate the field. It already does, as checked in Findings and repeated
   in Verification.

## 9. Out of scope

- Hiding "Meetings folder itself" from the iPhone's Settings (it has no
  meetings-folder destination there), or removing it from Settings on
  either app.
- Moving a meeting between contexts after recording, on either app, and
  rewriting the field when an import goes to another folder.
- Showing the field on Mac rows, or a context filter on the iPhone list.
- Remembering the selector across launches.
- Restyling the Mac's "Save to" picker (for example as a segmented
  control). It keeps today's style; only its rules change.
- Writing the field from the Mac or the CLI, and any CLI display of it
  (step 25 retires the CLI).

## Operator answers (2026-12-03)

The orchestrator's brief in `apps/PLAN.md` was wrong about the Mac: it said the
Mac context could only be changed in Settings, but the Mac recorder has had a
3-way "Save to" picker (Business, Personal, Meetings folder) since step 19 that
resets after Stop. The operator chose **option A**:

- **Mac:** the selector keeps all three choices, Business, Personal and
  **Meetings folder**. Recording into the meetings folder itself stays possible.
  What changes is that the choice is now **sticky**: it keeps the last choice
  after Stop (the title still clears), matching the iPhone. Before the user
  picks anything, it starts on the Settings default, with a nil default meaning
  the meetings folder itself, exactly as today.
- **iPhone:** Business / Personal only (it has no folders), as planned.
- Everything else in the plan (context in `meeting.json`, the row label, the
  import preset from a bundle's context, settings screens unchanged, CLI
  unaffected) stands.

Any plan text saying the meetings folder is no longer a Mac recording choice,
or that a nil default records into business on the Mac, is superseded by this
section and must be revised.

The plan above was revised to this answer on 2026-12-03.
