# Step 10: Xcode project skeleton

No operator decision is needed, and **`apps/ci/ci.yml` does not change**, so
this step needs no host action. The `apple` job already runs
`bash apps/ci/check-apple.sh` on `macos-26`; this step fills in that script.

Two small departures are listed in section 8: the Mac entitlements are set now
for the spike and step 12 (as the operator asked), and the privacy manifests
also declare the file-timestamp API that EarshotCore already uses.
`apps/DESIGN.md` section 3 gains the config files and folder layout.

## 1. Outcome

`apps/project.yml` (XcodeGen 2.46.0) describes two SwiftUI apps, `EarshotiOS`
(iOS 26, iPhone) and `EarshotMac` (macOS 26). Each links the local EarshotCore
package, compiles the shared code in `apps/Shared/Sources`, and has a hosted
unit-test target written with Swift Testing. Each app shows one placeholder
screen (name, version, the two meeting contexts read from EarshotCore). The
generated `apps/Earshot.xcodeproj` is ignored by git.

Bundle ids are `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios` and `.earshot.mac`.
The prefix and the development team come from the untracked
`apps/local.xcconfig`. The tracked `apps/Earshot.xcconfig` holds placeholders
(`com.example`, empty team) and then includes the local file if it exists.
`apps/local.xcconfig.example` is the template.

The Mac app is sandboxed with TestFlight-shaped entitlements (sandbox, outgoing
network, microphone, user-selected files). The iPhone app has an empty
entitlements file (iOS apps are always sandboxed). Each app has a privacy
manifest with no tracking, no tracking domains and no collected data.

`apps/ci/check-apple.sh` installs a pinned, checksum-verified XcodeGen when
none is on the PATH, generates the project, and then:
- runs both test targets (iOS on a simulator) without signing,
- builds the iPhone app for a device in Release without signing,
- builds the Mac app in Release with ad-hoc signing and checks that its signed
  entitlements are exactly the tracked file's (so it is sandboxed),
- checks the privacy manifest inside both built bundles,
- on CI, checks that the build left the git tree clean.

`apps/ci/apple_config.py`, with unit tests in `apps/ci/test_apple_config.py`,
runs in `make check` (through `make lint`). It fails on any iCloud, ubiquity
or CloudKit key in `project.yml`, the xcconfigs, any entitlements file, plist
or privacy manifest, and on CloudKit or ubiquity APIs in app Swift code. It also
fails on an entitlement outside the per-app allowlist, a Mac app without the
sandbox, a wrong privacy manifest, a bundle id or team hard-coded in
`project.yml`, or a generated path that git does not ignore.

`apps/README.md` says how to set up the local config, generate, build, test
and run each app on the Mac.

## 2. Findings

### XcodeGen

- **Not on the CI image.** The `macos-26` runner image README
  (actions/runner-images, `images/macos/macos-26-arm64-Readme.md`) has no
  XcodeGen. It has Homebrew, Python 3, Xcode 26.0.1 to 26.6 (26.6 is the
  default), iOS simulator runtimes 26.0 to 26.5, and iPhone 17-family
  simulators. So the script must install XcodeGen.
- **Pinned release.** XcodeGen releases (GitHub API, checked 2026-11-30):
  2.49.0 (2026-11-25), 2.48.0, 2.47.0 (November), **2.46.0 (2026-07-16)**. Pin
  2.46.0, the newest release more than two weeks old. Asset
  `https://github.com/yonaskolb/XcodeGen/releases/download/2.46.0/xcodegen.zip`,
  SHA-256
  `4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806`
  (published digest, and confirmed by downloading it here and running
  `sha256sum`). The zip holds `xcodegen/bin/xcodegen` and
  `xcodegen/share/xcodegen/SettingPresets/`. The binary finds its presets at
  `<binary>/../share/xcodegen` (`SettingsBuilder.swift`), so run it in place
  from the unzipped folder. Do not copy the binary alone.
- **Probed on Linux.** XcodeGen 2.46.0 builds on Linux (`swift build`, 25 s)
  and generated a project from a draft of section 4.1's `project.yml` in the
  scratchpad. Findings from the generated `project.pbxproj`:
  - `PrivacyInfo.xcprivacy` inside a source folder lands in the Resources
    phase of its app. `.entitlements` files get no build phase
    (`FileType.swift`), and `Info.plist` files never get one. To be safe,
    `Info.plist` and the entitlements live in `Support/`, outside every
    `sources:` path, and are reached only through build settings.
  - Only the two app targets link `EarshotCore` ("EarshotCore in Frameworks"
    appears twice). The test targets get it through their host. Test code
    must not `import EarshotCore` directly. That avoids linking a static copy
    into both the host and the test bundle.
  - `TEST_HOST` is set automatically from the dependency
    (`$(BUILT_PRODUCTS_DIR)/EarshotMac.app/Contents/MacOS/EarshotMac`, and
    `.../EarshotiOS.app/EarshotiOS`). That only works because `PRODUCT_NAME`
    stays the target name. XcodeGen's `productName` key is undocumented, and
    setting `PRODUCT_NAME` alone desynchronizes `TEST_HOST` and the scheme's
    `BuildableName`. Dead end: do not rename the products in this step.
  - Presets put `SWIFT_VERSION = 5.0` at project level and
    `CODE_SIGN_IDENTITY = "iPhone Developer"` on the iOS app. A
    `SWIFT_VERSION: "6.0"` in `project.yml`'s project `settings` came out as
    `SWIFT_VERSION = 6.0`. **Precedence matters:** target settings beat target
    xcconfigs, which beat project settings, which beat the project xcconfig.
    Presets are written as project and target settings, so anything set only
    in `Earshot.xcconfig` loses to a preset. The xcconfig therefore holds only
    `EARSHOT_BUNDLE_ID_PREFIX` (no preset has it) and `DEVELOPMENT_TEAM` (no
    preset sets it, and `project.yml` must not either). Every other setting
    goes in `project.yml`.
  - `$(EARSHOT_BUNDLE_ID_PREFIX)` survives generation literally. XcodeGen
    expands only `${VAR}` environment variables, so never use `${}` in
    `project.yml`.
  - `scheme: testTargets:` produced shared schemes `EarshotiOS` and
    `EarshotMac`, each with its test bundle as a testable.
  - Generation wrote nothing outside `Earshot.xcodeproj`. The spec has no
    `info:` or `entitlements:` keys, which would make XcodeGen write plists.
  - Two Linux-only quirks, not a concern for CI: the Linux build stops with
    "Couldn't find current username" unless `USER` is set, and it gave the
    xcconfig file reference a `TEMP_…` object id. XcodeGen's own fixtures,
    generated on macOS, have normal ids. Do not treat the Linux output as
    byte-exact for macOS.

### Xcode settings (Apple's build settings reference, fetched as JSON from developer.apple.com)

- `GENERATE_INFOPLIST_FILE = YES` together with `INFOPLIST_FILE` merges the
  file's keys with the generated ones (Apple, "Managing your app's information
  property list"). Only documented `INFOPLIST_KEY_*` names are honoured.
  Documented and used here: `INFOPLIST_KEY_CFBundleDisplayName`,
  `INFOPLIST_KEY_LSApplicationCategoryType`,
  `INFOPLIST_KEY_UILaunchScreen_Generation`,
  `INFOPLIST_KEY_UIApplicationSceneManifest_Generation`. Also documented:
  `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption`,
  `INFOPLIST_KEY_NSMicrophoneUsageDescription` and `INFOPLIST_KEY_LSUIElement`.
  **Not documented:** `NSAudioCaptureUsageDescription` and
  `UIBackgroundModes`. Steps 13 and 18 will need a merged `Info.plist` for
  those, so this step creates the empty-ish partial `Support/Info.plist` files
  now and proves the merge in CI with `ITSAppUsesNonExemptEncryption`. That
  key is in the file on purpose, not in a build setting.
- Xcode has entitlement-generating build settings: `ENABLE_APP_SANDBOX`,
  `ENABLE_OUTGOING_NETWORK_CONNECTIONS`, `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT`,
  `ENABLE_USER_SELECTED_FILES`, `ENABLE_FILE_ACCESS_*`. Forum reports show that
  a leftover setting can sandbox, or fail to sandbox, independently of the
  file. Plan: **the `.entitlements` file is the single source**, and the
  checker forbids those settings in `project.yml` and the xcconfigs. The CI
  ad-hoc signed build proves the file reaches the signature unchanged.
  `CODE_SIGN_INJECT_BASE_ENTITLEMENTS` can add
  `com.apple.security.get-task-allow` in Debug. The comparison ignores that
  one key and runs on Release.
- `ENABLE_HARDENED_RUNTIME` is not set. It is needed for notarization, not for
  the Mac App Store or TestFlight. With an ad-hoc signature (no Team ID),
  library validation would also stop a test bundle from loading.
- `#include? "file"` in an xcconfig is the optional include: no warning when
  the file is missing, and paths are relative to the including file (Apple's
  xcconfig format reference). `apps/Earshot.xcconfig` and
  `apps/local.xcconfig` sit side by side, so the path is just
  `"local.xcconfig"`.

### Entitlements (developer.apple.com entitlement pages)

- `com.apple.security.app-sandbox`, `com.apple.security.network.client`,
  `com.apple.security.device.audio-input` ("record audio using the built-in
  microphone and access audio input using Core Audio") and
  `com.apple.security.files.user-selected.read-write` are all documented,
  macOS 10.7+, not deprecated, and need no provisioning profile.
- `com.apple.security.files.bookmarks.app-scope` has no current entitlement
  page, and Apple DTS on the developer forums says it is not necessary and has
  no effect (app-scoped security-scoped bookmarks work with user-selected
  read-write). Not included. Step 12 adds it only if a device check shows it
  is needed.
- No entitlement is needed for system-audio capture with Core Audio taps or
  ScreenCaptureKit, as far as this step can tell. Step 18 researches that and
  extends the allowlist if it must.

### Privacy manifest (developer.apple.com, NSPrivacyAccessedAPITypeReasons)

- File timestamp reasons, as Apple words them: **C617.1** is "timestamps,
  size, or other metadata of files inside the app container, app group
  container, or the app's CloudKit container". **3B52.1** is the same for
  "files or directories that the user specifically granted access to, such as
  using a document picker". DDA9.1 is for displaying timestamps to the user,
  and 0A2A.1 is only for third-party SDKs.
- EarshotCore calls `FileManager.attributesOfItem` and reads
  `.modificationDate` (`RequestKey.swift`, `MultipartForm.swift`,
  `EarmarkClient.swift`). That is a required-reason API, and the apps link
  EarshotCore now. So the iPhone manifest declares
  `NSPrivacyAccessedAPICategoryFileTimestamp` with C617.1, and the Mac
  manifest declares it with C617.1 and 3B52.1 (the meetings folder is
  user-chosen). Nothing else in EarshotCore is a required-reason API: no
  `UserDefaults`, `systemUptime` or disk-space calls (grepped).

### codesign and simulators

- `codesign -d --entitlements - --xml <app>` prints the entitlements as an XML
  plist on stdout. DER is the default since macOS 12, so `--xml` is needed,
  and it must not sit between `--entitlements` and its `-`. Apple's
  distribution-signing article pipes the output through
  `plutil -convert xml1 -o - -`.
- Ad-hoc signing (`CODE_SIGN_IDENTITY=-`, no team) is what Xcode calls "Sign
  to Run Locally". The four entitlements above need no profile, so an ad-hoc
  Release build of the Mac app should sign with them. This could not be run
  here. The fallback is in section 5.
- `xcrun simctl list --json devices available` returns
  `{"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-26-5": [{"name", "udid", "isAvailable", "state"}, ...]}}`.
  The device picker is planned against that shape and tested with a synthetic
  copy. Not run here.

### Python and git in the sandbox

- Python 3.13.5. `python3 -I -m unittest discover -s apps/ci -p 'test_*.py'`
  imports a sibling module from `apps/ci` even under `-I`, because discover
  puts the start directory on `sys.path` (probed with a scratch pair of
  files). The CI lint job uses Ubuntu's Python 3.12, so use nothing newer than
  3.10 syntax.
- `.gitignore` already ignores `apps/*.xcodeproj/`, `apps/**/DerivedData/`
  (which matches `apps/DerivedData/`) and `apps/local.xcconfig` (checked with
  `git check-ignore -v`). It does not yet ignore `apps/.tools/` or
  `.swiftpm/` folders.
- `git check-ignore` on a directory pattern (`apps/*.xcodeproj/`) needs a path
  inside the directory when the directory does not exist. Check
  `apps/Earshot.xcodeproj/project.pbxproj`, not the bare folder.

### Not checkable here

Nothing that needs Xcode could run in this sandbox: generation on macOS, the
builds, Swift Testing in hosted bundles, simulator selection, ad-hoc signing,
the Info.plist merge, and the bundled manifest. Those are planned from the
sources above. CI's `apple` job is their first compiler (section 7).

## 3. Files

Create:

| Path | Purpose |
|---|---|
| `apps/project.yml` | XcodeGen spec (section 4.1). |
| `apps/Earshot.xcconfig` | Tracked placeholders and the optional include (4.2). |
| `apps/local.xcconfig.example` | Template for the untracked local file (4.2). |
| `apps/Shared/Sources/AppInfo.swift` | Display name, version string, context names from EarshotCore (4.3). |
| `apps/Shared/Sources/PlaceholderView.swift` | The one screen both apps show (4.3). |
| `apps/Shared/Tests/AppBundleTests.swift` | Tests both test targets compile (4.4). |
| `apps/iOS/App/EarshotiOSApp.swift` | `@main` iPhone app: `WindowGroup { PlaceholderView() }`. |
| `apps/iOS/App/PrivacyInfo.xcprivacy` | iPhone privacy manifest (4.5). |
| `apps/iOS/Support/Info.plist` | Partial Info.plist merged into the generated one (4.5). |
| `apps/iOS/Support/EarshotiOS.entitlements` | Empty dict (4.5). |
| `apps/iOS/Tests/PlatformExpectations.swift` | iPhone values for the shared tests (4.4). |
| `apps/macOS/App/EarshotMacApp.swift` | `@main` Mac app: one `Window` showing `PlaceholderView()`. |
| `apps/macOS/App/PrivacyInfo.xcprivacy` | Mac privacy manifest (4.5). |
| `apps/macOS/Support/Info.plist` | Partial Info.plist (4.5). |
| `apps/macOS/Support/EarshotMac.entitlements` | Sandbox entitlements (4.5). |
| `apps/macOS/Tests/PlatformExpectations.swift` | Mac values for the shared tests (4.4). |
| `apps/macOS/Tests/MacBundleTests.swift` | Mac-only bundle test (4.4). |
| `apps/ci/apple_config.py` | Config checker, manifest and signed-entitlements checks, simulator picker (4.6). |
| `apps/ci/test_apple_config.py` | unittest suite for it (section 6). |
| `apps/README.md` | How to set up, generate, build, test and run (4.8). |

Change:

| Path | Change |
|---|---|
| `apps/ci/check-apple.sh` | Replace the "does not build it yet" stub with the build (4.7). |
| `Makefile` | `lint` runs the checker's tests and `--check`; new `apple-project` target (4.9). |
| `.gitignore` | Add `apps/.tools/` and `apps/**/.swiftpm/` (4.9). |
| `apps/DESIGN.md` | Section 3: config files and folder layout (already edited by this plan). |

Do not change: `apps/ci/ci.yml`, `.github/`, anything under `bin/`,
`python/`, `tests/`, `etc/`, `install.sh`, or `apps/EarshotCore/` (no
EarshotCore change is needed). `apps/APPLE-SETUP.md` is left for step 17.

## 4. Interfaces

### 4.1 `apps/project.yml`

This is the intended spec. Keep the keys and values. Comments may be added,
but **no comment may contain the words iCloud, ubiquity or CloudKit** in any
case, because the checker scans for them.

```yaml
name: Earshot
options:
  minimumXcodeGenVersion: 2.46.0
  createIntermediateGroups: true
  deploymentTarget:
    iOS: "26.0"
    macOS: "26.0"
configFiles:
  Debug: Earshot.xcconfig
  Release: Earshot.xcconfig
settings:
  base:
    SWIFT_VERSION: "6.0"
    MARKETING_VERSION: "0.1.0"
    CURRENT_PROJECT_VERSION: "1"
    CODE_SIGN_STYLE: Automatic
    GENERATE_INFOPLIST_FILE: YES
    INFOPLIST_KEY_CFBundleDisplayName: earshot
packages:
  EarshotCore:
    path: EarshotCore
targets:
  EarshotiOS:
    type: application
    platform: iOS
    sources: [iOS/App, Shared/Sources]
    dependencies:
      - package: EarshotCore
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios
        CODE_SIGN_ENTITLEMENTS: iOS/Support/EarshotiOS.entitlements
        INFOPLIST_FILE: iOS/Support/Info.plist
        TARGETED_DEVICE_FAMILY: "1"
        INFOPLIST_KEY_UILaunchScreen_Generation: YES
        INFOPLIST_KEY_UIApplicationSceneManifest_Generation: YES
    scheme:
      testTargets: [EarshotiOSTests]
  EarshotiOSTests:
    type: bundle.unit-test
    platform: iOS
    sources: [iOS/Tests, Shared/Tests]
    dependencies:
      - target: EarshotiOS
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios.tests
  EarshotMac:
    type: application
    platform: macOS
    sources: [macOS/App, Shared/Sources]
    dependencies:
      - package: EarshotCore
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac
        CODE_SIGN_ENTITLEMENTS: macOS/Support/EarshotMac.entitlements
        INFOPLIST_FILE: macOS/Support/Info.plist
        INFOPLIST_KEY_LSApplicationCategoryType: public.app-category.productivity
    scheme:
      testTargets: [EarshotMacTests]
  EarshotMacTests:
    type: bundle.unit-test
    platform: macOS
    sources: [macOS/Tests, Shared/Tests]
    dependencies:
      - target: EarshotMac
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac.tests
```

Names that later steps and scripts rely on: project `Earshot`
(`apps/Earshot.xcodeproj`), schemes `EarshotiOS` and `EarshotMac`, app
modules `EarshotiOS` and `EarshotMac`, test bundles `EarshotiOSTests` and
`EarshotMacTests`, and products `EarshotiOS.app` and `EarshotMac.app`.

### 4.2 Local configuration

`apps/Earshot.xcconfig` (tracked), exactly these settings in this order:

```
// Placeholders so the project builds unsigned without a local file.
// Put your own values in apps/local.xcconfig (see local.xcconfig.example).
EARSHOT_BUNDLE_ID_PREFIX = com.example
DEVELOPMENT_TEAM =
#include? "local.xcconfig"
```

The include is the last directive, so the local file overrides both values.

`apps/local.xcconfig.example` (tracked):

```
// Copy to apps/local.xcconfig (ignored by git) and fill in.
// Reverse-DNS prefix you own; the apps become <prefix>.earshot.ios and .mac.
EARSHOT_BUNDLE_ID_PREFIX = com.example
// Your 10-character team ID (developer.apple.com > Account > Membership).
DEVELOPMENT_TEAM = ABCDE12345
```

`ABCDE12345` is a placeholder and not a real team.

### 4.3 Shared sources

```swift
// apps/Shared/Sources/AppInfo.swift
import Foundation
import EarshotCore

enum AppInfo {
    static let displayName = "earshot"
    /// "<CFBundleShortVersionString> (<CFBundleVersion>)", e.g. "0.1.0 (1)";
    /// a missing key reads as "?".
    static func version(bundle: Bundle = .main) -> String
    /// MeetingContext.allCases raw values: ["business", "personal"].
    static var contextNames: [String] { get }
}
```

`PlaceholderView: View` is a `VStack` with plain `Text`s: the display name
(large title), `"Version \(AppInfo.version())"`, `"Not set up yet."` and
`"Contexts: " + AppInfo.contextNames.joined(separator: ", ")`. It has no
buttons and does no I/O. The Mac app uses
`Window("earshot", id: "library") { PlaceholderView().frame(minWidth: 480, minHeight: 320) }`.
The iPhone app uses `WindowGroup { PlaceholderView() }`. Both app structs are
named after their module (`EarshotiOSApp`, `EarshotMacApp`).

### 4.4 App test targets (Swift Testing)

`apps/iOS/Tests/PlatformExpectations.swift`:

```swift
enum PlatformExpectations {
    static let bundleIDSuffix = ".earshot.ios"
    static let minimumOSKey = "MinimumOSVersion"
}
```

The Mac file is the same with `".earshot.mac"` and `"LSMinimumSystemVersion"`.

`apps/Shared/Tests/AppBundleTests.swift` starts with:

```swift
import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif
```

It does not import EarshotCore. The test names are in section 6. Each test
reads `Bundle.main`, which is the host app in a hosted test bundle.

### 4.5 Plists

Every plist below starts with the standard XML plist header and DOCTYPE.

- `iOS/Support/Info.plist` and `macOS/Support/Info.plist`: a dict holding only
  `ITSAppUsesNonExemptEncryption` = `<false/>`. The apps use only the OS's
  HTTPS, which is exempt.
- `iOS/Support/EarshotiOS.entitlements`: `<dict/>`.
- `macOS/Support/EarshotMac.entitlements`: these four keys, each `<true/>`,
  and nothing else:
  `com.apple.security.app-sandbox`, `com.apple.security.network.client`,
  `com.apple.security.device.audio-input`,
  `com.apple.security.files.user-selected.read-write`.
- `iOS/App/PrivacyInfo.xcprivacy`:
  `NSPrivacyTracking` = false, `NSPrivacyTrackingDomains` = empty array,
  `NSPrivacyCollectedDataTypes` = empty array, and `NSPrivacyAccessedAPITypes`
  = one dict, `NSPrivacyAccessedAPIType` =
  `NSPrivacyAccessedAPICategoryFileTimestamp` with
  `NSPrivacyAccessedAPITypeReasons` = [`C617.1`].
- `macOS/App/PrivacyInfo.xcprivacy`: the same, with reasons [`C617.1`,
  `3B52.1`].

### 4.6 `apps/ci/apple_config.py`

Python 3 standard library only (`argparse`, `json`, `plistlib`, `re`,
`subprocess`, `pathlib`, `sys`). It has a module docstring in the style of the
other `apps/ci/*.py` scripts. `ROOT = Path(__file__).resolve().parents[2]`.

Command line (exit 0 when fine; 1 with one line per problem on stderr; 2 on
bad usage):

```
python3 -I apps/ci/apple_config.py --check [--root DIR]
python3 -I apps/ci/apple_config.py --check-manifest FILE --platform {iOS,macOS}
python3 -I apps/ci/apple_config.py --signed-entitlements FILE --source FILE
python3 -I apps/ci/apple_config.py --pick-simulator        # simctl JSON on stdin, prints a UDID
```

Functions the tests call:

```python
FORBIDDEN_CONFIG_WORDS = re.compile(r"(?i)icloud|ubiquit|cloudkit")
FORBIDDEN_SWIFT = re.compile(
    r"\bimport\s+CloudKit\b|\bCK(Container|Database|Record)\b|NSUbiquitous"
    r"|ubiquityIdentityToken|forUbiquityContainerIdentifier")
FORBIDDEN_SETTINGS = re.compile(
    r"\b(ENABLE_APP_SANDBOX|ENABLE_OUTGOING_NETWORK_CONNECTIONS"
    r"|ENABLE_INCOMING_NETWORK_CONNECTIONS|ENABLE_USER_SELECTED_FILES"
    r"|ENABLE_RESOURCE_ACCESS_\w+|ENABLE_FILE_ACCESS_\w+|SystemCapabilities)\b"
    r"|^\s*(entitlements|capabilities|info)\s*:", re.M)
ALLOWED_ENTITLEMENTS = {
    "iOS": frozenset(),
    "macOS": frozenset({
        "com.apple.security.app-sandbox",
        "com.apple.security.network.client",
        "com.apple.security.device.audio-input",
        "com.apple.security.files.user-selected.read-write",
    }),
}
ENTITLEMENT_FILES = {"iOS": "iOS/Support/EarshotiOS.entitlements",
                     "macOS": "macOS/Support/EarshotMac.entitlements"}   # relative to apps/
MANIFESTS = {"iOS": "iOS/App/PrivacyInfo.xcprivacy",
             "macOS": "macOS/App/PrivacyInfo.xcprivacy"}
MANIFEST_REASONS = {"iOS": {"C617.1"}, "macOS": {"C617.1", "3B52.1"}}
IGNORED_PATHS = ["apps/local.xcconfig", "apps/Earshot.xcodeproj/project.pbxproj",
                 "apps/.tools/xcodegen", "apps/DerivedData/x"]
SIGNED_EXTRA_ALLOWED = frozenset({"com.apple.security.get-task-allow"})

def check_tree(root: Path, use_git: bool = True) -> list[str]
def check_manifest(data: dict, platform: str) -> list[str]
def compare_signed(signed: dict, source: dict) -> list[str]
def pick_simulator(simctl: dict) -> str          # raises ValueError
```

`check_tree(root)` with `apps = root / "apps"`:

1. **Forbidden words** (`FORBIDDEN_CONFIG_WORDS`, reported as
   `<path>:<line>: ...`) in: `apps/project.yml`, every `apps/*.xcconfig`,
   `apps/local.xcconfig.example`, and every file under `apps/iOS`,
   `apps/macOS` and `apps/Shared` with suffix `.entitlements`, `.plist`,
   `.xcprivacy`, `.xcconfig`, `.yml` or `.yaml`.
2. **Forbidden APIs** (`FORBIDDEN_SWIFT`) in every `*.swift` under
   `apps/iOS`, `apps/macOS`, `apps/Shared` and `apps/EarshotCore/Sources`.
3. **Forbidden settings** (`FORBIDDEN_SETTINGS`) in `apps/project.yml` and
   every `apps/*.xcconfig` (and `local.xcconfig.example`).
4. **Entitlements.** The set of `*.entitlements` files under
   `apps/iOS`, `apps/macOS` and `apps/Shared` must equal the two in
   `ENTITLEMENT_FILES`. Each parses with `plistlib` to a dict. Every key is in
   that platform's allowlist with value `True`. The macOS file has
   `com.apple.security.app-sandbox` set to `True`. `apps/project.yml` has a
   line matching `^\s*CODE_SIGN_ENTITLEMENTS:\s*<path>\s*$` for each.
5. **Privacy manifests.** The set of `PrivacyInfo.xcprivacy` files under
   `apps/iOS`, `apps/macOS` and `apps/Shared` must equal the two in
   `MANIFESTS`. Each passes `check_manifest`.
6. **Local config.** `apps/Earshot.xcconfig` exists. Its last line that is
   not blank and not a `//` comment is exactly `#include? "local.xcconfig"`,
   and it assigns `EARSHOT_BUNDLE_ID_PREFIX` and `DEVELOPMENT_TEAM` before
   that. `apps/local.xcconfig.example` assigns both. In `apps/project.yml`:
   no `DEVELOPMENT_TEAM`, no `bundleIdPrefix`, and every
   `PRODUCT_BUNDLE_IDENTIFIER:` value starts with
   `$(EARSHOT_BUNDLE_ID_PREFIX).`.
7. **Ignored paths** (only when `use_git` and `root/.git` exists): for each
   of `IGNORED_PATHS`, `git -C root check-ignore -q <path>` exits 0. A missing
   `git` binary is a problem when `use_git` is true.

`check_manifest(data, platform)`: `data` is a dict. `NSPrivacyTracking is False`
(a bool, not missing). `NSPrivacyTrackingDomains == []` and
`NSPrivacyCollectedDataTypes == []` (present and empty).
`NSPrivacyAccessedAPITypes` is a list of dicts, each with a string
`NSPrivacyAccessedAPIType` and a non-empty list of string reasons. Exactly
one entry is `NSPrivacyAccessedAPICategoryFileTimestamp`, and its set of
reasons equals `MANIFEST_REASONS[platform]`. Other categories are allowed
(later steps add them). The command
line form loads `FILE` with `plistlib` (XML or binary) before calling it.

`compare_signed(signed, source)`: problems unless, after removing
`SIGNED_EXTRA_ALLOWED` keys from `signed`, the two dicts are equal, and
`signed["com.apple.security.app-sandbox"] is True`. Each problem names the
missing, extra or different key.

`pick_simulator(simctl)`: among `simctl["devices"]` keys matching
`^com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+)-(\d+)(?:-(\d+))?$` with
major ≥ 26, take the highest version that has a device with
`isAvailable` true and `name` starting with `"iPhone"`. Return the `udid` of
the first such device by name (sorted). Raise `ValueError("no available iPhone simulator with iOS 26 or later")`
if there is none.

### 4.7 `apps/ci/check-apple.sh`

`#!/usr/bin/env bash`, `set -euo pipefail`, clean under `shellcheck -S warning`.
Header comment updated (it runs on a Mac with Xcode; `--generate-only` only
installs XcodeGen and generates). Flow:

1. `ROOT`, `APPS="$ROOT/apps"`. Arguments: none, or `--generate-only`.
   Anything else prints usage and exits 2.
2. Unless `--generate-only`: `swift --version` and
   `swift test --package-path "$APPS/EarshotCore"` (unchanged from today).
3. If `$APPS/project.yml` is missing: print the existing skip message and
   exit 0 (kept harmless).
4. If `uname -s` is not `Darwin`: "check-apple: needs a Mac with Xcode" on
   stderr, exit 1.
5. **XcodeGen.** If `command -v xcodegen` finds one, use it (the spec's
   `minimumXcodeGenVersion` rejects one that is too old). Otherwise use
   `$APPS/.tools/xcodegen-2.46.0/xcodegen/bin/xcodegen`. If that is missing,
   download `xcodegen.zip` (4.6's URL) with `curl -fsSL --retry 3` into a
   `mktemp -d` folder. Compare `shasum -a 256` against the pinned digest
   (constant `XCODEGEN_SHA256`). On a mismatch, print both digests and exit 1
   without unzipping. Otherwise `unzip -q` into
   `$APPS/.tools/xcodegen-2.46.0/` and remove the temp folder (`trap`).
6. `"$XCODEGEN" generate --spec "$APPS/project.yml" --quiet`. With
   `--generate-only`, print the project path and exit 0.
7. `xcodebuild -version`. `DERIVED="${EARSHOT_DERIVED_DATA:-$APPS/DerivedData}"`.
   Common arguments: `-project "$APPS/Earshot.xcodeproj" -derivedDataPath "$DERIVED" -quiet`.
8. `UDID=$(xcrun simctl list --json devices available | python3 -I "$APPS/ci/apple_config.py" --pick-simulator)`.
9. `xcodebuild test -scheme EarshotiOS -destination "id=$UDID" … CODE_SIGNING_ALLOWED=NO`.
10. `xcodebuild test -scheme EarshotMac -destination 'platform=macOS' … CODE_SIGNING_ALLOWED=NO`.
11. `xcodebuild build -scheme EarshotiOS -configuration Release -destination 'generic/platform=iOS' … CODE_SIGNING_ALLOWED=NO`.
12. `xcodebuild build -scheme EarshotMac -configuration Release -destination 'generic/platform=macOS' … CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES`.
13. With `MAC_APP="$DERIVED/Build/Products/Release/EarshotMac.app"`: run
    `codesign --verify --strict "$MAC_APP"`. Write
    `codesign -d --entitlements - --xml "$MAC_APP" | plutil -convert xml1 -o "$TMP/signed.plist" -`.
    Then run `apple_config.py --signed-entitlements "$TMP/signed.plist" --source "$APPS/macOS/Support/EarshotMac.entitlements"`.
14. `apple_config.py --check-manifest "$DERIVED/Build/Products/Release-iphoneos/EarshotiOS.app/PrivacyInfo.xcprivacy" --platform iOS`,
    and `--check-manifest "$MAC_APP/Contents/Resources/PrivacyInfo.xcprivacy" --platform macOS`.
15. If `${CI:-}` is `true`: `git -C "$ROOT" status --porcelain` must print
    nothing. If it prints anything, print it and exit 1 ("the build wrote
    tracked or unignored files").
16. Print `check-apple: OK`.

Each `xcodebuild` call is preceded by an `echo "check-apple: <what>"` line, so
a CI failure says which stage broke.

### 4.8 `apps/README.md`

Plain prose, no em-dashes. Sections:
1. What is here: the two apps, EarshotCore, `project.yml`, and the generated
   project that is never committed.
2. Requirements: macOS 26, Xcode 26 opened once, and for devices the setup in
   `apps/APPLE-SETUP.md`.
3. One-time local config: `cp apps/local.xcconfig.example apps/local.xcconfig`,
   then set the prefix to one you own and the team ID. Without it the
   project builds unsigned with the `com.example` placeholder.
4. Generate: `make apple-project`, which installs a pinned XcodeGen under
   `apps/.tools/` if none is on the PATH. Open `apps/Earshot.xcodeproj`.
   Regenerate after any change to `project.yml` or after adding files, and
   never edit the generated project.
5. Run: scheme `EarshotMac` with My Mac, or `EarshotiOS` with a simulator or
   the iPhone. Cmd-R. Cmd-U runs that app's tests.
6. Check everything as CI does: `make check-apple`.
7. Rules: entitlements change only in `Support/*.entitlements` and in the
   allowlist of `apps/ci/apple_config.py`, together; `make check` enforces it.
   Point to `apps/DESIGN.md` section 5.

### 4.9 Makefile and .gitignore

The `lint` recipe gains these lines after the existing `apps/ci/*.py` checks:

```
@python3 -I -m unittest discover -s apps/ci -p 'test_*.py'
@python3 -I apps/ci/apple_config.py --check && echo "apple config OK (sandbox, entitlement allowlist, no iCloud keys, privacy manifests)"
```

New target `apple-project:` runs `@bash apps/ci/check-apple.sh --generate-only`.
Add it to `.PHONY`. `check` itself is unchanged (it already runs `lint`).

`.gitignore` gains `apps/.tools/` and `apps/**/.swiftpm/` in the
"Generated Xcode project and build output" block.

## 5. Behaviour and edge cases

- **Single source for entitlements.** No `ENABLE_*` sandbox or resource
  settings, and no XcodeGen `entitlements:`, `info:` or `capabilities:` keys
  (the checker forbids them). If CI's step 13 shows the signed Mac app
  *without* a file key, then Xcode is dropping file entitlements when the
  settings are absent. The fallback is: add the matching `ENABLE_APP_SANDBOX`,
  `ENABLE_OUTGOING_NETWORK_CONNECTIONS`, `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT`
  and `ENABLE_USER_SELECTED_FILES: readwrite` to the Mac target, and narrow
  `FORBIDDEN_SETTINGS` to allow exactly those on the Mac target. Record it in
  the step's PR. Do not change the entitlements file to make the comparison
  pass.
- **If ad-hoc signing is refused** by `xcodebuild` (for example "requires a
  development team"), the fallback is to build step 12 with
  `CODE_SIGNING_ALLOWED=NO`. Then sign with
  `codesign --force --sign - --entitlements "$APPS/macOS/Support/EarshotMac.entitlements" "$MAC_APP"`
  and keep steps 13 and 14. Say in the PR that the entitlements wiring is then
  proved only by reading `project.yml`.
- **Placeholders build.** CI has no `local.xcconfig`. The `#include?` must not
  warn or fail, and the bundle ids resolve to `com.example.earshot.*`. The test
  `bundleIdentifierIsResolved` catches an unresolved `$(…)`.
- **Command-line overrides win** over `local.xcconfig`, so the operator's real
  team never reaches the CI-style ad-hoc build.
- **The test targets never import EarshotCore.** They reach it through
  `AppInfo.contextNames`.
- **`Bundle.main` in tests** is the host app. Hosted tests are required, and
  XcodeGen sets `TEST_HOST` from the dependency. Do not add `TEST_HOST` by
  hand.
- **No hardened runtime** (section 2). Do not add it "for safety".
- **XcodeGen on PATH of any version.** `minimumXcodeGenVersion: 2.46.0` makes
  an older one fail with a clear message. Do not try to compare versions in
  bash.
- **Checksum before unzip.** Never unzip, run or keep a download whose digest
  does not match. Remove the temp folder on every exit path.
- **The checker's word scan is deliberately blunt.** A comment mentioning the
  forbidden services fails too. That is intended, and README says so.
- **The checker scans EarshotCore's sources for the forbidden Swift APIs**
  too, though EarshotCore can only import Foundation. `NSUbiquitousKeyValueStore`
  is Foundation API on Apple platforms.
- **`git status` cleanliness only on CI** (`CI=true`). An operator running
  `make check-apple` with local edits must not fail on them.
- **No icons, no launch storyboard.** The asset-catalog preset names `AppIcon`
  but there is no catalog, so actool does not run. App icons are a release
  concern (steps 17 and 23).
- **iPhone only** (`TARGETED_DEVICE_FAMILY: "1"`). The test target keeps the
  preset `1,2`, which does no harm.
- **Swift 6 language mode** in both apps (`SWIFT_VERSION: "6.0"`). Do not set
  `SWIFT_DEFAULT_ACTOR_ISOLATION` or `SWIFT_APPROACHABLE_CONCURRENCY`. Later
  steps keep EarshotCore's semantics.
- **Prose.** `PlaceholderView` strings and the README are plain, with no
  em-dashes.

## 6. Tests

### 6.1 Python (`apps/ci/test_apple_config.py`, run by `make check` and CI's lint job)

A helper `make_tree(tmp) -> Path` writes a minimal valid repo tree into a
temporary directory: `apps/project.yml` with the two `CODE_SIGN_ENTITLEMENTS`
lines and two `PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX)…`
lines, the two xcconfigs, the two entitlements files, the two manifests, one
Swift file under `apps/Shared/Sources`, and one under
`apps/EarshotCore/Sources`. Plists are written with `plistlib.dump`. Each test
then mutates one thing and calls `check_tree(root, use_git=False)`, asserting
that a problem mentioning the offending file or key is returned.

| Test | Proves |
|---|---|
| `test_valid_tree_passes` | the baseline returns no problems |
| `test_repository_tree_passes` | `check_tree(ROOT)` on the real repo, git included, is clean |
| `test_icloud_entitlement_fails` | `com.apple.developer.icloud-services` in the Mac entitlements |
| `test_ubiquity_entitlement_fails` | `com.apple.developer.ubiquity-kvstore-identifier` in the iPhone entitlements |
| `test_cloudkit_in_project_yml_fails` | the word `CloudKit` anywhere in `project.yml` (in a comment) |
| `test_icloud_in_xcconfig_fails` | the word in `Earshot.xcconfig` |
| `test_ubiquitous_container_in_info_plist_fails` | `NSUbiquitousContainers` in `iOS/Support/Info.plist` |
| `test_cloudkit_import_fails` | `import CloudKit` in a Shared Swift file |
| `test_ubiquity_api_in_core_fails` | `NSUbiquitousKeyValueStore` in an EarshotCore source |
| `test_unlisted_entitlement_fails` | `com.apple.security.files.downloads.read-write` in the Mac file |
| `test_entitlement_false_value_fails` | an allowed key set to `False` |
| `test_ios_entitlement_fails` | `com.apple.security.network.client` in the iPhone file (empty allowlist) |
| `test_mac_without_sandbox_fails` | sandbox key removed |
| `test_extra_entitlements_file_fails` | a third `.entitlements` file under `apps/Shared` |
| `test_entitlements_not_wired_fails` | a `CODE_SIGN_ENTITLEMENTS` line removed from `project.yml` |
| `test_sandbox_build_setting_fails` | `ENABLE_APP_SANDBOX: YES` in `project.yml` |
| `test_xcodegen_entitlements_key_fails` | an `entitlements:` key in `project.yml` |
| `test_missing_manifest_fails` | Mac manifest deleted |
| `test_tracking_true_fails` | `NSPrivacyTracking` true |
| `test_collected_data_fails` | one entry in `NSPrivacyCollectedDataTypes` |
| `test_tracking_domain_fails` | one entry in `NSPrivacyTrackingDomains` |
| `test_missing_tracking_key_fails` | `NSPrivacyTracking` absent |
| `test_wrong_timestamp_reasons_fails` | iPhone manifest with `3B52.1` added |
| `test_team_in_project_yml_fails` | `DEVELOPMENT_TEAM: ABCDE12345` in `project.yml` |
| `test_literal_bundle_id_fails` | `PRODUCT_BUNDLE_IDENTIFIER: com.example.earshot.ios` |
| `test_include_not_last_fails` | a setting after `#include?` in `Earshot.xcconfig` |
| `test_example_missing_key_fails` | `DEVELOPMENT_TEAM` dropped from the example |
| `test_unignored_generated_project_fails` | a git-initialised temp tree with an empty `.gitignore` and `use_git=True` reports `apps/Earshot.xcodeproj/project.pbxproj` (skipped with `unittest.skipUnless(shutil.which("git"))`) |
| `test_signed_matches_source` | `compare_signed` equal dicts → no problems |
| `test_signed_ignores_get_task_allow` | the extra `get-task-allow` key → no problems |
| `test_signed_extra_key_fails` | another extra key → problem |
| `test_signed_missing_key_fails` | signed lacks `audio-input` → problem |
| `test_signed_without_sandbox_fails` | both lack the sandbox → problem |
| `test_pick_latest_ios_runtime` | runtimes iOS-26-2 and iOS-26-5 → a 26.5 iPhone UDID |
| `test_pick_skips_unavailable_and_ipad` | only iPads and unavailable iPhones in 26.5 → the 26.2 iPhone |
| `test_pick_ignores_old_and_other_platforms` | iOS-18-0 and watchOS runtimes only → `ValueError` |
| `test_cli_check_manifest_exit_codes` | `--check-manifest` via `subprocess` on a good file → 0, on a tracking-true file → 1 |

The fakes are the synthetic trees and dicts built in the test file itself. No
network and no sleeps.

### 6.2 Swift Testing in the app test targets (compiled and run only by CI's `apple` job)

`apps/Shared/Tests/AppBundleTests.swift`, `@Suite struct AppBundleTests`:

| Test | Asserts |
|---|---|
| `bundleIdentifierIsResolved` | `Bundle.main.bundleIdentifier` ends with `PlatformExpectations.bundleIDSuffix` and contains no `$` |
| `displayNameIsEarshot` | `CFBundleDisplayName == "earshot"` |
| `minimumOSIs26` | `infoDictionary[PlatformExpectations.minimumOSKey] as? String == "26.0"` |
| `partialInfoPlistIsMerged` | `ITSAppUsesNonExemptEncryption as? Bool == false` (proves the `Support/Info.plist` merge) |
| `privacyManifestIsBundled` | `Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy")` exists; parsed with `PropertyListSerialization`, tracking is `false` and the domain and data-type arrays are empty |
| `versionComesFromBuildSettings` | `AppInfo.version() == "0.1.0 (1)"` |
| `linksEarshotCore` | `AppInfo.contextNames == ["business", "personal"]` |

`apps/macOS/Tests/MacBundleTests.swift`: `categoryIsProductivity`, which
checks that `LSApplicationCategoryType == "public.app-category.productivity"`.

### 6.3 Acceptance criteria → proof

| Brief criterion | Proof |
|---|---|
| `project.yml` defines an iOS 26 app, a macOS 26 app and a test target each | CI `apple`: both schemes test (steps 9 and 10); `minimumOSIs26` in both targets |
| Generated project ignored by git | `test_repository_tree_passes` (git check-ignore on `apps/Earshot.xcodeproj/project.pbxproj`), `test_unignored_generated_project_fails`; CI step 15 (clean tree after generate and build) |
| `check-apple.sh` installs XcodeGen if missing, generates, builds both apps unsigned, runs both test targets (iOS in a simulator); `apple` job green | CI `apple` job log: the download and checksum line, the generate, steps 9 to 12 |
| Bundle id prefix and team from an untracked local file, placeholders in a tracked example | `test_team_in_project_yml_fails`, `test_literal_bundle_id_fails`, `test_include_not_last_fails`, `test_example_missing_key_fails`, `test_repository_tree_passes` (local.xcconfig ignored); `bundleIdentifierIsResolved` on CI |
| Both apps sandboxed | Mac: `test_mac_without_sandbox_fails`, plus CI step 13 (signed entitlements equal the file, sandbox true); iPhone: inherent to iOS |
| Entitlements hold only what later steps need | allowlist tests (`test_unlisted_entitlement_fails`, `test_ios_entitlement_fails`, `test_extra_entitlements_file_fails`), CI step 13 (no extra signed key) |
| No iCloud, CloudKit or ubiquity key; a script in `make check` fails if one appears | `test_icloud_entitlement_fails`, `test_ubiquity_entitlement_fails`, `test_cloudkit_in_project_yml_fails`, `test_icloud_in_xcconfig_fails`, `test_ubiquitous_container_in_info_plist_fails`; `make lint` runs them and `--check` |
| Privacy manifest with no tracking and no collected data, per app | `test_tracking_true_fails`, `test_collected_data_fails`, `test_tracking_domain_fails`, `test_missing_manifest_fails`; `privacyManifestIsBundled` on CI; CI step 14 on the Release bundles |
| `apps/README.md` explains generate, build, run on the Mac | Verifier reads it against 4.8; the operator follows it (section 7) |
| *Added:* apps link EarshotCore and the shared code | `linksEarshotCore` in both targets |
| *Added:* no CloudKit or ubiquity API in Swift | `test_cloudkit_import_fails`, `test_ubiquity_api_in_core_fails` |
| *Added:* the entitlements file reaches the signature (ready for the step 18 spike) | CI step 13, `test_signed_*` |
| *Added:* partial Info.plist merge works (steps 13 and 18 rely on it) | `partialInfoPlistIsMerged` |
| *Added:* a download with a bad checksum is never used | read check of `check-apple.sh` (section 7, item 6) |

## 7. Verification

### In the sandbox (from `/home/sandy/dev/earshot`)

1. `make check`: passes. Its output includes the unittest summary for
   `apps/ci` (`OK`, all of section 6.1's tests run, one may be skipped only if
   `git` is missing), `apple config OK (...)`, and the unchanged CLI and
   EarshotCore suites.
2. `python3 -I -m unittest discover -s apps/ci -p 'test_*.py' -v`: every test
   in section 6.1 is listed and passes.
3. Bites. Each must make `python3 -I apps/ci/apple_config.py --check` exit 1
   with a message naming the file. Restore with `git checkout`/`rm` after
   each:
   - add `<key>com.apple.developer.icloud-container-identifiers</key><array/>`
     to `apps/macOS/Support/EarshotMac.entitlements`;
   - add `# CloudKit` to `apps/project.yml`;
   - set `com.apple.security.app-sandbox` to `<false/>`;
   - set `NSPrivacyTracking` to `<true/>` in `apps/iOS/App/PrivacyInfo.xcprivacy`;
   - add `DEVELOPMENT_TEAM: ABCDE12345` under the Mac target's settings.
4. `git check-ignore -q apps/Earshot.xcodeproj/project.pbxproj apps/local.xcconfig apps/.tools/xcodegen apps/DerivedData/x && echo ignored`:
   prints `ignored`.
5. `shellcheck -S warning apps/ci/check-apple.sh` and
   `bash -n apps/ci/check-apple.sh`: clean. `bash apps/ci/check-apple.sh` on
   Linux runs the EarshotCore tests and then exits 1 with "needs a Mac with
   Xcode". Note that `make check` does not call it.
6. Read `check-apple.sh`: the pinned version is 2.46.0. The digest equals
   `4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806`. The
   comparison happens before `unzip`. The temp folder is removed by a `trap`.
   No `${...}` appears inside `project.yml`.
7. Optional (about 30 s, needs network): build XcodeGen 2.46.0 from source in
   a scratch folder (`git clone --depth 1 --branch 2.46.0 https://github.com/yonaskolb/XcodeGen`,
   `swift build --product xcodegen`). Then run
   `USER=verifier <xcodegen> generate --spec apps/project.yml --project <scratch>`.
   Generation succeeds. The pbxproj shows `SWIFT_VERSION = 6.0`, each
   `PrivacyInfo.xcprivacy in Resources` once per app, "EarshotCore in
   Frameworks" twice, and `CODE_SIGN_ENTITLEMENTS` on both apps. Do not
   generate into `apps/` in the sandbox. If you did, check that
   `git status --porcelain` is still clean.
8. `git status --porcelain` after the step shows changes only in the files of
   section 3. Nothing changes in `apps/ci/ci.yml`, `.github/`, `bin/`,
   `python/`, `tests/`, `etc/`, `install.sh` or `apps/EarshotCore/`.
9. Privacy: `grep -rniE 'icloud|ubiquit|cloudkit' apps/project.yml apps/*.xcconfig apps/local.xcconfig.example apps/iOS apps/macOS apps/Shared`
   finds nothing. The only URL in the new files is the XcodeGen download, plus
   the plist DOCTYPE URL. There is no real team ID or bundle prefix.

### CI (the `apple` job on `macos-26` proves)

- XcodeGen 2.46.0 downloads, its checksum matches, and it generates the
  project on macOS.
- Both apps compile with Xcode 26 in Swift 6 mode and link EarshotCore.
- Both hosted Swift Testing suites pass: iOS on an iOS 26 iPhone simulator,
  Mac on the runner. This includes the merged Info.plist, the bundled privacy
  manifest, the resolved placeholder bundle ids and the minimum OS 26.
- The iPhone app builds for a device in Release unsigned.
- The Mac app builds in Release with an ad-hoc signature whose entitlements
  equal `EarshotMac.entitlements` (sandbox on).
- Both Release bundles carry a privacy manifest that passes the checker.
- The tree is clean after generation and build.

The `lint` job runs `make lint`, so the Python tests and `--check` also run on
Ubuntu's Python. The `core` and `test` jobs are unaffected.

If CI fails in steps 12 or 13 for signing reasons, apply the matching fallback
in section 5. Do not loosen the comparison.

### Operator, on the Mac (UNVERIFIED in the sandbox; for `apps/LIVE-CHECKLIST.md`)

- [ ] Copy `apps/local.xcconfig.example` to `apps/local.xcconfig`, set your
      prefix and team, run `make apple-project`, and open
      `apps/Earshot.xcodeproj`. → The project opens. Signing & Capabilities
      for `EarshotMac` shows your team, App Sandbox with Outgoing Connections
      (Client), Audio Input, and User Selected File Read/Write, and no iCloud
      capability.
- [ ] Run `EarshotMac` on My Mac (Cmd-R). → A window titled "earshot" shows
      "Version 0.1.0 (1)", "Not set up yet." and "Contexts: business,
      personal". In Activity Monitor (View > Columns > Sandbox), EarshotMac
      reads "Yes".
- [ ] Run `EarshotiOS` on your iPhone. → It installs with your team and shows
      the same placeholder. Its name under the icon is "earshot".
- [ ] Run `make check-apple` on the Mac. → It ends with `check-apple: OK`.

## 8. Deviations

- **Mac entitlements are set now, not step by step.** The brief says
  entitlements hold "only what later steps need". The operator asked for the
  macOS target to be ready for the step 18 spike with TestFlight-shaped
  entitlements. So the Mac file already has the four keys that steps 11, 12,
  18 and 19 need: outgoing network (earmark), microphone (spike and
  recorder), and user-selected read-write (meetings folder and bundle
  import). Each is needed by a planned step, and none needs a profile. The
  allowlist in `apple_config.py` makes any further key a deliberate change.
  `files.bookmarks.app-scope` is left out (section 2).
- **Privacy manifests also declare the file-timestamp API** (C617.1, and
  3B52.1 on the Mac). The brief asks for "no tracking and no collected data",
  and that holds. The extra declaration is there because the apps link
  EarshotCore, which already reads file modification dates. Without it, an
  App Store Connect upload would be flagged.
- **Partial `Support/Info.plist` files exist now**, holding only
  `ITSAppUsesNonExemptEncryption = false`. That proves the merge that steps
  13 (`UIBackgroundModes`) and 18 (`NSAudioCaptureUsageDescription`) need,
  since neither key has a build setting.
- **The checker also covers Swift APIs, Info.plists and privacy manifests**,
  not only entitlements and `project.yml`. It is written in Python under
  `apps/ci`, like the other `make lint` checks, and runs on the CI lint job.
- **Makefile gains `apple-project`.** It is not in the brief's build list. It
  is a one-line convenience for the README's generate instruction.
- **Product names stay `EarshotiOS.app` and `EarshotMac.app`** (display name
  "earshot"). Renaming products in XcodeGen desynchronizes `TEST_HOST` and
  schemes (section 2). If the Mac app's file name in `/Applications` matters,
  steps 23 and 17 can revisit it.
- **`apps/DESIGN.md` section 3** gains the two xcconfig files, the folder
  layout, and the entitlements rule. These are contract clarifications. No
  operator decision changes.

## 9. Out of scope

- Usage strings (`NSMicrophoneUsageDescription`, `NSAudioCaptureUsageDescription`),
  `UIBackgroundModes`, `LSUIElement` and the menu bar item: steps 13, 18 and 19.
- The URLSession transport, Keychain, and file-protection helpers: step 11
  (it adds its simulator tests to these test targets).
- Setup and settings screens, and the meetings-folder bookmark: step 12.
- App icons, the version and build-number policy, archiving, and TestFlight
  upload: steps 17 and 23. `apps/APPLE-SETUP.md` section 4 is updated in step 17.
- Further required-reason API declarations (`UserDefaults` CA92.1 when step
  12 stores settings, disk space when step 13 checks low storage): the step
  that first calls each one adds it to both manifests, along with
  `MANIFEST_REASONS` if relevant.
- Any change to `apps/ci/ci.yml` (none needed).
