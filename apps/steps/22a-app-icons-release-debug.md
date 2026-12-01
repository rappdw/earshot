# Step 22a: App icons; Release builds without debug menus

No operator decision is needed and no section 2 decision changes. Open
questions took the recommended option and are listed under "Orchestrator
decisions (dark mode, 2026-12-01)" at the end. **No entitlement, privacy
manifest, workflow or `apps/ci/ci.yml` change; no host action.** `project.yml`
gains one build setting per app target. `apps/DESIGN.md` changed (section 3
and section 8, see Deviations). The `Makefile` gains one line in `lint`.

The shapes that matter most:

- **Icons are flat, opaque RGB PNGs in one asset catalog per app**, drawn by
  `apps/ci/app_icon.py` (stdlib only: `zlib`, `struct`, `math`). iPhone: one
  1024 px "single size" image. Mac: the ten `mac` sizes (16 to 512 pt at 1x
  and 2x). Not an Icon Composer `.icon` file.
- **`make check` runs `app_icon.py --check`**: every set complete, every PNG
  the right size, 8-bit RGB with no alpha, and its decoded pixels equal to what
  the script draws now.
- **The Mac's Debug menu, its Capture Spike window and every Capture Spike
  type are compiled only under `#if DEBUG`.** Proof is threefold: a source
  rule in `apple_config.py --check` (sandbox), a Swift test that runs in the
  Debug test host (CI), and a scan of the built binaries in `check-apple.sh`:
  the Debug test host contains the type name `CaptureSpikeView`, the Release
  app does not (CI).
- **`check-apple.sh` checks the built Release bundles** for `CFBundleIcons` /
  `CFBundleIconName` and `Assets.car`.

## 1. Outcome

`apps/iOS/App/Assets.xcassets/AppIcon.appiconset` and
`apps/macOS/App/Assets.xcassets/AppIcon.appiconset` exist, with PNGs drawn by
`apps/ci/app_icon.py`: a light dot and three concentric arcs opening to the
right ("sound reaching an ear") on a dark blue-green square. Xcode compiles
each catalog into its app (`Assets.car`, plus the Info.plist icon keys), so
App Store Connect no longer refuses an upload for a missing icon.
`python3 -I apps/ci/app_icon.py --write` regenerates the images byte-for-byte
in pixels; `make check` fails if a set is missing, incomplete, wrong in size
or format, or differs from the script.

A Release (TestFlight) build of the Mac app has no Debug menu, no Capture
Spike window and no Capture Spike code. A Debug build (run from Xcode, and
CI's test host) keeps them unchanged, Option-Command-R included.

## 2. Findings

### 2.1 The code as it is (read)

- `apps/project.yml`: targets `EarshotiOS` (sources `iOS/App`,
  `Shared/Sources`) and `EarshotMac` (sources `macOS/App`, `Shared/Sources`).
  No asset catalog anywhere (`find apps -name '*.xcassets'` is empty).
  `GENERATE_INFOPLIST_FILE: YES` with an `INFOPLIST_FILE` per app.
- XcodeGen 2.46.0 presets (`SettingPresets/Product_Platform/application_*.yml`,
  checked in the generated `apps/Earshot.xcodeproj/project.pbxproj` present
  locally) already set `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` for app
  targets. The plan still sets it explicitly in `project.yml` so the check can
  see it. XcodeGen puts a `.xcassets` folder inside a target's source path into
  its Copy Bundle Resources phase; no `resources:` entry is needed.
- XcodeGen's Debug preset sets `SWIFT_ACTIVE_COMPILATION_CONDITIONS: DEBUG`;
  Release does not. The repo already relies on `#if DEBUG` (step 12, 16a).
- `apps/macOS/App/EarshotMacApp.swift` adds `.commands { CommandMenu("Debug")
  { OpenCaptureSpikeButton() } }` on the library `Window`, and a
  `Window("Capture Spike", id: "capture-spike") { CaptureSpikeView() }` scene,
  unconditionally. `OpenCaptureSpikeButton` is defined in the same file.
- `apps/macOS/App/CaptureSpike/` holds `CaptureSpikeModel.swift`,
  `CaptureSpikeView.swift`, `TestTonePlayer.swift`. `grep` shows their types
  (`CaptureSpikeModel`, `CaptureSpikeView`, `TestTonePlayer`,
  `OpenCaptureSpikeButton`) are referenced only from those files and
  `EarshotMacApp.swift`; no test names them. `CaptureSpikeReport` (EarshotCore)
  and `Capture/CaptureAnalysis.swift` are used by the recorder and stay as they
  are.
- `make check` = `lint check-cli check-core`; `lint` runs
  `apple_config.py --check` and `python3 -I -m unittest discover -s apps/ci
  -p 'test_*.py'`. `test_apple_config.py` has `SwiftScanTests` with
  `refused`/`allowed` helpers and `test_repository_tree_passes` (runs the real
  tree, so the new source rule must pass on the repo).
- `check-apple.sh` tests EarshotMac unsigned (Debug, test host at
  `${DERIVED}/Build/Products/Debug/EarshotMac.app`), then builds Release
  iOS (`Release-iphoneos/EarshotiOS.app`) and Release Mac (`MAC_APP`). It
  already checks the bundled privacy manifests in those paths.
- `apps/LIVE-CHECKLIST.md`: the iPhone sitting uses the TestFlight build from
  item 15; Mac items use labels B, D, I, L, M, T (and plan 22 lists C, O, P,
  R, S as taken). This step uses **A**. Mac items M12 and the step 18 section
  use Debug > Capture Spike on the Xcode (Debug) build, which keeps it.

### 2.2 Apple documentation (DocC JSON from
`developer.apple.com/tutorials/data/...`, fetched 2026-12-01)

- *Configuring your app icon using an asset catalog*: "iOS, iPadOS, tvOS, and
  watchOS apps can auto-generate all icon variations from a single 1024×1024
  pixel image." "For macOS and tvOS, you need to supply an asset for each
  size." App Store icon: iOS "the iOS 1,024pt image well"; macOS "the App
  Store - 2x image well" (512 pt @2x = 1024 px). The app icon set is chosen by
  the "Primary App Icon Set Name" build setting
  (`ASSETCATALOG_COMPILER_APPICON_NAME`).
- *Creating your app icon using Icon Composer*: an Icon Composer file "replaces
  any existing icon asset catalog"; it is made in Icon Composer from layers.
  Asset catalogs remain a documented path ("If you want your existing icon to
  appear in previous releases, continue to use asset catalogs").
- HIG *App icons* (change log entry October 28, 2026): iOS, iPadOS and macOS
  layout is a 1024×1024 px **square**; "the system applies masking to produce
  rounded corners", "provide square layers so the system can apply rounded
  corners"; "If you provide a bitmap image instead, the system attempts to
  segment your icon ... to create an icon with two layers", so dark, clear and
  tinted variants are generated. A background must be "full-bleed and
  opaque". Color spaces: sRGB, Gray Gamma 2.2, Display P3.
- App Store Connect rejects an iOS large icon with an alpha channel
  (ITMS-90717, "can't be transparent or contain an alpha channel"); Apple
  forum threads from the iOS 26 cycle show Icon Composer output tripping this
  too (developer.apple.com/forums/thread/798597, 795411). Hence RGB without
  alpha, for both apps.

### 2.3 Probes (Swift 6.0.3 on Linux, `-swift-version 6`; Python 3, scratchpad)

- A custom variadic result builder with (a) a postfix `#if DEBUG
  .commands { ... } #endif` on a member chain and (b) a whole statement inside
  `#if DEBUG ... #endif` compiles in both modes; without `-D DEBUG` the
  statement is gone (2 elements vs 3). The same syntax is what
  `EarshotMacApp.body` will use with `SceneBuilder`.
- A binary built with `-O` and **stripped** still contains the bytes
  `CaptureSpikeView` once (the nominal type descriptor's name) when the type is
  compiled in, and zero times when the type is inside `#if DEBUG` and DEBUG is
  not set. Unstripped `-Onone -D DEBUG`: 15 occurrences. So a byte scan of
  `Contents/MacOS` is a sound presence/absence test.
- A stdlib renderer (signed-distance coverage, one sample per pixel) drew all
  seven distinct sizes (16 to 1024 px) in 1.3 to 2.2 s; the seven PNGs at
  zlib level 9 total about 47 KB. The 32 px image, viewed enlarged, keeps the
  dot and three arcs legible.

### 2.4 Dead ends

- **Icon Composer `.icon`**: produced by Icon Composer on a Mac; no
  sandbox tool can author or validate it, and forum reports show alpha
  rejections from it. Do not hand-write one.
- **Comparing PNG file bytes for reproducibility**: the deflate stream
  depends on the zlib build (zlib vs zlib-ng in some Linux distributions).
  Compare decoded scanline bytes instead (decompression is exact).
- **`atan2`/`tan` in the renderer**: libm results can differ by an ulp
  across platforms. Use only `+ - * /` and `math.sqrt` (correctly rounded) and
  integer-ratio slopes, so pixels are identical everywhere.
- **Downscaling the 1024 image for small sizes**: blurrier and slower. Render
  each size directly from the geometry.
- **Reusing one PNG for two catalog entries** (16@2x and 32@1x are both
  32 px): write ten distinct files, as Xcode itself does.
- **A runtime flag (`if isDebug { ... }`) in the scene body**: the code would
  still ship in Release. Use compile-time `#if DEBUG`.
- **`xcrun assetutil --info`** to inspect `Assets.car`: output format not
  checkable here; the plan does not depend on it.

### 2.5 Not checkable here

That actool accepts the catalogs without warnings, the exact Info.plist keys
actool merges (planned from Xcode's long-standing partial-plist output:
iOS `CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName`, macOS
`CFBundleIconName` and `CFBundleIconFile`), whether Xcode 26 still writes
`AppIcon.icns` on macOS (handled conditionally, 5.4), App Store Connect's
acceptance, and how the icons look on devices. CI's macOS job covers the first
three; the operator covers the rest (7.3).

## 3. Files

### Icons

- `apps/iOS/App/Assets.xcassets/Contents.json`: catalog root.
- `apps/iOS/App/Assets.xcassets/AppIcon.appiconset/Contents.json` and
  `AppIcon-1024.png`.
- `apps/macOS/App/Assets.xcassets/Contents.json`: catalog root.
- `apps/macOS/App/Assets.xcassets/AppIcon.appiconset/Contents.json` and the
  ten `icon_*.png` files (4.2).

All written by `app_icon.py --write`; none edited by hand.

### CI scripts and tests

- `apps/ci/app_icon.py` (new): draws, writes and checks the icons; checks a
  built bundle's icon keys.
- `apps/ci/test_app_icon.py` (new): unit tests for it (synthetic trees in
  temporary directories).
- `apps/ci/apple_config.py`: new debug-only source rule in `check_tree`, new
  `--debug-marker DIR --expect present|absent` mode; docstring updated.
- `apps/ci/test_apple_config.py`: new classes `DebugOnlyTests` (subclass of
  `SwiftScanTests`) and `DebugMarkerTests`. Existing tests unchanged.
- `apps/ci/check-apple.sh`: after the privacy manifest checks, the icon
  bundle checks and the Debug/Release marker scans (5.5).
- `Makefile`: one line in `lint` (4.5).

### App layer (CI compiles)

- `apps/project.yml`: `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` in the
  `settings.base` of `EarshotiOS` and of `EarshotMac`.
- `apps/macOS/App/EarshotMacApp.swift`: `.commands` and the Capture Spike
  `Window` inside `#if DEBUG`; `OpenCaptureSpikeButton` moves out.
- `apps/macOS/App/CaptureSpike/CaptureSpikeCommands.swift` (new, whole file in
  `#if DEBUG`): `CaptureSpikeScene` and `OpenCaptureSpikeButton`.
- `apps/macOS/App/CaptureSpike/CaptureSpikeModel.swift`,
  `CaptureSpikeView.swift`, `TestTonePlayer.swift`: wrap each whole file
  (after nothing, before the first `import`) in `#if DEBUG` / `#endif`. No
  other change.
- `apps/macOS/Tests/MacDebugMenuTests.swift` (new, whole file in `#if DEBUG`).
- `apps/Shared/Tests/AppBundleTests.swift`: one new test `appIconIsCompiled`
  (existing tests untouched).
- `apps/iOS/Tests/PlatformExpectations.swift`,
  `apps/macOS/Tests/PlatformExpectations.swift`: one new static function each.

### Docs

- `apps/README.md`: in "Check everything as CI does", say it also checks the
  bundled icons and that Release has no Debug menu; under "Rules", two bullets:
  icons are regenerated with `python3 -I apps/ci/app_icon.py --write` after
  changing the script, never edited by hand; developer-only UI goes under
  `#if DEBUG` and `make check` refuses the Capture Spike names outside it.
- `apps/LIVE-CHECKLIST.md`: iPhone item 15 and Mac items A1 to A3 (7.3).
- `apps/DESIGN.md`: already edited by this plan (Deviations).

## 4. Interfaces

### 4.1 `apps/ci/app_icon.py`

Docstring first line: `Draw, write and check earshot's app icons.` Run as
`python3 -I apps/ci/app_icon.py` with exactly one of:

```
--write [--root DIR]                    write both catalogs (PNGs and Contents.json)
--check [--root DIR]                    check both catalogs and project.yml
--check-bundle APP --platform P         check a built .app (P: iOS or macOS)
```

Exit 0 when fine, 1 with one line per problem on stderr, 2 on bad usage
(same conventions and `_report` shape as `apple_config.py`). `--root`
defaults to the repository root (`Path(__file__).resolve().parents[2]`).

Module API (importable by the tests):

```python
ROOT: Path
CATALOGS: dict[str, str] = {"iOS": "iOS/App/Assets.xcassets",
                            "macOS": "macOS/App/Assets.xcassets"}   # relative to apps/
ICON_SET = "AppIcon.appiconset"

@dataclass(frozen=True)
class IconFile:
    filename: str
    pixels: int          # width == height
    entry: dict          # the Contents.json image entry, filename included

def icon_files(platform: str) -> list[IconFile]       # 4.2, in that order
def render(pixels: int) -> bytes                      # functools.lru_cache(maxsize=None)
def encode_png(pixels: int, raw: bytes) -> bytes
def decode_png(data: bytes) -> tuple[dict, bytes]     # (ihdr fields, decompressed IDAT); ValueError on damage
def write(root: Path) -> None
def check(root: Path) -> list[str]
def check_bundle(app: Path, platform: str) -> list[str]
def main(argv=None) -> int
```

`render(n)` returns the PNG scanline stream for an `n`×`n` RGB image: for each
row, one filter byte `0` then `3n` bytes. `decode_png` returns
`{"width", "height", "bit_depth", "color_type", "compression", "filter",
"interlace"}` and the bytes from `zlib.decompress` of all IDAT data joined.

### 4.2 Icon sets

iPhone (`AppIcon.appiconset/Contents.json`):

```json
{"images": [{"filename": "AppIcon-1024.png", "idiom": "universal",
             "platform": "ios", "size": "1024x1024"}],
 "info": {"author": "xcode", "version": 1}}
```

Mac, ten entries, each `{"filename", "idiom": "mac", "scale", "size"}`:

| filename | size | scale | pixels |
|---|---|---|---|
| `icon_16x16.png` | 16x16 | 1x | 16 |
| `icon_16x16@2x.png` | 16x16 | 2x | 32 |
| `icon_32x32.png` | 32x32 | 1x | 32 |
| `icon_32x32@2x.png` | 32x32 | 2x | 64 |
| `icon_128x128.png` | 128x128 | 1x | 128 |
| `icon_128x128@2x.png` | 128x128 | 2x | 256 |
| `icon_256x256.png` | 256x256 | 1x | 256 |
| `icon_256x256@2x.png` | 256x256 | 2x | 512 |
| `icon_512x512.png` | 512x512 | 1x | 512 |
| `icon_512x512@2x.png` | 512x512 | 2x | 1024 |

Catalog root `Contents.json` (both apps): `{"info": {"author": "xcode",
"version": 1}}`. `write` serialises every Contents.json with
`json.dumps(obj, indent=2, sort_keys=True) + "\n"`; `check` compares parsed
JSON, so Xcode reformatting the file does not fail the check.

### 4.3 The drawing (fixed constants; unit square, origin top-left, y down)

- Background `BG = (0x1E, 0x5B, 0x6E)`, foreground `FG = (0xF4, 0xF1, 0xE8)`.
- Centre `(CX, CY) = (0.32, 0.5)`. Dot radius `0.08`. Arc radii
  `(0.20, 0.30, 0.40)`, stroke width `W = 0.06`, round caps.
- Arcs span the wedge `dx > 0 and 25*dy*dy <= 36*dx*dx` (half-angle
  atan(6/5), about 50°); the cap centres are `r * (5, ±6) / sqrt(61)` from
  the centre.
- Signed distance `d(x, y)` = min over: dot `sqrt(dx²+dy²) - 0.08`; each arc,
  inside the wedge `abs(sqrt(dx²+dy²) - r) - W/2`, outside it the distance to
  the nearer cap centre (use `abs(dy)`) minus `W/2`.
- Pixel `(i, j)` of an `n`-px image samples `x = (i + 0.5)/n`,
  `y = (j + 0.5)/n`; coverage `a = clamp(0.5 - d*n, 0, 1)`; each channel
  `int(BG + (FG - BG)*a + 0.5)`.
- Only `+ - * /`, `abs`, comparisons and `math.sqrt`; no other `math`
  function.

### 4.4 PNG format written and required

Signature, then chunks in this order and no others: `IHDR` (width = height =
n, bit depth 8, colour type 2 (RGB, no alpha), compression 0, filter 0,
interlace 0), `sRGB` (one byte, 0), one `IDAT` (`zlib.compress(raw, 9)`),
`IEND`. Each chunk's CRC is `zlib.crc32(type + data)`.

### 4.5 `Makefile`

In `lint`, directly after the `apple_config.py --check` line:

```make
	@python3 -I apps/ci/app_icon.py --check && echo "app icons complete and match apps/ci/app_icon.py"
```

### 4.6 `apps/ci/apple_config.py` additions

```python
DEBUG_ONLY_SYMBOLS = re.compile(
    r"\b(CaptureSpikeView|CaptureSpikeModel|CaptureSpikeScene|TestTonePlayer"
    r"|OpenCaptureSpikeButton)\b|CommandMenu\(\s*\"Debug\"|\"capture-spike\"")
DEBUG_ONLY_DIRS = ("macOS/App", "Shared/Sources")     # relative to apps/
DEBUG_ANCHOR = "macOS/App/EarshotMacApp.swift"         # relative to apps/
DEBUG_BINARY_MARKER = b"CaptureSpikeView"

def check_debug_only(root: Path) -> list[str]          # called from check_tree
def debug_marker_problems(directory: Path, expect: str) -> list[str]   # "present" | "absent"
```

CLI: `--debug-marker DIR --expect present|absent`, a fifth mode in `main`'s
"exactly one" count; the usage message lists it. `--debug-marker` without
`--expect` exits 2.

Problem texts (tests match on the label):
- `apps/<rel>:<n>: debug-only symbol outside #if DEBUG: <line>`
- `apps/macOS/App: no debug-only symbol found; update DEBUG_ONLY_SYMBOLS`
- `<dir>: CaptureSpikeView not found (expected in a Debug build)`
- `<dir>: CaptureSpikeView found (Release builds must not contain the Capture Spike)`
- `<dir>: missing or holds no files`

### 4.7 Mac app

`CaptureSpikeCommands.swift`:

```swift
#if DEBUG
import SwiftUI

/// Debug builds only: the Debug menu item that opens the Capture Spike window.
enum CaptureSpikeScene {
    static let windowID = "capture-spike"
}

struct OpenCaptureSpikeButton: View { /* body moved unchanged from EarshotMacApp.swift,
                                         with openWindow(id: CaptureSpikeScene.windowID) */ }
#endif
```

`EarshotMacApp.body` keeps the scene order:

```swift
Window("earshot", id: "library") { ... }
.handlesExternalEvents(matching: ["*"])
#if DEBUG
.commands {
    CommandMenu("Debug") {
        OpenCaptureSpikeButton()
    }
}
#endif
#if DEBUG
Window("Capture Spike", id: CaptureSpikeScene.windowID) {
    CaptureSpikeView()
}
#endif
MenuBarExtra { ... } label: { ... }
...
```

### 4.8 App tests

- `PlatformExpectations` (each platform): `static func iconName(_ info:
  [String: Any]) -> String?`. macOS: `info["CFBundleIconName"] as? String`.
  iOS: `((info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as?
  [String: Any])?["CFBundleIconName"] as? String`.
- `AppBundleTests.appIconIsCompiled`: `#expect(PlatformExpectations.iconName(
  Bundle.main.infoDictionary ?? [:]) == "AppIcon")` and
  `#expect(Bundle.main.url(forResource: "Assets", withExtension: "car") != nil)`.
- `MacDebugMenuTests` (`@Suite`, file in `#if DEBUG`):
  `captureSpikeIsInDebugBuilds`: `#expect(CaptureSpikeScene.windowID ==
  "capture-spike")` and `#expect(String(describing: CaptureSpikeView.self) ==
  "CaptureSpikeView")` (ties the binary marker to the real type name; do not
  instantiate the view).

## 5. Behaviour and edge cases

### 5.1 `check(root)` (in this order, all problems collected)

For each platform in `CATALOGS` (paths in messages are repo-relative):
1. The catalog root `Contents.json` exists and parses as JSON.
2. `AppIcon.appiconset/Contents.json` exists and parses; its `images` is a
   list. Compare entries as canonical tuples of all their keys: every
   expected entry present (`<path>: missing entry for <filename>`), no other
   entry (`unexpected entry ...`). `info` is ignored.
3. The set folder holds exactly `Contents.json` plus the expected PNGs; any
   other file is `unexpected file`. Names starting with `.` (Finder's
   `.DS_Store`, which git ignores) are skipped.
4. Each expected PNG: exists; `decode_png` succeeds (bad signature, bad CRC,
   missing or misplaced IHDR/IEND, an unexpected chunk such as `tRNS` or
   `PLTE`, or a zlib error are each one problem naming the file); IHDR equals
   `n`×`n`, bit depth 8, colour type 2, compression/filter/interlace 0
   (`<file>: is WxH, expected NxN` / `has an alpha channel or is not 8-bit
   RGB`); decoded bytes equal `render(n)`
   (`<file>: differs from what apps/ci/app_icon.py draws; run it with
   --write`). Skip the pixel comparison when the header is already wrong.

Then `apps/project.yml`: exactly two lines match
`^\s*ASSETCATALOG_COMPILER_APPICON_NAME:\s*AppIcon\s*$`, else
`apps/project.yml: ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon must be set
for EarshotiOS and EarshotMac`.

A missing `apps/` tree or catalog is reported, never a pass.

### 5.2 `write(root)`

Creates the folders, writes both root `Contents.json`, both set
`Contents.json` and all eleven PNGs. It never touches `project.yml`. Running it
twice gives identical files on one machine; on any machine the decoded pixels
are identical (2.4).

### 5.3 Debug-only source rule (`check_debug_only`)

- Scan every `.swift` file under `apps/macOS/App` and `apps/Shared/Sources`
  (tests are not scanned). For each line, track conditional compilation with a
  stack: `#if C` pushes "debug" when `C` (stripped) has no `||` and, split on
  `&&`, one term equals `DEBUG` exactly; otherwise pushes "other". `#elseif`
  replaces the top with "other"; `#else` replaces the top with "other"
  (the `#else` of `#if DEBUG` is the Release branch); `#endif` pops. A line is
  covered when any stack frame is "debug".
- A line matching `DEBUG_ONLY_SYMBOLS` that is not covered is a problem.
  Comment lines are scanned too (blunt on purpose, like the cloud word scan).
- `#if !DEBUG` and `#if DEBUG || X` are "other".
- When `apps/macOS/App/EarshotMacApp.swift` exists and no line anywhere matched
  `DEBUG_ONLY_SYMBOLS`, report the "no debug-only symbol found" problem, so a
  rename cannot make the rule vacuous. Without that file (the synthetic trees
  in the existing tests) there is no such problem.
- An unbalanced `#endif` is ignored (pop on empty stack does nothing); the
  compiler catches it.

### 5.4 `check_bundle(app, platform)`

- iOS: `app/Info.plist` (binary or XML; `plistlib.load`) must have
  `CFBundleIcons` → `CFBundlePrimaryIcon` → `CFBundleIconName == "AppIcon"`;
  `app/Assets.car` must exist and be non-empty.
- macOS: `app/Contents/Info.plist` must have `CFBundleIconName == "AppIcon"`;
  `app/Contents/Resources/Assets.car` must exist and be non-empty; if
  `CFBundleIconFile` is present, the file it names (with `.icns` appended when
  it has no extension) must exist in `Contents/Resources`.
- A missing app or Info.plist is a problem, not a crash.

### 5.5 `check-apple.sh` additions

After the two `--check-manifest` calls, before the CI clean-tree check:

```bash
echo "check-apple: checking the app icons in the built bundles"
python3 -I "${APPS}/ci/app_icon.py" \
  --check-bundle "${DERIVED}/Build/Products/Release-iphoneos/EarshotiOS.app" --platform iOS
python3 -I "${APPS}/ci/app_icon.py" --check-bundle "${MAC_APP}" --platform macOS

echo "check-apple: checking the Debug menu is in Debug builds only"
python3 -I "${APPS}/ci/apple_config.py" \
  --debug-marker "${DERIVED}/Build/Products/Debug/EarshotMac.app/Contents/MacOS" --expect present
python3 -I "${APPS}/ci/apple_config.py" --debug-marker "${MAC_APP}/Contents/MacOS" --expect absent
```

`debug_marker_problems` reads every regular file under the directory
recursively (the Debug build puts the code in `EarshotMac.debug.dylib` next to
the stub executable) and searches for `DEBUG_BINARY_MARKER`. Read files in
chunks with an overlap of `len(marker) - 1` bytes, or whole (the binaries are
a few MB; either is fine).

### 5.6 Things not to do

- No Icon Composer file, no dark or tinted variants, no `.icns` in the repo.
- No change to the iPhone app's code, to `Info.plist` files (actool merges the
  icon keys), to entitlements or privacy manifests, to `.github/` or
  `apps/ci/ci.yml`.
- No `print`/`NSLog`/`Logger` (AppLogger only; nothing new logs here).
- Swift tests: no `try` inside `#expect`/`#require` arguments; no string
  interpolation in trait comments; no captured `var` in `@Sendable`
  closures; no API unavailable on macOS in `Shared/Tests`.
- Python: raw strings for every regex; no word that the cloud-name scan
  refuses, in any file (the scan covers config files, but keep it out
  everywhere).
- Keep `CaptureSpike/*.swift` bodies byte-identical apart from the wrapper
  lines, and `OpenCaptureSpikeButton`'s body identical apart from the
  window id constant.

## 6. Tests

### 6.1 Brief criteria

| Criterion | Proof |
|---|---|
| Each app has an `AppIcon` in an asset catalog that Xcode compiles into the bundle | `make check` (`app_icon.py --check` on the repo); CI: `AppBundleTests.appIconIsCompiled` (both apps, Debug) and `check-apple.sh --check-bundle` (both Release bundles) |
| Every size App Store Connect requires (iPhone 1024 single size; Mac ten sizes incl. 512@2x) | `test_app_icon.CheckTests.test_written_tree_passes`, `test_icon_files_match_apple_sizes` (pins 4.2 exactly), `test_missing_size_fails`, `test_missing_entry_fails`, `test_wrong_dimensions_fails` |
| Plain, original design; committed images; reproducible from the committed script | `test_render_is_deterministic`, `test_render_uses_two_colours_only_at_full_coverage` (corners are `BG`, the dot centre is `FG`), `test_changed_pixel_fails`; `make check` compares the committed PNGs to `render` |
| `make check` fails if a set is missing or lacks a required size | `test_missing_catalog_fails`, `test_missing_size_fails`, `test_missing_entry_fails`, `test_alpha_png_fails`, `test_extra_file_fails`, `test_project_yml_without_icon_name_fails`; `test_cli_exit_codes` (0 good, 1 bad, 2 usage) |
| CI's macOS job confirms the built bundles contain their icons | `check-apple.sh` (5.5) using `check_bundle`, unit-tested by `BundleTests.test_ios_bundle_passes`, `test_mac_bundle_passes`, `test_missing_assets_car_fails`, `test_wrong_icon_name_fails`, `test_mac_icns_named_but_missing_fails`, `test_missing_info_plist_fails` |
| Release: no Debug menu and no Capture Spike window; Debug keeps them; a test proves both | Sandbox: `test_apple_config.DebugOnlyTests` (below) and `TreeTests.test_repository_tree_passes` on the real tree. CI: `MacDebugMenuTests.captureSpikeIsInDebugBuilds` (Debug) and the two `--debug-marker` scans (Debug present, Release absent), unit-tested by `DebugMarkerTests` |
| No new entitlement, no privacy manifest change | `apple_config.py --check` (allowlist, manifests) unchanged and passing; `git diff` shows no change under `Support/*.entitlements` or `PrivacyInfo.xcprivacy` |

`DebugOnlyTests` (each writes one Swift file under `apps/macOS/App/` or
`apps/Shared/Sources/` in the synthetic tree and calls `check_tree`):
`test_symbol_inside_if_debug_is_allowed`,
`test_symbol_outside_if_debug_is_refused`,
`test_symbol_in_else_branch_is_refused`,
`test_not_debug_condition_is_refused` (`#if !DEBUG`),
`test_debug_and_os_condition_is_allowed` (`#if os(macOS) && DEBUG`),
`test_debug_or_condition_is_refused` (`#if DEBUG || os(iOS)`),
`test_nested_if_inside_debug_is_allowed`,
`test_window_id_string_outside_debug_is_refused` (`"capture-spike"`),
`test_debug_command_menu_outside_debug_is_refused`,
`test_shared_sources_are_scanned`,
`test_tests_folder_is_not_scanned` (`apps/macOS/Tests/X.swift` with the symbol
outside `#if DEBUG` gives no problem),
`test_anchor_without_symbols_is_refused` (an `EarshotMacApp.swift` with no
symbol anywhere).

`DebugMarkerTests`: `test_present_found_passes`, `test_present_missing_fails`,
`test_absent_missing_passes`, `test_absent_found_fails`,
`test_marker_in_nested_file_is_found` (a `.dylib` in a subfolder),
`test_empty_or_missing_directory_fails`, `test_cli_requires_expect` (exit 2).

### 6.2 Criteria added by this plan

| Criterion | Proof |
|---|---|
| PNGs are opaque 8-bit RGB with only the four allowed chunks | `test_encode_decode_round_trip`, `test_alpha_png_fails`, `test_trns_chunk_fails`, `test_bad_crc_fails` |
| Rendering uses no platform-dependent maths | `test_render_is_deterministic` plus a source assertion `test_renderer_uses_only_sqrt` (the module source contains no `math.` name other than `math.sqrt`) |
| Xcode reformatting `Contents.json` does not fail the check | `test_reformatted_contents_json_passes` (rewrite with different indentation and key order) |
| The debug source rule cannot go vacuous | `test_anchor_without_symbols_is_refused`; the repo passes only because `EarshotMacApp.swift` contains the symbols inside `#if DEBUG` |
| The binary marker is the real type name | `MacDebugMenuTests.captureSpikeIsInDebugBuilds` (`String(describing:)`) |

### 6.3 Fakes and fixtures

No Swift fakes. Python tests build synthetic trees in
`tempfile.TemporaryDirectory()`: `write(root)` plus a minimal
`apps/project.yml` with the two setting lines; synthetic bundles with
`plistlib.dump(..., fmt=plistlib.FMT_BINARY)` and a small non-empty
`Assets.car`. `render` is cached, so the full-size renders run once per test
process (about 2 s). `DebugOnlyTests` reuses `make_tree` and the
`refused`/`allowed` helpers of `SwiftScanTests` in `test_apple_config.py`.

## 7. Verification

### 7.1 Sandbox

```
make check
python3 -I apps/ci/app_icon.py --check
python3 -I -m unittest discover -s apps/ci -p 'test_*.py' -v 2>&1 | grep -E 'app_icon|DebugOnly|DebugMarker'
python3 -I apps/ci/apple_config.py --check
bash apps/ci/parse_swift.sh
git status --porcelain     # only the files in section 3
git diff --stat -- .github apps/ci/ci.yml apps/*/Support apps/*/App/PrivacyInfo.xcprivacy   # empty
```

Reproducibility by hand: copy the repo's two catalogs aside, run
`python3 -I apps/ci/app_icon.py --write`, then `--check` passes and
`git status` shows no PNG change (on a machine whose zlib differs, only the
deflate bytes could differ, never the check).

Look at `apps/iOS/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`:
a light dot and three arcs on dark blue-green, nothing else.

### 7.2 CI's macOS job (`check-apple.sh`)

Proves: both apps compile with the catalogs (actool accepts them);
`appIconIsCompiled` passes in both test hosts; `captureSpikeIsInDebugBuilds`
passes; the Release iOS and Mac bundles carry the icon keys and `Assets.car`;
the Debug Mac binaries contain `CaptureSpikeView` and the Release Mac app does
not; the build writes no tracked file. Not proved: App Store Connect
acceptance and appearance.

### 7.3 Operator (UNVERIFIED until then; written into `apps/LIVE-CHECKLIST.md`)

- iPhone item 15, appended to its expected result: "the Home screen icon is
  a light dot and three arcs on dark blue-green, not a blank or grid
  placeholder." (The item 2 upload already fails visibly if App Store Connect
  refuses the icon.)
- Mac section, after D8:
  - **A1 (Step 22a.)** Upload a Mac build to App Store Connect (step 23's
    runbook). → the upload is accepted with no icon error (such as ITMS-90236
    or ITMS-90717).
  - **A2 (Step 22a.)** Install the Mac TestFlight build and open it. → the
    Dock, Finder and Launchpad show the dot-and-arcs icon in the system's
    rounded shape; the menu bar has no Debug menu, and Option-Command-R does
    nothing.
  - **A3 (Step 22a.)** Run EarshotMac from Xcode (Debug). → the Debug menu
    has Capture Spike…, and Option-Command-R opens the Capture Spike window.

## 8. Deviations

- `apps/DESIGN.md` section 3: new paragraph on the icon catalogs drawn by
  `apps/ci/app_icon.py` and on developer-only UI being compiled only under
  `#if DEBUG`, enforced by `make check` and CI. Section 8: new decision,
  flat PNGs in asset catalogs rather than an Icon Composer file.
- The brief's "a test proves both" is met by a source rule (sandbox), a Debug
  Swift test and a binary scan of the Debug and Release builds (CI), because
  no single test can run in both configurations.
- The Mac check requires `AppIcon.icns` only when the built `Info.plist`
  names it in `CFBundleIconFile` (5.4), since whether Xcode 26 still writes it
  could not be checked here; A1 is the final word on what App Store Connect
  accepts.
- `Makefile` gains one line; the brief does not name it, but `make check` is
  where the check must run.

## 9. Out of scope

- An Icon Composer (Liquid Glass layered) icon, dark/tinted variants, or a
  designer's icon: a later change can replace the script's output.
- The Mac release runbook and the ordering of the Mac sitting (step 23).
- Removing the Capture Spike code altogether.
- Flipping step 22a's status in `apps/PLAN.md` (the loop does it).

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option. No
entitlement was added.

1. **Icon format: flat PNGs in an asset catalog per app.** Options: (a)
   asset catalogs with PNGs; (b) an Icon Composer `.icon` file; (c) both.
   (b) needs Icon Composer on a Mac and cannot be drawn or checked in the
   sandbox, and has produced alpha-channel upload rejections; (c) is not
   possible (a `.icon` replaces the catalog). Chosen (a), documented and
   accepted by App Store Connect; the system segments a flat icon for Liquid
   Glass and the dark and tinted looks.
2. **One catalog per app, not a shared one**, so each app carries only its
   own platform's images and each set is checked on its own.
3. **Sizes: iPhone single size 1024 px; Mac all ten sizes**, as Apple's
   documentation requires (macOS has no single-size option).
4. **Design: one original geometric mark for both apps** (a dot and three
   arcs on dark blue-green), square and full-bleed, opaque, no text, no
   third-party artwork. Apple's masking gives the rounded shape.
5. **Reproducibility is judged on decoded pixels**, not file bytes, because
   deflate output varies between zlib builds.
6. **Debug-only UI is removed with `#if DEBUG` at compile time**, including
   the Capture Spike types, so the Release binary holds none of it; a runtime
   flag would ship the code.
7. **Proof of Debug/Release**: source rule in `make check`, a Debug Swift
   test, and a byte scan of the Debug and Release Mac binaries in CI.
8. **Checklist labels A1 to A3** for the Mac items (A is unused).

## Orchestrator decisions after verification (dark mode, 2026-12-01)

- Accepted on the first verify round.
- The verifier noted the icon (a dot with arcs opening right) resembles the
  SF Symbol `dot.radiowaves.right` and generic broadcast glyphs; Apple's HIG
  asks that app icons not use SF Symbols or images confusingly similar to
  them. The icon is original artwork drawn by code, and internal TestFlight
  builds are not reviewed by Apple, so the orchestrator kept it for G4 and
  G5. The operator should choose a more distinctive design before any wider
  distribution; changing it means editing `apps/ci/app_icon.py` and running
  `--write`.

