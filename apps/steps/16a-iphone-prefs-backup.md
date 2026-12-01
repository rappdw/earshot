# Step 16a: iPhone settings out of backup; debug exit switch

No operator decision is needed and no section 2 decision changes. The step
carries out section 2 decision 1 more fully. Open questions were settled by
the orchestrator's rule (the recommended option) and are listed under
"Orchestrator decisions (dark mode, 2026-12-01)" at the end. What the
operator should know:

- **No new entitlement, `Info.plist` key or background mode.** The
  entitlements file, `Info.plist` and both privacy manifests are unchanged.
- **The iPhone privacy manifest keeps `UserDefaults` with reason `CA92.1`.**
  The migration out of `UserDefaults` ships in Release builds and runs at
  every launch, so the app still calls the `UserDefaults` API. Apple: "If
  you use the API in your app's code, then you need to report the API in
  your app's privacy manifest file." `CA92.1` ("read and write information
  that is only accessible to the app itself") is still exactly the use.
- **U9 changes.** It now needs a Debug build started from the Home screen
  (not from Xcode), with a new Settings switch that is absent from Release
  builds.

`apps/DESIGN.md` changes are listed in section 8.

## 1. Outcome

On the iPhone, every earshot preference (the server address, and the
settings value holding name, glossary, language, default context and
retention days) lives in `<Application Support>/Settings/preferences.json`,
read and written by a new EarshotCore type, `FilePreferenceStore`. The
`Settings` folder is excluded from backup and protected until first unlock
before the file is written, and every write goes through `AtomicFile`. At the
first use of the store in each process, `PreferenceMigration` moves any
earshot value still in `UserDefaults.standard` into the file and then removes
it from `UserDefaults.standard`. Every step can be repeated, so a kill at any
point is finished by the next launch. Every iPhone code path that read
`UserDefaults.standard` now reads the file store: setup, settings, routing,
the transcription, summary and library models, and retention's days. The Mac
is unchanged: `AppServices.live()` still hands it `UserDefaults.standard`.

Debug builds of the iPhone app get a "Testing" section in Settings with one
switch: "Quit 2 seconds after the next upload starts". When it is on, the
next background upload to start disarms the switch, keeps the app alive with
a background task, waits 2 seconds and calls `exit(0)`. Apple's DTS guidance
names this as the way to imitate the system ending the app. LIVE-CHECKLIST's
U9 uses it. The switch's code is all under `#if DEBUG`, and a Linux test
checks this in the source.

## 2. Findings

### 2.1 Apple documentation (fetched 2026-12-01)

- **`UserDefaults` is always backed up.** From the `UserDefaults` reference:
  "When someone backs up their device, the system includes any persistent
  defaults databases in the backup data." The same page says the defaults
  system "writes the value to disk asynchronously". So a kill just after
  `removeObject(forKey:)` may lose the removal. The migration must therefore
  be repeatable, not just ordered.
- **Argument domain.** From the same reference: "Argument, volatile. This
  domain contains the settings you specified when launching your app from
  the command-line or Xcode. These keys represent temporary overrides of
  settings, and the system discards them after the app quits." Step 13's
  Debug `-earshot.debug.free-bytes` and `-earshot.debug.free-bytes-after-start`
  reads (`RecorderModel.debugFreeSpaceOverrides`) are reads of that domain.
  Nothing is written, nothing is backed up, and they stay as they are.
- **Backup exclusion.** From "Optimizing your app's data for iCloud backup":
  "To indicate the system can exclude a group of related files from iCloud
  Backup, move those files into a directory and update the directory's
  `isExcludedFromBackup` resource value", and "Because certain file
  operations can reset resource values, make sure you set an excluded file's
  resource values each time you save it." A rename (`AtomicFile`) makes a new
  file. So the exclusion goes on a folder of its own (`Settings`), set again
  at every launch, as DESIGN 4.2 already does for meeting folders. The page
  also says the value "exists only to provide guidance to the system ... it's
  not a mechanism to guarantee those items never appear in a backup". That
  limit already applies to the meeting folders and is accepted the same way.
- **Required reason API.** From "Describing use of required reason API":
  "If you use the API in your app's code, then you need to report the API in
  your app's privacy manifest file." From the `NSPrivacyAccessedAPIType`
  reference, `CA92.1`: "Declare this reason to access user defaults to read
  and write information that is only accessible to the app itself." The
  migration reads and removes the app's own keys, so `CA92.1` stays (see the
  decisions at the end).
- **Imitating the system ending the app.** This comes from Apple DTS (Quinn
  "The Eskimo!") on developer.apple.com, not from a reference page. Neither
  of the newer pages fetched replaces it.
  - "Testing Background Session Code" (forums thread 14855): "The best way to
    test the 'relaunch in the background case' is to have your app terminate
    itself by calling `exit`. The system does not interpret this as a force
    quit, and thus will relaunch your app in the background when your
    background session needs attention." It describes two ways, a Quit button,
    or "some setting that causes your app to call `exit` shortly after moving
    to the background. You'll need to use a `UIApplication` background task
    to prevent your app from being suspended before it gets a chance to
    quit." It also says: "The suggestions above are for testing only. Do not
    include a Quit button in your final app! This is specifically proscribed
    by QA1561." And: "Run your app from the Home screen rather than running
    it from Xcode."
  - "Testing and Debugging Code Running in the Background" (thread 796528,
    2025-08-11): "The debugger prevents your app from suspending, and hence
    from terminating, and thus you can't exercise this code path at all." It
    also says "add a debug-only button that causes your app to call `exit`",
    and "Removing an app sets a flag that prevents the app from being
    launched in the background." So the old U9 wording ("from Xcode's Debug
    menu") could not run the relaunch path, and a swipe-away cannot either.

  So the switch is Debug-only, is stored on the device so it works without
  Xcode attached, and holds a background task until it exits.

### 2.2 The code as it is (grep of `apps/` on this branch)

Every use of `UserDefaults` in app code:

| Place | Use | After this step |
|---|---|---|
| `Shared/Sources/AppServices.swift` `live()` | `UserDefaults.standard` as `preferences` on both platforms | iPhone: `PhonePreferences.shared`; Mac: unchanged |
| `Shared/Sources/AppServices.swift` | `let preferences: UserDefaults`, both inits | `any PreferenceStore` |
| `AppModel.swift:65`, `SetupViewModel.swift:25,91`, `SettingsViewModel.swift:21,66,72,111` | `StoredConfiguration`, `SettingsEditor.save`, `SetupService.save` through `services.preferences` | unchanged code; they get the file store on the iPhone |
| `iOS/App/Transcription/PhoneEarmarkAccess.swift` | `UserDefaults.standard` for the endpoint and settings, `nonisolated`, called off the main actor by the transcription model (`makeClient`, `settings`), the library model (summaries, deletions) and the retention model (`days`) | `PhonePreferences.shared` |
| `iOS/App/Recording/RecorderModel.swift:178` | `#if DEBUG` reads of two launch-argument keys | unchanged (argument domain, 2.1) |
| `Shared/Sources/MeetingsFolderAccess.swift` | `#if os(macOS)`, bookmark | unchanged (Mac) |
| `Shared/Sources/DebugSupport.swift` | `testing(protocolClasses:defaults:tokenStore:)` takes a `UserDefaults` suite | unchanged; it still compiles because `UserDefaults` conforms to `PreferenceStore` |

There is no `@AppStorage` or `@SceneStorage` anywhere. **The retention
"last-sweep date" is never stored.** `PhoneAudioRetention.lastSweep` is an
instance property (DESIGN 4.10: "since this process's last sweep"), so there
is nothing to move. No other key is written: `grep -rn "forKey:"` over
`apps/iOS/App` and `apps/Shared/Sources` finds only the bookmark (Mac) and
the debug launch-argument reads.

`PreferenceStore` (step 12, `EarshotCore/Sources/EarshotCore/PreferenceStore.swift`)
is `AnyObject` with `string(forKey:)`, `data(forKey:)`, `set(_:forKey:)`,
`removeObject(forKey:)`. Its comment says "Not Sendable: use it on the main
actor", but `PhoneEarmarkAccess` already reads it off the main actor (safe
with `UserDefaults`). The file store must therefore be thread-safe. `PreferenceKey.all` is the three keys
(`EarshotSettingsTests.preferenceKeys` pins exactly three; keep it that way).
`MemoryPreferences` (Tests/Fakes) is `final`, stores `[String: Any]`.

`AtomicFile.write` needs the folder to exist and leaves
`.<name>.tmp-<UUID>` behind only if the process dies between the temporary
write and the rename. `DeviceFileProtection.protectFolder` (iOS only)
excludes the folder from backup, sets its class, and sets the class on the
regular files directly inside it. `BackgroundTaskBox` (iOS/App) wraps
`beginBackgroundTask`.

The upload start point is `UploadsProxy.start` in
`iOS/App/Transcription/TranscriptionModel.swift`. It calls
`BackgroundUploads.start`, which resumes the URLSession task. Before that,
`JobRunner.prepareUpload` has saved the `submitting` state and staged the
body (DESIGN 4.7). After it, `PhoneTranscriber` changes only in-memory maps.
So ending the process a moment after `start` returns leaves the same disk
state the system would leave.

`project.yml` sets no default actor isolation, so an `enum` with a
`static let` is nonisolated, and its lazy initializer runs once and is
thread-safe (`swift_once`). Debug builds define `DEBUG` (step 12's
`DebugSupport.swift` already depends on it in CI's simulator tests).

`apps/ci/apple_config.py` scans app config files (`.plist`, `.xcprivacy`,
`.yml` and the like) for the cloud-service words (`(?i)icloud|ubiquit|cloudkit`),
and scans all app Swift files for `\b(print|debugPrint|NSLog|os_log|Logger|OSLog)\s*\(`.
New code must use neither: logging goes through `AppLogger`, and no comment,
string or name in `apps/iOS`, `apps/Shared`, `apps/macOS` or
`apps/EarshotCore/Sources` contains the backup service's brand name. Write
"backup" instead.

### 2.3 Probes (Swift 6.0.x, Linux, Swift 6 language mode, built and run)

Package at `<scratchpad>/probe16a`:

- A `final class` conforming to `PreferenceStore` and `@unchecked Sendable`,
  with an `NSLock`, held in a `static let` of a nonisolated `enum`: compiles
  with no diagnostics.
- `Data(contentsOf:)` on a missing file throws `NSCocoaErrorDomain` 260
  (`CocoaError.fileReadNoSuchFile`). On a path that is a directory it throws
  `NSCocoaErrorDomain` 256, which is not 260, and `fileExists(atPath:)` is
  true. A test can therefore make "exists but cannot be read" on Linux by
  putting a directory at the file's path. Do not use `chmod 000`, because
  tests may run as root.
- **Dead end:** the enum's synthesized `Codable` encodes
  `{"string":{"_0":"x"}}`. The entry needs a hand-written `encode(to:)` with
  one key. With that, `JSONEncoder` and `[.sortedKeys, .withoutEscapingSlashes]`
  print exactly
  `{"schema":1,"values":{"earshot.server-url":{"string":"https://earmark.example.invalid"},"earshot.settings":{"data":"e30="}}}`.
- **Dead end:** decoding `{"values": [String: Entry]}` with a synthesized
  `Decodable` throws for the whole document when one entry has bad base64.
  Read the file as a JSON object (`JSONSerialization`, or EarshotCore's
  `JSONValue`) and parse each entry on its own, skipping the bad ones.
- `UserDefaults` on Linux: `data(forKey:)` of a String value is nil, and
  `string(forKey:)` of a Data value is nil. The file store keeps the same
  strict typing.

### 2.4 Not checkable here

The protection class and backup exclusion on a device, the behaviour of a
real `exit(0)` relaunch, the `UserDefaults` plist on a device, and anything
in Xcode. Those are planned from the documentation above and the existing
step 11 and 13 patterns, and are listed as device checks in section 7.

## 3. Files

| File | Change |
|---|---|
| `EarshotCore/Sources/EarshotCore/FilePreferenceStore.swift` (new) | `PreferenceValue`, `FilePreferenceStore`, `PhonePreferencesLocation`. |
| `EarshotCore/Sources/EarshotCore/PreferenceMigration.swift` (new) | `PreferenceMigration`, `PreferenceMigrationReport`. |
| `EarshotCore/Sources/EarshotCore/PreferenceStore.swift` | Doc comment only: conformers used off the main actor must be thread-safe (`UserDefaults` and `FilePreferenceStore` are). No signature change. |
| `EarshotCore/Tests/EarshotCoreTests/FilePreferenceStoreTests.swift` (new) | Store tests (6.2). |
| `EarshotCore/Tests/EarshotCoreTests/PreferenceMigrationTests.swift` (new) | Migration tests, one per branch and kill point. |
| `EarshotCore/Tests/EarshotCoreTests/PhonePreferencesSourceTests.swift` (new) | Reads app sources: where `UserDefaults.standard` may appear, no `@AppStorage`, the exit code only under `#if DEBUG`, and the location. |
| `EarshotCore/Tests/EarshotCoreTests/Fakes/LossyRemovalPreferences.swift` (new) | A legacy store whose removals can be dropped (a kill before `UserDefaults` persisted them), with a hook observed at each removal. |
| `Shared/Sources/PhonePreferences.swift` (new, `#if os(iOS)`) | `PhonePreferences.shared`: protect the folder, build the store, run the migration. Debug seams for tests. |
| `Shared/Sources/AppServices.swift` | `preferences: any PreferenceStore`; `live()` passes `PhonePreferences.shared` on iOS and `UserDefaults.standard` on the Mac. |
| `Shared/Sources/DebugSupport.swift` | Add `AppServices.preferencesAreUserDefaults` (Debug seam). Nothing else changes. |
| `Shared/Sources/SettingsView.swift` | `#if os(iOS) && DEBUG` `DebugExitSection()` after the Audio section. |
| `iOS/App/Transcription/PhoneEarmarkAccess.swift` | `UserDefaults.standard` becomes `PhonePreferences.shared` (both functions). |
| `iOS/App/Transcription/DebugExitSwitch.swift` (new, wholly `#if DEBUG`) | `DebugExitSwitch`, `DebugExitSection`. |
| `iOS/App/Transcription/TranscriptionModel.swift` | In `UploadsProxy.start`, after a successful start, `#if DEBUG` hand-off to `DebugExitSwitch.shared.uploadStarted()`. |
| `iOS/App/Transcription/PhoneAppDelegate.swift` | One fixed-text `AppLogger` info line when background session events arrive (for U9). |
| `iOS/Tests/PhonePreferencesTests.swift` (new) | Simulator and device tests of the live wiring. |
| `iOS/Tests/DebugExitSwitchTests.swift` (new) | Simulator tests of the switch with injected wait and exit. |
| `Shared/Tests/PreferencesPlacementTests.swift` (new) | iPhone file, Mac `UserDefaults`. |
| `apps/LIVE-CHECKLIST.md` | Replace U9's text; add a "Step 16a" section (P1 to P3). |
| `apps/DESIGN.md` | Already edited by this plan (section 8). |

Not changed: `project.yml`, `Info.plist`, both entitlements files, both
`PrivacyInfo.xcprivacy`, `apps/ci/*`, `.github/`, `macOS/`, every existing
test file, `MemoryPreferences.swift`, `PreferenceKey`.

## 4. Interfaces

### 4.1 `FilePreferenceStore.swift` (EarshotCore)

```swift
/// A stored preference value. Only these two types are ever stored.
public enum PreferenceValue: Sendable, Equatable {
    case string(String)
    case data(Data)
}

/// The iPhone's preferences: one JSON file, read once and cached, every
/// change written with AtomicFile. Thread-safe (one NSLock around the cache
/// and the write). The folder must exist and must already be protected; the
/// store never creates it.
public final class FilePreferenceStore: PreferenceStore, @unchecked Sendable {
    public static let fileName = "preferences.json"
    public let fileURL: URL

    /// Removes leftover `.<fileName>.tmp-*` files in the folder (errors
    /// ignored). Does not read the file yet.
    public init(fileURL: URL, logger: AppLogger)

    // PreferenceStore
    public func string(forKey defaultName: String) -> String?   // nil unless a .string entry
    public func data(forKey defaultName: String) -> Data?       // nil unless a .data entry
    public func set(_ value: Any?, forKey defaultName: String)  // String, Data, or nil (remove)
    public func removeObject(forKey defaultName: String)

    public func value(forKey key: String) -> PreferenceValue?
    /// False while the file exists but cannot be read; retried on each call.
    public var isAvailable: Bool { get }
    /// Sorted keys; empty while unavailable.
    public var keys: [String] { get }

    /// Adds every value whose key the store does not hold, in one write.
    /// Returns the keys added, in sorted order. No write when none is new.
    /// Throws FilePreferenceStoreError.unavailable, or the write's error
    /// (the cache is then unchanged).
    @discardableResult
    public func addMissing(_ values: [String: PreferenceValue]) throws -> [String]
}

public enum FilePreferenceStoreError: Error, Sendable, Equatable {
    case unavailable
}

/// Where the iPhone keeps it.
public enum PhonePreferencesLocation {
    public static let folderName = "Settings"
    /// applicationSupport/Settings
    public static func folder(applicationSupport: URL) -> URL
    /// applicationSupport/Settings/preferences.json
    public static func file(applicationSupport: URL) -> URL
}
```

**File format** (exact bytes, no trailing newline): a JSON object written by
`JSONEncoder` with `[.sortedKeys, .withoutEscapingSlashes]`:

```json
{"schema":1,"values":{"earshot.server-url":{"string":"https://earmark.example.invalid"},"earshot.settings":{"data":"e30="}}}
```

`schema` is always written as `1` and ignored on read. Each entry is an
object with exactly one member: `string` (a JSON string) or `data`
(standard base64 with padding, as `JSONEncoder` writes `Data`). The entry
needs a hand-written `encode(to:)` (2.3).

**Logging** (category given by the caller's `AppLogger`; fixed text only):
`"preferences file could not be read"` (unavailable), `"preferences file is
not valid; starting empty"`, `"preferences could not be saved"`,
`"preference value of an unsupported type was not stored"`.

### 4.2 `PreferenceMigration.swift` (EarshotCore)

```swift
public struct PreferenceMigrationReport: Sendable, Equatable {
    public enum Outcome: String, Sendable, CaseIterable {
        case nothingToMove     // legacy held none of the keys as String or Data
        case moved             // the file holds them (copied now or before); keys removed
        case storeUnavailable  // nothing written, nothing removed
        case writeFailed       // nothing removed
    }
    public let outcome: Outcome
    /// Keys written to the file in this run, in `keys` order.
    public let copied: [String]
    /// Keys legacy held as String or Data and that were then removed, in `keys` order.
    public let removed: [String]
}

public enum PreferenceMigration {
    /// Moves `keys` out of `legacy` into `store`. See 5.2.
    public static func run(from legacy: any PreferenceStore, into store: FilePreferenceStore,
                           keys: [String], logger: AppLogger) -> PreferenceMigrationReport
}
```

### 4.3 App layer

`Shared/Sources/PhonePreferences.swift`:

```swift
#if os(iOS)
import EarshotCore
import Foundation

/// The iPhone's preference store. Built on first use from any thread: the
/// Settings folder is created and protected, the store is made, and the
/// migration out of UserDefaults.standard runs.
enum PhonePreferences {
    static let shared: FilePreferenceStore =
        make(applicationSupport: URL.applicationSupportDirectory, legacy: UserDefaults.standard)

    static func make(applicationSupport: URL, legacy: UserDefaults) -> FilePreferenceStore
}

#if DEBUG
extension PhonePreferences {
    /// make(...) for tests; returns the file's URL.
    static func makeForTesting(applicationSupport: URL, legacy: UserDefaults) -> URL
    /// A fresh store over `fileURL`: the server URL text and the settings data.
    static func storedForTesting(fileURL: URL) -> (server: String?, settings: Data?)
}
#endif
#endif
```

`make` creates the folder with intermediates. It calls
`DeviceFileProtection.protectFolder(folder)` before anything is written in
it. On a failure it logs `"preferences folder could not be protected"` and
goes on, as the Meetings and Uploads folders do. Then it builds the store
over `PhonePreferencesLocation.file(...)`, runs
`PreferenceMigration.run(from: legacy, into: store, keys: PreferenceKey.all, logger:)`,
and returns the store. Its logger is `AppLogger.app("preferences")`.

`AppServices`:

```swift
let preferences: any PreferenceStore
// iOS:   init(transport:tokenStore:preferences: any PreferenceStore)
// macOS: init(transport:tokenStore:preferences: any PreferenceStore, meetingsFolder:)
static func live() -> AppServices {
    #if os(macOS)
    let defaults = UserDefaults.standard
    return AppServices(..., preferences: defaults, meetingsFolder: MeetingsFolderAccess(preferences: defaults))
    #else
    return AppServices(..., preferences: PhonePreferences.shared)
    #endif
}
```

`DebugSupport.swift` adds, inside its existing `#if DEBUG`:

```swift
extension AppServices {
    /// For PreferencesPlacementTests (tests cannot name PreferenceStore).
    var preferencesAreUserDefaults: Bool { preferences is UserDefaults }
}
```

`iOS/App/Transcription/DebugExitSwitch.swift`. The whole file is inside
`#if DEBUG ... #endif`, with the `#if DEBUG` as the first non-comment line:

```swift
#if DEBUG
import EarshotCore
import SwiftUI

/// Device check U9 only (Apple DTS: an app that calls exit is relaunched for
/// its background session; a swipe-away is not). Never in a Release build.
@MainActor
final class DebugExitSwitch {
    static let key = "earshot.debug.exit-after-next-upload"   // value "on" when armed
    static let delay: Duration = .seconds(2)
    static let shared = DebugExitSwitch(preferences: PhonePreferences.shared,
                                        wait: { try? await Task.sleep(for: $0) },
                                        quit: { exit(0) })

    init(preferences: any PreferenceStore,
         wait: @escaping @MainActor (Duration) async -> Void,
         quit: @escaping @MainActor () -> Void)

    var isArmed: Bool { get set }   // string(forKey:) == "on"; set "on" / removeObject
    /// Armed: disarm (written first), begin a BackgroundTaskBox, log, wait
    /// `delay`, quit(). The box is ended after quit returns (tests only).
    /// Not armed: returns at once.
    func uploadStarted() async

    /// Tests pass a UserDefaults suite (it is a PreferenceStore).
    static func forTesting(defaults: UserDefaults,
                           wait: @escaping @MainActor (Duration) async -> Void,
                           quit: @escaping @MainActor () -> Void) -> DebugExitSwitch
}

/// The Settings section. Shown only in Debug builds.
struct DebugExitSection: View {
    @State private var armed = DebugExitSwitch.shared.isArmed
    var body: some View {
        Section("Testing (Debug build)") {
            Toggle("Quit 2 seconds after the next upload starts", isOn: $armed)
                .onChange(of: armed) { _, value in DebugExitSwitch.shared.isArmed = value }
            Text("For device check U9. Open earshot from the Home screen, not from Xcode.")
                .font(.footnote)
        }
    }
}
#endif
```

Name the closure `quit`, not `exit`, so the C function is not shadowed. The
log line is `AppLogger.app("debug").info("debug exit: quitting after an
upload started")`.

`TranscriptionModel.swift`, `UploadsProxy.start`:

```swift
let ticket = try uploads.start(upload, meeting: meeting, slot: slot, now: now)
#if DEBUG
Task { @MainActor in await DebugExitSwitch.shared.uploadStarted() }
#endif
return ticket
```

`PhoneAppDelegate.application(_:handleEventsForBackgroundURLSession:)`:
first line `AppLogger.app("transcription").info("background upload events
arrived")`, then the existing call.

`SettingsView.swift`, after the `if model.showsRetention { ... }` block:

```swift
#if os(iOS) && DEBUG
DebugExitSection()
#endif
```

### 4.4 Settings keys

| Key | Where | Type | Notes |
|---|---|---|---|
| `earshot.server-url` | iPhone file / Mac defaults | string | unchanged meaning |
| `earshot.settings` | iPhone file / Mac defaults | data | unchanged meaning |
| `earshot.meetings-folder-bookmark` | Mac defaults | data | migrated off the iPhone only if present there (it never is) |
| `earshot.debug.exit-after-next-upload` | iPhone file, Debug builds | string `"on"` | not in `PreferenceKey.all`; one-shot |

## 5. Behaviour and edge cases

### 5.1 `FilePreferenceStore`

- **Loading** is lazy, under the lock, on the first call that needs values:
  - File missing (`CocoaError.fileReadNoSuchFile`, or `fileExists` false):
    empty, loaded.
  - Read throws anything else: **unavailable**. Reads return nil, `keys` is
    empty, `isAvailable` is false, and `set`, `removeObject` and
    `addMissing` write nothing (`addMissing` throws `.unavailable`). Every
    later call tries to load again, so the store recovers once the phone is
    unlocked. A file that cannot be read is never overwritten, because
    writing a partial dictionary would lose the other values.
  - Read succeeds but the bytes are not a JSON object with an object
    `values`: empty, loaded, logged. The next write replaces it, which is
    the "never blocks launch" rule of DESIGN 4.5.
  - Entries: each member of `values` that is an object with exactly one
    member, `string` holding a string or `data` holding valid base64, is
    kept. Every other entry is skipped on its own (2.3 dead end).
- **Typing is strict.** `string(forKey:)` returns nil for a data entry and
  `data(forKey:)` returns nil for a string entry, as `UserDefaults` does.
- **`set(_:forKey:)`**: a `String` stores `.string` and a `Data` stores
  `.data`. `nil` acts as `removeObject`. Any other type is not stored and is
  logged; the file is not touched. A value equal to the stored one writes
  nothing.
- **`removeObject`** of an absent key writes nothing.
- **Write**: build the new dictionary, encode it (4.1), `AtomicFile.write`.
  Only on success does the cache take the new dictionary. On failure the
  cache keeps the old values and the failure is logged. `set` does not throw,
  as `UserDefaults` does not, so a caller that reads back sees the old value.
- **Leftovers**: `init` removes `.preferences.json.tmp-*` in the folder. Such
  a file is left only by a kill between `AtomicFile`'s temporary write and
  its rename, and it holds settings text.
- The store never creates the folder. Creating and protecting it before the
  first write is `PhonePreferences.make`'s job, so a file is never written in
  a folder that is not yet protected.

### 5.2 `PreferenceMigration.run`

In this order:

1. `found` = the `keys`, in order, for which `legacy.data(forKey:)` is not
   nil (taken as `.data`), else `legacy.string(forKey:)` is not nil (taken
   as `.string`).
2. If `store.isAvailable` is false: return `.storeUnavailable`, with nothing
   written and **nothing removed from legacy**.
3. If `found` is empty: remove nothing from legacy (a store that reads empty,
   such as `UserDefaults` before first unlock, must lose nothing; a value of
   another type is left in place). Return `.nothingToMove` with `copied` and
   `removed` empty. No file is created.
4. `store.addMissing(found values)`. A key the file already holds keeps the
   file's value (**the file wins**, since it may hold an edit made after an
   earlier, interrupted run). On a throw, return `.writeFailed`, with
   **nothing removed from legacy**.
5. Only now remove from legacy the keys in `found` (the keys read as String
   or Data in this run), and no others.
6. Log `"preferences moved out of defaults: \(copied.count) copied,
   \(removed.count) removed"` (integers only). Return `.moved`, `copied`
   (the keys `addMissing` added, in `keys` order) and `removed` (= `found`'s
   keys).

Kill points, and why a rerun finishes the work:

| Kill | State left | Next run |
|---|---|---|
| K1 before the file write (or during it, leaving a `.tmp-` file) | legacy full, no file (maybe a leftover) | leftover removed at `init`; copies all; removes all |
| K2 after the file write, before any removal persisted | legacy full, file full | copies nothing (file wins); removes all |
| K3 after some removals persisted | legacy partial, file full | copies nothing; removes the rest |
| K4 after all removals | legacy empty | `.nothingToMove`; no write |

Keys outside `keys` (another app framework's, the test suites') are never
touched. The migration runs at every launch, at the first use of
`PhonePreferences.shared`, and is never retired: a phone may skip versions.

### 5.3 The switch from Settings to the file store

- `PhonePreferences.shared` is the only `FilePreferenceStore` over the live
  file in the process. `AppServices.live()` (main actor) and
  `PhoneEarmarkAccess` (off the main actor) share it. Do not build a second
  instance over the same file, because each instance caches.
- Whichever touches `PhonePreferences.shared` first runs the migration
  before any value is read: `AppModel`'s routing from
  `EarshotiOSApp.init`, or a background relaunch's first pass. A
  launch after updating therefore shows the ready screen, not setup.
- A background relaunch before first unlock after a reboot finds the file
  unavailable. `makeClient` returns nil and the transcriber waits, as it
  does today when the Keychain cannot be read. Nothing is overwritten.
- `SettingsEditor.save` and `SetupService.save` are unchanged and write
  through the protocol.
- The Mac: `AppServices.live()` passes `UserDefaults.standard` as before and
  `MeetingsFolderAccess` keeps its `UserDefaults`. Nothing on the Mac calls
  `PhonePreferences` (the file is `#if os(iOS)`).

### 5.4 The debug exit switch

- **One-shot.** `uploadStarted()` disarms (writes the file) **before** it
  waits, so a second upload, a relaunch or a crash never quits again, and
  Settings shows it off afterwards.
- **Background task.** It is begun before the wait, so locking the phone or
  leaving the app right after Stop does not suspend earshot before the quit
  (DTS: "You'll need to use a `UIApplication` background task").
- **Delay** 2 seconds after `BackgroundUploads.start` returns, which is after
  `task.resume()`. The `submitting` state and the staged body are already on
  disk. 2 seconds keeps the quit well before the upload of a long recording
  ends (U9 uses 30 minutes on cellular).
- **Release builds** contain none of it: the file, the `UploadsProxy` hook
  and the Settings section are all inside `#if DEBUG`. The key in the file
  would be ignored by a Release build, and it is cleared on use anyway.
- A stored "on" survives relaunches until an upload starts. This is
  intended: the operator arms it, then reopens earshot from the Home screen.

### 5.5 Easy to get wrong

- Do not remove legacy keys before `addMissing` returns, and never when it
  throws or the store is unavailable.
- Do not let legacy overwrite a key the file holds.
- Do not protect the folder after writing the file. Protect it first, at
  every launch.
- Do not create `PhonePreferences.shared` on the main actor only. It is read
  from `nonisolated` code, so keep it a `static let` of a nonisolated `enum`
  with a `Sendable` type.
- Do not decode the file with a synthesized `Decodable` (one bad entry would
  empty everything) or encode it with a synthesized `Encodable` (`_0` keys).
- Do not put the debug key in `PreferenceKey.all`, because
  `EarshotSettingsTests.preferenceKeys` pins three keys.
- Test traps: no `try` inside `#expect(...)`/`#require(...)` on a nested
  call (compute the throwing value first, then `#expect(value == ...)`; a
  single leading `try #require(x)` is fine). Trait comments are fixed text
  (a `static let` string, no interpolation), like
  `DeviceFileProtectionTests.simulatorReason`. No captured `var` in a
  `@Sendable` closure: record through a small `final class` box (with a lock
  if it is touched off the main actor). Tests read state after awaiting the
  call that records it (`await uploadStarted()` returns after `quit`), and
  never poll or sleep.

## 6. Tests

### 6.1 Fakes and support

- `MemoryPreferences` (existing, unchanged): the legacy store in most
  migration tests. It can hold an `Int` for the other-type case.
- `Fakes/LossyRemovalPreferences.swift` (new): a `final class:
  PreferenceStore` over a dictionary. `init(values:, keepRemovals: Int)`:
  the first `keepRemovals` removals happen, and later ones are dropped,
  which stands in for a kill before `UserDefaults` persisted them. An
  optional `onRemove: (String) -> Void` hook runs before each removal.
  `values` is readable.
- Store tests use `RepoFiles.temporaryDirectory()` and remove it with
  `defer`. The logger is `AppLogger(category: "test", sink: MemoryLogSink())`.
- Simulator tests make a `UserDefaults(suiteName: "earshot.tests.<UUID>")`
  and call `removePersistentDomain(forName:)` in `defer`, as
  `TestServices` does. Their temp folders are under
  `FileManager.default.temporaryDirectory`.

### 6.2 Acceptance criteria and their tests

| Criterion | Tests |
|---|---|
| A1. On the iPhone every setting lives in a file in Application Support | `PhonePreferencesSourceTests.phoneFileIsUnderApplicationSupport` (`PhonePreferencesLocation.file(applicationSupport: X)` is `X/Settings/preferences.json`, not inside `PhoneMeetingsLocation.root` or `uploadStaging`); `PreferencesPlacementTests.livePreferencesFollowPlatform` (iOS: `AppServices.live().preferencesAreUserDefaults == false`); `PhonePreferencesSourceTests.standardDefaultsOnlyWhereAllowed` (in `apps/iOS/App` and `apps/Shared/Sources`, `UserDefaults.standard` appears only in `Shared/Sources/PhonePreferences.swift`, `Shared/Sources/AppServices.swift` and `iOS/App/Recording/RecorderModel.swift`, and the `AppServices.swift` one is inside `#if os(macOS)`); `PhonePreferencesSourceTests.noAppStorage` (no `@AppStorage` or `@SceneStorage` there) |
| A2. ... excluded from backup and protected until first unlock | `PhonePreferencesTests.migratesSuiteIntoExcludedFile` (simulator: the folder `isExcludedFromBackup`); `PhonePreferencesTests.folderIsProtectedUntilFirstUnlock` (device only; disabled on the simulator with a fixed-text reason; folder and file class `.completeUntilFirstUserAuthentication`) |
| A3. ... written atomically | `FilePreferenceStoreTests.writesLeaveOnlyTheFile` (after several sets, the folder lists exactly `preferences.json`); `FilePreferenceStoreTests.leftoverTemporaryFilesAreRemoved`; `FilePreferenceStoreTests.writeFailureKeepsOldValues` (folder removed after load: `set` leaves `string(forKey:)` at its old value, error logged) |
| A4. The file holds every value, exactly | `FilePreferenceStoreTests.fileFormatIsExact` (bytes equal 4.1's example); `roundTripsStringAndData` (a new instance reads both back); `typesAreStrict`; `setNilRemoves`; `removeObjectRewritesFile`; `unsupportedTypeIsNotStored` (an `Int` stores nothing, creates no file, logs); `settingSameValueWritesNothing` (replace the file on disk after loading, set the same value, and the disk bytes are still the replacement); `missingFileReadsEmpty`; `corruptFileReadsEmptyThenIsReplaced`; `badEntriesAreSkippedOneByOne` (bad base64, a number, two members, beside one good entry that survives); `unreadableFileIsNeverOverwritten` (a directory at the file path: reads nil, `isAvailable` false, `set` leaves the directory, `addMissing` throws `.unavailable`; after the directory is replaced by a valid file, the same instance reads its values); `concurrentUseIsSafe` (100 concurrent sets of distinct keys from a task group, then all 100 are read back from a new instance) |
| A5. Nothing earshot writes is left in `UserDefaults.standard` | `PreferenceMigrationTests.movesEveryKeyAndClearsLegacy`; `valueOfAnotherTypeIsNeitherCopiedNorRemoved`; `legacyThatReadsEmptyIsNeverRemovedFrom`; `PhonePreferencesTests.migratesSuiteIntoExcludedFile` (suite has no `earshot.` key afterwards, and the file has the values via `storedForTesting`); `PhonePreferencesTests.appDefaultsHoldNoEarshotKeys` (the host app's persistent domain, `persistentDomain(forName: Bundle.main.bundleIdentifier!)`, has no key starting `earshot.`) |
| A6. First launch after updating moves values, then removes them | `PreferenceMigrationTests.movesEveryKeyAndClearsLegacy` (server string, settings data, bookmark data: outcome `.moved`, `copied == removed == PreferenceKey.all`, file holds all three typed, legacy empty); `removalsHappenOnlyAfterTheFileHoldsTheValue` (`onRemove` opens a new store over the file and records that each removed key is already there) |
| A7. The move is safe to repeat after a kill, at each point | `PreferenceMigrationTests.killBeforeFileWriteFinishesNextRun` (first run with the folder missing, so `.writeFailed` and legacy untouched; folder created plus a stale `.preferences.json.tmp-X`; second run `.moved`, all copied, legacy empty, no tmp file); `killAfterFileWriteFinishesNextRun` (`keepRemovals: 0` first run: file full, legacy still full; second run with a normal legacy holding what was left: `copied` empty, legacy empty, file bytes unchanged); `killAfterSomeRemovalsFinishesNextRun` (`keepRemovals: 1`; second run: `copied` empty, the rest removed, file bytes unchanged); `killAfterAllRemovalsIsNothingToMove` (second run `.nothingToMove`, file bytes unchanged); `fileValueWinsOverLegacy` (file has server B, legacy server A: file keeps B, legacy cleared, `copied` excludes the server key); `unavailableStoreLeavesLegacyUntouched` (directory at the file path: `.storeUnavailable`, legacy unchanged); `writeFailureLeavesLegacyUntouched`; `nothingToMoveWritesNoFile`; `otherKeysAreNotTouched` (`other.key` stays in legacy); `logsCountsOnly` (the log entry text has no value text from the fixture: no host, no glossary word) |
| A8. The Mac is unchanged | `PreferencesPlacementTests.livePreferencesFollowPlatform` (macOS: `preferencesAreUserDefaults == true`); every existing Mac and Shared test unchanged and passing in CI; `standardDefaultsOnlyWhereAllowed` (the AppServices use is the macOS branch) |
| A9. Debug-only switch makes the app call `exit(0)` a set time after an upload starts | `DebugExitSwitchTests.armedSwitchQuitsOnceAfterTheDelay` (wait records its `Duration`: `.seconds(2)`; quit counted once; `isArmed` false; suite key removed); `disarmsBeforeWaiting` (the wait closure records `isArmed` read through a second `forTesting` switch over the same suite: false); `unarmedSwitchNeverQuits` (no wait, no quit); `secondUploadDoesNotQuit` (two `uploadStarted()` calls, quit count 1) |
| A10. The switch is absent from Release builds | `PhonePreferencesSourceTests.exitCodeIsDebugOnly`: in `apps/iOS/App` and `apps/Shared/Sources`, every non-comment line that contains `exit(`, `DebugExitSwitch` or `DebugExitSection` sits inside an `#if` whose condition contains `DEBUG` (and not `!DEBUG`), with no `#else` branch in between. `DebugExitSwitch.swift`'s first non-comment line is `#if DEBUG` and its last non-blank line is `#endif`. Parse with a stack of `#if`/`#elseif`/`#else`/`#endif`. |
| A11. The checklist's U9 uses it | Verifier reads `LIVE-CHECKLIST.md` (7) |
| A12. No new entitlement, Info.plist key or background mode | Existing `IOSAppConfigTests` (unchanged, still passing: `entitlementsStayEmpty`, `backgroundModesIsAudioOnly`, three privacy entries with `CA92.1`), `RecordingInfoPlistTests`, `PrivacyManifestTests`, and `apple_config.py --check` in `make check`; `git diff` in 7 shows those files untouched |

Criteria added by this plan: A4's strict typing and leniency, A7's "file
wins" and "unavailable never overwritten", and A10's source check, which
stands in for a Release build the sandbox cannot make.

### 6.3 Simulator tests (CI)

`iOS/Tests/PhonePreferencesTests.swift` (`@Suite(.serialized)`):
`migratesSuiteIntoExcludedFile`, `folderIsProtectedUntilFirstUnlock`
(device only), `appDefaultsHoldNoEarshotKeys`.

`iOS/Tests/DebugExitSwitchTests.swift`: the four in A9.

`Shared/Tests/PreferencesPlacementTests.swift`:
`livePreferencesFollowPlatform` (`@MainActor`, `#if os(iOS)` / `#else`).
No existing test file is edited. `PlatformExpectations` is not changed.

## 7. Verification

**Sandbox (the verifier runs):**

```sh
make check
cd apps/EarshotCore && swift test --filter 'FilePreferenceStore|PreferenceMigration|PhonePreferencesSource|EarshotSettings|SettingsEditor|SetupService|IOSAppConfig'
grep -rn "UserDefaults.standard" apps/iOS/App apps/Shared/Sources     # PhonePreferences.swift, AppServices.swift (macOS branch), RecorderModel.swift (DEBUG launch args) only
grep -rnE "@AppStorage|@SceneStorage" apps/iOS apps/Shared             # expect nothing
grep -rniE "i[c]loud" apps/iOS apps/Shared apps/EarshotCore/Sources    # expect nothing
grep -n "Step 16a" apps/LIVE-CHECKLIST.md
grep -n "U9" apps/LIVE-CHECKLIST.md
git diff --stat apps...HEAD -- bin python tests etc install.sh .github apps/ci apps/project.yml apps/macOS apps/iOS/Support apps/iOS/App/PrivacyInfo.xcprivacy apps/EarshotCore/Package.swift   # expect nothing
git diff apps...HEAD -- apps/EarshotCore/Tests apps/iOS/Tests apps/Shared/Tests | grep -E '^-[^-]' | head   # expect no removed lines
```

The verifier also reads `PhonePreferences.swift`, `AppServices.swift`,
`PhoneEarmarkAccess.swift`, `DebugExitSwitch.swift` and the
`UploadsProxy.start` hook against 4.3, 5.3 and 5.4. Every decision (what
moves, when legacy is cleared, what the file holds) is in EarshotCore.

**CI's macOS job** (`make check-apple`) proves both apps compile with
`preferences: any PreferenceStore` and the new files. It runs
`PhonePreferencesTests` (the protection test is skipped on the simulator),
`DebugExitSwitchTests`, `PreferencesPlacementTests` on both platforms, and
every earlier suite unchanged. The Shared view-model tests still pass
`UserDefaults` suites, which shows the protocol change kept them working.

**Device checks** (the verifier lists them as UNVERIFIED; the implementer
adds them to `apps/LIVE-CHECKLIST.md` under "## Step 16a: iPhone settings
out of backup", and replaces U9's text):

- P1, protection. Run the iOS tests on the phone (Xcode, the phone as
  destination). → `PhonePreferencesTests.folderIsProtectedUntilFirstUnlock`
  runs (not skipped) and passes.
- P2, update keeps settings. On a phone set up with a build from before step
  16a, set your name to Alex and audio retention to 30 days. Install this
  build over it and open earshot. → the meetings list (not setup); Settings
  shows Alex and 30 days, and the stored token. Download the container
  (Xcode, Devices, earshot, Download Container). Run
  `plutil -p "Library/Preferences/<bundle id>.plist"`. → no key starting
  `earshot.`. `Library/Application Support/Settings/preferences.json`
  exists and holds `earshot.server-url` and `earshot.settings`, and no
  token.
- P3, Release build. Install the TestFlight (Release) build and open
  Settings. → no "Testing" section.
- U9 (replaces the old item), relaunch delivery. Run a Debug build on the
  phone from Xcode once, then Product > Stop. Open earshot from the Home
  screen (the debugger stops iOS from suspending or ending the app). In
  Settings turn on "Quit 2 seconds after the next upload starts". Turn
  Wi-Fi off so the upload goes over cellular and is slow. On the Mac, open
  Console, select the phone, filter on subsystem `earshot`, and turn on
  Action > Include Info Messages. Record 30 minutes and Stop. → about 2
  seconds after the row shows Uploading, earshot closes. Do not open it.
  Wait until earmark's log shows the upload's POST finished, then 1 minute.
  → Console shows "background upload events arrived" from earshot, which
  means iOS relaunched it in the background. Open earshot. → the row is
  Waiting, Transcribing or Done; earmark's log shows one POST for it; the
  switch in Settings is off.

## 8. Deviations

- **DESIGN 4.5** (edited): "In app preferences" now says the iPhone keeps
  them in a file excluded from backup. The privacy manifest bullet records
  that the iPhone keeps `CA92.1`. A new "Pinned by step 16a" block gives the
  file location and format, the unavailable rule, the migration order, and
  the debug launch arguments (argument domain).
- **DESIGN 5 rule 2** (edited): adds "and the preferences file", and that
  nothing of earshot's is kept in `UserDefaults` on the iPhone. This makes
  the rule stricter, so it is not a relaxation of the operator's rules.
- **The brief's "retention sweep date"** has nothing to move. It was never
  stored (2.2). The plan records this rather than inventing a stored date.
- **The brief's "a set time after an upload starts"** is a fixed 2 seconds,
  one-shot, armed from a Debug-only Settings switch stored in the
  preferences file. It is not a launch argument, because launch arguments
  exist only when Xcode starts the app, and Apple says the relaunch path
  cannot be exercised under the debugger.
- **One log line added** in `PhoneAppDelegate` (fixed text) so U9's
  relaunch can be observed. It is not in the brief, but it is how U9 shows
  the relaunch happened.
- **`AppServices.preferences`** widens from `UserDefaults` to
  `any PreferenceStore` on both platforms (one declaration). The Mac still
  passes `UserDefaults.standard`, so its behaviour is unchanged.

## 9. Out of scope

- Reorganizing `LIVE-CHECKLIST.md` into one sitting, `RELEASE.md`, and the
  backup checks of step 17. Step 17 folds P1 to P3 and the new U9 into its
  order.
- The Mac's preferences (decision: they stay in `UserDefaults`).
- Retiring the migration, and dropping `CA92.1` on iOS. Both wait until no
  phone can still hold old values, which is not knowable now.
- Surfacing a preferences write failure on the Settings screen (`set` does
  not throw, as `UserDefaults` does not). It is logged only.
- Any change to the token's storage (Keychain, already device-only).

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away. Each open question was settled with the recommended
option.

1. **Location**: `<Application Support>/Settings/preferences.json`, in its
   own folder so that backup exclusion and the protection class sit on a
   folder that is never replaced (Apple's guidance; DESIGN 4.2's pattern).
   Rejected: `Library/Preferences` (the defaults system's own folder) and
   inside `Meetings` (the library scan and retention walk it).
2. **Format**: typed JSON entries (`string` / `data`), sorted, `schema: 1`.
   Rejected: a property list, which Foundation can write on Linux but which
   is harder to pin byte for byte in a test.
3. **Migration policy**: it runs at every launch and is never retired. The
   file wins over `UserDefaults`. Only a key read as String or Data in this run
   is removed from `UserDefaults`, and only after the file holds what was found, and not at
   all when the file cannot be read or written.
4. **An unreadable file** (exists, read fails) is never overwritten and is
   retried on each access. A file that is readable but invalid starts
   empty and is replaced on the next write.
5. **Privacy manifest**: keep `NSPrivacyAccessedAPICategoryUserDefaults`
   with `CA92.1` on iOS. The migration's reads and removals ship in Release,
   and Apple requires a declaration for any use in the app's code. The
   reason text ("information that is only accessible to the app itself")
   still fits. Removing it would risk App Store Connect refusing the upload
   ("apps that don't describe their use of required reason API ... aren't
   accepted"). The Mac's entry is unchanged.
6. **Debug launch-argument overrides** (`earshot.debug.free-bytes*`) stay
   on `UserDefaults`' volatile argument domain: nothing is written.
7. **The exit switch**: a Debug-only Settings toggle stored in the
   preferences file. It is one-shot (disarmed before it waits), fires 2
   seconds after `BackgroundUploads.start` returns, holds a background task
   until `exit(0)`, and is started from the Home screen. Rejected: a launch
   argument (needs Xcode, whose debugger blocks the path) and a permanent
   Quit button (QA1561, and a second upload would quit again).
8. **Protection failure** of the `Settings` folder is logged and the app
   goes on, as for `Meetings` and `Uploads`.
9. **A fixed-text log line** on background session events is added, so U9
   can observe the relaunch in Console.

## Orchestrator additions

1. **Unreadable legacy store.** A first launch after an update can be a
   background relaunch before the first unlock since a reboot, when
   `UserDefaults` reads as empty. The migration must never remove a legacy key
   it did not read a value for in this run, including on the "nothing to move"
   path (this replaces 5.2 step 3's "remove every key"; step 5 now removes only
   the keys found as String or Data). Test:
   `PreferenceMigrationTests.legacyThatReadsEmptyIsNeverRemovedFrom`
   (`Fakes/UnreadableLegacyPreferences`: zero removals, no file). Because
   `PreferenceStore` reads only String and Data, a value of another type is not
   "read": it is neither copied nor removed
   (`valueOfAnotherTypeIsNeitherCopiedNorRemoved` replaces
   `valueOfAnotherTypeIsRemovedNotCopied`).
2. **`DebugExitSwitch.shared`** passes `wait: { await DebugExitSwitch.pause($0) }`
   (a `@MainActor` static method), because a closure awaiting a nonisolated
   async function in a static initializer fails in Swift 6.
