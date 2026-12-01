# Step 12: Setup and settings screens

No operator decision blocks this step. The operator is away, so the open
questions were decided by the orchestrator's rule (take the recommended
option) and are listed under "Orchestrator decisions (dark mode, 2026-11-30)"
at the end. The one the operator should know about:

- **No new entitlement.** Neither `.entitlements` file changes and the
  allowlist in `apps/ci/apple_config.py` keeps its keys. In particular there is
  no `keychain-access-groups`. If a Mac build run from Xcode cannot reach the
  data protection keychain (step 11's open question, device check D2), Save
  shows "earshot could not save the token in the Keychain (error -34018). This
  copy of earshot is not allowed to use the Keychain. Install earshot through
  TestFlight." and nothing is half saved. Device check D7 below records which
  case the operator's Mac is in; adding the entitlement stays the operator's
  call after that.

`apps/DESIGN.md` changes are listed in section 8.

## 1. Outcome

Both apps open on a first-run setup screen until earmark's address and a
token have been proved and stored, then on their (still placeholder) main
screen. Concretely:

- **EarshotCore** gains the decisions behind the screens, each tested on
  Linux: `SetupForm` (the setup screen's state: fields, check, save gating,
  stale results), `SetupService` (runs the step 09 check with an entered or a
  stored token, stores the token, then the preferences), `AppRouting` (which
  screen to show at launch and after a rejected token), `TokenRejectionWatch`
  (an `HTTPTransport` decorator that reports a 401 to an authenticated
  request), `SettingsEditor` (the settings draft and its save),
  `MeetingsFolderLocation` (the Mac folder chooser's start directory, display
  path, bookmark status), a `PreferenceStore` protocol that `UserDefaults`
  already satisfies, `StoredTokenState`, and a `hint` on `TokenStoreError`.
- **Shared** gains the `@Observable` view models (`AppModel`,
  `SetupViewModel`, `SettingsViewModel`), the SwiftUI views (`RootView`,
  `SetupView`, `SettingsView`, `MeetingsFolderView`), `AppServices`, the Mac
  `MeetingsFolderAccess` (NSOpenPanel and the security-scoped bookmark), and
  DEBUG-only test support (`MemoryTokenStore`, factories).
- **Both apps** show `RootView`. The iPhone opens settings from a toolbar
  button on the main screen; the Mac has a standard Settings scene (Cmd-,).
- Simulator and Mac tests drive the view models through `StubURLProtocol`
  (fake transport), `MemoryTokenStore` (fake token store) and a throwaway
  `UserDefaults` suite.

## 2. Findings

### The repository

- Step 09 provides `ServerAddress.parse`, `ConnectionCheck.run` (throws only
  `CancellationError`), `ConnectionFailure.message`, `EarshotSettings`
  (`validated()`, `encoded()`, `decode(_:)`) and `PreferenceKey`
  (`earshot.server-url`, `earshot.settings`,
  `earshot.meetings-folder-bookmark`). Step 11 provides `TokenStore`,
  `TokenStoreError` (`message`, operation and status only),
  `KeychainTokenStore`, `URLSessionTransport(protocolClasses:)`,
  `StubURLProtocol` (host-keyed, `.answer`, `.fail`, `.hang`, records
  headers) and `AppLogger.app(_:)`.
- `EarmarkToken.init?` trims whitespace and newlines and accepts only
  printable ASCII (0x21 to 0x7E); its `description` is redacted. Its value is
  internal; `withSecret` is the only way out.
- **App test code cannot import EarshotCore or name its types** (step 10,
  DESIGN 3). So a fake conforming to `TokenStore` cannot be written in a test
  file. It goes in `Shared/Sources` under `#if DEBUG` (CI's `xcodebuild test`
  builds Debug; the Release builds in `check-apple.sh` compile without it).
  View models expose Foundation-typed properties (`String`, `Bool`, `Int`) for
  tests; app enums (`AppScreen`) are fine to name.
- Both apps currently show `PlaceholderView` ("Not set up yet."). The Mac app
  has a `Window("earshot", id: "library")` and the capture spike window.
- `apps/ci/apple_config.py --check` scans every file under `apps/iOS`,
  `apps/macOS` and `apps/Shared` for `icloud|ubiquit|cloudkit` (any case),
  Swift for forbidden APIs, and refuses `print(`, `NSLog(`, `Logger(` and the
  like outside `OSLogSink.swift`. **Dead end:** do not touch NSOpenPanel's
  `canDownloadUbiquitousContents` (or write that word in a comment); the scan
  fails on it.
- `check_manifest` pins only the file-timestamp entry; extra
  `NSPrivacyAccessedAPITypes` entries pass. `test_apple_config.py` builds its
  own manifests, so adding an entry to the real manifests changes no Python
  test.

### Probes compiled here (Swift 6.0.3, Linux, `-swift-version 6`)

- A protocol `PreferenceStore: AnyObject` with `string(forKey:) -> String?`,
  `data(forKey:) -> Data?`, `set(_ value: Any?, forKey:)` and
  `removeObject(forKey:)`, plus `extension UserDefaults: PreferenceStore {}`
  with no body, compiles and works (set and read a string and `Data`, remove).
  These are UserDefaults' own method names on Apple platforms too, so the
  conformance needs no adapter. A class fake conforms the same way.
- A `Sendable, Equatable` struct with
  `public var address: String { didSet { if address != oldValue { generation += 1 } } }`
  compiles; assigning the same value leaves `generation` alone, a new value
  bumps it. Property observers fire through a SwiftUI binding's setter as
  well (it is a plain assignment), so edits invalidate the check without a
  separate method.
- `getpwuid(getuid())?.pointee.pw_dir` compiles under Swift 6 and gives the
  home directory (Glibc here; Darwin has the same POSIX call). In a sandboxed
  Mac app `FileManager.homeDirectoryForCurrentUser` is the container, so the
  real home comes from `getpwuid`. The sandbox part cannot be checked here
  (device check D6).

### Apple documentation (developer.apple.com, fetched as JSON)

- `URL.bookmarkData(options:includingResourceValuesForKeys:relativeTo:) throws -> Data`
  (macOS 10.10+). `NSURL.BookmarkCreationOptions.withSecurityScope`: "For use
  in an app that adopts App Sandbox ... can't be used in conjunction with
  either `minimalBookmark` or `suitableForBookmarkFile`."
- `URL(resolvingBookmarkData:options:relativeTo:bookmarkDataIsStale:) throws`:
  "To resolve a security-scoped bookmark to support App Sandbox, include the
  `withSecurityScope` option"; "To resolve an app-scoped bookmark, use a value
  of `nil`" for `relativeTo`; when `bookmarkDataIsStale` is true "Your app
  should create a new bookmark using the returned URL and use it in place of
  any stored copies".
- `startAccessingSecurityScopedResource() -> Bool`: needed before using a URL
  resolved from a security-scoped bookmark; "You must balance each call ...
  with a call to `stopAccessingSecurityScopedResource()`"; leaking access
  leaks kernel resources. So the app starts access once per resolved URL and
  stops it when the folder is replaced.
- `NSOpenPanel`: drawn out of process since macOS 10.15; "When the user
  chooses a file to open, macOS adds that file to the app's sandbox."
  Properties used: `canChooseDirectories`, `canChooseFiles`,
  `allowsMultipleSelection`, `urls`. From `NSSavePanel`: `directoryURL`
  ("The current directory shown in the panel"), `canCreateDirectories`,
  `prompt`, `message`, `runModal()`.
- SwiftUI's `fileImporter` gives security-scoped URLs and
  `fileDialogDefaultDirectory(_:)` (macOS 14+) sets its start directory, but
  a `fileDialogCustomizationID` would override it and there is no documented
  New Folder control. NSOpenPanel gives explicit control, so it is used.
- `NSPrivacyAccessedAPICategoryUserDefaults` covers `UserDefaults`. Reason
  `CA92.1`: "access user defaults to read and write information that is only
  accessible to the apps, app extensions, and App Clips that are members of
  the same App Group as the app itself." That is this app's use; both
  manifests gain it.
- Password AutoFill: the docs say new credentials are saved and strong
  passwords suggested in apps "that have an associated domain"; they do not
  say whether a save prompt can appear without one. The apps have no
  associated domain, no username field and set no `.password` content type
  on the token field. Device check D4 confirms that no save prompt appears.
- Step 10 (Apple DTS): `com.apple.security.files.bookmarks.app-scope` has no
  effect; app-scoped bookmarks work with user-selected read-write. Not added.
  D6 confirms the bookmark resolves after a relaunch.

### Not checkable here

Everything under `apps/Shared`, `apps/iOS`, `apps/macOS` (CI's macOS job is
the first compiler), the sandboxed open panel and bookmark, the Keychain on a
team-signed Mac build, and AutoFill behaviour. Planned from the documentation
above; section 7 lists the device checks.

## 3. Files

### EarshotCore (sandbox-tested)

| File | Purpose |
|---|---|
| `Sources/EarshotCore/PreferenceStore.swift` (new) | `PreferenceStore`, `extension UserDefaults: PreferenceStore {}`, `StoredConfiguration` readers. |
| `Sources/EarshotCore/SetupForm.swift` (new) | `SetupMode`, `TokenProblem`, `SetupIssue`, `SetupTokenSource`, `SetupCheckRequest`, `SetupStatus`, `SetupForm`. |
| `Sources/EarshotCore/SetupService.swift` (new) | `SetupService` (check, store token, store preferences), `StoredTokenState`. |
| `Sources/EarshotCore/AppRouting.swift` (new) | `AppPlatform`, `AppRoute`, `SetupNotice`, `AppRouting`. |
| `Sources/EarshotCore/TokenRejectionWatch.swift` (new) | `TokenRejectionWatch`, `EarmarkError.isTokenRejection`. |
| `Sources/EarshotCore/SettingsEditor.swift` (new) | `SettingsField`, `SettingsEditor`. |
| `Sources/EarshotCore/MeetingsFolderLocation.swift` (new) | `MeetingsFolderLocation`, `BookmarkResolution`, `MeetingsFolderStatus`. |
| `Sources/EarshotCore/TokenStore.swift` | Adds `TokenStoreError.missingEntitlement`, `.interactionNotAllowed` and `hint`. Nothing else. |
| `Tests/EarshotCoreTests/Fakes/FakeTokenStore.swift` (new) | Scripted token store. |
| `Tests/EarshotCoreTests/Fakes/MemoryPreferences.swift` (new) | In-memory `PreferenceStore`. |
| `Tests/EarshotCoreTests/SetupFormTests.swift` (new) | |
| `Tests/EarshotCoreTests/SetupServiceTests.swift` (new) | |
| `Tests/EarshotCoreTests/AppRoutingTests.swift` (new) | |
| `Tests/EarshotCoreTests/TokenRejectionWatchTests.swift` (new) | |
| `Tests/EarshotCoreTests/SettingsEditorTests.swift` (new) | |
| `Tests/EarshotCoreTests/MeetingsFolderLocationTests.swift` (new) | |
| `Tests/EarshotCoreTests/TokenStoreHintTests.swift` (new) | |

### Shared (CI compiles)

| File | Purpose |
|---|---|
| `Shared/Sources/AppServices.swift` (new) | `AppServices`, `AppPlatform.current`. |
| `Shared/Sources/AppModel.swift` (new) | `AppScreen`, `AppModel`. |
| `Shared/Sources/SetupViewModel.swift` (new) | `SetupViewModel`. |
| `Shared/Sources/SettingsViewModel.swift` (new) | `SettingsViewModel`. |
| `Shared/Sources/RootView.swift` (new) | Switches on `AppModel.route`; the ready screen (with the iPhone settings button). |
| `Shared/Sources/SetupView.swift` (new) | The setup and token form. |
| `Shared/Sources/SettingsView.swift` (new) | The settings form. |
| `Shared/Sources/MeetingsFolderView.swift` (new) | `#if os(macOS)`: the "choose the folder again" screen and the folder row used by setup and settings. |
| `Shared/Sources/MeetingsFolderAccess.swift` (new) | `#if os(macOS)`: NSOpenPanel, bookmark create, resolve, access. |
| `Shared/Sources/DebugSupport.swift` (new) | `#if DEBUG`: `MemoryTokenStore`, `AppServices.testing`, test hooks. |
| `Shared/Sources/PlaceholderView.swift` | "Not set up yet." becomes "earshot is set up." (only shown when ready). |
| `Shared/Tests/Support/TestServices.swift` (new) | Builds a stub host, a defaults suite and a `MemoryTokenStore`; tears them down. |
| `Shared/Tests/SetupViewModelTests.swift` (new) | |
| `Shared/Tests/AppModelTests.swift` (new) | |
| `Shared/Tests/SettingsViewModelTests.swift` (new) | |
| `Shared/Tests/PrivacyManifestTests.swift` (new) | |
| `iOS/Tests/PlatformExpectations.swift`, `macOS/Tests/PlatformExpectations.swift` | Add `needsMeetingsFolder` (iOS false, macOS true) and `showsRetention` (iOS true, macOS false). |

### Apps

| File | Change |
|---|---|
| `iOS/App/EarshotiOSApp.swift` | `@State private var model = AppModel(services: .live())`; `WindowGroup { RootView(model: model) }`. |
| `macOS/App/EarshotMacApp.swift` | Same model; the library `Window` shows `RootView(model:)`; adds `Settings { SettingsView(model: model.makeSettingsModel(), app: model) }`. The capture spike window and Debug menu are unchanged. |
| `iOS/App/PrivacyInfo.xcprivacy`, `macOS/App/PrivacyInfo.xcprivacy` | Add a `NSPrivacyAccessedAPICategoryUserDefaults` entry with reasons `[CA92.1]`. The file-timestamp entry is unchanged. |

### Docs

| File | Change |
|---|---|
| `apps/DESIGN.md` | Already edited by this plan (section 8). |

No change to `project.yml` (new files under `Shared/Sources` and
`Shared/Tests` join both targets), any `.entitlements` file, `Info.plist`,
`apps/ci/*`, the Makefile or `.github/`.

## 4. Interfaces

All EarshotCore types are `public`. Messages are exact text.

### 4.1 Preferences (`PreferenceStore.swift`)

```swift
/// The app's preferences. UserDefaults conforms as it is. Not Sendable: use
/// it on the main actor.
public protocol PreferenceStore: AnyObject {
    func string(forKey defaultName: String) -> String?
    func data(forKey defaultName: String) -> Data?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: PreferenceStore {}

public enum StoredConfiguration {
    /// PreferenceKey.serverURL text; nil when absent.
    public static func serverURLText(in p: any PreferenceStore) -> String?
    /// EarmarkEndpoint(string:) of that text; nil when absent or it no longer parses.
    public static func endpoint(in p: any PreferenceStore) -> EarmarkEndpoint?
    /// EarshotSettings.decode(p.data(forKey: PreferenceKey.settings)).
    public static func settings(in p: any PreferenceStore) -> EarshotSettings
    /// p.data(forKey: PreferenceKey.meetingsFolderBookmark).
    public static func meetingsFolderBookmark(in p: any PreferenceStore) -> Data?
}
```

### 4.2 Setup form (`SetupForm.swift`)

```swift
public enum SetupMode: String, Sendable, CaseIterable {
    case firstRun       // address and token; on the Mac also the meetings folder
    case replaceToken   // token only; the address is the stored one, read-only
    case changeServer   // address and token; a blank token keeps the stored one
}

public enum TokenProblem: Error, Sendable, Equatable, CaseIterable {
    case empty     // "Enter the token from the operator."
    case invalid   // "This is not a valid token. Copy it again from the operator's message."
    public var message: String { get }
}

public enum SetupIssue: Error, Sendable, Equatable {
    case address(ServerAddressProblem)   // problem.message
    case token(TokenProblem)             // problem.message
    case connection(ConnectionFailure)   // failure.message
    case keychain(TokenStoreError)       // error.message, then " " + hint when there is one
    case meetingsFolderNotWritable       // "earshot cannot write to this folder. Choose another one."
    case meetingsFolderNotKept           // "earshot could not keep access to this folder. Choose it again."
    public var message: String { get }
}

public enum SetupTokenSource: Sendable, Equatable {
    case entered(EarmarkToken)
    case stored                          // read from the TokenStore when checking
}

public struct SetupCheckRequest: Sendable, Equatable {
    public let endpoint: EarmarkEndpoint
    public let token: SetupTokenSource
    public let generation: Int           // the form's generation when it began
}

public enum SetupStatus: Sendable, Equatable {
    case editing                                       // nothing proved since the last edit
    case checking(SetupCheckRequest)
    case accepted(SetupCheckRequest, ConnectionInfo)
    case failed(SetupIssue)
}

public struct SetupForm: Sendable, Equatable, CustomStringConvertible, CustomReflectable {
    public static let acceptedMessage = "earmark accepted the address and the token."

    public let mode: SetupMode
    public let platform: AppPlatform
    public let hasStoredToken: Bool
    /// Any change to a different value bumps `generation` and sets status .editing
    /// (and clears saveIssue).
    public var addressText: String { get set }
    public var tokenText: String { get set }
    public private(set) var status: SetupStatus
    public private(set) var generation: Int
    /// The last Save failure; cleared by an edit, a new check or a folder choice.
    public private(set) var saveIssue: SetupIssue?
    /// Display path and bookmark of the chosen folder (Mac). Does not touch the check.
    public private(set) var meetingsFolderPath: String?
    public private(set) var meetingsFolderBookmark: Data?

    /// firstRun: address = storedAddress ?? "", token "".
    /// replaceToken and changeServer: address = storedAddress ?? "", token "".
    /// meetingsFolderPath/Bookmark start nil.
    public init(mode: SetupMode, platform: AppPlatform, storedAddress: String?, hasStoredToken: Bool)

    /// mode != .replaceToken, or there is no stored address.
    public var isAddressEditable: Bool { get }
    /// mode == .changeServer && hasStoredToken.
    public var isTokenOptional: Bool { get }
    /// platform == .mac && mode == .firstRun.
    public var needsMeetingsFolder: Bool { get }
    /// status is not .checking.
    public var canCheck: Bool { get }
    /// status is .accepted, and (!needsMeetingsFolder || meetingsFolderBookmark != nil).
    public var canSave: Bool { get }
    /// The accepted request when canSave, else nil.
    public var readyToSave: SetupCheckRequest? { get }
    /// saveIssue?.message, else the .failed issue's message, else nil.
    public var message: String? { get }
    /// acceptedMessage while .accepted and there is no saveIssue, else nil.
    public var acceptedText: String? { get }

    /// Validates the fields (address first, then token), bumps nothing.
    /// Problem: status = .failed(issue), returns nil, nothing to send.
    /// Otherwise status = .checking(request) and returns it.
    public mutating func beginCheck() -> SetupCheckRequest?
    /// Ignored unless status is .checking(request) with this request.
    /// .success(info) -> .accepted(request, info); .failure(issue) -> .failed(issue).
    public mutating func finishCheck(_ request: SetupCheckRequest, result: Result<ConnectionInfo, SetupIssue>)
    /// Cancellation: back to .editing if still checking this request.
    public mutating func cancelCheck(_ request: SetupCheckRequest)
    public mutating func chooseMeetingsFolder(path: String, bookmark: Data)
    public mutating func meetingsFolderFailed(_ issue: SetupIssue)   // sets saveIssue
    public mutating func saveFailed(_ issue: SetupIssue)             // sets saveIssue; status unchanged
    /// After a successful save: tokenText = "" without invalidating (status stays).
    public mutating func didSave()

    /// "SetupForm(mode: <raw>, address: <addressText>, token: [redacted] or [empty], status: <case name>)".
    public var description: String { get }
    public var customMirror: Mirror { get }   // same fields; token shown as [redacted]
}
```

Token source in `beginCheck`: `tokenText` trimmed of whitespace and newlines
is empty and `isTokenOptional` gives `.stored`; empty otherwise gives
`.token(.empty)`; `EarmarkToken(tokenText)` nil gives `.token(.invalid)`;
else `.entered(token)`. Address: `ServerAddress.parse(addressText)`, a
failure gives `.address(problem)`.

### 4.3 Setup service (`SetupService.swift`)

```swift
public enum StoredTokenState: Sendable, Equatable {
    case present
    case absent
    case unreadable(TokenStoreError)
    /// Blocks (Keychain): call off the main actor. A non-TokenStoreError
    /// becomes TokenStoreError(operation: .read, status: 0).
    public static func read(from store: any TokenStore) -> StoredTokenState
}

public struct SetupService: Sendable {
    public init(transport: any HTTPTransport, tokenStore: any TokenStore,
                makeProbeID: @escaping @Sendable () -> JobID = ConnectionCheck.randomProbeID)

    /// .stored: reads the store first; nil -> .failure(.token(.empty)) and a
    /// throw -> .failure(.keychain(error)), both before any request.
    /// Then ConnectionCheck.run: .accepted(info) -> .success(info),
    /// .failed(f) -> .failure(.connection(f)). Throws only CancellationError.
    public func check(_ request: SetupCheckRequest) async throws -> Result<ConnectionInfo, SetupIssue>

    /// .entered(token): tokenStore.save(token). .stored: nothing.
    /// Throws SetupIssue.keychain(TokenStoreError) (a non-TokenStoreError
    /// becomes status 0, operation .save). Async so the Keychain call runs off
    /// the main actor.
    public func storeToken(for request: SetupCheckRequest) async throws

    /// Writes the bookmark (only when non-nil) under meetingsFolderBookmark,
    /// then endpoint.description under serverURL. Never writes a token.
    public static func storePreferences(endpoint: EarmarkEndpoint, meetingsFolderBookmark: Data?,
                                        in preferences: any PreferenceStore)
}
```

### 4.4 Routing (`AppRouting.swift`)

```swift
public enum AppPlatform: String, Sendable, CaseIterable { case iPhone, mac }

public enum SetupNotice: Sendable, Equatable {
    case tokenMissing                     // "No earmark token is stored on this device. Enter your token."
    case tokenRejected                    // "earmark no longer accepts the stored token. Enter a new one from the operator."
    case keychainUnavailable(TokenStoreError)   // error.message, then " " + hint when there is one
    case meetingsFolderMissing            // "Choose the folder where earshot keeps your meetings."
    case meetingsFolderUnavailable        // "earshot can no longer open the meetings folder. It may have been moved or deleted. Choose it again."
    public var message: String { get }
}

public enum AppRoute: Sendable, Equatable {
    case loading
    case setup(SetupMode, notice: SetupNotice?)
    case chooseMeetingsFolder(notice: SetupNotice)
    case ready
}

public enum AppRouting {
    /// In order:
    /// 1. serverURLText nil, or EarmarkEndpoint(string:) nil -> .setup(.firstRun, notice: nil)
    /// 2. token .unreadable(e) -> .setup(.replaceToken, notice: .keychainUnavailable(e))
    /// 3. token .absent -> .setup(.replaceToken, notice: .tokenMissing)
    /// 4. folder .notChosen -> .chooseMeetingsFolder(notice: .meetingsFolderMissing)
    ///    folder .unavailable -> .chooseMeetingsFolder(notice: .meetingsFolderUnavailable)
    /// 5. .ready (folder .notNeeded or .available)
    public static func launch(serverURLText: String?, token: StoredTokenState,
                              meetingsFolder: MeetingsFolderStatus) -> AppRoute

    /// .loading, .ready, .chooseMeetingsFolder -> .setup(.replaceToken, notice: .tokenRejected).
    /// Any .setup route is returned unchanged (the user is already there, or
    /// has no server yet).
    public static func afterTokenRejected(_ current: AppRoute) -> AppRoute
}
```

### 4.5 401 watch (`TokenRejectionWatch.swift`)

```swift
public struct TokenRejectionWatch: HTTPTransport {
    public init(wrapping base: any HTTPTransport, onRejected: @escaping @Sendable () async -> Void)
    /// Forwards to base. When isTokenRejection, awaits onRejected() before
    /// returning the response unchanged. Errors pass through; onRejected not called.
    public func send(_ request: HTTPRequest) async throws -> HTTPResponse
    /// response.status == 401 && request.headers["Authorization"] != nil.
    public static func isTokenRejection(request: HTTPRequest, response: HTTPResponse) -> Bool
}

extension EarmarkError {
    /// reason == .unauthorized. For answers that do not pass through a
    /// transport (background uploads, step 14).
    public var isTokenRejection: Bool { get }
}
```

### 4.6 Settings (`SettingsEditor.swift`)

```swift
public enum SettingsField: String, Sendable, CaseIterable {
    case userName, glossary, language, defaultContext, audioRetentionDays
    /// iPhone: all five, in this order. Mac: all but audioRetentionDays.
    public static func fields(on platform: AppPlatform) -> [SettingsField]
}

public struct SettingsEditor: Sendable, Equatable {
    /// WhisperLanguage.codes sorted ascending (100 codes).
    public static let languageChoices: [String]

    public private(set) var saved: EarshotSettings
    /// Any change clears `problem`.
    public var draft: EarshotSettings { get set }
    public private(set) var problem: SettingsProblem?

    public init(saved: EarshotSettings)          // draft = saved, problem nil
    /// draft != saved.
    public var hasChanges: Bool { get }
    public var message: String? { get }          // problem?.message

    /// draft.validated(): on failure sets problem, writes nothing, returns false.
    /// On success writes validated.encoded() under PreferenceKey.settings,
    /// sets saved and draft to the validated value, returns true. Touches no other key.
    public mutating func save(to preferences: any PreferenceStore) -> Bool
    public mutating func revert()                // draft = saved, problem nil
}
```

### 4.7 Meetings folder (`MeetingsFolderLocation.swift`)

```swift
public enum BookmarkResolution: Sendable, Equatable {
    case resolved(isStale: Bool, accessGranted: Bool)
    case failed                                  // resolving threw
}

public enum MeetingsFolderStatus: Sendable, Equatable {
    case notNeeded      // iPhone
    case notChosen      // Mac, no bookmark stored
    case available
    case unavailable    // the bookmark did not resolve, or access was refused
    /// Mac: bookmark nil -> .notChosen; resolution .failed or accessGranted false
    /// -> .unavailable; else .available. iPhone: .notNeeded whatever is given.
    public static func from(platform: AppPlatform, bookmark: Data?, resolution: BookmarkResolution?) -> MeetingsFolderStatus
}

public enum MeetingsFolderLocation {
    public static let defaultRelativePath = "Notes/meetings"
    /// home/Notes/meetings.
    public static func defaultFolder(home: URL) -> URL
    /// home/Notes/meetings when isDirectory says so, else home/Notes when it
    /// does, else home.
    public static func panelStartDirectory(home: URL, isDirectory: (URL) -> Bool) -> URL
    /// "~" + the rest when the standardized path is home or under it (whole
    /// path components), else the full path.
    public static func displayPath(_ folder: URL, home: URL) -> String
    /// resolution is .resolved(isStale: true, accessGranted: true).
    public static func needsBookmarkRefresh(_ resolution: BookmarkResolution) -> Bool
}
```

### 4.8 `TokenStoreError` additions (`TokenStore.swift`)

```swift
extension TokenStoreError {
    public static let missingEntitlement: Int32 = -34018    // errSecMissingEntitlement
    public static let interactionNotAllowed: Int32 = -25308 // errSecInteractionNotAllowed
    /// -34018: "This copy of earshot is not allowed to use the Keychain. Install earshot through TestFlight."
    /// -25308: "Unlock this device, then try again."
    /// Otherwise nil.
    public var hint: String? { get }
}
```

### 4.9 Shared (app layer)

```swift
extension AppPlatform { static var current: AppPlatform }   // #if os(iOS) .iPhone #else .mac

@MainActor struct AppServices {
    let platform: AppPlatform
    let transport: any HTTPTransport     // URLSessionTransport(); the setup check uses it directly
    let tokenStore: any TokenStore       // KeychainTokenStore()
    let preferences: UserDefaults        // .standard
    #if os(macOS)
    let meetingsFolder: MeetingsFolderAccess
    #endif
    static func live() -> AppServices
}

enum AppScreen: Equatable { case loading, setup, chooseMeetingsFolder, ready }

@MainActor @Observable final class AppModel {
    private(set) var route: AppRoute = .loading
    let services: AppServices
    init(services: AppServices)

    var screen: AppScreen { get }          // from route
    var setupModeName: String? { get }     // SetupMode.rawValue when route is .setup
    var noticeText: String? { get }        // the route's notice message

    /// TokenRejectionWatch(wrapping: services.transport) { [weak self] in await self?.tokenRejected() }.
    /// Every later earmark client (steps 14, 15, 20, 21) is built on this.
    var earmarkTransport: any HTTPTransport { get }

    /// Reads the server URL, StoredTokenState.read off the main actor
    /// (Task.detached), and on the Mac services.meetingsFolder.restore();
    /// sets route = AppRouting.launch(...).
    func launch() async
    /// route = AppRouting.afterTokenRejected(route).
    func tokenRejected()
    /// A SetupViewModel for `mode` (default: the route's mode, else .firstRun),
    /// with the route's notice, whose onSaved calls launch().
    func makeSetupModel(mode: SetupMode? = nil) -> SetupViewModel
    func makeSettingsModel() -> SettingsViewModel
}

@MainActor @Observable final class SetupViewModel {
    init(mode: SetupMode, services: AppServices, notice: SetupNotice?, hasStoredToken: Bool,
         onSaved: @escaping @MainActor () async -> Void)
    var addressText: String { get set }     // form.addressText
    var tokenText: String { get set }       // form.tokenText
    var isAddressEditable: Bool { get }
    var isTokenOptional: Bool { get }
    var needsMeetingsFolder: Bool { get }
    var meetingsFolderPath: String? { get }
    private(set) var isSaving: Bool
    var isChecking: Bool { get }            // status is .checking
    var canCheck: Bool { get }
    var canSave: Bool { get }               // form.canSave && !isSaving
    var message: String? { get }
    var acceptedText: String? { get }
    var noticeText: String? { get }
    func check() async                      // beginCheck; await service.check; finishCheck (cancelCheck on CancellationError)
    func save() async -> Bool               // readyToSave; await storeToken; storePreferences; didSave; await onSaved()
    #if os(macOS)
    func chooseMeetingsFolder()             // services.meetingsFolder.choose() -> form.chooseMeetingsFolder / meetingsFolderFailed
    #endif
}

@MainActor @Observable final class SettingsViewModel {
    init(services: AppServices)
    var serverText: String { get }          // stored URL text, or "Not set up"
    private(set) var tokenStatusText: String  // see 5.4
    private(set) var hasStoredToken: Bool
    var userName: String { get set }        // editor.draft fields
    var glossary: String { get set }
    var languageCode: String? { get set }   // nil = detect
    var defaultContextName: String? { get set }  // "business", "personal", nil = the meetings folder itself
    var audioRetentionDays: Int { get set }
    var showsRetention: Bool { get }        // SettingsField.fields(on: platform) contains .audioRetentionDays
    var showsMeetingsFolder: Bool { get }   // platform == .mac
    var meetingsFolderPath: String? { get } // Mac: displayPath of the current folder
    var hasChanges: Bool { get }
    var message: String? { get }
    func load() async                       // StoredTokenState.read off main; editor from StoredConfiguration.settings
    func save() -> Bool
    func revert()
    #if os(macOS)
    func changeMeetingsFolder()             // choose; on success store bookmark and restore()
    #endif
}
```

```swift
#if os(macOS)
@MainActor final class MeetingsFolderAccess {
    init(preferences: UserDefaults)
    /// The resolved folder with access started, held for the process.
    private(set) var current: URL?
    /// Resolves the stored bookmark (.withSecurityScope, relativeTo nil),
    /// stops access to the previous `current`, starts access, replaces a stale
    /// bookmark (MeetingsFolderLocation.needsBookmarkRefresh), and returns
    /// MeetingsFolderStatus.from(platform: .mac, ...).
    func restore() -> MeetingsFolderStatus
    enum Choice { case chosen(url: URL, path: String, bookmark: Data), failed(SetupIssue) }
    /// NSOpenPanel: canChooseDirectories true, canChooseFiles false,
    /// allowsMultipleSelection false, canCreateDirectories true, prompt "Choose",
    /// message "Choose the folder where earshot keeps your meetings. The command-line tool uses ~/Notes/meetings.",
    /// directoryURL = MeetingsFolderLocation.panelStartDirectory(home: realHome, isDirectory: FileManager check).
    /// runModal(); nil on cancel. Then start access, check
    /// FileManager.isWritableFile (else .failed(.meetingsFolderNotWritable)),
    /// bookmarkData(options: .withSecurityScope) (a throw gives
    /// .failed(.meetingsFolderNotKept)), stop access if started.
    func choose() -> Choice?
    /// Writes the bookmark under PreferenceKey.meetingsFolderBookmark, then restore().
    func store(bookmark: Data) -> MeetingsFolderStatus
    /// getpwuid(getuid()).pw_dir, else FileManager.default.homeDirectoryForCurrentUser.
    static func realHomeDirectory() -> URL
}
#endif
```

```swift
#if DEBUG
/// In-memory TokenStore for tests. Optional failing statuses per operation.
final class MemoryTokenStore: TokenStore, @unchecked Sendable {   // NSLock inside
    init(storedText: String? = nil, readFailure: Int32? = nil, saveFailure: Int32? = nil)
    var storedText: String? { get }        // the token text, for test assertions only
    var saveCount: Int { get }
}
extension AppServices {
    /// URLSessionTransport(protocolClasses: [StubURLProtocol-like classes]), the
    /// given store and defaults, platform .current. On the Mac a
    /// MeetingsFolderAccess on the same defaults.
    static func testing(protocolClasses: [AnyClass], defaults: UserDefaults,
                        tokenStore: MemoryTokenStore) -> AppServices
}
extension AppModel {
    /// Sends GET url through earmarkTransport, with "Authorization: Bearer <token>"
    /// when token is non-nil. Returns the status, or nil when nothing came back.
    func sendForTesting(url: URL, token: String?) async -> Int?
}
extension SetupViewModel {
    /// Mac: as if the panel returned this folder.
    func chooseMeetingsFolderForTesting(path: String, bookmark: Data)
}
#endif
```

`StubURLProtocol` lives in the test bundle, so `testing` takes `[AnyClass]`
and the test passes `[StubURLProtocol.self]`.

### 4.10 Views (right by reading; CI compiles)

- `RootView(model: AppModel)`: `.task { await model.launch() }`; switch on
  `model.route`: `.loading` a `ProgressView`; `.setup` a `SetupView` built
  from `model.makeSetupModel()`, held in `@State` and rebuilt whenever
  `model.route` changes (`.onChange(of: model.route)`), so a new route never
  shows an old form;
  `.chooseMeetingsFolder` the `MeetingsFolderView` (Mac only; the iPhone never
  gets this route); `.ready` the `PlaceholderView`, inside a
  `NavigationStack` on the iPhone with a toolbar button (SF Symbol `gear`,
  label "Settings") presenting `SettingsView` in a sheet.
- `SetupView(model: SetupViewModel)`: a `Form`.
  - Notice text, when any, at the top.
  - "earmark address": `TextField("https://earmark.example.invalid", text:)`
    when editable, else `Text(addressText)`. iPhone: `.keyboardType(.URL)`,
    `.textContentType(.URL)`, `.textInputAutocapitalization(.never)`;
    both: `.autocorrectionDisabled()`.
  - "Token": `SecureField("Token from the operator", text: $model.tokenText)`
    (placeholder "Leave empty to keep the stored token" when
    `isTokenOptional`), `.textInputAutocapitalization(.never)` on the iPhone,
    `.autocorrectionDisabled()`, `.privacySensitive()`. No `.textContentType`.
  - Mac first run: folder row (path or "Not chosen", button "Choose\u{2026}").
  - "Check" button (`canCheck`), a `ProgressView` while checking, the
    accepted line, the message (plain `Text`, red), and "Save" (`canSave`).
  - The Check button starts a `Task { await model.check() }` kept in
    `@State`; `onDisappear` cancels it, which `check()` turns into
    `cancelCheck`.
- `SettingsView(model: SettingsViewModel, app: AppModel)`: sections
  "earmark" (address text, "Change\u{2026}" opening `SetupView` for
  `.changeServer` in a sheet; token status text, "Replace\u{2026}" opening
  `.replaceToken`), "You" (name `TextField`, glossary `TextEditor`, language
  `Picker` with "Detect automatically" for nil then each code shown as
  `Locale.current.localizedString(forLanguageCode:) ?? code` followed by
  ` (code)`, default context `Picker` "Business", "Personal", "Meetings
  folder itself"), "Audio" (iPhone only: `Stepper` 0 to 3650 with a number
  `TextField`, footnote "0 keeps audio forever."), "Meetings folder" (Mac
  only: path and "Change\u{2026}"), then the message and "Revert" and "Save"
  (enabled by `hasChanges`). After a setup sheet saves: `await model.load()`
  and `await app.launch()`.
- All text from earmark (none is shown in this step) and all user text are
  plain `Text`. No `.textSelection` needed.

## 5. Behaviour and edge cases

### 5.1 Setup

- **Save only after a passing check** of exactly the current fields. An edit
  that changes either field (through the binding's setter) bumps
  `generation`, sets `.editing`, and hides the accepted line. Re-typing the
  same value does not.
- **Stale results.** The user may edit while the check runs. `finishCheck`
  applies a result only when the status is still `.checking` with that very
  request, so a late answer for an old address never enables Save.
- **Address problems and token problems are shown without sending
  anything**: `beginCheck` validates first.
- **Each failure has its own message**: the six `ServerAddressProblem`
  messages, two `TokenProblem`, five `ConnectionFailure`, and Keychain
  errors with hints. None quotes the address, the token or earmark's text.
- **The whoami label is not shown** (step 24). The accepted line is fixed
  text.
- **Save order:** `storeToken` (Keychain) first. If it throws, `saveIssue`
  is set, Save stays enabled (the check still holds, the user may retry), and
  no preference is written. Then `storePreferences` writes the bookmark (Mac
  first run) and last the server URL. Then `didSave()` clears the token text,
  and `onSaved` re-runs `AppModel.launch()`, which re-reads everything.
- **Change server with a blank token** checks and keeps the stored token.
  If the store has none, the token problem "Enter the token from the
  operator." appears; if the store cannot be read, the Keychain message.
- **Replace token**: the stored address is shown read-only and saved again
  unchanged.
- **Reinstall.** iOS keeps Keychain items across a reinstall while
  preferences are wiped, so a reinstalled app shows first-run setup and its
  Save replaces the old token. Nothing special is needed.
- **No token in preferences, logs or errors.** The form's `description` and
  mirror redact the token. `SetupIssue` and notices carry statuses only. Log
  lines (through `AppLogger.app("setup")`) are fixed text plus statuses:
  "setup check started", "setup check finished: accepted \(Bool)",
  "token save failed: \(Int32)", "setup saved".

### 5.2 Launch and routing

- Launch reads the token with `StoredTokenState.read` inside
  `Task.detached` (Keychain calls block). A read failure is a notice on the
  token screen, never a crash or a `fatalError`. On a Mac build without the
  app ID entitlement this is -34018 with the TestFlight hint.
- A stored URL that no longer parses (a later rule change) is first-run
  setup, with the old text prefilled.
- The Mac routes to the folder chooser only after server and token are fine.
  The iPhone never gets `.chooseMeetingsFolder`.
- `AppModel.launch()` is idempotent; it is called at start, after setup
  saves, and after a folder is chosen.

### 5.3 401

- `TokenRejectionWatch` reports only a 401 to a request that carried
  `Authorization`. `/healthz` never carries it, so a proxy's 401 there is
  not a token problem. 403 (a person's token outside `/v1`) and 404 are not.
- `onRejected` is awaited before the response is returned, so the route has
  changed by the time the caller sees the 401. Tests need no wait.
- Repeated 401s while already on a setup route change nothing, so a user
  typing a new token is not interrupted.
- The setup check uses `services.transport` (unwatched): its 401 is the
  "did not accept this token" message on the same screen.
- Background uploads (step 14) do not pass through a transport; step 14
  calls `tokenRejected()` when `UploadRecord.notAccepted(e)` has
  `e.isTokenRejection`.

### 5.4 Settings

- Token status text: present "A token is stored on this device.", absent
  "No token is stored on this device.", unreadable the
  `SetupNotice.keychainUnavailable` message. The value is never read into
  the view model beyond `StoredTokenState.read` (which discards it).
- Edits go to `draft`; Save validates (name stripped of Python whitespace,
  language code checked, retention 0 to 3650) and writes only
  `earshot.settings`. A refusal shows the `SettingsProblem` message and
  writes nothing. Typing a name with a trailing space is not fought with,
  because stripping happens on Save.
- Retention is shown on the iPhone only; the Mac keeps whatever is stored
  (default 14) because `save` writes the whole validated draft that started
  from the stored value.
- Default context offers business, personal and the meetings folder itself
  (nil), on both platforms.

### 5.5 Meetings folder (Mac)

- The panel opens at the real `~/Notes/meetings` (from `getpwuid`), else
  `~/Notes`, else home. The sandbox may refuse to stat paths outside the
  container; then the start falls back to home (D6 checks the real
  behaviour).
- A chosen folder must be writable; else "earshot cannot write to this
  folder. Choose another one." Bookmark creation failure gives "earshot could
  not keep access to this folder. Choose it again."
- The bookmark is app-scoped (`relativeTo: nil`) with `.withSecurityScope`,
  never `.minimalBookmark` or `.suitableForBookmarkFile`. Access is started
  once per resolved URL and held for the life of the process (step 19 writes
  recordings there); the previous URL's access is stopped first.
- A stale bookmark that resolved with access is re-created from the resolved
  URL and stored. A failed refresh keeps the old data and the folder stays
  available this session.
- The path is shown in the UI only, never logged.
- Never call `DeviceFileProtection` or set backup exclusion on the Mac
  meetings folder (DESIGN 4.7).

### 5.6 Platform and privacy

- No `.textContentType(.password)` or `.username` anywhere, no associated
  domains: the token is not offered to Password AutoFill.
- Both privacy manifests declare UserDefaults with `CA92.1` only.
- Nothing names the cloud sync services, not even in comments (the scan).

## 6. Tests

Core tests: Swift Testing in `Tests/EarshotCoreTests`, no sockets, no sleeps.
Fakes in `Tests/EarshotCoreTests/Fakes`:

- `FakeTokenStore` (`final class`, `@unchecked Sendable`, NSLock): scripted
  stored token (`EarmarkToken?`), optional `TokenStoreError` per operation,
  records `saved: [EarmarkToken]`, `readCount`, `deleteCount`.
- `MemoryPreferences` (`final class: PreferenceStore`): a dictionary;
  `values` exposed for assertions.

Existing `FakeTransport`, `ConnectionScript`, `TestEnv` are reused unchanged.

App tests: Swift Testing in `Shared/Tests`, `@MainActor`, suites
`.serialized`, `@testable import EarshotiOS`/`EarshotMac` under `#if os`,
no `import EarshotCore`. `Shared/Tests/Support/TestServices.swift` makes a
unique stub host under `earmark.example.invalid`, a
`UserDefaults(suiteName: "earshot.tests.<UUID>")` removed with
`removePersistentDomain(forName:)` at the end, a `MemoryTokenStore`, and
`AppServices.testing(protocolClasses: [StubURLProtocol.self], ...)`. A
healthy script answers `/healthz` 200 `{"status": "ok"}` and `/v1/whoami`
200 `{"label": "alex", "api_version": "1.3"}`.

### 6.1 Brief criteria

| Criterion | Tests |
|---|---|
| First launch with no stored server shows setup | Core `AppRoutingTests.noServerShowsFirstRun` (nil, `""`, `http://earmark.example.invalid` → `.setup(.firstRun, notice: nil)` whatever the token and folder state). App `AppModelTests.launchWithoutServerShowsSetup` (empty defaults → `screen == .setup`, `setupModeName == "firstRun"`). |
| Save is possible only after the step 09 check passes | Core `SetupFormTests.cannotSaveBeforeCheck`, `acceptedEnablesSave`, `editingAfterCheckDisablesSave` (address edit and token edit each; assigning the same text keeps Save), `staleResultIgnored` (begin, edit, finish with the old request → `.editing`, no Save), `failedCheckKeepsSaveDisabled`. App `SetupViewModelTests.checkThenSave` (`canSave` false before, true after `check()` against the healthy stub; stub saw `GET /healthz` then `GET /v1/whoami`) and `editingAfterCheckDisablesSave`. |
| Each failure shows its own plain message | Core `SetupFormTests.eachFailureShowsItsMessage` (arguments: every `ConnectionFailure` case → `message == failure.message`), `addressProblemsNeedNoRequest` (each refused address from step 09's table → `.address(p)`, `beginCheck` nil, message `p.message`), `tokenProblems` (`""`, `"   "` → `.empty`; `"tok en"`, `"t\u{f6}ken"` → `.invalid`), `SetupServiceTests.issueMessagesDistinct` (all `SetupIssue` and `SetupNotice` messages non-empty, distinct, no `—`, none containing `TestEnv.tokenText` or the address). App `SetupViewModelTests.failuresShowPlainMessages` (stub fails `/healthz` with `URLError(.cannotFindHost)` → message starts "Could not reach earmark"; whoami 401 → "earmark did not accept this token. Check it, or ask the operator for a new one."). |
| The token field is a secure field | Read by the verifier: `SetupView.swift` uses `SecureField` for the token and has no `TextField` bound to `tokenText` (section 7 grep). |
| After saving, the token is only in the Keychain | Core `SetupServiceTests.storeTokenWritesOnlyTheStore` (`.entered` → `FakeTokenStore.saved == [token]`), `storePreferencesNeverWritesToken` (`MemoryPreferences.values` has exactly `earshot.server-url` (and the bookmark when given); no value, as text or UTF-8 data, contains `TestEnv.tokenText`), `SetupFormTests.descriptionRedactsToken` (`"\(form)"` and `String(reflecting:)` and `dump` output lack the token text). App `SetupViewModelTests.checkThenSave` (after `save()`: `MemoryTokenStore.storedText == token`; the suite's `persistentDomain` holds `earshot.server-url` equal to the normalized URL and no value containing the token; `tokenText == ""`). |
| Settings shows that a token is stored, never its value, and offers Replace | App `SettingsViewModelTests.showsTokenStoredNeverValue` (store with a token → `tokenStatusText == "A token is stored on this device."`, `hasStoredToken`; no string property of the model contains the token; empty store → "No token is stored on this device."). Core `StoredTokenStateTests` cases in `SetupServiceTests.storedTokenState` (present, absent, unreadable, non-TokenStoreError → status 0). Replace: `AppModelTests.replaceTokenModeKeepsAddress` (`makeSetupModel(mode: .replaceToken)` → `isAddressEditable == false`, `addressText` is the stored URL) and Core `SetupFormTests.replaceTokenKeepsStoredAddress`. The button itself: read in `SettingsView.swift`. |
| Settings edits name, glossary, language, default context and retention days | Core `SettingsEditorTests.saveValidatesAndStores` (draft `"  Alex "`, glossary `"a, b"`, `"EN"`, `.personal`, 30 → stored JSON decodes to `"Alex"`, `"a, b"`, `"en"`, `.personal`, 30; `earshot.server-url` untouched), `refusalWritesNothing` (3651 days and `"xx"` language → message, `values` unchanged, `saved` unchanged), `revertRestores`, `hasChanges`, `languageChoicesAreContractCodes` (100, sorted, as a set equal to `WhisperLanguage.codes`), `fieldsPerPlatform`. App `SettingsViewModelTests.savesSettingsAsJSON` (set the five properties, `save()` → the suite's `earshot.settings` data parsed with `JSONSerialization` has `user_name` "Alex", `language` "en", `default_context` "personal", `audio_retention_days` 30, glossary as set), `retentionShownPerPlatform` (`showsRetention == PlatformExpectations.showsRetention`). |
| Mac setup asks for the meetings folder with an open panel starting at `~/Notes/meetings` and stores a security-scoped bookmark | Core `MeetingsFolderLocationTests.panelStartDirectory` (all three fallbacks), `defaultFolderIsNotesMeetings`, `displayPathAbbreviatesHome` (`/Users/alex/Notes/meetings` → `~/Notes/meetings`; `/Users/alexander/x` stays full; home itself → `~`), `folderStatus` (every row of 4.7), `needsBookmarkRefresh`; `SetupFormTests.macFirstRunNeedsMeetingsFolder` (Mac first run: accepted but no folder → no Save; after `chooseMeetingsFolder` → Save; iPhone and other modes never need it); `SetupServiceTests.storePreferencesWritesBookmarkBeforeURL` (bookmark under `earshot.meetings-folder-bookmark`; a nil bookmark leaves an existing one). App (macOS only) `SetupViewModelTests.macSaveStoresBookmark` (via `chooseMeetingsFolderForTesting`; defaults hold the bookmark bytes) and `AppModelTests.macMissingOrBrokenBookmarkAsksForFolder` (no bookmark → `.chooseMeetingsFolder` with "Choose the folder where earshot keeps your meetings."; garbage bookmark bytes → the "can no longer open" notice). The panel and real bookmark: device check D6. |
| A 401 from any later request routes the user back to the token screen | Core `TokenRejectionWatchTests.authorized401Reports` (once; response returned unchanged), `unauthenticated401Ignored`, `otherStatusesIgnored` (200, 403, 404, 500, 503), `errorsPassThrough`, `reportCompletesBeforeReturn`, `earmarkErrorIsTokenRejection`; `AppRoutingTests.tokenRejectedRoutesToTokenScreen` (`.ready`, `.loading`, both folder routes → `.setup(.replaceToken, notice: .tokenRejected)`; every `.setup` route unchanged). App `AppModelTests.rejectedTokenRoutesToTokenScreen` (ready state; `sendForTesting` with a token against a stub answering 401 → after the await, `screen == .setup`, `setupModeName == "replaceToken"`, `noticeText` is the rejected notice), `unauthenticated401DoesNotRoute` (same without a token → still ready). |
| View models tested in the simulator with fake transport and fake token store; decisions live in EarshotCore | The app suites above use `StubURLProtocol` and `MemoryTokenStore`; every decision named in section 5 has a Core test above. Section 7's grep confirms no app test imports EarshotCore. |

### 6.2 Criteria added by this plan

| Criterion | Tests |
|---|---|
| A Keychain failure shows a clear message, never a crash, and saves nothing | Core `TokenStoreHintTests.hints` (-34018, -25308, -50 → nil), `SetupServiceTests.storeTokenFailureIsKeychainIssue`, `SetupFormTests.saveFailureKeepsCheck` (`saveFailed` → message set, `canSave` still true), `AppRoutingTests.unreadableTokenShowsKeychainNotice` (-34018 → `.setup(.replaceToken, notice: .keychainUnavailable)` whose message contains "(error -34018)" and "TestFlight"). App `SetupViewModelTests.keychainSaveFailureShowsMessage` (`MemoryTokenStore(saveFailure: -34018)` → `save()` false, message contains "TestFlight", the suite has no `earshot.server-url`), `AppModelTests.keychainReadFailureShowsNotice` (`readFailure: -34018` with a stored URL). |
| Missing token with a stored server goes to the token screen | Core `AppRoutingTests.missingTokenShowsTokenScreen`; App `AppModelTests.launchWithServerAndToken` (iPhone → `.ready`; Mac without bookmark → `.chooseMeetingsFolder`, via `PlatformExpectations.needsMeetingsFolder`) and `launchWithServerWithoutToken` (→ `replaceToken`, "No earmark token is stored on this device. Enter your token."). |
| Change server with a blank token checks the stored token | Core `SetupFormTests.changeServerBlankTokenUsesStored` (and first run blank → `.token(.empty)`), `SetupServiceTests.checkWithStoredToken` (whoami carries `Bearer <stored>`), `storedTokenMissingNeedsNoRequest` (nil store → `.token(.empty)`, zero requests), `storedTokenUnreadableNeedsNoRequest`. |
| The check sends the entered token only to `/v1` and creates nothing | Core `SetupServiceTests.checkWithEnteredToken` (requests `GET /healthz` without `Authorization`, `GET /v1/whoami` with `Bearer <token>`; `ConnectionScript.assertOnlyGets`), `checkCancellationPropagates` (cancelled task throws `CancellationError`; `SetupFormTests.cancelReturnsToEditing`). |
| Privacy manifest declares UserDefaults | App `PrivacyManifestTests.declaresUserDefaultsSameAppOnly` (bundled `PrivacyInfo.xcprivacy` has a `NSPrivacyAccessedAPICategoryUserDefaults` entry with reasons exactly `["CA92.1"]`; the file-timestamp entry still exists). |

`make check` passes with every existing test unchanged
(`PlatformExpectations` gains two constants; no existing assertion changes).

## 7. Verification

In the sandbox (from the repo root):

```sh
make check
swift test --package-path apps/EarshotCore --filter 'SetupFormTests|SetupServiceTests|AppRoutingTests|TokenRejectionWatchTests|SettingsEditorTests|MeetingsFolderLocationTests|TokenStoreHintTests'
python3 -I apps/ci/apple_config.py --check
grep -rn "import EarshotCore" apps/Shared/Tests apps/iOS/Tests apps/macOS/Tests        # expect nothing
grep -n "SecureField" apps/Shared/Sources/SetupView.swift                              # the token field
grep -n "tokenText" apps/Shared/Sources/SetupView.swift                                # only inside SecureField
grep -rnE "textContentType\(\.(password|username|newPassword)" apps/Shared apps/iOS apps/macOS   # expect nothing
grep -rn "keychain-access-groups\|bookmarks.app-scope" apps                            # only in docs, no entitlements
git diff --stat origin/apps -- .github apps/project.yml apps/*/Support apps/ci          # expect nothing
grep -rn "#if DEBUG" apps/Shared/Sources/DebugSupport.swift                            # the whole file is DEBUG-only
```

The verifier also reads `SetupViewModel.save`, `AppModel.launch`,
`AppModel.earmarkTransport`, `MeetingsFolderAccess` and `SettingsView`
against sections 4 and 5, since only CI compiles them, and checks that no
new Core test uses a live hostname, address or token (DESIGN 5.6).

CI's macOS job (`make check-apple`) proves: both apps compile with the new
Shared code; the iOS simulator (ad hoc signed) and Mac (unsigned) runs pass
`SetupViewModelTests`, `AppModelTests`, `SettingsViewModelTests` and
`PrivacyManifestTests` (the Mac-only folder tests run only on the Mac);
the Release builds exclude `DebugSupport.swift`'s contents and the signed
entitlements check is unchanged. No host action.

Device checks for the operator (the verifier lists them as UNVERIFIED):

- **D4, iPhone, first run.** Delete earshot, install it, open it. → The
  setup screen shows. Enter your earmark URL and your token, tap Check. →
  "earmark accepted the address and the token." Tap Save. → The main screen
  ("earshot is set up.") with a Settings button. No "Save Password" prompt
  appears at any point. Quit and reopen. → The main screen, not setup.
- **D5, iPhone, settings.** Open Settings. → "A token is stored on this
  device." and no token text anywhere. Tap Replace, enter a wrong token, tap
  Check. → "earmark did not accept this token...", Save stays off. Enter the
  right one, Check, Save. → back to Settings. Change name, language and
  retention, Save, quit, reopen Settings. → the values are kept.
- **D6, Mac, first run (TestFlight build, or team-signed if D7 passes).**
  With `~/Notes/meetings` present, open earshot. → Setup shows address,
  token and "Meetings folder: Not chosen". Tap Choose. → The panel opens in
  `~/Notes/meetings` and offers New Folder. Choose it, Check, Save. → the
  main window. Quit and relaunch. → straight to the main window (the bookmark
  resolved with no bookmarks entitlement). Settings (Cmd-,) shows
  `~/Notes/meetings` and no retention field.
- **D7, Mac run from Xcode (closes step 11's D2 question).** Run EarshotMac
  from Xcode with your team, enter URL and token, Check, Save. → Either it
  saves (the development build has the app ID entitlement), or it shows
  "earshot could not save the token in the Keychain (error -34018). This copy
  of earshot is not allowed to use the Keychain. Install earshot through
  TestFlight." and stays on setup without crashing. Report which.
- **D8, Mac, lost folder.** Quit earshot, move the chosen folder to another
  disk or delete it and empty the Trash, relaunch. → "earshot can no longer
  open the meetings folder..." with Choose. (A plain rename on the same disk
  may still resolve; that is fine.)
- **Step 09 items now runnable** (already in `apps/LIVE-CHECKLIST.md`): the
  TLS message without the CA profile, "Could not reach earmark" off
  WireGuard, and a revoked token rejected at Check. Step 11's D3 (the check
  is accepted through the app's transport) is D4 above.
- **401 during use** needs a later request; it is checked with step 14 (iPhone
  upload) and step 20 (Mac): revoke the token on the Spark, trigger an
  upload. → the token screen with "earmark no longer accepts the stored
  token...".

## 8. Deviations

- **EarshotCore gains the view-model logic** (`SetupForm`, `SetupService`,
  `AppRouting`, `TokenRejectionWatch`, `SettingsEditor`,
  `MeetingsFolderLocation`, `PreferenceStore`, `StoredTokenState`,
  `TokenStoreError.hint`). The brief names `apps/Shared/`; the thin-shell
  rule and "decisions they make live in EarshotCore" put them here.
- **The app fake token store is in `Shared/Sources` under `#if DEBUG`**, not
  in a test folder, because app test code cannot conform to an EarshotCore
  protocol (DESIGN 3, now says so).
- **Retention days are edited on the iPhone only.** The brief lists them in
  settings without a platform; decision 14 and DESIGN 4.5 make retention an
  iPhone rule, and a Mac field that does nothing would mislead.
- **The token field is checked by reading and grep**, not by a test: a
  SwiftUI view's field type is not inspectable from a unit test.
- **Both privacy manifests gain the UserDefaults required-reason entry**
  (CA92.1). Storing preferences is new in this step and App Store Connect
  requires the declaration.
- **`PlaceholderView`** text changes from "Not set up yet." to "earshot is
  set up.", since it is now shown only when ready. The step 10 checklist
  line that quotes the old text is superseded by D4.
- **`apps/DESIGN.md`** (agent contracts only; section 2 untouched):
  - Section 3: DEBUG-only fakes and factories in `Shared/Sources`.
  - Section 4.5: "Pinned by step 12" (launch routing, setup gating and save
    order, the 401 rule, settings draft and iPhone-only retention, the Mac
    meetings folder panel and bookmark, the UserDefaults manifest entry).

## 9. Out of scope

- Using the meetings folder (writing recordings, keeping a recording in the
  container while the folder is lost): step 19. This step resolves the
  bookmark, holds access and routes a lost folder to the chooser at launch.
- Any earmark request after setup, and so a real 401 in use: steps 14, 15,
  20, 21 build their clients on `AppModel.earmarkTransport`; step 14 calls
  `tokenRejected()` for background upload answers.
- Showing whoami's label or API version, links or QR codes for setup: step
  24.
- The menu-bar item and the library window's real content: steps 19 and 21.
- Microphone choice in settings: step 19.
- The `keychain-access-groups` entitlement: the operator, after D7.
- Removing a token or "forget this server": not asked for.

## Orchestrator decisions (dark mode, 2026-11-30)

The operator asked the orchestrator to decide open questions while away,
taking the recommended option each time.

1. **Keychain on a Mac development build: no new entitlement.** A failure
   shows `TokenStoreError.message` plus the hint, at launch as a notice and
   at Save as the message; nothing is half saved. D7 reports which case
   applies; adding `keychain-access-groups` is left to the operator.
2. **Retention days on the iPhone only** (section 8).
3. **Settings save with an explicit Save button** (with Revert), not on every
   change, so the name is stripped once and a half-typed number is never
   stored.
4. **Change server keeps the stored token when the token field is left
   blank**, so family members need not find their token again.
5. **NSOpenPanel, not `fileImporter`,** for the folder: it sets the start
   directory and New Folder explicitly.
6. **401 detection is a transport decorator** on requests that carry
   `Authorization`; the setup check is not routed.
7. **Privacy manifests declare UserDefaults (CA92.1).**
8. **The whoami label is not shown** in this step (step 24).
9. **Mac settings in a standard Settings scene; iPhone settings in a sheet
   from a toolbar button** on the main screen.
10. **A lost meetings folder at launch routes to the folder chooser** after
    server and token checks; step 19 adds the recording-time handling.
11. **The real home directory comes from `getpwuid`**, because the sandbox
    reports the container as home.

- **(Orchestrator, after verification.)** Accepted on the first verify
  round. Carried forward, not fixed here: `SetupServiceTests.storeTokenWritesOnlyTheStore`
  checks a `MemoryPreferences` it never passes in, so that one line proves
  nothing (the criterion is covered by `storePreferencesNeverWritesToken` and
  the app test `checkThenSave`); `addressProblemsNeedNoRequest` omits
  `.malformed`. The step 10 checklist lines that quoted "Not set up yet."
  were updated to the setup screen.

