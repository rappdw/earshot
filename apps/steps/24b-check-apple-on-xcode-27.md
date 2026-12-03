# Step 24b: `make check-apple` on Xcode 27 and with the wrong toolchain

No section 2 decision changes and no operator question is open. The two
operator decisions of 2026-12-02 (decision A, the stripped entitlements copy,
and the toolchain stop) are settled and planned as given. **No entitlements
file, `project.yml`, workflow or `apps/ci/ci.yml` change; no host action.**
Nothing under `bin/`, `python/`, `tests/`, `etc/` or `install.sh` changes.

The shapes that matter most:

- **`apple_config.py --strip-keychain-group FILE --out FILE`** writes a copy
  of the entitlements with `keychain-access-groups` removed and every other
  key and value unchanged. It refuses (exit 1, nothing written) when the
  source does not set `com.apple.security.app-sandbox` to true, and refuses
  (exit 2) an `--out` inside the repository.
- **`check-apple.sh` builds the Release, ad-hoc signed EarshotMac with
  `CODE_SIGN_ENTITLEMENTS` set to that copy** (in the script's existing
  `mktemp -d` directory, removed by the existing `EXIT` trap) and passes the
  copy as `--source` to the existing `--signed-entitlements` comparison. The
  comparison code does not change, so a missing sandbox, an extra key (the
  group included) or a changed value still fail.
- **A new `apps/ci/check-xcode.sh`** decides whether the active developer
  directory is Xcode. `check-apple.sh` runs it first, on a Mac, in the full
  mode only, before `swift --version`. It uses only bash builtins plus
  `xcode-select` and `xcodebuild`, so a Python test drives it on Linux with
  fake `xcode-select` and `xcodebuild` on a `PATH` that holds nothing else.

## 1. Outcome

When this step is done:

- `make check-apple` passes on Xcode 26 (CI's `macos-26` runner) and on Xcode
  27 (the operator's Mac) with no team and no secrets. The Release Mac app
  is signed ad hoc from a temporary copy of `EarshotMac.entitlements` without
  `keychain-access-groups`. Its signed entitlements are compared with that
  copy, so the sandbox and the other four entitlements are still checked in
  the built app. `apps/macOS/Support/EarshotMac.entitlements` is unchanged,
  and `make check` still requires it to hold exactly the app's one group.
- With the Command Line Tools selected (by `xcode-select` or by
  `DEVELOPER_DIR`), or when `xcodebuild -version` fails, `make check-apple`
  stops before any build with exit 1 and one message that gives
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` and the
  `DEVELOPER_DIR=… make check-apple` alternative.
- `apps/README.md`, `apps/RELEASE.md` section 6, `apps/APPLE-SETUP.md`
  section 2 and `apps/DESIGN.md` sections 6 and 7 say that `make check-apple`
  needs Xcode, not the Command Line Tools, and that its build is signed
  without the Keychain group, which Mac item 7 of `LIVE-CHECKLIST.md` checks.

## 2. Findings

### 2.1 The code as it is (read)

- `apps/ci/check-apple.sh` (197 lines), in order: argument parsing
  (`--generate-only`); `swift --version` and the two `swift test` runs on
  EarshotCore (skipped with `--generate-only`); the `project.yml` skip; the
  `uname -s` = Darwin check ("needs a Mac with Xcode"); `TMP="$(mktemp -d)"`
  with `cleanup` on `EXIT`, which removes `TMP` and `SCALE_LOG`; XcodeGen;
  `xcodebuild -version`; iOS simulator tests (ad hoc); Mac tests (unsigned);
  iOS Release device build (unsigned); **Mac Release build, ad hoc**
  (`CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
  PROVISIONING_PROFILE_SPECIFIER= CODE_SIGNING_REQUIRED=YES
  CODE_SIGNING_ALLOWED=YES`); `MAC_BUNDLE_ID` from the built Info.plist;
  `codesign --verify --strict`; `codesign -d --entitlements - --xml` into
  `${TMP}/signed.plist`; `apple_config.py --signed-entitlements
  "${TMP}/signed.plist" --source <real file> --bundle-id "${MAC_BUNDLE_ID}"`;
  manifest, icon and debug-marker checks; in CI, `git status --porcelain`
  must be empty.
- The operator's Xcode 27.2 failure is in the Mac Release build, the fourth
  `xcodebuild` call. The iOS simulator tests, the Mac tests and the iOS
  Release build ran before it, so they passed on Xcode 27.2. Nothing after
  it has run on Xcode 27 yet.
- `apple_config.py compare_signed(signed, source, bundle_id)`: every source
  key other than `keychain-access-groups`, `com.apple.application-identifier`
  and `com.apple.developer.team-identifier` must be in the signed dict with
  the same value; every signed key not in the source is "extra" (only
  `get-task-allow` is exempt); when the source has no
  `keychain-access-groups`, a signed one is "extra key keychain-access-groups";
  `com.apple.application-identifier` and `com.apple.developer.team-identifier`
  are "extra" unless the group carries a team prefix; the signed sandbox must
  be `True`. **So with the stripped copy as source, the existing function
  already gives the brief's behaviour; it is not changed.** `bundle_id` is
  only read when the source has the group.
- `main()` counts modes in one list and prints one usage line; `--bundle-id`
  is refused outside `--signed-entitlements`. The new mode follows the same
  pattern.
- `check_tree` step 4 (`make check`) requires the Mac group with exactly
  `$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`. Not
  changed. `TreeTests.test_repository_tree_passes` and
  `test_mac_without_keychain_group_fails` keep it pinned.
- `Makefile`: `make lint` runs `python3 -I -m unittest discover -s apps/ci -p
  'test_*.py'`, so a new `apps/ci/test_*.py` runs in `make check` and in CI's
  ubuntu `lint` job. `SH_FILES` includes `apps/ci/*.sh`, so a new script gets
  `bash -n` and (in CI) `shellcheck -S warning`.
- `apps/project.yml`: XcodeGen target schemes; `xcodebuild build -scheme
  EarshotMac` builds the app and the EarshotCore package. A command-line
  build setting applies to every target built; only EarshotMac has
  entitlements to sign, so `CODE_SIGN_ENTITLEMENTS` on the command line
  affects only it. (If XcodeGen's scheme also built `EarshotMacTests` in the
  build action, the test bundle would be signed with the same five
  booleans, which is harmless for a build that is never run.)
- Docs that describe `make check-apple`: `apps/README.md` "Check everything
  as CI does" and "Requirements"; `apps/RELEASE.md` sections 4.1, 6 (icons,
  ITMS-90889, ITMS-90296) and 7.2; `apps/LIVE-CHECKLIST.md` item 1 of each
  section ("ends with `check-apple: OK`", still true). `APPLE-SETUP.md` does
  not mention `make check-apple`; its section 2 is where Xcode is installed.
  `DESIGN.md` describes the check build in **section 6** ("CI's iOS simulator
  tests are signed ad hoc… The Mac test host stays unsigned"), not section 7;
  section 7's "Two toolchains" bullet names only Xcode 26.

### 2.2 Probes (sandbox: Python 3.13.5, bash 5, Swift 6.0.3)

- `plistlib.load` of the real `EarshotMac.entitlements` then a dict without
  `keychain-access-groups`, `plistlib.dumps` gives an XML plist with the five
  `<true/>` keys (keys sorted; order does not matter to Xcode or to
  `compare_signed`). No `$(…)` variable is left in the copy, so Xcode has
  nothing to expand.
- A builtins-only bash detector (sketched in 4.3) run under `env -i
  PATH=<fakebin>` with `/bin/sh` fakes for `xcode-select` and `xcodebuild`:
  `xcode-select -p` printing `/Library/Developer/CommandLineTools/` → exit 1
  (trailing slash handled); `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`
  with a passing fake `xcodebuild` → exit 0; no `xcode-select` on `PATH` →
  falls through to `xcodebuild`; no `xcodebuild` on `PATH` → exit 1 with
  "xcodebuild: command not found" as the first output line. The fakes use
  `#!/bin/sh`, so they need nothing on `PATH`.
- `shellcheck` is not installed in the sandbox; CI's `lint` job installs and
  runs it.

### 2.3 Apple documentation (fetched)

- Build settings reference (DocC JSON): `CODE_SIGN_ENTITLEMENTS` is "The path
  to a file specifying code-signing entitlements". It does not say how a
  relative path is resolved. The plan passes an absolute path (`mktemp -d`
  gives one), which needs no resolution.

### 2.4 Dead ends

- **Do not edit or regenerate the real entitlements file**, and do not write
  the copy anywhere in the repository (CI's `git status --porcelain` check
  would also fail on it).
- **Do not drop `CODE_SIGN_ENTITLEMENTS` (empty) or build the Mac app
  unsigned.** Both lose the signed sandbox check that decision A keeps.
- **Do not widen `compare_signed`** (for example to ignore the group). The
  source passed to it is what changes; the function stays.
- **Do not strip with `PlistBuddy` or `plutil` in bash.** Neither exists in
  the sandbox, so the brief's test could not run here. The Python mode is
  testable everywhere.
- **Do not detect the toolchain by running `swift test` and grepping for
  `TestingMacros`.** It is slow, only fires after the build started, and the
  brief requires the stop before any build.
- **Do not make `check-xcode.sh` call external tools other than
  `xcode-select` and `xcodebuild`** (`head`, `sed`, `basename`, `dirname`).
  The test runs it with a `PATH` holding only the fakes.

### 2.5 Not checkable here

- That Xcode 27.2 signs the Release Mac app ad hoc from the stripped copy,
  that `codesign --verify --strict` passes, and that the signed entitlements
  hold exactly the five booleans (no `com.apple.application-identifier`).
  Planned from the operator's failure message (it named the profile, which
  only the restricted `keychain-access-groups` needs) and from step 24a's
  CI, where Xcode 26.6 signed the same app ad hoc. The operator's run of
  `make check-apple` on Xcode 27.2 proves it (7.3).
- Whether later checks (manifests, icons, debug marker) behave differently
  on Xcode 27. They have never run there. If one fails in the operator's
  run, that is a new finding for the operator, not this step's to fix by
  loosening.
- What the real `xcodebuild -version` prints under the Command Line Tools.
  The detector does not depend on its wording; it uses the exit status and
  echoes the first line.

## 3. Files

| File | Change |
|---|---|
| `apps/ci/apple_config.py` | New function `without_keychain_group`; new CLI mode `--strip-keychain-group FILE --out FILE`; docstring lines (4.1). No other function changes. |
| `apps/ci/test_apple_config.py` | New `StripTests` class and new `CliTests` methods (section 6). Existing tests unchanged. |
| `apps/ci/check-xcode.sh` | New. The toolchain check (4.3). |
| `apps/ci/test_check_apple.py` | New. Drives `check-xcode.sh` with fakes; checks the order and arguments in `check-apple.sh` (section 6). |
| `apps/ci/check-apple.sh` | Call `check-xcode.sh` first; write the stripped copy; build and compare with it; comments (4.2). |
| `apps/README.md` | "Requirements" and "Check everything as CI does" (5.4). |
| `apps/RELEASE.md` | Section 6: one new bullet, one sentence added to the ITMS-90889 bullet (5.4). |
| `apps/APPLE-SETUP.md` | Section 2: a new step 4 (5.4). |
| `apps/DESIGN.md` | Section 6: one paragraph added; section 7: "Two toolchains" bullet (5.4). |

No change to `apps/macOS/Support/EarshotMac.entitlements`, `apps/project.yml`,
`Makefile`, `apps/ci/ci.yml`, `.github/`, `apps/LIVE-CHECKLIST.md`, any
Swift source, `apps/PLAN.md` (except the loop's status flip), or the
command-line tool.

## 4. Interfaces

### 4.1 `apps/ci/apple_config.py`

```python
def without_keychain_group(source: dict) -> tuple[dict, list[str]]:
    """A new dict holding every key of `source` except KEYCHAIN_GROUPS, with
    the same values, and the problems that forbid using it: one problem when
    source[SANDBOX] is not True. `source` is not modified."""
```

- Problem text when the sandbox is missing or not `True`:
  `entitlements do not set com.apple.security.app-sandbox to true; refusing to write a check copy`
  (use the `SANDBOX` constant).
- A source without `keychain-access-groups` is not a problem: the copy equals
  the source. (`make check` is what requires the group in the real file.)
- Values are not deep-copied or changed; the dict is new.

CLI, added to `main()`:

- `--strip-keychain-group FILE` (metavar `FILE`, `type=Path`) and `--out FILE`
  (`type=Path`).
- `--strip-keychain-group` is one more entry in `modes`. The usage line
  becomes: `usage: give exactly one of --check, --check-manifest,
  --signed-entitlements, --strip-keychain-group, --pick-simulator,
  --debug-marker`.
- `--out` with any other mode: print `--out is used only with
  --strip-keychain-group` and exit 2. `--strip-keychain-group` without
  `--out`: print `--strip-keychain-group needs --out` and exit 2.
- `--out` inside the repository (`ROOT` is among `args.out.resolve().parents`,
  or equals it): print `--out must be outside the repository` and exit 2,
  writing nothing. Compare resolved paths (`ROOT` is already resolved), so a
  macOS `/var` → `/private/var` link cannot confuse it.
- Read the source with `_load_plist(path, Path("."), problems)`. Unreadable
  or not a dict → report, exit 1, write nothing. Then `without_keychain_group`;
  problems → report, exit 1, write nothing. Else `plistlib.dump(copy, f)`
  (XML, the default) to `--out` opened `"wb"`, print nothing, exit 0.
- Docstring: add the line
  `--strip-keychain-group FILE --out FILE   write FILE without keychain-access-groups`
  under the mode list, and the sentence: "--strip-keychain-group refuses a
  source without the sandbox and an --out inside the repository;
  check-apple.sh signs its ad-hoc Release Mac build from that copy, because
  Xcode 27 will not sign keychain-access-groups without a provisioning
  profile."

### 4.2 `apps/ci/check-apple.sh`

1. Right after the argument parsing (before the `# Compile and test the
   shared package` block):

   ```bash
   # Stop before any build when the active developer directory is not Xcode.
   if [ "${GENERATE_ONLY}" -eq 0 ] && [ "$(uname -s)" = "Darwin" ]; then
     bash "${APPS}/ci/check-xcode.sh"
   fi
   ```

   On Linux the script behaves as today. `--generate-only` (`make
   apple-project`) does not build and is not gated.

2. Replace the Mac Release build and the signed comparison with:

   ```bash
   # Xcode 27 will not sign keychain-access-groups (a restricted entitlement)
   # without a provisioning profile, and this build has no team. Sign it from a
   # copy without the group; every other entitlement is still compared below.
   # The group is checked in the file by `make check`, and signed in Mac item 7
   # of apps/LIVE-CHECKLIST.md.
   CHECK_ENTITLEMENTS="${TMP}/EarshotMac.check.entitlements"
   python3 -I "${APPS}/ci/apple_config.py" \
     --strip-keychain-group "${APPS}/macOS/Support/EarshotMac.entitlements" \
     --out "${CHECK_ENTITLEMENTS}"

   echo "check-apple: building EarshotMac (Release, ad-hoc signed, without the Keychain group)"
   xcodebuild build -scheme EarshotMac -configuration Release -destination 'generic/platform=macOS' \
     "${COMMON[@]}" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
     PROVISIONING_PROFILE_SPECIFIER= CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
     CODE_SIGN_ENTITLEMENTS="${CHECK_ENTITLEMENTS}"
   ```

   and in the comparison `--source "${CHECK_ENTITLEMENTS}"` instead of the
   real file. Keep `--bundle-id "${MAC_BUNDLE_ID}"` (unused while the copy
   has no group; it costs nothing and keeps the call right if the copy ever
   carries one). The `echo` before the comparison becomes `check-apple:
   checking the signed Mac entitlements (against the check copy)`.

3. `TMP` is already created by `mktemp -d` before XcodeGen runs and removed
   by `cleanup` on `EXIT`, so the copy is outside the repository and removed
   on every exit, success or failure. Do not add a second trap.

4. Update the header comment's last sentence to also point at
   `apps/ci/check-xcode.sh` ("Stops first, with the fix, when the active
   developer directory is the Command Line Tools."). Nothing else changes:
   the Mac test host stays unsigned, the iOS steps are untouched.

### 4.3 `apps/ci/check-xcode.sh` (new)

Usage: `check-xcode.sh` with no arguments (any argument: print
`usage: check-xcode.sh` to stderr, exit 2). Exit 0 and print nothing when
Xcode is active. Exit 1 with the message below on stderr otherwise.
`set -euo pipefail`. Only bash builtins, `xcode-select` and `xcodebuild`.

Logic:

1. If `DEVELOPER_DIR` is set and non-empty: `dir="${DEVELOPER_DIR}"`,
   `from="DEVELOPER_DIR"`. Else `dir="$(xcode-select -p 2>/dev/null)" ||
   dir=""`, `from="xcode-select -p"`.
2. Strip trailing slashes from a copy of `dir` (loop on `${d%/}` while it
   ends in `/` and is not `/`). If the last path component (`${d##*/}`) is
   `CommandLineTools`: message A, exit 1. `xcodebuild` is not run.
3. `if ! out="$(xcodebuild -version 2>&1)"`: message B, exit 1, where
   `first="${out%%$'\n'*}"` (empty output gives an empty `first`).
4. Exit 0.

Message A (three lines, exactly):

```
check-apple: needs Xcode, but the active developer directory (<dir>, from <from>) is the Command Line Tools.
  Select Xcode:   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  or for one run: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple
```

Message B (three lines; `<dir>` is `not set` when empty):

```
check-apple: needs Xcode, but `xcodebuild -version` failed (developer directory <dir>, from <from>): <first>
  Select Xcode:   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  or for one run: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple
```

The backticks in message B are literal text; quote the `echo` argument so
shellcheck (SC2016) and bash do not treat them as a substitution. Print the
two fix lines from one place (a function or a here-document fed to `cat` is
not allowed: `cat` is external; use `printf` or `echo`, both builtins).

## 5. Behaviour and edge cases

### 5.1 The stripped copy

- Only `keychain-access-groups` is removed. Any other key, including one
  `make check` would refuse, is copied as is, so the signed comparison still
  sees it; this is what "every other key unchanged" means.
- The sandbox must be `True` in the source, or the mode writes nothing and
  exits 1, and `check-apple.sh` stops (`set -e`) before the build.
- The copy lives in `TMP` (from `mktemp -d`, under `$TMPDIR`). If an operator
  ever pointed `TMPDIR` into the repository, the mode refuses with exit 2
  rather than write there.

### 5.2 What the signed comparison still catches

With the copy as source, `compare_signed` reports: the sandbox missing or not
`true` in the signed app; any signed key the copy lacks (a stray group, an
application identifier from an unexpected profile, a new entitlement); any
copy key the signed app lacks; any changed value. Tests in section 6 pin each
against a copy made by `without_keychain_group`.

### 5.3 The toolchain check

- `DEVELOPER_DIR` wins over `xcode-select -p` when set and non-empty, as it
  does for `xcrun`. An empty `DEVELOPER_DIR` counts as unset.
- The Command Line Tools are recognised by the last path component
  `CommandLineTools`, with or without trailing slashes, wherever installed.
- Any other directory still has to pass `xcodebuild -version`. That also
  catches a `DEVELOPER_DIR` that does not exist, an Xcode whose licence is
  not accepted, and no developer directory at all; the message echoes the
  tool's first line so the licence case is recognisable, while the fix lines
  stay the same (operator decision).
- The check runs only in the full mode on Darwin, before `swift --version`,
  so the `TestingMacros` wall is never reached with the wrong toolchain.
- On success it prints nothing; `check-apple.sh` prints `xcodebuild
  -version` later, as today.

### 5.4 Doc rewrites (exact text)

Prose rule: no em-dashes, plain words. Wrap at the file's width.

**`apps/README.md` "Requirements"**: "macOS 26 and Xcode 26, opened once…"
becomes "macOS 26 and Xcode 26 or later, opened once…" (rest unchanged).

**`apps/README.md` "Check everything as CI does"**: after the code block,
replace the paragraph with:

> It needs Xcode, not only the Command Line Tools. `xcode-select -p` must
> print a folder inside Xcode, such as
> `/Applications/Xcode.app/Contents/Developer`. If it prints
> `/Library/Developer/CommandLineTools`, the check stops before building and
> says so. Fix it with
> `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`, or for
> one run with
> `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple`.
>
> It runs the EarshotCore tests, both apps' tests, a Release build of each
> app, and checks the signed Mac entitlements, the privacy manifests, the
> icons in the built bundles, and that the Release Mac app has no Debug menu.
>
> The Release Mac app is signed ad hoc, with no team, from a temporary copy
> of its entitlements without `keychain-access-groups`, because Xcode 27 will
> not sign that entitlement without a provisioning profile. Every other
> entitlement, the sandbox among them, is checked in the signed app. The
> Keychain group is checked in the entitlements file by `make check`, and in
> a signed build by item 7 of the Mac section of `LIVE-CHECKLIST.md`.

**`apps/RELEASE.md` section 6**: add as the first bullet:

> - `make check-apple` stops with "needs Xcode", or `swift test` fails with
>   many `plugin for module 'TestingMacros' not found` errors: the Command
>   Line Tools are selected instead of Xcode. Run
>   `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`, or
>   start the command with
>   `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

and at the end of the ITMS-90889 bullet (before "If both hold…" is fine, or
after it), the sentence: "`make check-apple` does not catch this: its Mac
build is signed without a team and without the Keychain group."

**`apps/APPLE-SETUP.md` section 2**, new step 4:

> 4. In Terminal, run `xcode-select -p`. → `/Applications/Xcode.app/Contents/Developer`.
>    If it prints `/Library/Developer/CommandLineTools`, run
>    `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
>    `make check-apple` needs Xcode selected (see [`README.md`](README.md)).

**`apps/DESIGN.md` section 6**, after the paragraph that starts "CI's iOS
simulator tests are signed ad hoc", add:

> The Release Mac app in `make check-apple` is signed ad hoc too, from a
> temporary copy of its entitlements without `keychain-access-groups`: Xcode
> 27 will not sign that restricted entitlement without a provisioning
> profile, and the check has no team (operator decision, 2026-12-02; step
> 24b). Its signed entitlements are compared with that copy, so the sandbox
> and the other entitlements are still checked in the built app. The group
> is checked in the file by `make check`, and in a team-signed build by Mac
> item 7 of `LIVE-CHECKLIST.md`. `make check-apple` needs Xcode selected and
> stops before building when the Command Line Tools are.

**`apps/DESIGN.md` section 7, "Two toolchains"**: "…and with Xcode 26's
compiler." becomes "…and with Xcode's compiler (26 on CI's runner, 27 on the
operator's Mac)."

## 6. Tests

### 6.1 Brief criteria

| Criterion | Proof |
|---|---|
| Copy has `keychain-access-groups` removed, every other key unchanged | `StripTests.test_strip_removes_only_keychain_group` (`mac_source()` plus an extra non-boolean key `"x.example": ["a", 1]` and `network.client` = `False` → the result equals the input minus the group, value for value, including the extra key and the `False`); `test_strip_does_not_modify_source`; `test_repository_entitlements_strip` (real file → keys are exactly `ALLOWED_ENTITLEMENTS["macOS"]`, all `True`). |
| Fails or refuses if the source lacks the sandbox key | `StripTests.test_strip_refuses_without_sandbox` (key removed, and set to `False`, and to `"YES"`: each gives one problem naming `app-sandbox`); `CliTests.test_cli_strip_refuses_without_sandbox` (exit 1, `--out` not created). |
| Stripping in `apple_config.py` has its own CLI mode with tests | `CliTests.test_cli_strip_writes_copy` (exit 0; the written plist equals `without_keychain_group(mac_source())[0]`; the source file's bytes unchanged); `test_cli_strip_usage` (no `--out` → 2; `--out` with `--check-manifest` → 2; `--out` under `ac.ROOT / "apps"` → 2 and the file not created; `--strip-keychain-group` together with `--check` → 2); `test_cli_strip_unreadable_source` (not a plist → 1, nothing written). |
| Signed comparison against the copy still fails on a missing sandbox, an extra key or a changed value | `StripTests.test_copy_matches_signed_without_group` (signed = the five booleans → `[]`; with `get-task-allow` → `[]`); `test_copy_rejects_signed_group` (signed also holds `["com.example.earshot.mac"]` → "extra key keychain-access-groups"); `test_copy_rejects_missing_sandbox` (signed without sandbox → "lack … app-sandbox" and "not sandboxed"); `test_copy_rejects_extra_key` (`files.downloads.read-write`); `test_copy_rejects_changed_value` (`network.client` = `False`); `test_copy_rejects_application_identifier` (`com.apple.application-identifier` present → extra). Each builds the source with `without_keychain_group(mac_source())` and calls `compare_signed(signed, copy, MAC_BUNDLE)`. `CliTests.test_cli_strip_then_compare` (strip via CLI, then `--signed-entitlements … --source <copy> --bundle-id …` → 0; with the group in the signed plist → 1). |
| Temporary file outside the repo, removed on exit | `--out` refusal tested above. `CheckAppleScriptTests.test_check_copy_is_in_tmp` (the `CHECK_ENTITLEMENTS=` assignment in `check-apple.sh` starts with `"${TMP}/`, and `TMP` is assigned from `mktemp -d` and removed in `cleanup`). End to end: CI's `git status --porcelain` check. |
| Build uses `CODE_SIGN_ENTITLEMENTS` pointing at the copy and compares with it | `CheckAppleScriptTests.test_mac_release_build_uses_check_copy` (the `xcodebuild build -scheme EarshotMac -configuration Release` command, read with its continuation lines, contains `CODE_SIGN_ENTITLEMENTS="${CHECK_ENTITLEMENTS}"`; the strip call appears before it); `test_signed_comparison_uses_check_copy` (the `--signed-entitlements` command's `--source` is `"${CHECK_ENTITLEMENTS}"`, and `EarshotMac.entitlements` appears in the script only as the strip source). CI's macOS job runs it on Xcode 26; the operator on 27 (7.3). |
| Real entitlements file unchanged; `make check` still requires exactly the one group | `TreeTests.test_repository_tree_passes`, `test_mac_without_keychain_group_fails` (unchanged); `git diff --stat origin/apps -- apps/macOS/Support` empty. |
| Toolchain stop: CLT via `xcode-select -p` or `DEVELOPER_DIR`, or `xcodebuild -version` failing; message names both fixes | `ToolchainTests` in `test_check_apple.py`: `test_xcode_selected_passes` (exit 0, empty stderr); `test_command_line_tools_selected_fails` (exit 1; stderr has "Command Line Tools", `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` and `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple`; the fake `xcodebuild` was not run); `test_trailing_slash_is_command_line_tools`; `test_developer_dir_wins_over_xcode_select` (DEVELOPER_DIR = CLT with `xcode-select` printing Xcode → 1; DEVELOPER_DIR = Xcode with `xcode-select` printing CLT → 0); `test_empty_developer_dir_is_unset`; `test_xcodebuild_failure_fails` (Xcode path, fake `xcodebuild` prints "You have not agreed to the Xcode license agreements." and exits 69 → 1; stderr has that line and both fixes); `test_xcodebuild_missing_fails`; `test_xcode_select_missing_uses_xcodebuild` (no `xcode-select`, passing `xcodebuild` → 0); `test_arguments_are_refused` (→ 2). |
| The stop comes before any build | `CheckAppleScriptTests.test_toolchain_check_runs_first` (in `check-apple.sh` the line calling `check-xcode.sh` comes before the first `swift --version`, `swift test`, `xcodegen`/`"${XCODEGEN}"` and `xcodebuild` lines, and sits inside an `if` that tests `GENERATE_ONLY` and `Darwin`). |
| Docs say it needs Xcode, and that the check build signs without the group, with Mac item 7 as the check | Verifier reads 5.4 against the files. `grep -n "Command Line Tools" apps/README.md apps/RELEASE.md apps/APPLE-SETUP.md apps/DESIGN.md` finds the new text in each; `grep -n "item 7" apps/README.md apps/DESIGN.md` finds the new sentences. |
| `make check` and CI pass | Section 7. |

### 6.2 Criteria added by this plan

| Criterion | Proof |
|---|---|
| A source without the group copies as is | `StripTests.test_strip_without_group_is_identity`. |
| The copy is never written into the repository | `CliTests.test_cli_strip_usage` (in-repo `--out` → 2, not created). |
| `make apple-project` is not gated on the toolchain | `test_toolchain_check_runs_first` (the guard tests `GENERATE_ONLY`). |

### 6.3 Fakes and fixtures

- `test_apple_config.py`: the existing `mac_source()`, `MAC_KEYS`,
  `MAC_BUNDLE`, `put_plist`; `CliTests.run_cli`. No new fake.
- `test_check_apple.py` (new): a helper that makes a temporary `bin`
  directory and writes executable `#!/bin/sh` fakes:
  `xcode-select` (prints a given path, exit 0) and `xcodebuild` (prints given
  text, exits with a given code, and appends a line to a marker file passed
  in its body so a test can tell it ran). Run
  `[shutil.which("bash"), str(HERE / "check-xcode.sh")]` with
  `env={"PATH": str(bin_dir)}` plus `DEVELOPER_DIR` when a test sets it, via
  `subprocess.run(..., capture_output=True, text=True)`. Skip the class
  (`unittest.skipUnless`) if `bash` or `/bin/sh` is missing. No network, no
  sleeps. `CheckAppleScriptTests` reads `HERE / "check-apple.sh"` as text and
  joins backslash-continued lines before matching.

## 7. Verification

### 7.1 Sandbox

```
make check
python3 -I -m unittest discover -s apps/ci -p 'test_apple_config.py' -v
python3 -I -m unittest discover -s apps/ci -p 'test_check_apple.py' -v
python3 -I apps/ci/apple_config.py --check
d=$(mktemp -d) && python3 -I apps/ci/apple_config.py --strip-keychain-group apps/macOS/Support/EarshotMac.entitlements --out "$d/c.entitlements" && cat "$d/c.entitlements" && rm -rf "$d"   # five <true/> keys, no keychain-access-groups
python3 -I apps/ci/apple_config.py --strip-keychain-group apps/macOS/Support/EarshotMac.entitlements --out apps/x.entitlements; echo $?   # 2, and apps/x.entitlements does not exist
env -i PATH=/nonexistent "$(command -v bash)" apps/ci/check-xcode.sh; echo $?   # 1, message B with both fix lines
bash -n apps/ci/check-apple.sh apps/ci/check-xcode.sh
git diff --stat origin/apps -- .github apps/ci/ci.yml apps/project.yml apps/macOS apps/iOS apps/Shared apps/EarshotCore Makefile bin python tests etc install.sh   # empty
git status --porcelain     # only the files of section 3 (and apps/PLAN.md)
```

Read: `check-apple.sh` against 4.2 (one new guarded call at the top; the copy
in `TMP`; the build's extra setting; `--source` is the copy; no other line
changed except comments and two `echo` texts). `check-xcode.sh` against 4.3
(builtins only besides the two tools).

### 7.2 CI

- `lint` (ubuntu): `shellcheck -S warning` over `check-xcode.sh` and the
  changed `check-apple.sh`; both new test classes.
- `apps (macOS, Xcode)` on `macos-26` with Xcode 26.6: `check-xcode.sh`
  passes (Xcode is selected); the Release Mac app is signed ad hoc from the
  copy; `codesign --verify --strict` passes; the signed entitlements equal
  the copy (five booleans, no group, no application identifier); the build
  writes no tracked file; ends with `check-apple: OK`. Not proved: Xcode 27.

### 7.3 Operator (UNVERIFIED until then)

On the Mac with Xcode 27.2, in the repo, on this step's commit:

1. `xcode-select -p` prints the Xcode path. Run `make check-apple`. → ends
   with `check-apple: OK`; the log shows "building EarshotMac (Release,
   ad-hoc signed, without the Keychain group)" and no "requires a
   provisioning profile". If a later check fails, report its lines.
2. `git status --porcelain` and `git diff --stat apps/macOS`. → print
   nothing.
3. `sudo xcode-select -s /Library/Developer/CommandLineTools`, then `make
   check-apple`. → within a second, exit status 2 from `make` (the script
   exits 1), one message naming the Command Line Tools with the
   `sudo xcode-select -s …` and `DEVELOPER_DIR=… make check-apple` lines; no
   `swift --version` output and no `TestingMacros` errors.
4. Still with the Command Line Tools selected:
   `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple`.
   → runs past the check (stop it with Ctrl-C once `swift test` starts, or
   let it finish with `check-apple: OK`).
5. `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.

These need no new `LIVE-CHECKLIST.md` item: item 1 of the Mac section
("`make check-apple` → ends with `check-apple: OK`") covers step 1 at the
sitting.

## 8. Deviations

- **`DESIGN.md` section 6, not section 7, gets the check-build text.** The
  brief says "section 7 if it describes the check build"; the check build is
  described in section 6. Section 7's "Two toolchains" bullet still gets a
  one-line change because it names only Xcode 26.
- **`APPLE-SETUP.md` gains a step though it never mentions `make
  check-apple`.** Section 2 is where Xcode is installed, and selecting it is
  the fix the new message gives.
- **`apps/README.md` "Requirements" says "Xcode 26 or later"**, since the
  operator builds with 27.
- **A new script `apps/ci/check-xcode.sh` and test file
  `apps/ci/test_check_apple.py`**, not named in the brief. The brief allows
  a bash or Python test; a separate builtins-only script is what a Python
  test can run on Linux with fakes.
- **`--out` inside the repository is refused** (exit 2). The brief requires
  the file to be outside the repository; this makes it a checked rule, not
  only a property of `mktemp`.
- **Message B echoes the first line of `xcodebuild -version`'s output** next
  to the fix, so a licence prompt or similar is recognisable. The fix lines
  are the ones the brief gives.
- No `DESIGN.md` edit is made by the planner; the implementer applies 5.4.

## 9. Out of scope

- Signing the Mac check build with a team, or any CI secret.
- Changing the real entitlements, `compare_signed`, or the `make check` rule
  for the group.
- A `swift` from another toolchain (for example a swift.org toolchain earlier
  on `PATH`) while Xcode is selected; the check covers the developer
  directory only, as briefed.
- Moving CI to Xcode 27 (`apps/ci/ci.yml` names `macos-26`); that is a host
  action for when runners change.
- `LIVE-CHECKLIST.md` (item 7 already checks the signed group; item 1 already
  runs `make check-apple`).
- Step 25 and the command-line tool.
- Flipping step 24b's status in `apps/PLAN.md` (the loop does it).
