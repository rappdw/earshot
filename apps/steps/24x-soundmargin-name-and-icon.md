# Step 24x: Name the apps SoundMargin, with the new icon

**For the operator.** Nothing here needs an answer before the step is built.
No decision in `apps/DESIGN.md` section 2 changes, no identifier changes, the
marketing version stays `0.1.0`, and no entitlement, iCloud key or network
use is added. Four things you should know:

1. **The Mac app's bundle becomes `SoundMargin.app`.** A display name alone
   does not rename a Mac app in Finder or the Dock (Apple's text is quoted in
   2.1). So the Mac target's product name becomes SoundMargin. Its module
   stays `EarshotMac`, its bundle identifier, container, Keychain group and
   permissions are unchanged. Its process name becomes `SoundMargin`
   (Activity Monitor, `nettop`). After the first SoundMargin build is
   installed, check that `/Applications` holds `SoundMargin.app` and no
   `EarshotMac.app`; if both are there, move `EarshotMac.app` to the Trash
   (checklist item X-M1).
2. **The 16 pixel icon does not survive.** At 16 by 16 pixels the bars and
   lines merge into a green and grey smudge. At 32 pixels (which is what a
   Retina Mac uses for every "16 point" place) the four bars and three lines
   are distinct. I recommend accepting this. If you want a crisp 16 pixel
   icon for non-Retina displays, the only fix is a simplified small mark that
   you supply (for example the four bars alone, drawn for 16 and 32 pixels);
   this step does not invent one.
3. **App Store Connect.** The app records are still named `earshot` and
   `earshot for Mac`, and TestFlight shows those names. Rename them by hand
   (`RELEASE.md` gains the steps). Names are unique across the store; if
   `SoundMargin` is refused, use for example `SoundMargin (Alex)`.
4. **The picture's metadata.** `images/SoundMargin.png` carries a 23 KB
   `caBX` chunk (C2PA content credentials naming the image generator and a
   creation time). It is committed as it is, because the file must not be
   edited. The icons made from it carry none of it: they hold only IHDR,
   sRGB, IDAT and IEND.

The shapes that matter most:

- **One name, set once.** `AppName.display = "SoundMargin"` in EarshotCore is
  the only Swift literal with the name. Every text interpolates it
  (EarshotCore texts directly, the app layer through `AppInfo.displayName`,
  the extension through `ShareText.appName`). The bundles get it from one
  project-level line, `INFOPLIST_KEY_CFBundleDisplayName: SoundMargin`. Tests
  pin that `project.yml`, the three Info.plists and `AppName.display` agree.
- **A strict scan.** `apps/ci/app_name.py --check` (run by `make check`)
  lexes every Swift string literal and every Info.plist string in both apps
  and the extension. A literal containing "earshot" in any case fails unless
  it is on an exact allowlist of 50 Swift literals and 11 plist values, each
  an identifier with a reason. A stale allowlist entry also fails.
- **Icons from the picture.** `apps/ci/app_icon.py` decodes
  `images/SoundMargin.png` with `zlib` and all five PNG filters, and makes
  every size by exact area averaging in integer arithmetic. `--check`
  compares each catalog PNG's decoded scanlines with a sha256 pinned in the
  script, so it stays fast (well under a second). A unit test renders every
  size from the real picture and proves the pins, on Linux in CI and on the
  operator's Mac whenever `make check` runs there.
- **Both icons are the full square**, opaque, RGB without alpha. macOS 26
  masks it to the system's rounded shape (2.4).

## 1. Outcome

The iPhone app, the Mac app and the iPhone share extension are called
SoundMargin wherever a person sees a name: under the icon, in the share
sheet, in Finder, the Dock, the menu bar and the app menu, in the library
window's title, in System Settings privacy lists, in permission prompts, in
notifications and in every message. Both apps carry the operator's picture
as their icon. Every identifier is byte for byte what it was, so an
installed copy updates in place and keeps its meetings, settings, token and
permissions.

`make check` fails when a new visible text says "earshot", when a catalog
icon differs from what the script makes from the picture, when the picture
is missing or edited, or when `project.yml`, the plists and
`AppName.display` disagree. `apps/DESIGN.md` section 1 says the apps are
called SoundMargin and the project, repository and command-line tool keep
the name earshot (added by this plan). `apps/RELEASE.md` tells the operator
to rename the App Store Connect records. `apps/LIVE-CHECKLIST.md` gains a
"Step 24x" section.

## 2. Findings

### 2.1 How a Mac app gets its name in Finder and the Dock

- Apple, *Information Property List Key Reference*, `CFBundleDisplayName`
  (developer.apple.com/library/archive, CoreFoundationKeys, fetched
  2026-12-09): "In macOS, before displaying a localized name for your
  bundle, the Finder compares the value of this key against the actual name
  of your bundle in the file system. If the two names match, the Finder
  proceeds to display the localized name from the appropriate
  InfoPlist.strings file of your bundle. If the names do not match, the
  Finder displays the file-system name."
- Same reference, `CFBundleName`: "the short name of the bundle, which may
  be displayed to users in situations such as the absence of a value for
  CFBundleDisplayName. This name should be less than 16 characters long."
  "SoundMargin" is 11.
- Apple, *Internationalization and Localization Guide*: "For Mac apps, the
  user can rename the app in the Finder, so use the NSFileManager class to
  get the app name: ... displayNameAtPath:bundlePath". The name the system
  shows for a Mac app is the bundle's file name.
- Current docs page for `CFBundleDisplayName` (JSON of
  developer.apple.com/documentation/bundleresources): "The user-visible name
  for the bundle, used by Siri and visible on the iOS Home screen." Nothing
  about Finder.
- Today the Mac bundle is `EarshotMac.app` with display name `earshot`, which
  is why `LIVE-CHECKLIST.md` G5 items 4 and 57 already hedge "Finder may
  show EarshotMac".

**Conclusion.** A display name alone is not enough on macOS. The Mac
target's `PRODUCT_NAME` becomes `SoundMargin`: the bundle is
`SoundMargin.app`, `CFBundleName` (Xcode writes `$(PRODUCT_NAME)` into the
generated plist) and the executable are `SoundMargin`. The app menu, "About
SoundMargin", "Quit SoundMargin", Finder, the Dock, Cmd-Tab, System Settings
lists and notifications all read the bundle's name. On the iPhone the Home
screen, share sheet and Settings use `CFBundleDisplayName`, so the iPhone
app and the extension keep their product names (`EarshotiOS.app`,
`EarshotShare.appex`).

### 2.2 What moves with `PRODUCT_NAME` (XcodeGen 2.46.0 source, fetched)

Read from github.com/yonaskolb/XcodeGen at tag 2.46.0:

- `SettingPresets/base.yml` sets `PRODUCT_NAME: $(TARGET_NAME)`.
- `Sources/ProjectSpec/Target.swift`: a target key `productName`
  (`jsonDictionary.json(atKeyPath: "productName") ?? resolvedName`) sets
  `Target.productName`, from which `filename` (`<productName>.app`) is made.
  It is parsed but not described in `Docs/ProjectSpec.md`. It does **not**
  set the `PRODUCT_NAME` build setting.
- `PBXProjGenerator.swift` 1366 to 1378: for a unit-test bundle with no
  `TEST_HOST` setting, XcodeGen writes
  `$(BUILT_PRODUCTS_DIR)/\(dependencyTarget.productName).app/Contents/MacOS/\(dependencyTarget.productName)`
  on macOS. So setting only the `PRODUCT_NAME` build setting would leave
  `TEST_HOST` pointing at `EarshotMac.app/Contents/MacOS/EarshotMac`, which
  would no longer exist, and every Mac test would fail to find its host.
- The product file reference (`path: target.filename`) and the scheme's
  `BuildableName` (`SchemeGenerator.swift` line 157, `target.filename`) also
  come from `productName`.
- `SettingPresets/Products/bundle.unit-test.yml`: `BUNDLE_LOADER:
  $(TEST_HOST)`. It follows `TEST_HOST` by itself.
- `Docs/ProjectSpec.md`: `TEST_HOST` is set automatically "for unit tests
  that target an application", only when the target does not set it.

So the Mac target gets all three of: target key `productName: SoundMargin`
(file reference, scheme, automatic `TEST_HOST`), build setting
`PRODUCT_NAME: SoundMargin` (the real product), and `PRODUCT_MODULE_NAME:
EarshotMac` (Xcode's default is `$(PRODUCT_NAME:c99extidentifier)`, which
would make the module `SoundMargin` and break every `@testable import
EarshotMac`). `EarshotMacTests` also sets `TEST_HOST` explicitly, which the
spec documents, so test hosting does not rest on the undocumented key alone.

Generated today (`apps/Earshot.xcodeproj/project.pbxproj`, read locally):
`TEST_HOST = "$(BUILT_PRODUCTS_DIR)/EarshotMac.app/Contents/MacOS/EarshotMac"`
and `BUNDLE_LOADER = "$(TEST_HOST)"` for `EarshotMacTests`.

### 2.3 Every path that names a built product

Searched the repository (`grep -rn "EarshotMac\.app\|EarshotiOS\.app\|EarshotShare\.appex"`):

- `apps/ci/check-apple.sh` line 196 `MAC_APP=".../Release/EarshotMac.app"`
  and line 221 `.../Debug/EarshotMac.app/Contents/MacOS`. Both change. Lines
  206, 209 and 216 name `EarshotiOS.app` and `EarshotShare.appex`, which do
  not change. Every other Mac path in the script goes through `MAC_APP`.
- `apps/ci/app_icon.py --check-bundle` and `apple_config.py` take paths as
  arguments; their tests use synthetic `E.app` and `M.app`. No change.
- `apps/iOS/Tests/ShareExtensionBundleTests.swift` names `EarshotShare.appex`
  (unchanged).
- `apps/RELEASE.md` section 4 step 4 names `EarshotiOS.app` and
  `EarshotShare.appex` (unchanged). `apps/LIVE-CHECKLIST.md` lines 598, 599
  (`Products/Debug/EarshotMac.app`), 610 (Activity Monitor "Yes for
  EarshotMac"), 650 (`nettop ... -p EarshotMac`), 1061 and 1066
  (`startswith("EarshotMac.")`, nettop's `process.pid` names) change,
  because the process and bundle are renamed.
- `.github/workflows/` names no product path (`release.yml` titles the CLI
  release only). No CI workflow change and no host action.
- Schemes stay `EarshotiOS` and `EarshotMac`, so every `xcodebuild -scheme`
  line and `test_check_apple.py` stay as they are.

### 2.4 The Mac icon's shape on macOS 26

- Apple HIG *App icons* (JSON of developer.apple.com/design, change log
  entry October 28, 2026): "In iOS, iPadOS, and macOS, icons are square, and
  the system applies masking to produce rounded corners that precisely match
  the curvature of other rounded interface elements". "Produce appropriately
  shaped, unmasked layers. ... For iOS, iPadOS, and macOS icons, provide
  square layers so the system can apply rounded corners. ... Providing
  layers with pre-defined masking negatively impacts specular highlight
  effects and makes edges look jagged." Icon formats: "nonlayered bitmap
  images (such as PNG) or layered Icon Composer files". "If you provide a
  bitmap image instead, the system attempts to segment your icon, isolating
  the foreground elements from the background". Specifications: iOS, iPadOS,
  macOS layout shape "Square", 1024x1024 px.
- Apple, *Configuring your app icon*: "For macOS and tvOS, you need to supply
  an asset for each size." (the ten-entry Mac set stays).
- Reports, not Apple statements: heise ("Icons in macOS 26: Fighting the
  'Squircle' Prison") says macOS 26 shrinks icons that do not fit Apple's
  shape and puts a grey rounded plate behind them. An Apple Developer Forums
  post (thread 797971, May 2026, macOS 26.4.1, one tester) says the edge
  alpha decides: "alpha >= 253 -> filled rounded clip (no frame)", "alpha <=
  252 -> forced squircle frame + scaled-down inset".

**Choice: the full square, opaque, RGB without alpha, the same pixels as the
iPhone's.** It is what Apple's current guidance asks for, and by the forum
report a fully opaque square is clipped to the system's rounded shape with no
grey plate. The alternative, a rounded rectangle on the old Mac grid with
transparent margins, has translucent edges, which is the case that report
says gets the grey frame, and it needs an alpha channel that today's checks
(rightly, for iOS) refuse. No geometry or shadow is drawn. What the Dock,
Finder, Launchpad and Cmd-Tab actually show is a device check (X-M3); if
macOS shows a grey plate or a hard-cornered square, the operator reports it
and a follow-up decides (Icon Composer on a Mac is the documented path).

### 2.5 The share extension's icon and other marks

- Apple, *App Extension Programming Guide*, Creating an App Extension:
  "iOS Share extensions automatically employ the containing app's icon. If
  you provide a separate icon in your Share extension target, Xcode ignores
  it." So the extension changes with the app's icon; nothing to add.
- Notifications: HIG "The system automatically scales your icon to produce
  smaller variants that appear in certain locations, such as Settings and
  notifications." Both apps' notifications change with the app icon; no
  separate notification icon exists.
- The Mac menu bar item is an SF Symbol (`RecorderMenuBarLabel`:
  `waveform`, `record.circle`, `record.circle.fill`). It is not the old mark
  and does not change. Its accessibility labels ("earshot, recording, 1:01")
  do change (they are spoken).
- No in-app logo exists. `PlaceholderView` shows the name as text. The iPhone
  launch screen is generated (`UILaunchScreen_Generation: YES`) and blank.
  The Mac About panel draws the app icon by itself.

### 2.6 The picture and the resampler (probes in the scratch area)

- `images/SoundMargin.png`: sha256 `8421afddcd12374aefe3c6385c5d3d77ce6afbb34b1dfe22789e512631b26fc1`;
  chunks IHDR (1254 x 1254, depth 8, colour type 2, no interlace), `caBX`
  (23,654 bytes, C2PA manifest), one IDAT, IEND. No sRGB, gAMA or iCCP
  chunk, so it is treated as sRGB (the output PNGs carry `sRGB`).
- Row filters used: None 0, Sub 46, Up 549, Average 39, Paeth 620. All five
  decoders are needed (None for completeness and tests).
- Decoded pixels (RGB bytes, row-major, no filter bytes): sha256
  `95fdb4b3fd104d026f673c636e90174ccd0d7a41350f04b9fd983bef94f74e9c`.
- A pure-Python decoder plus exact area averaging (2.6.1) on this sandbox:
  inflate 0.02 s, unfilter 0.86 s, resample 0.11 s (16), 0.12 (32), 0.15
  (64), 0.18 (128), 0.21 (256), 0.32 (512), 0.60 (1024), about 1.7 s for
  all seven sizes; with PNG writing at zlib level 9 the whole `--write`
  took 4.9 s.
- Scanline digests of each size (per row a 0 filter byte then 3n bytes,
  exactly the layout `render` returns today), from the probe:

  | px | sha256 of the scanlines |
  |---|---|
  | 16 | `bfd778d83301ae5cb2bb0547f4482e89bca763c48223ff496e5af56233ff8756` |
  | 32 | `874904491cd40a6eda1a3b23fe027270b114cbd3077b5d28fa434098e1132c27` |
  | 64 | `0bacd30cf7e06dd7aecaecd6c578684bec0db3d760b411b5630b467b0661f6d6` |
  | 128 | `ce451cad12da90d823c6d56886a54189be63e8b6eb6b34bb4a733d52df250b64` |
  | 256 | `4b460ecc1c30394d38afec9bfed7c91cae5cf548722cc4e76c327cedfee380b3` |
  | 512 | `fda56c68eac2ce7f0c94791b9e80fb38922da839cf43bf9941feef361b530168` |
  | 1024 | `939362fb29d68ba264020f1564b09b66e73037eb4910e598f78db759e7f9601f` |

  An implementation of 2.6.1 must reproduce these exactly; they go into the
  script as `RENDER_SHA256`.
- File sizes at level 9: 16 px 0.4 KB, 32 px 1.0 KB, 64 px 2.9 KB, 128 px
  9.7 KB, 256 px 41 KB, 512 px 177 KB, 1024 px 678 KB. Both catalogs
  together are about 1.8 MB (today 132 KB), because the picture's background
  has fine grain. Acceptable; the alternative (smoothing the background)
  would change the operator's picture.

#### 2.6.1 The resampling method

Exact area averaging (a box filter over each output pixel's footprint), in
sRGB values, integers only:

- The source is square, side `W` (1254). For output side `n`, output index
  `i` covers source interval `[i*W/n, (i+1)*W/n)`. In units of `1/n` source
  pixel that is `[i*W, (i+1)*W)`; source pixel `s` covers `[s*n, (s+1)*n)`.
  The weight of `s` for `i` is the integer overlap
  `max(0, min((i+1)*W, (s+1)*n) - max(i*W, s*n))`; the weights for one `i`
  sum to `W`.
- Separable: first, for each source row, `n` horizontal sums per channel
  `H[y][i] = sum_s wx(i,s) * v[y][s]` (integers, no division). Then each
  output `(i, j)` channel is `S = sum_y wy(j,y) * H[y][i]`, and the byte is
  `(2*S + T) // (2*T)` with `T = W*W` (round half up). One division per
  output byte, exact.
- Why: every output size here is a reduction (1254 to 1024 is 1.22 times,
  to 16 is 78 times). Area averaging is the correct reduction filter for
  large factors (each source pixel counted once, no aliasing from skipped
  pixels), needs no trigonometry or powers, and in integers it is the same
  on every platform and Python version. Bilinear or bicubic sampling skips
  most pixels at 78 times; Lanczos needs `sin`.
- **Dead end: averaging in linear light.** I rendered 16 and 32 px with a
  linear-light lookup (sRGB to 16-bit linear, average, back). The off-white
  lines are slightly brighter, but 16 px is still a smudge and 32 px is not
  visibly better. It needs `pow` to build the table, which is not correctly
  rounded across libm builds. Not worth it.

#### 2.6.2 Small sizes, judged from renders (enlarged by pixel repetition)

- **16 px: does not survive.** The bars and the three lines merge into one
  green and grey blob in the middle of a dark square. It is recognisable by
  colour only. On the Mac this file is used only on non-Retina displays
  (Finder list view, sidebars, "Open With" menus).
- **32 px: survives.** The four bars and three lines are distinct; the bars
  are 1 to 2 px wide and soft, the lines are grey rather than white. This is
  what a Retina Mac uses for every 16 point place.
- **64 px and up: clear.**
- The iPhone has only the 1024 px file; the system makes its own small
  sizes (Settings, notifications, Spotlight at 2x or 3x), which are 40 px
  and up and read like the 64 px render.

The plan accepts this and tells the operator (top of this plan); it does not
draw a new mark.

### 2.7 Swift probe

`swiftc -swift-version 6` (6.0.x, Linux) compiled
`public enum AppName { public static let display = "SoundMargin" }`, a
`public static let` built by interpolating it into another `public static
let` in a different enum, and an `Error` whose `description` interpolates it
inside a `switch`. All print as expected. Swift 6 mode raises no concurrency
diagnostic for these `static let` Strings.

### 2.8 The inventory of "earshot" in string literals

I wrote a small Swift string-literal lexer in Python (handles `//` and nested
`/* */` comments, `"..."`, `"""..."""`, raw `#"..."#`, escapes and nested
`\(...)` interpolations) and ran it over `EarshotCore/Sources`,
`Shared/Sources`, `iOS/App`, `iOS/Share`, `iOS/Common` and `macOS/App`: 164
literals contain "earshot" in some case. Section 5.3 sorts every one of
them. The same run over the test folders found 490, of which the visible
texts are listed in 6.4.

### 2.9 What cannot be checked here

Anything needing Xcode, a simulator, a device or App Store Connect: that the
generated project hosts the Mac tests in `SoundMargin.app`; what Finder, the
Dock and System Settings show; how macOS 26 masks the icon; what TestFlight
does with an installed `EarshotMac.app` when the update is `SoundMargin.app`;
that TCC keeps the microphone and system audio grants. These are planned from
the Apple texts and the XcodeGen source above and are proved by CI's macOS
job (2.2, 2.3) or by the device checks in section 7.

On the update in place: TCC, the app container
(`~/Library/Containers/<prefix>.earshot.mac`), preferences, notification
settings and the Keychain group are all keyed by bundle identifier (and, for
TCC, the code signing requirement, which does not include the bundle's file
name). `tccutil reset <service> <bundle id>`, used in G5 item 4, takes the
bundle identifier. No login item exists (`SMAppService` is not used). So
renaming the bundle should keep everything; X-M1 and X-I1 check it. When the
Mac App Store renamed an app in an update while keeping its identifier, the
installer replaced the old bundle with the newly named one (I recall
Microsoft Remote Desktop becoming Windows App in 2024; unverified here).
TestFlight says "The build you choose will replace what's currently
installed" (`RELEASE.md` 7.3). If both bundles end up in `/Applications`,
Launch Services has two registrations of one identifier and which one it
picks is not documented; the checklist removes the old one.

## 3. Files

| File | Change |
|---|---|
| `images/SoundMargin.png` | Not touched. Committed by the orchestrator. |
| `apps/project.yml` | Display name `SoundMargin`; Mac `productName`, `PRODUCT_NAME`, `PRODUCT_MODULE_NAME`; `EarshotMacTests` `TEST_HOST` (4.2). |
| `apps/iOS/Support/Info.plist` | `NSMicrophoneUsageDescription`, `UTTypeDescription` (4.3). |
| `apps/macOS/Support/Info.plist` | `NSMicrophoneUsageDescription`, `NSAudioCaptureUsageDescription`, `UTTypeDescription`, `CFBundleTypeName` (4.3). |
| `apps/iOS/Support/EarshotShare-Info.plist` | Unchanged. |
| `apps/EarshotCore/Sources/EarshotCore/AppName.swift` | New. `AppName.display`. |
| `apps/EarshotCore/Sources/EarshotCore/*.swift` | Every visible text in 5.3 table A builds the name from `AppName.display`. `ShareText.appName = AppName.display`. |
| `apps/Shared/Sources/AppInfo.swift` | `displayName = AppName.display`. |
| `apps/Shared/Sources/{PlaceholderView,MeetingsFolderAccess,SettingsViewModel}.swift` | Texts use `AppInfo.displayName`. |
| `apps/iOS/App/Sharing/ShareOptionsSheet.swift`, `apps/iOS/App/Transcription/DebugExitSwitch.swift` | Texts use `AppInfo.displayName`. |
| `apps/macOS/App/EarshotMacApp.swift`, `Library/MacLibraryView.swift`, `Recorder/RecorderMenuView.swift`, `Capture/AudioCapture.swift` | Window title, alert title, menu buttons, messages use `AppInfo.displayName`. |
| `apps/iOS/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` | Regenerated by `app_icon.py --write`. |
| `apps/macOS/App/Assets.xcassets/AppIcon.appiconset/icon_*.png` (10) | Regenerated. Both `Contents.json` files unchanged. |
| `apps/ci/app_icon.py` | Formula drawing replaced by decode plus area averaging, source and render pins (4.4). |
| `apps/ci/test_app_icon.py` | Render tests replaced; source, decoder and resampler tests added (6.2). |
| `apps/ci/app_name.py` | New. The scan, the allowlists, the name agreement for `check-apple.sh` and the docs (4.5). |
| `apps/ci/test_app_name.py` | New (6.3). |
| `apps/ci/check-apple.sh` | Two paths: `Release/SoundMargin.app`, `Debug/SoundMargin.app/Contents/MacOS`. |
| `Makefile` | `lint` gains `python3 -I apps/ci/app_name.py --check`; the icon line's message changes. |
| `apps/EarshotCore/Tests/EarshotCoreTests/AppNameTests.swift` | New (6.1). |
| EarshotCore, Shared, iOS and macOS test files in 6.4 | Expected texts updated to the new words. |
| `apps/Shared/Tests/AppBundleTests.swift`, `apps/macOS/Tests/MacBundleTests.swift`, `apps/macOS/Tests/CaptureInfoPlistTests.swift`, `apps/iOS/Tests/RecordingInfoPlistTests.swift`, `apps/iOS/Tests/ShareExtensionBundleTests.swift` | Name tests (6.1). |
| `apps/DESIGN.md` | Section 1 passage on the name (already added by this plan; see 8). |
| `apps/RELEASE.md`, `apps/APPLE-SETUP.md`, `apps/FAMILY-SETUP.md`, `apps/LIVE-CHECKLIST.md`, `apps/README.md` | Section 5.6. |

Not touched: `bin/`, `python/`, `tests/`, `etc/`, `install.sh`, root
`README.md`, `.github/workflows/`, `apps/ci/ci.yml`, `apps/ci/apple_config.py`
and its allowlists, every `.entitlements` file, `apps/Earshot.xcconfig`,
`apps/local.xcconfig.example`, `apps/PLAN.md`, `apps/DESIGN.md` section 2.

## 4. Interfaces

### 4.1 EarshotCore

```swift
// apps/EarshotCore/Sources/EarshotCore/AppName.swift
/// The name a person sees (DESIGN section 1, step 24x). The only Swift
/// literal holding it; apps/project.yml and the Info.plists hold it too,
/// and AppNameTests pins that they agree.
public enum AppName {
    public static let display = "SoundMargin"
}
```

`ShareText.appName` stays and becomes `public static let appName =
AppName.display`. `AppInfo.displayName` (Shared) becomes `static let
displayName = AppName.display`. Use: EarshotCore code writes
`\(AppName.display)`; app code under `Shared/`, `iOS/App` and `macOS/App`
writes `\(AppInfo.displayName)` (AppInfo is in every app source file's
module, and `EarshotMacApp.swift` and `PlaceholderView.swift` do not import
EarshotCore); the extension uses `ShareText`.

### 4.2 `apps/project.yml`

Project level, replacing the old line, still above `targets:` and still the
only `INFOPLIST_KEY_CFBundleDisplayName`:

```yaml
    INFOPLIST_KEY_CFBundleDisplayName: SoundMargin
```

`EarshotMac` gains a target key and two settings (other lines unchanged):

```yaml
  EarshotMac:
    type: application
    platform: macOS
    productName: SoundMargin
    ...
    settings:
      base:
        PRODUCT_NAME: SoundMargin
        PRODUCT_MODULE_NAME: EarshotMac
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac
        ...
```

`EarshotMacTests` gains:

```yaml
        TEST_HOST: $(BUILT_PRODUCTS_DIR)/SoundMargin.app/Contents/MacOS/SoundMargin
```

No other target sets `productName`, `PRODUCT_NAME`, `PRODUCT_MODULE_NAME` or
`TEST_HOST`. Every `PRODUCT_BUNDLE_IDENTIFIER`, `CODE_SIGN_ENTITLEMENTS`,
`INFOPLIST_FILE`, `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` line is
byte for byte as before. The word `SoundMargin` occurs exactly 5 times in
the file (display name, `productName`, `PRODUCT_NAME`, twice in `TEST_HOST`).

### 4.3 Info.plist texts

iPhone (`apps/iOS/Support/Info.plist`):
- `NSMicrophoneUsageDescription`: `SoundMargin records the room through the
  microphone so your meeting can be transcribed.`
- `UTExportedTypeDeclarations[0].UTTypeDescription`: `SoundMargin meeting`

Mac (`apps/macOS/Support/Info.plist`):
- `NSMicrophoneUsageDescription`: `SoundMargin records your microphone so
  what you say in a meeting can be transcribed.`
- `NSAudioCaptureUsageDescription`: `SoundMargin records the call audio
  playing on this Mac so the other side of a meeting can be transcribed.`
- `UTExportedTypeDeclarations[0].UTTypeDescription`: `SoundMargin meeting`
- `CFBundleDocumentTypes[0].CFBundleTypeName`: `SoundMargin meeting`

Each is the old text with `earshot` replaced; no other word changes.
`CFBundleTypeName` is the document type's human name (Finder "Kind" when no
type description wins); documents are matched by `LSItemContentTypes`, which
does not change. Every identifier in the plists (the App Group string, type
identifiers, `earshotmeeting`, the URL name and the `earshot` scheme, the
`EarshotAppGroup` key) is unchanged.

### 4.4 `apps/ci/app_icon.py`

Usage line and exit codes unchanged (`--write`, `--check`, `--check-bundle
APP --platform P`; 0, 1 with one line per problem on stderr, 2 on bad
usage). Module docstring rewritten: the icons are made from
`images/SoundMargin.png` by area averaging in integer arithmetic. Standard
library only (`argparse`, `functools`, `hashlib`, `json`, `plistlib`, `re`,
`struct`, `sys`, `zlib`, `dataclasses`, `pathlib`); no `math`.

Removed: `BG`, `FG`, `CX`, `CY`, `DOT_RADIUS`, `ARC_RADII`, `STROKE`,
`_SQRT61`, `_distance`, `_channel`. Kept as they are: `CATALOGS`,
`ICON_SET`, `ICON_NAME`, `PNG_SIGNATURE`, `ICON_NAME_RE`, `_MAC_SIZES`,
`IconFile`, `icon_files`, `_chunk`, `encode_png`, `decode_png` (the strict
decoder for catalog files), `check_bundle` and its helpers.

New:

```python
SOURCE = "images/SoundMargin.png"          # relative to the repository root
SOURCE_SHA256 = "8421afddcd12374aefe3c6385c5d3d77ce6afbb34b1dfe22789e512631b26fc1"
SOURCE_PIXELS_SHA256 = "95fdb4b3fd104d026f673c636e90174ccd0d7a41350f04b9fd983bef94f74e9c"
RENDER_SHA256 = {16: "...", 32: "...", 64: "...", 128: "...",
                 256: "...", 512: "...", 1024: "..."}   # the table in 2.6

@dataclass(frozen=True)
class Source:
    size: int        # width == height
    rgb: bytes       # size*size*3 bytes, row-major, no filter bytes

def decode_source_png(data: bytes) -> Source
    """Any valid 8-bit RGB (colour type 2), non-interlaced, square PNG.
    Checks the signature and every chunk's CRC; IHDR first, IDAT chunks
    consecutive, IEND last; ancillary chunks (first letter lowercase, such
    as caBX) and PLTE are skipped; any other critical chunk, any other
    depth, colour type or interlace, a non-square image, or inflated data
    of the wrong length raises ValueError. Undoes filters 0 to 4 per the
    PNG specification with 3 bytes per pixel (Paeth: pa <= pb and pa <= pc
    gives a, else pb <= pc gives b, else c). A filter byte above 4 raises."""

def read_source(root: Path) -> tuple[Source | None, list[str]]
    """(Source, []) when root/SOURCE exists, its sha256 is SOURCE_SHA256 and
    it decodes; otherwise (None, [one problem line])."""

def resample(source: Source, n: int) -> bytes
    """n rows, each b'\\x00' then 3n bytes: exact area averaging (2.6.1)."""

@functools.lru_cache(maxsize=None)
def render(pixels: int) -> bytes
    """resample() of the repository's own source; raises ValueError with
    read_source's problem when it is missing or changed."""

def write(root: Path) -> list[str]
    """Reads root/SOURCE. On a source problem, or when any size's resample
    sha256 differs from RENDER_SHA256, returns the problems and writes
    nothing. Otherwise writes both catalogs exactly as today (Contents.json
    files, ten Mac files, one iPhone file; IHDR, sRGB, IDAT at zlib level 9,
    IEND) and returns []."""

def check(root: Path) -> list[str]
```

`check(root)` keeps every current check (catalog folders, both
`Contents.json`, entries, unexpected files, dimensions, RGB without alpha,
chunk order, project.yml's two `ASSETCATALOG_COMPILER_APPICON_NAME`). It
changes in two ways:

- The pixel comparison is `hashlib.sha256(raw).hexdigest() ==
  RENDER_SHA256[pixels]` on the decoded scanlines, so `--check` decodes no
  source and resamples nothing.
- It adds the source check: the source is not decoded, only hashed.

`write` and `render` use `root/SOURCE` (the tests copy the real file into
their temporary roots). `main` returns 1 with the problems when `write`
returns any.

Problem lines, exact:

- `images/SoundMargin.png: missing; the app icons are made from it`
- `images/SoundMargin.png: sha256 is <actual>, expected <SOURCE_SHA256>; the icon source must not change (for a new picture, update SOURCE_SHA256 and RENDER_SHA256 in apps/ci/app_icon.py, then run it with --write)`
- `images/SoundMargin.png: cannot be decoded (<reason>)` (write only)
- `apps/ci/app_icon.py: the <n> px icon does not match RENDER_SHA256; nothing was written` (write only)
- `<catalog file>: differs from what apps/ci/app_icon.py makes from images/SoundMargin.png; run it with --write` (replaces "differs from what apps/ci/app_icon.py draws")

A missing or changed source is reported by `--check` and the catalog checks
still run, so the output names every problem at once.

Timing to expect: `--check` well under a second (a 1.2 MB sha256 and 11
small decodes). `--write` about 5 s. The unit test that proves the pins about
3 s.

### 4.5 `apps/ci/app_name.py`

```
python3 -I apps/ci/app_name.py --check [--root DIR]
Exit 0 when fine, 1 with one line per problem on stderr, 2 on bad usage.
```

Constants and functions:

```python
NAME = "SoundMargin"
OLD = re.compile(r"earshot", re.IGNORECASE)
SWIFT_ROOTS = ["EarshotCore/Sources", "Shared/Sources", "iOS/App", "iOS/Share",
               "iOS/Common", "macOS/App"]                       # relative to apps/
PLISTS = ["iOS/Support/Info.plist", "macOS/Support/Info.plist",
          "iOS/Support/EarshotShare-Info.plist"]
NAME_FILE = "EarshotCore/Sources/EarshotCore/AppName.swift"
DOCS = ["RELEASE.md", "APPLE-SETUP.md", "FAMILY-SETUP.md", "LIVE-CHECKLIST.md", "README.md"]

@dataclass(frozen=True)
class Allowed:
    path: str      # relative to apps/
    literal: str   # exactly as swift_literals() reports it
    reason: str    # non-empty

ALLOWED_SWIFT: list[Allowed]   # the 50 rows of 5.3 table B
ALLOWED_PLIST: list[tuple[str, str, str, str]]   # (plist path, key path, value, reason), 11 rows of 5.3 table C

def swift_literals(source: str) -> list[tuple[int, str]]
    """(line, text) per string literal. Text is the literal's source text
    between the delimiters, escapes left as written, and each interpolation
    replaced by the four characters \\(…) . Literals inside an interpolation
    are reported on their own. Comments (// to end of line, nested /* */)
    are skipped; a // or /* inside a string is not a comment; # directives
    are code. Handles "...", multi-line \"\"\"...\"\"\", and raw #"..."#,
    ##"..."## (escape and interpolation are then \\# and \\#( )."""

def plist_strings(obj, path="") -> list[tuple[str, str]]
    """(key path, value) for every string value; key path joins dict keys
    and list indexes with '/'."""

def check(root: Path, allowed_swift=ALLOWED_SWIFT, allowed_plist=ALLOWED_PLIST) -> list[str]
```

`check` reports, one line each:

1. **Swift scan.** For every `*.swift` under `SWIFT_ROOTS`, every literal
   that matches `OLD` and is not `Allowed(path, literal, _)`:
   `apps/<path>:<line>: "<literal>" says earshot; use AppName.display (or AppInfo.displayName in the apps), or add an identifier to ALLOWED_SWIFT with a reason`.
2. **Stale Swift entries.** An allowlist row whose literal is not found in
   its file: `apps/ci/app_name.py: ALLOWED_SWIFT entry <path> "<literal>" matches nothing; remove it`.
3. **Plist scan.** Every string value in `PLISTS` that matches `OLD` and is
   not `(plist, key path, value)` in `ALLOWED_PLIST`; and stale plist rows,
   worded as 1 and 2.
4. **The name is written once in Swift.** A literal matching
   `soundmargin` (any case) in any file under `SWIFT_ROOTS` other than
   `NAME_FILE`; and `NAME_FILE` must hold exactly one literal, `NAME`.
5. **Text resources cannot hide text.** Any `*.strings`, `*.stringsdict`,
   `*.xcstrings`, `*.storyboard` or `*.xib` under `SWIFT_ROOTS`, `iOS/` or
   `macOS/` is a problem (none exists; the scan does not read them).
6. **Product paths.** `apps/ci/check-apple.sh` contains
   `Build/Products/Release/SoundMargin.app"` and
   `Build/Products/Debug/SoundMargin.app/Contents/MacOS"` and no
   `EarshotMac.app`.
7. **Docs.** No file in `DOCS` (under `apps/`) contains `EarshotMac.app`,
   `-p EarshotMac` or `startswith("EarshotMac.")`.
8. Every `Allowed.reason` and plist reason is non-empty.

Case: `OLD` is case-insensitive, so `EarshotAppGroup` and
`$(EARSHOT_BUNDLE_ID_PREFIX)` inside a value are caught and must be
allowlisted (they are, as identifiers). Type names in code (for example
`EarshotSettings`) are not literals and are not scanned.

The scan is strict by construction: an allowlist row names one file and one
exact literal, so the same words in another file, or a changed sentence in
the same file, fail. Table B holds identifiers only, no sentence.

The agreement of `project.yml` and the plists with `AppName.display` is
tested in Swift (6.1), where the constant is; `app_name.py` does not repeat
it.

`Makefile`, `lint` target, after the `app_icon.py` line:

```make
	@python3 -I apps/ci/app_icon.py --check && echo "app icons match images/SoundMargin.png"
	@python3 -I apps/ci/app_name.py --check && echo "app name: no visible earshot, SoundMargin written once"
```

### 4.6 `apps/ci/check-apple.sh`

```bash
MAC_APP="${DERIVED}/Build/Products/Release/SoundMargin.app"
...
  --debug-marker "${DERIVED}/Build/Products/Debug/SoundMargin.app/Contents/MacOS" --expect present
```

Nothing else changes (schemes, signing arguments, iPhone paths).

## 5. Behaviour and edge cases

### 5.1 Identifiers stay

Byte for byte unchanged: every `PRODUCT_BUNDLE_IDENTIFIER`; the App Group
`group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios`; every `.entitlements` file;
the Keychain service `earshot.earmark` and accounts; the background session
`earshot.uploads`; the log subsystem `earshot`; preference keys
`earshot.*`; file names `.earshot-*`, `.earshotmeeting`; the type identifier
`$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle`; the URL scheme and
`earshot://setup`; notification, category and action identifiers; queue
labels; target, scheme and module names; `EarshotCore`; the `Info.plist`
key `EarshotAppGroup`; `apps/Earshot.xcconfig` and `EARSHOT_BUNDLE_ID_PREFIX`.

### 5.2 Files the user keeps

- **Notes footer** `_generated by earshot (<backend>/<model>) <time>_`
  (`NotesFile.render`, and `LibrarySearch.footerPrefix` which skips it in
  search): **stays.** The command-line tool writes the same line
  (`python/summarize.py` line 391), `tests/fixtures/meeting-folder/notes/*.md`
  hold it, `apps/ci/summary_reference.py --check` compares the two, and
  search would otherwise index the footer of every older note. It is a file
  format other tools read, so it is an identifier.
- **`transcript.json` `warnings`**: `TranscriptDocument.textOnlyWarning`
  ("earshot could not analyse the audio, ...") **changes** to
  `"\(AppName.display) could not analyse the audio, so speakers were labelled from the text alone."`.
  Warnings are sentences for a reader, listed beside earmark's own; no code
  matches their text (searched: only tests compare it). Older transcripts keep
  their old sentence.
- **`meeting.json`**: no field holds the app's name (the inventory found
  none). Nothing changes.
- **Meeting bundles** (`.earshotmeeting`): the extension and the internal
  layout stay. Their error descriptions (`MeetingBundleError.description`)
  reach the screen through "could not import this file: ...", so they
  change (5.3 table A).
- **Capture Spike report** (Debug build only, copied by the operator):
  header `earshot capture spike` changes to `\(AppName.display) capture spike`.

### 5.3 The inventory

**Table A: visible texts that change.** In each, the word `earshot` becomes
the name, interpolated (`\(AppName.display)` in EarshotCore,
`\(AppInfo.displayName)` in the apps), and nothing else changes except the
articles and identifiers noted. Grammar: "an earshot meeting" becomes "a
SoundMargin meeting" (MacBundleImport `.notABundleFile`, MeetingBundle
`.notABundle`). `earshot's Settings` becomes `\(AppName.display)'s
Settings`.

| File | Texts |
|---|---|
| EarshotCore `AppRouting.swift` | 21, 23 |
| `CallEndWatch.swift` | `notificationBody` |
| `CallMicrophone.swift` | 52 |
| `CallMixTranscript.swift` | `textOnlyWarning` |
| `CaptureSpikeReport.swift` | 102 header |
| `ContextFolderChoice.swift` | 21, 23, 40 |
| `ContextFolderText.swift` | 90 to 91 |
| `EarlierMeetingsText.swift` | 49, 53, 58 |
| `LinkAddress.swift` | 11 |
| `LinkStatus.swift` | `privacyNote`, `removeMessage`, 53 |
| `LinkTranscriber.swift` | `LinkReadyNotice.body`, 24, 27 |
| `MacBundleImport.swift` | 59 (written `"This is not a \(AppName.display) meeting file. Only .\(MeetingBundle.fileExtension) files can be imported."`), 61, 63, 67 |
| `MacMeetingEditor.swift` | 14, 18, 19 |
| `MacMeetingMove.swift` | 15, 22, 23, 24, 27 |
| `MacPending.swift` | 125, 130, 131 |
| `MacRecorderText.swift` | 19, 21, 23, 25, 27, 29, 31, 55, 57, 59, 61 (the folder prefix written `\(RecordingDelivery.incomingPrefix)`), the four menu bar accessibility labels 91 to 101 (`AppName.display`, `"\(AppName.display), starting a recording"`, ...), 148, 150, 159, 161 |
| `MacTranscribeAgain.swift` | 16, 64, 74, 136, 142, 145, 147 |
| `MeetingAudioRemoval.swift` | 18, 28 |
| `MeetingBundle.swift` | `description` of `.notABundle`, `.unsupported`, `.unknownFile`, `.totalTooLarge` |
| `MeetingEdits.swift` | 12, 13 |
| `MeetingPlayback.swift` | 34 |
| `MeetingShare.swift` | 44, 64 (`Send to \(AppName.display) on a Mac`), 65 |
| `PhoneTranscriber.swift` | `TranscriptReadyNotice.body` |
| `RecordingTypes.swift` | 42, 44, 50, 63, 67, 69 |
| `SetupForm.swift` | 36, 37 |
| `SetupLink.swift` | 23 |
| `ShareText.swift` | `appName = AppName.display` |
| `SummaryStatus.swift` | 22, 81, 91 |
| `TokenStore.swift` | 29, 30, 31, 49 |
| `TranscriptionStatus.swift` | 42, 46, 58, 99, 104, 113 |
| Shared `AppInfo.swift` | `displayName = AppName.display` |
| `MeetingsFolderAccess.swift` | 86 panel message |
| `PlaceholderView.swift` | 9 `"\(AppInfo.displayName) is set up."` |
| `SettingsViewModel.swift` | `removeHelpText` |
| iOS `ShareOptionsSheet.swift` | alert title 35, 120 |
| iOS `DebugExitSwitch.swift` | 78 (Debug build text) |
| macOS `EarshotMacApp.swift` | `Window(AppInfo.displayName, id: "library")` |
| macOS `MacLibraryView.swift` | `.alert(AppInfo.displayName, isPresented: ...)` |
| macOS `RecorderMenuView.swift` | `"Open \(AppInfo.displayName)"`, `"Quit \(AppInfo.displayName)"` |
| macOS `AudioCapture.swift` | 26, 31 |

Line numbers are today's. The implementer runs `app_name.py --check` until
it reports nothing; the table is the expected set, not a substitute for the
scan.

SwiftUI: `Window`, `.alert`, `Button` and `Text` all have `StringProtocol`
or `LocalizedStringKey` initialisers; an interpolated literal becomes a
`LocalizedStringKey` with a `String` argument, and a plain `String` value
uses the `StringProtocol` overload. If `Window(AppInfo.displayName, id:)`
does not resolve in CI, use `Window(Text(AppInfo.displayName), id:)`.

**Table B: Swift literals that stay (`ALLOWED_SWIFT`, 50 rows).** Paths
relative to `apps/`; `C/` is `EarshotCore/Sources/EarshotCore/`.

| Path | Literal | Reason |
|---|---|---|
| C/CallEndWatch.swift | `earshot-call-ended` | notification and category identifier; delivered notifications and the registered category keep it |
| C/CallEndWatch.swift | `earshot-call-end-stop` | notification action identifier |
| C/CallEndWatch.swift | `earshot-call-end-keep` | notification action identifier |
| C/CaptureDevices.swift | `earshot-capture-` | UID prefix of the app's own private aggregate device; recognises ones left by older builds |
| C/EarshotSettings.swift | `earshot.server-url` | preference key (DESIGN 4.5); renaming loses settings |
| C/EarshotSettings.swift | `earshot.settings` | preference key |
| C/EarshotSettings.swift | `earshot.meetings-folder-bookmark` | preference key |
| C/EarshotSettings.swift | `earshot.microphone` | preference key |
| C/EarshotSettings.swift | `earshot.context-folders` | preference key |
| C/LibrarySearch.swift | `_generated by earshot (` | notes footer written by the command-line tool and NotesFile; search skips it |
| C/LinkTranscriber.swift | `earshot.link.` | notification identifier prefix |
| C/MeetingBundle.swift | `earshotmeeting` | file extension of meeting bundles |
| C/MeetingFolder.swift | `.earshot-ignore` | marker file name on disk |
| C/MicrophoneChoice.swift | `earshot-automatic` | stored microphone choice value |
| C/MultipartForm.swift | `earshot-` | multipart boundary prefix, sent to earmark, never shown |
| C/NotesFile.swift | `\(…)\n\n---\n_generated by earshot (\(…)/\(…)) \(…)_\n` | notes footer format shared with python/summarize.py and its fixtures |
| C/PhoneTranscriber.swift | `earshot.transcript.` | notification identifier prefix |
| C/RecordingDelivery.swift | `.earshot-incoming-` | folder name prefix on disk |
| C/RecordingDelivery.swift | `.earshot-delivering` | marker file name on disk |
| C/RecordingDelivery.swift | `..earshot-delivering.tmp-` | temporary file prefix on disk |
| C/RecordingFinisher.swift | `.earshot-recording` | marker file name on disk |
| C/RecordingTypes.swift | `.earshot-upload-sent.json` | file name on disk |
| C/RecordingTypes.swift | `.earshot-links.json` | file name on disk |
| C/RecordingTypes.swift | `.earshot-summary-warm.json` | file name on disk |
| C/SetupLink.swift | `earshot` | URL scheme of setup links (earshot://setup) |
| C/TranscribeAgainFiles.swift | `.earshot-transcribe-again` | marker file name on disk |
| C/TranscribeAgainFiles.swift | `.earshot-earlier-notes` | file name on disk |
| C/UploadTicket.swift | `earshot-upload/1 ` | background upload taskDescription format, read back after relaunch |
| Shared/Sources/BackgroundUploader.swift | `earshot.uploads` | background URLSession identifier; in-flight uploads are found by it |
| Shared/Sources/KeychainItem.swift | `earshot.earmark` | Keychain service of the stored token |
| Shared/Sources/OSLogSink.swift | `earshot` | log subsystem |
| iOS/App/Library/LibraryModel.swift | `earshot summary` | background task name, seen only in debugging tools |
| iOS/App/Links/LinkModel.swift | `earshot links` | background task name |
| iOS/App/Recording/AudioEngineInput.swift | `earshot.recording.append` | dispatch queue label |
| iOS/App/Recording/RecorderModel.swift | `earshot.debug.free-bytes` | Debug preference key |
| iOS/App/Recording/RecorderModel.swift | `earshot.debug.free-bytes-after-start` | Debug preference key |
| iOS/App/Recording/RecorderModel.swift | `earshot recover recordings` | background task name |
| iOS/App/Recording/RecorderModel.swift | `earshot finish recording` | background task name |
| iOS/App/Transcription/DebugExitSwitch.swift | `earshot.debug.exit-after-next-upload` | Debug preference key |
| iOS/App/Transcription/DebugExitSwitch.swift | `earshot debug exit` | background task name |
| iOS/App/Transcription/TranscriptionModel.swift | `earshot transcription` | background task name |
| iOS/Common/SharedContainer.swift | `EarshotAppGroup` | Info.plist key name |
| iOS/Common/SharedContainer.swift | `earshot.earmark` | Keychain service of the share setup item |
| macOS/App/Capture/AudioCapture.swift | `earshot.capture.writer` | dispatch queue label |
| macOS/App/Capture/DeviceIO.swift | `earshot.capture.overload` | dispatch queue label |
| macOS/App/Capture/InputLossWatch.swift | `earshot.capture.loss` | dispatch queue label |
| macOS/App/Capture/SystemAudioTap.swift | `earshot` | name of a private process tap; private taps are not listed anywhere |
| macOS/App/Capture/SystemAudioTap.swift | `earshot capture` | name of a private aggregate device; not listed in Audio MIDI Setup or other apps |
| macOS/App/Library/FolderWatcher.swift | `earshot.folder-watcher` | dispatch queue label |
| macOS/App/Transcription/MacNotifications.swift | `earshot-silent-microphone` | notification identifier |

The literals are written in the script exactly as `swift_literals` reports
them (for the footer: backslash-n as the two characters `\` `n`, and
`\(…)` for each interpolation).

**Table C: plist values that stay (`ALLOWED_PLIST`, 11 rows).** I = iOS
`Info.plist`, M = macOS `Info.plist`, S = `EarshotShare-Info.plist`.

| Plist | Key path | Value | Reason |
|---|---|---|---|
| I | `EarshotAppGroup` | `group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios` | App Group identifier |
| I | `UTExportedTypeDeclarations/0/UTTypeIdentifier` | `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle` | type identifier |
| I | `UTExportedTypeDeclarations/0/UTTypeTagSpecification/public.filename-extension/0` | `earshotmeeting` | file extension |
| I | `CFBundleURLTypes/0/CFBundleURLName` | `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.setup-link` | URL type identifier |
| I | `CFBundleURLTypes/0/CFBundleURLSchemes/0` | `earshot` | URL scheme |
| M | `UTExportedTypeDeclarations/0/UTTypeIdentifier` | `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle` | type identifier |
| M | `UTExportedTypeDeclarations/0/UTTypeTagSpecification/public.filename-extension/0` | `earshotmeeting` | file extension |
| M | `CFBundleDocumentTypes/0/LSItemContentTypes/0` | `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle` | type identifier |
| M | `CFBundleURLTypes/0/CFBundleURLName` | `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.setup-link` | URL type identifier |
| M | `CFBundleURLTypes/0/CFBundleURLSchemes/0` | `earshot` | URL scheme |
| S | `EarshotAppGroup` | `group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios` | App Group identifier |

A visible sentence that names a real file or folder (the `.earshotmeeting`
extension, the `.earshot-incoming-` folder) interpolates the identifier's
constant, so the sentence itself carries no "earshot" literal and the scan
stays strict. The scan does not look inside interpolations by design; do not
use an identifier constant to spell the app's name.

### 5.4 The icon pipeline

- Both catalogs: same `Contents.json` as today (iOS one 1024 entry; Mac ten
  entries at 16, 32, 32, 64, 128, 256, 256, 512, 512, 1024 px, ten distinct
  files). iOS `AppIcon-1024.png` and Mac `icon_512x512@2x.png` hold the same
  pixels.
- Output PNGs: IHDR (8-bit RGB), sRGB (perceptual), one IDAT (zlib level 9,
  filter 0 on every row), IEND. Nothing from the source's `caBX` is copied.
- `decode_png` (catalog files) keeps its strictness: sRGB right after IHDR,
  no other chunk. Do not loosen it to read the source; the source has its
  own decoder.
- Pixel identity across platforms rests on integer arithmetic and `zlib`
  inflate (exact). Deflate output bytes differ between zlib builds, which is
  why catalogs are compared by decoded scanlines (unchanged rule from 22a).

### 5.5 The Mac bundle rename

- The bundle, `CFBundleName` and the executable become `SoundMargin`. The
  module stays `EarshotMac` (`@testable import EarshotMac` in
  `macOS/Tests` and `Shared/Tests` compiles unchanged). The scheme stays
  `EarshotMac`.
- An Xcode Debug build lands in `DerivedData/.../Debug/SoundMargin.app`. An
  older `EarshotMac.app` in the operator's `apps/DerivedData` stays
  registered with Launch Services until it is removed; the docs say to run
  Product > Clean Build Folder once after this step (5.6).
- The Mac archive (`EarshotMac` scheme) holds `SoundMargin.app`; the
  Organizer may list it as SoundMargin.

### 5.6 Documents

Rule for every document: change "earshot" where it means the app a person
installs, opens, sees or reads (a label, a menu item, a window, a prompt, a
message, Finder's name, a process name); keep it where it means the project,
the repository, the command-line tool, or an identifier (bundle ids,
`<prefix>.earshot.*`, `earshot://`, `.earshotmeeting`, the log subsystem
`earshot`, scheme and target names). Quoted message texts change with the
code.

- `apps/RELEASE.md`:
  - New section after section 3, "3a. Once, after step 24x: rename the app
    records": App Store Connect > Apps > earshot > App Information > Name:
    `SoundMargin` > Save; then the Mac record (`earshot for Mac`) > Name:
    `SoundMargin for Mac` > Save. TestFlight shows these names. If a name is
    refused (names are unique across the store), use for example
    `SoundMargin (Alex)`. Bundle ID and SKU stay. If Apple's screens differ,
    look for the nearest equivalent (the file's preamble already says so).
  - Section 3 step 3 and section 7.1: new records are named `SoundMargin`
    and `SoundMargin for Mac`; the note "the name under the icon comes from
    the app" stays.
  - Section 7.2: the archive holds `SoundMargin.app`.
  - Section 7.3: after the first SoundMargin update, `/Applications` holds
    `SoundMargin.app`; if `EarshotMac.app` is also there, quit both and move
    `EarshotMac.app` to the Trash; the container, settings, token and meetings
    are kept (same bundle ID). Step 5's warning about Xcode builds adds: run
    Product > Clean Build Folder once after updating to step 24x, so an old
    `EarshotMac.app` Debug build is not left registered.
  - Section 6: "earshot is not in the share sheet" becomes "SoundMargin is
    not in the share sheet"; the icon line says `apps/ci/app_icon.py` makes
    the icons from `images/SoundMargin.png`.
  - Other mentions by the rule. Section 2 (version) is unchanged.
- `apps/APPLE-SETUP.md`, `apps/FAMILY-SETUP.md`: by the rule (for example
  "They paste it into SoundMargin", "SoundMargin in the share sheet",
  "Open SoundMargin first, then share the link again."). The setup link
  format `earshot://setup?url=` and all identifiers stay. Portal
  descriptions already registered (`earshot iPhone`, `earshot share`) are
  records that exist; the text says new ones may say SoundMargin, and
  existing ones need no change.
- `apps/LIVE-CHECKLIST.md`:
  - A note after the opening paragraph: "Since step 24x the apps are called
    SoundMargin. In sections written before it, an expected result that
    quotes earshot as a name, a label or a message on screen reads as
    SoundMargin, and the icon is the SoundMargin picture (green bars and
    three light lines on dark blue-green). Identifiers (bundle IDs, the
    `earshot` log subsystem, `.earshotmeeting`) keep their names."
  - Edited in place because the operator types or compares them literally:
    G5 item 4 (Finder shows the container as SoundMargin), item 6 lines 598
    and 599 (`Products/Debug/SoundMargin.app`), line 610 (Activity Monitor
    "Yes for SoundMargin"), item 14 (`nettop ... -p SoundMargin`), item 15
    (the SoundMargin icon in the system's rounded shape, replacing
    "dot-and-arcs"), item 57 (Kind "SoundMargin meeting"; Open with
    SoundMargin), item 60 (`startswith("SoundMargin.")` twice). The G4
    record (2026-12-04) is history and is not edited.
  - The new "Step 24x" section (7.3).
- `apps/README.md`: one sentence that the apps are called SoundMargin and
  the Mac bundle is `SoundMargin.app` (targets keep their names); the icon
  line says `app_icon.py --write` makes the icons from
  `images/SoundMargin.png`, which must not be edited.
- `apps/DESIGN.md`: section 1 passage (added by this plan, 8). Section 2 is
  not edited.

### 5.7 Pitfalls for the implementer (each has cost CI rounds before)

- **A build-setting rename that leaves one thing behind.** After editing,
  grep: `grep -rn "EarshotMac\.app" apps --include=*.sh --include=*.py --include=*.md --include=*.swift --include=*.yml`
  must print nothing outside `apps/steps/` and `apps/PLAN.md`; every
  `@testable import` under `apps/macOS/Tests` and `apps/Shared/Tests` still
  says `EarshotMac` or `EarshotiOS`; `project.yml` has the four Mac lines of
  4.2. Do not rename the scheme, the target, the module or `EarshotMacApp`.
- **A helper type nested in a `@MainActor` test suite does not inherit its
  isolation.** None is needed here; if one is added, mark it.
- **A test built on a kind of item the code skips by design.** The scan
  skips comments and interpolations; its tests must use literals, not
  comments, to prove a failure.
- **A test asserting text the code does not produce.** Every updated
  expected text is the new code's exact output; write each new expected
  string by changing only `earshot` (and the article where 5.3 says). App
  tests write the literal `SoundMargin` (app test code does not name
  EarshotCore types, `apps/README.md`).
- **A test that depends on real time.** None here; keep it so.
- **App-layer code is compiled only in CI.** Check each edited app file for
  `AppInfo` (same module, no import needed) and for SwiftUI overloads (5.3).

## 6. Tests

### 6.1 Swift

EarshotCore (run in the sandbox by `make check`):

- New `AppNameTests`:
  - `displayIsSoundMargin`: `AppName.display == "SoundMargin"`.
  - `shareTextUsesTheName`: `ShareText.appName == AppName.display`.
  - `macTargetIsRenamedAndKeepsItsModule`: in `project.yml`'s `EarshotMac`
    block, lines `productName: <name>`, `PRODUCT_NAME: <name>`,
    `PRODUCT_MODULE_NAME: EarshotMac`, and its
    `PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`;
    `EarshotMacTests` has
    `TEST_HOST: $(BUILT_PRODUCTS_DIR)/<name>.app/Contents/MacOS/<name>`; no
    other target block contains `productName:`, `PRODUCT_NAME:`,
    `PRODUCT_MODULE_NAME:` or `TEST_HOST:`. (`<name>` is `AppName.display`.
    Reuse the `block()` helper pattern of `ShareExtensionConfigTests`.)
  - `usageTextsNameTheApp`: the three usage strings of 4.3 exactly, built
    as `"\(AppName.display) records ..."`.
  - `meetingTypeIsNamedForTheApp`: both `UTTypeDescription` and the Mac
    `CFBundleTypeName` equal `"\(AppName.display) meeting"`.
- Updated `ShareExtensionConfigTests.displayNameIsSetOnceForTheProject`:
  expects `"    INFOPLIST_KEY_CFBundleDisplayName: \(AppName.display)"`
  (the rest unchanged).
- Updated `ShareTextTests.appNameIsWrittenOnce`: `ShareText.appName ==
  "SoundMargin"`; `ShareText.swift`'s source contains neither `earshot` nor
  `SoundMargin` in any case; at least 8 texts contain `ShareText.appName`.
  `noEmDash` and the others unchanged.
- Updated texts: 6.4.

App tests (compiled and run by CI's macOS job):

- `Shared/Tests/AppBundleTests.displayNameIsEarshot` renamed
  `displayNameIsSoundMargin`, expects `"SoundMargin"`.
- `macOS/Tests/MacBundleTests` new `productIsNamedSoundMargin`:
  `Bundle.main.bundleURL.lastPathComponent == "SoundMargin.app"`,
  `CFBundleName == "SoundMargin"`, `CFBundleExecutable == "SoundMargin"`,
  `CFBundleDisplayName == "SoundMargin"`, `Bundle.main.bundleIdentifier`
  ends with `.earshot.mac`. (In a hosted test `Bundle.main` is the host app,
  step 24a.)
- `macOS/Tests/CaptureInfoPlistTests`: both tests also expect the text to
  start with `"SoundMargin "`.
- `iOS/Tests/RecordingInfoPlistTests.microphoneUsageIsPlain`: also expects
  the prefix `"SoundMargin "`.
- `iOS/Tests/ShareExtensionBundleTests` new `extensionIsNamedSoundMargin`:
  the embedded `EarshotShare.appex` bundle's `CFBundleDisplayName ==
  "SoundMargin"`.

### 6.2 `apps/ci/test_app_icon.py`

The template tree copies `ROOT/images/SoundMargin.png` into the temporary
root before `ai.write(root)`. Kept: `IconFilesTests`, `PngTests` (built from
`ai.render(16)`), every `CheckTests` and `BundleTests` case, `CliTests`
(with the source copied into the temporary roots). `test_changed_pixel_fails`
expects the new wording ("differs from what apps/ci/app_icon.py makes from
images/SoundMargin.png"). Replaced: `RenderTests` (formula) by:

- `SourceTests`
  - `test_real_source_is_pinned`: `ROOT/images/SoundMargin.png` sha256 ==
    `SOURCE_SHA256`; decodes to 1254 x 1254; `sha256(rgb) ==
    SOURCE_PIXELS_SHA256`.
  - `test_each_filter_decodes`: a synthetic 5 x 3 RGB image encoded by a
    test helper with each filter 0 to 4 (and once with a different filter
    per row) decodes to the original bytes. The helper implements the
    forward filters from the PNG specification, independently of the
    script.
  - `test_ancillary_chunk_is_skipped`: a `caBX` chunk before IDAT is
    ignored.
  - `test_bad_inputs_raise`: RGBA, 16-bit, interlaced, non-square, bad CRC,
    filter byte 5, short data each raise `ValueError`.
- `ResampleTests`
  - `test_identity`: a 3 x 3 source at n = 3 gives its own pixels.
  - `test_uniform`: a uniform source gives the same colour at 1, 2 and 7.
  - `test_halving_rounds_half_up`: 4 x 4 to 2 x 2 with block values
    `(0,0,0,1)` gives 0 and `(0,0,1,1)` gives 1 (0.25 and 0.5).
  - `test_fractional_footprint`: a 5 x 5 source whose columns hold
    `v0..v4` (rows equal) at n = 2 gives
    `(2*(2*v0+2*v1+v2)*5 + 25) // 50` for column 0, written out by hand
    for chosen values (for example 10, 20, 30, 40, 50 gives 18 and 42).
  - `test_resampler_uses_integers_only`: `app_icon.py` has no `import math`
    and no `float(`; `inspect.getsource(ai.resample)` has no `/` that is
    not part of `//`.
  - `test_render_matches_pinned_digests`: for each size,
    `sha256(ai.render(n)) == RENDER_SHA256[n]` (proves the pins and the
    resampler on whatever platform runs `make check`).
- `CheckTests` additions:
  - `test_missing_source_fails`: source removed; `check` reports
    `images/SoundMargin.png: missing` and nothing about the catalogs.
  - `test_changed_source_fails`: one byte flipped; `check` reports
    `sha256 is`, `expected 8421afdd`.
  - `test_write_refuses_changed_source`: after flipping a byte,
    `ai.write(root)` returns the sha problem and no catalog file's bytes or
    mtime changed.
  - `test_written_png_has_four_chunks`: every written file's chunks are
    exactly IHDR, sRGB, IDAT, IEND.
  - `test_ios_and_mac_1024_match`: the two 1024 px files decode to equal
    scanlines.
- `test_committed_catalogs_pass`: `ai.check(ROOT) == []` on the real tree.

### 6.3 `apps/ci/test_app_name.py`

- Lexer: plain literal; `\"` inside; `"a \(f("x")) b"` gives `a \(…) b`
  and `x`; multi-line `"""` with an apostrophe and a `//`; `#"a "b" c"#`
  and `#"x \#(y) z"#`; `// "not a literal"` and nested
  `/* /* "no" */ "no" */` give nothing; `"http://x"` is one literal, not a
  comment; line numbers are the opening quote's line.
- Synthetic trees (a minimal `apps/` with one Swift file per case, the
  three plists, `AppName.swift`, `ci/check-apple.sh`, and the docs; check
  called with small allowlists):
  - `test_visible_earshot_fails` (`Text("Open earshot")` is reported with
    file and line).
  - `test_allowlisted_identifier_passes` and
    `test_same_literal_in_another_file_fails`.
  - `test_changed_allowlisted_literal_fails` (`"earshot.settings2"`).
  - `test_stale_allowlist_entry_fails`.
  - `test_comment_and_interpolation_are_not_scanned` (a comment saying
    earshot passes; `"\(SetupLink.scheme)"` passes).
  - `test_capitalised_earshot_fails` (`"Earshot is ready"`).
  - `test_plist_value_fails` and `test_plist_identifier_passes`.
  - `test_name_literal_outside_name_file_fails` (`"SoundMargin could not"`
    in another file) and `test_name_file_must_hold_the_name`.
  - `test_strings_file_fails` (`Localizable.xcstrings` present).
  - `test_check_apple_old_path_fails`, `test_doc_old_process_name_fails`.
  - `test_empty_reason_fails`.
- `test_real_tree_passes`: `check(ROOT) == []`.
- `test_allowlists_are_identifiers`: `len(ALLOWED_SWIFT) == 50`,
  `len(ALLOWED_PLIST) == 11`, every reason non-empty, and no allowed literal
  contains `could`, `cannot`, `Open `, ` is ` or `. ` (guards against a
  sentence slipping in; a change in size is a reviewed edit of this test).
- `test_cli_exit_codes`: 0 on the real tree, 1 on a failing tree with
  stderr, 2 with no arguments.

### 6.4 Existing tests whose expected text changes

Each expected string is updated to the new text, never loosened or deleted.
EarshotCore (`apps/EarshotCore/Tests/EarshotCoreTests/`): CallEndTextTests
11; CallMicrophoneTests 192; CallMixTranscriptTests 159; CaptureDevicesTests
160; CaptureSpikeReportTests 33; ContextFolderChoiceTests 270, 271, 289;
EarlierMeetingsTextTests 30, 32, 35, 78; IOSAppConfigTests 48;
IOSShareTypeTests 19; LinkAddressTests 82; LinkPlanTests 71, 87, 90;
LinkTranscriberTests 775; MacBundleImporterTests 317, 322, 323, 326;
MacBundleTypeTests 37 (and its `UTTypeDescription` assertion);
MacLibraryRowTests 123, 125; MacMeetingDeleteTests 211, 215, 216;
MacMeetingMoveLayoutTests 114; MacPendingActionsTests 251, 256, 257;
MacRecorderSilenceNotificationTests 86; MacRecorderSilenceWarningTests 134;
MacRecorderTextLayoutTests 8, 10, 17, 27; MacRecorderTextTests 12, 20, 28,
31, 120 to 129, 146 to 150, 165 to 167; MacSummarizerTests 192, 196, 198,
242; MacTranscribeAgainTextTests 10, 24, 26, 44, 49, 52, 53;
MacTranscriberStatusTests 174; MeetingAudioRemovalTests 162, 167;
MeetingMoveMenuTests 50, 55 to 59; MeetingPlaybackTests 231;
MeetingRenameTests 97, 98; MeetingSharePrepareTests 226, 229, 231;
PhoneTranscriberResultTests 223; RecordingTypesTests 52 to 63;
SetupFormTests 198; SetupLinkTests 201; ShareTextTests (6.1);
SummaryStatusTests 20, 58, 80, 115; TokenStoreErrorTests 9 to 11;
TokenStoreHintTests 9, 19; TranscriptionStatusPlatformTests 31, 42, 45, 69;
TranscriptionStatusTests 14, 24, 26; UploadAnswerWaitTests 44. Any other
failure `swift test` shows for an old text is fixed the same way. Not
changed: the notes footer in LibrarySearchTests 50 and 54,
MeetingFolderTests 203, MeetingSearchRowsTests 35, 50, 51, NotesFileTests
36, 43, TranscribeAgainFilesTests 185; `earshot capture` fake device names
in CallMicrophoneTests and CaptureDevicesTests; identifiers.

App tests (CI only, so list them all; line numbers are today's):
`Shared/Tests/AppBundleTests.swift` 18; `Shared/Tests/AppModelTests.swift`
41, 128, 284; `Shared/Tests/PlaybackModelTests.swift` 186;
`iOS/Tests/LinkWiringTests.swift` 209, 214;
`macOS/Tests/ContextFolderWiringTests.swift` 319, 579, 580, 641, 677;
`macOS/Tests/EarlierMoveWiringTests.swift` 13;
`macOS/Tests/LibraryLayoutTests.swift` 182;
`macOS/Tests/MoveWiringTests.swift` 10;
`macOS/Tests/RecorderMicrophoneFollowTests.swift` 84, 101;
`macOS/Tests/RecorderWiringTests.swift` 147, 193, 224;
`macOS/Tests/TranscribeAgainWiringTests.swift` 11. Every other "earshot" in
app tests is an identifier or a temporary path and stays.

### 6.5 Acceptance criteria mapped

| Criterion | Proof |
|---|---|
| Display name of the iPhone app, Mac app and extension is SoundMargin, set in one place | `ShareExtensionConfigTests.displayNameIsSetOnceForTheProject`, `AppNameTests.displayIsSoundMargin`; CI: `AppBundleTests.displayNameIsSoundMargin` (both apps), `ShareExtensionBundleTests.extensionIsNamedSoundMargin`, `MacBundleTests.productIsNamedSoundMargin`; device X-I1, X-I3 |
| Mac shows SoundMargin in Finder, the Dock and its menus; module names kept; installed copy and release steps covered | `AppNameTests.macTargetIsRenamedAndKeepsItsModule`; CI: the Mac test run itself (hosting needs `TEST_HOST` and `@testable import EarshotMac`), `MacBundleTests.productIsNamedSoundMargin`, check-apple's codesign and icon checks on `Release/SoundMargin.app`; `app_name.py` rule 6; RELEASE 3a, 7.2, 7.3; device X-M1, X-M2 |
| No visible "earshot"; scan with short reasoned allowlist | `app_name.py --check` in `make check`; `test_app_name.py` (6.3) |
| Identifiers byte for byte; apple config allowlists pass unwidened | `apple_config.py --check` unchanged and passing; Verification 7.1 diff commands; `AppNameTests.macTargetIsRenamedAndKeepsItsModule` (bundle id line); Table B and C rows each must match (stale check) |
| Icons from `images/SoundMargin.png`, unedited; stdlib only; same pixels everywhere; `make check` fails on mismatch | `test_real_source_is_pinned`, `test_render_matches_pinned_digests`, `test_resampler_uses_integers_only`, `test_changed_pixel_fails`, `test_missing_source_fails`, `test_changed_source_fails`, `test_committed_catalogs_pass` |
| iPhone full square 1024 no alpha; Mac shape chosen and on the checklist | `test_icon_files_match_apple_sizes`, `test_alpha_png_fails`, `test_ios_and_mac_1024_match`; device X-M3, X-I1 |
| How 1254 becomes each size; small sizes judged | 2.6.1, 2.6.2; `ResampleTests`; device X-M3 (list view) |
| Tests with the name updated, not loosened | 6.4; verifier diff review |
| RELEASE names the App Store Connect action | RELEASE section 3a; verifier reads it |
| `make check` passes; LIVE-CHECKLIST Step 24x section | 7.1; section 7.3 |
| (added) The name is written once in Swift and agrees with project.yml and the plists | `app_name.py` rule 4, `AppNameTests.usageTextsNameTheApp`, `meetingTypeIsNamedForTheApp` |
| (added) The icons carry no metadata from the source | `test_written_png_has_four_chunks` |

Fakes: none new. The Python tests build synthetic trees in temporary
directories, as the existing `apps/ci` tests do.

## 7. Verification

### 7.1 In the sandbox

```
make check
python3 -I apps/ci/app_name.py --check
python3 -I apps/ci/app_icon.py --check
sha256sum images/SoundMargin.png        # 8421afdd...26fc1, and git shows it unmodified
git diff a198c46 -- apps/iOS/Support/*.entitlements apps/macOS/Support/*.entitlements apps/Earshot.xcconfig apps/local.xcconfig.example apps/ci/apple_config.py .github bin python tests etc install.sh
                                         # prints nothing
git diff a198c46 -- apps/project.yml     # only the lines of 4.2 change
git diff a198c46 -- apps/iOS/Support/EarshotShare-Info.plist   # nothing
git diff a198c46 -- apps/iOS/Support/Info.plist apps/macOS/Support/Info.plist
                                         # only the usage, UTTypeDescription and CFBundleTypeName strings
grep -rn "PRODUCT_BUNDLE_IDENTIFIER" apps/project.yml   # same five lines as at a198c46
grep -rnE "earshot (could|is|cannot|sends|stops|tries|keeps|records|moves|found|left|started|forgets|on a Mac|meeting)|Open earshot|Quit earshot|earshot's|of earshot|in earshot|when earshot|for earshot|Send to earshot" apps --include=*.swift --include=*.plist | grep -v "/\.build/"
                                         # prints nothing
grep -rn "EarshotMac\.app\|-p EarshotMac\|\"EarshotMac\.\"" apps --include=*.md --include=*.sh | grep -v "apps/steps/\|apps/PLAN.md"
                                         # prints nothing
grep -rn "@testable import" apps/macOS/Tests apps/Shared/Tests apps/iOS/Tests | grep -v "EarshotMac\|EarshotiOS"
                                         # prints nothing
```

The verifier also reads `app_name.py`'s allowlists against tables B and C
(each row an identifier with a reason) and reviews the test diff for
loosened assertions.

### 7.2 What CI's macOS job proves

- The app layer compiles with the interpolated texts and SwiftUI overloads.
- XcodeGen generates a project whose `EarshotMacTests` host is
  `SoundMargin.app` and whose module is `EarshotMac`: the Mac tests run at
  all, and `MacBundleTests.productIsNamedSoundMargin` passes.
- `AppBundleTests`, `CaptureInfoPlistTests`, `RecordingInfoPlistTests`,
  `ShareExtensionBundleTests` read the built bundles' names and texts.
- `check-apple.sh` finds, signs and verifies `Release/SoundMargin.app`,
  reads its privacy manifest, checks its icon (`--check-bundle`) and its
  Debug marker in `Debug/SoundMargin.app`.
- actool accepts the new PNGs in both catalogs (both builds compile
  `Assets.car`).

CI cannot show how the icon looks, what Finder or TestFlight do, or that
permissions survive an update.

### 7.3 On the devices (new "Step 24x" section of `LIVE-CHECKLIST.md`)

Run with TestFlight builds from the step 24x commit, installed over builds
from before it, against the Spark. Console filter: subsystem `earshot`
(unchanged).

iPhone:

- [ ] **X-I1. Update in place.** Install the 24x build over the old one from
  TestFlight. → The Home screen shows the new icon (green bars and three
  light lines on dark blue-green, rounded by the system) labelled
  "SoundMargin". Open it. → The library with every meeting, no setup screen;
  Settings shows the same earmark address and "A token is stored on this
  device." Record ten seconds, stop. → No microphone prompt; it uploads and
  transcribes.
- [ ] **X-I2. Settings app.** Settings > Privacy & Security > Microphone. →
  "SoundMargin", on. Settings > Notifications. → "SoundMargin" with the new
  icon. Report any place that shows "earshot" or "EarshotiOS".
- [ ] **X-I3. Share sheet.** In Safari share a YouTube video. → The share
  sheet offers "SoundMargin" with the new icon. Send. → "Sent to earmark.
  Open SoundMargin to see the transcript when it is ready."
- [ ] **X-I4. Notification.** Lock the phone while that link transcribes. →
  The notification shows the new icon and "A link has been transcribed.
  Open SoundMargin to read it."
- [ ] **X-I5. TestFlight.** After RELEASE section 3a. → TestFlight lists the
  app as "SoundMargin" (or the name you had to use).

Mac:

- [ ] **X-M1. Update in place.** Quit the running app. TestFlight > the Mac
  app > Update. → In Finder > Applications there is "SoundMargin" and no
  "EarshotMac" or "earshot". Report what you saw. If the old one is still
  there, quit both, move `EarshotMac.app` to the Trash, then continue. If
  you ever ran an Xcode build, Product > Clean Build Folder once. Open
  SoundMargin. → The menu-bar waveform; the library window titled
  "SoundMargin" with every meeting; Cmd-, shows the same meetings folder and
  "A token is stored on this device."
- [ ] **X-M2. Names.** → The bold app menu says "SoundMargin"; it has "About
  SoundMargin" and "Quit SoundMargin"; About shows the new icon and version
  0.1.0. The menu-bar window's buttons say "Open SoundMargin" and "Quit
  SoundMargin". Cmd-Tab and Activity Monitor show "SoundMargin" (Activity
  Monitor's Sandbox column Yes).
- [ ] **X-M3. The icon's look.** Look at the Dock (while it runs), Finder >
  Applications in icon view and in list view, Launchpad or Apps, Cmd-Tab and
  Get Info. → The picture fills Apple's rounded shape like Apple's own
  apps, with no grey plate behind a smaller picture and no hard square
  corners. In list view (16 points) report whether the bars and lines can be
  told apart. Report the display (Retina or not).
- [ ] **X-M4. Permissions kept.** Start a Call recording with a call playing,
  speak, stop after 30 s. → No microphone or system audio prompt; both
  channels recorded; the transcript arrives and its notification shows the
  new icon and "SoundMargin". System Settings > Privacy & Security >
  Microphone, and Screen & System Audio Recording. → "SoundMargin" listed
  and on. System Settings > Notifications. → "SoundMargin".
- [ ] **X-M5. The meeting file type.** Finder > Get Info on a
  `.earshotmeeting` file. → Kind "SoundMargin meeting"; Open with
  "SoundMargin (default)". Double-click it. → The Import sheet in
  SoundMargin; Cancel.
- [ ] **X-M6. The menu bar item** is the waveform symbol as before (not the
  new picture). With VoiceOver on (Cmd-F5), move to it. → It reads
  "SoundMargin". Cmd-F5 off.
- [ ] **X-M7. The prompts' new words (last; resets permissions).**
  `tccutil reset All <prefix>.earshot.mac`. Start a Call recording. → The
  microphone prompt reads "SoundMargin records your microphone so what you
  say in a meeting can be transcribed." and the system audio prompt reads
  "SoundMargin records the call audio playing on this Mac so the other side
  of a meeting can be transcribed." Allow both; stop.

## 8. Deviations

- **`apps/DESIGN.md` section 1** gains the passage the brief asks for,
  written by this plan (a contract, so the planner may edit it). It also
  says that quoted texts in the design read "earshot" as SoundMargin, rather
  than rewriting every quoted message in sections 4.x, and that the notes
  footer keeps its words. Section 2 is not touched.
- **The notes footer stays** `_generated by earshot (...)_` (5.2): a file
  format shared with the command-line tool and its fixtures, which this step
  may not touch.
- **The Mac process and executable are renamed** (product name), so
  `nettop`, Activity Monitor and crash report names change. The brief
  allowed "the product name or another way"; no other way renames the
  bundle (2.1).
- **`LIVE-CHECKLIST.md`**: a note covers expected results in earlier
  sections, and only items the operator types or compares literally are
  edited (5.6). Rewriting about 300 mentions in past sections would add risk
  for no gain; the G4 record is history.
- **`Makefile`** gains one lint line (not in the brief's Build list); it is
  how the brief's scan runs in `make check`.
- **`apps/README.md`** is edited (the icon line would otherwise be wrong).
- **The scan is Python in `apps/ci`, not a Swift test**, because it reads
  the app sources and plists, which EarshotCore's tests do not build.
- **Debug-only texts** (Capture Spike header, the U9 switch's footnote)
  change too, so the scan has no Debug exception.

## 9. Out of scope

- Bundle identifiers, the App Group, the Keychain group, any identifier
  (operator: later, before a broader release).
- The marketing version.
- An Icon Composer `.icon`, dark, clear or tinted variants, and a simplified
  small mark (operator's choice, top of this plan).
- The root `README.md` (step 25 rewrites it for the apps), the command-line
  tool, the plugin, the skills, earmark.
- Renaming the App Store Connect records (an operator action, written into
  `RELEASE.md`).

## Orchestrator additions (2026-12-09)

- `MeetingBundle.swift` `.notABundle` text now reads "not a SoundMargin meeting bundle", with a test (`MeetingBundleErrorTextTests`). No other article before the name exists in Swift, plists or docs.
- `RELEASE.md` section 7.2 says the Mac archive holds `SoundMargin.app`.

## Operator answers (2026-12-09)

Asked by the main session how the picture goes into the public repository,
given its content-credentials record (the `caBX` chunk), the operator
chose: **a copy without the record**.

- `images/SoundMargin.png` stays where it is, untouched and uncommitted.
- The repository holds `apps/art/SoundMargin.png`: the same file with the
  `caBX` chunk left out and nothing else changed (the same IHDR, IDAT and
  IEND bytes, so the same pixels).
- `apps/ci/app_icon.py` reads the copy. Its source sha256 pin becomes the
  copy's; the pinned digests of the source pixels and of every rendered
  size do not change.
- Every statement in this plan, in `apps/PLAN.md`'s brief and in the docs
  that the original is committed as it is reads as the above. The brief's
  criterion in `apps/PLAN.md` was reworded by the main session.


Superseded by this answer: the icon source is `apps/art/SoundMargin.png`
(sha256 `e01987593ce682d524a140934a1aaae1a3fc6687d3ac32569965b2f3166e1850`),
not `images/SoundMargin.png`, wherever this plan says `images/SoundMargin.png`
is read, pinned, copied by tests or committed as it is: the notes for the
operator (item 4, the "caBX" note), sections 1, 3, 4.4 (`SOURCE`,
`SOURCE_SHA256`, the problem lines), 5.4, 6.2, 6.5 and the `Makefile` message in
4.5. The operator's original stays uncommitted at `images/SoundMargin.png`.
The pixel pin, every render pin and the catalog PNGs are unchanged. The
script also refuses a source holding any chunk but IHDR, IDAT and IEND.
