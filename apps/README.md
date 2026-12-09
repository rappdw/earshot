# earshot apps

## What is here

The apps are called SoundMargin since step 24x; the project, the repository and
the command-line tool keep the name earshot. The Mac bundle is
`SoundMargin.app`; targets, schemes, modules and bundle identifiers keep their
names.

Two SwiftUI apps: `EarshotiOS` (iPhone, iOS 26) and `EarshotMac` (macOS 26).
Both link the local Swift package `EarshotCore` and compile the shared code in
`Shared/Sources`. `project.yml` describes them for XcodeGen. The generated
`Earshot.xcodeproj` is ignored by git and is never edited or committed.

## Requirements

macOS 26 and Xcode 26 or later, opened once so it finishes its first-run setup. To run
on a device, follow `APPLE-SETUP.md`; to ship through TestFlight, `RELEASE.md`;
to add a family member or replace their token, `FAMILY-SETUP.md`.

## One-time local config

```
cp apps/local.xcconfig.example apps/local.xcconfig
```

Set `EARSHOT_BUNDLE_ID_PREFIX` to a reverse-DNS prefix you own and
`DEVELOPMENT_TEAM` to your team ID. The file is ignored by git. Without it the
project still builds unsigned, with the `com.example` placeholder prefix.

## Generate

```
make apple-project
```

This installs a pinned, checksum-verified XcodeGen under `apps/.tools/` when
none is on your PATH, then writes `apps/Earshot.xcodeproj`. Open that project.
Regenerate after any change to `project.yml` and after adding or removing
files.

## Run

Pick the `EarshotMac` scheme with My Mac, or `EarshotiOS` with a simulator or
your iPhone, and press Cmd-R. Cmd-U runs that app's tests.

## Check everything as CI does

```
make check-apple
```

It needs Xcode, not only the Command Line Tools. `xcode-select -p` must
print a folder inside Xcode, such as
`/Applications/Xcode.app/Contents/Developer`. If it prints
`/Library/Developer/CommandLineTools`, the check stops before building and
says so. Fix it with
`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`, or for
one run with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple`.

It runs the EarshotCore tests, both apps' tests, a Release build of each
app, and checks the signed Mac entitlements, the privacy manifests, the
icons in the built bundles, and that the Release Mac app has no Debug menu.

The Release Mac app is signed ad hoc, with no team, from a temporary copy
of its entitlements without `keychain-access-groups`, because Xcode 27 will
not sign that entitlement without a provisioning profile. Every other
entitlement, the sandbox among them, is checked in the signed app. The
Keychain group is checked in the entitlements file by `make check`, and in
a signed build by item 7 of the Mac section of `LIVE-CHECKLIST.md`.

## Rules

- Entitlements change only in the `Support/*.entitlements` files and in the
  allowlist in `apps/ci/apple_config.py`, together. `make check` enforces this.
- Nothing may name or use the Apple cloud sync services. The check scans for
  their names, so even a comment that mentions them fails.
- All logging goes through `AppLogger` (EarshotCore). Its messages take only
  fixed text, numbers, booleans and enum names, so a token, a path or meeting
  text cannot be logged. `make check` refuses `print`, `NSLog`, `os_log` and
  `Logger` outside `Shared/Sources/OSLogSink.swift`, and any synchronizable
  Keychain item.
- App test code does not `import EarshotCore` or name its types. The test
  bundles reach it only through the host app, so app-layer types expose
  Foundation-typed seams for tests.
- App icons are made by `python3 -I apps/ci/app_icon.py --write` from
  `apps/art/SoundMargin.png`, a copy of the operator's picture with the same
  pixels and without its metadata record, which must not be edited, and never
  edited by hand. `make check` fails if a set is incomplete or its images differ from what the
  script makes from the picture.
- Developer-only UI goes under `#if DEBUG`. `make check` refuses the Capture
  Spike names outside it.
- Do not put a bundle id or team in `project.yml`. They come from the xcconfig
  files.

See `DESIGN.md` section 5 for the privacy rules behind these.
