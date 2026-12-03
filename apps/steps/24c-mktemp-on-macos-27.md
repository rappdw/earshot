# Step 24c: Temporary folders on macOS 27

No section 2 decision changes and no operator question is open. **No
workflow, `apps/ci/ci.yml`, `Makefile` or `DESIGN.md` change; no host
action.** Nothing under `bin/`, `python/`, `tests/`, `etc/` or `install.sh`
changes.

The shapes that matter most:

- **Four `mktemp` calls change, and only those.** Each gets an explicit
  template under `"${TMPDIR:-/tmp}"`, with `XXXXXX` last:

  | File | Line now | Line after |
  |---|---|---|
  | `apps/ci/parse_swift.sh` | `work=$(mktemp -d)` | `work=$(mktemp -d "${TMPDIR:-/tmp}/parse-swift.XXXXXX")` |
  | `apps/ci/check-core.sh` | `SCALE_LOG="$(mktemp)"` | `SCALE_LOG="$(mktemp "${TMPDIR:-/tmp}/check-core-scale.XXXXXX")"` |
  | `apps/ci/check-apple.sh` (line 37) | `SCALE_LOG="$(mktemp)"` | `SCALE_LOG="$(mktemp "${TMPDIR:-/tmp}/check-apple-scale.XXXXXX")"` |
  | `apps/ci/check-apple.sh` (line 71) | `TMP="$(mktemp -d)"` | `TMP="$(mktemp -d "${TMPDIR:-/tmp}/check-apple.XXXXXX")"` |

  The traps and `cleanup` are not touched.
- **A new `apps/ci/test_tmp_templates.py`** reads every script under
  `apps/ci/` (not the tests) and the `Makefile`, and fails on any `mktemp`
  call that does not have exactly that form. It also checks itself against
  the four old lines, `work=$(mktemp -d)` among them.
- **A new test class in `apps/ci/test_parse_swift.py`** runs
  `parse_swift.sh` on Linux with a fake `mktemp` that behaves like macOS 27:
  with no template it ignores `TMPDIR`. The two existing tests run again
  under this fake and must still pass. Run against the old script in this
  sandbox, the fake reproduces the operator's failure exactly (section 2.2).

## 1. Outcome

When this step is done:

- Every `mktemp` call in `apps/ci/` and the `Makefile` passes a template
  under `${TMPDIR:-/tmp}`. Each file and folder lands in the caller's
  `TMPDIR` on Linux (GNU), on macOS 26 and on macOS 27 (BSD). Each is still
  removed on exit by the trap it has now.
- On the operator's macOS 27.2 Mac, `make check` gets past
  `test_parse_swift.ParseSwiftTmpdirTests.test_swiftc_gets_a_private_tmpdir`.
  No other macOS 27 problem is known to this plan (section 2.5).
- A test fails if anyone adds a `mktemp` without a template to `apps/ci/` or
  the `Makefile`. A second test runs `parse_swift.sh` with a fake of
  macOS 27's `mktemp`, so the original failure shows up in the sandbox and in
  CI's Ubuntu `lint` job, without a macOS 27 machine.
- `apps/LIVE-CHECKLIST.md` gains a short "Step 24c" section:
  `make check` passes on macOS 27.

## 2. Findings

### 2.1 The code as it is (read)

- `grep -rn mktemp` over the repo (excluding `.git`, `DerivedData`) finds
  exactly four calls in scope, listed in the table above, plus:
  - `apps/ci/test_check_apple.py:138`:
    `self.assertIn('TMP="$(mktemp -d)"', self.text)`. This is the assertion
    the brief says to update.
  - `tests/test_bash.sh:8`: `WORK="$(mktemp -d)"`. This is out of scope
    (`tests/` is the command-line tool's, and the brief does not name it).
    It is harmless on macOS 27: nothing checks where `WORK` lives, and its
    trap removes it wherever it is.
  - Prose in `apps/PLAN.md` and older plans in `apps/steps/`. These are
    history and stay unchanged.
- The `Makefile` has no `mktemp` call. `apps/ci/ci.yml` has none.
  `.github/workflows/release.yml` has none (and is read-only anyway).
  `apps/ci/check-xcode.sh` makes no temporaries. Of the Python scripts,
  only `apps/ci/request_key_cases.py` makes one, with
  `tempfile.TemporaryDirectory()`.
- Python's `tempfile` reads `TMPDIR` itself. `tempfile._candidate_tempdir_list`
  puts `os.getenv('TMPDIR')` first; I printed its source in Python 3.13.5.
  It does not call `mktemp(1)`, so the macOS 27 change does not affect it.
  That covers `request_key_cases.py` and the tests' own
  `tempfile.mkdtemp` calls.
- `parse_swift.sh` calls `mktemp` once, before it sets
  `export TMPDIR="$work/tmp"`. With a bare `mktemp -d`, `$work` lands
  wherever `mktemp` chooses. On macOS 27 that is the per-user
  `/var/folders/.../T/`, so the folder handed to swiftc is outside the
  caller's `TMPDIR`. That is the operator's finding.
- `test_parse_swift.py` asserts two things: every `TMPDIR` the fake swiftc
  sees starts with `caller_tmp + os.sep` and differs from `caller_tmp`; and
  `caller_tmp` is empty afterwards. Neither assertion changes.
- **A correction to the brief's finding.** The brief says "CI passes because
  its runner is macOS 26". In fact `make lint`, and with it
  `test_parse_swift.py`, runs only in the `lint` job on `ubuntu-latest`
  (`apps/ci/ci.yml`). The `macos-26` jobs run `tests/` and
  `check-apple.sh`. So CI never ran the failing test on macOS at all. This
  does not change the plan. It is why the macOS 27 emulation in section 4.3
  matters: it is the only automated check of this behaviour.

### 2.2 Probes (sandbox: GNU coreutils mktemp 9.7, bash 5.2.37, Python 3.13.5)

- `mktemp -d "${TMPDIR:-/tmp}/parse-swift.XXXXXX"`:
  - With `TMPDIR` set: the folder is created inside `TMPDIR`.
  - With `TMPDIR` unset and `set -u`: it goes in `/tmp`, with no unbound
    variable error.
  - With `TMPDIR=` (empty): it goes in `/tmp`.
  - With a trailing slash, as macOS's default `TMPDIR=/var/folders/.../T/`
    has: the path is `.../caller.X//parse-swift.Y`. The doubled slash is
    harmless, and `startswith(caller + "/")` still holds.
  - With `TMPDIR` pointing at a missing folder: `mktemp` fails, and
    `set -e` stops the script (exit 1). That is the same outcome as a bare
    `mktemp` today.
- A template with only 2 X's is refused by GNU ("too few X's"). Use six.
- `mktemp "${TMPDIR:-/tmp}/check-core-scale.XXXXXX"` (a file, no `-d`)
  creates a mode-0600 file inside `TMPDIR`.
- **A fake of macOS 27, run against the current script.** I cloned the repo
  into the scratchpad. I put a `sh` fake `mktemp` first on the `PATH`. When
  any argument does not start with `-`, the fake runs the real `mktemp`.
  Otherwise it runs the real one with `TMPDIR` set to a different folder.
  Then I ran the existing `ParseSwiftTmpdirTests` through a subclass.
  `test_swiftc_gets_a_private_tmpdir` failed with
  `AssertionError: False is not true : /tmp/parse-swift-elsewhere-…/tmp.Gif0vrNunw/tmp`.
  That is the operator's failure, reproduced on Linux.
  `test_temporaries_are_removed` passed, because the trap still removes the
  stray folder. So the new class needs its own check that no bare call
  happened (section 4.3).
- **The same fake, run against a fixed copy.** I changed the `work=` line to
  the form in the table. All three tests passed.
- **The static checker.** I prototyped the regex in section 4.2 over the
  real tree:
  - It reports exactly the four current calls (`check-apple.sh:37`,
    `check-apple.sh:71`, `check-core.sh:16`, `parse_swift.sh:22`).
  - It reports none after the four replacements in the table.
  - It flags `work=$(mktemp -d)`, `SCALE_LOG="$(mktemp)"`,
    `TMP="$(mktemp -d)"`, `mktemp -t foo`, `mktemp -d /tmp/a.XXXXXX`,
    `mktemp "$TMPDIR/a.XXXXXX"`, `mktemp -d "${TMPDIR:-/tmp}/a.XX"` and
    `mktemp -u "${TMPDIR:-/tmp}/a.XXXXXX"`.
  - It passes the three new forms and the comment line
    `# a bare mktemp -d`.
- `bash -n` passes on all three edited scripts in the clone.
- `python3 -I -m unittest discover -s apps/ci -p 'test_*.py'` passes today
  (173 tests).
- `shellcheck` is not installed in this sandbox; CI's `lint` job runs it. A
  quoted `"${TMPDIR:-/tmp}/…"` inside `$( )` is the textbook-safe form, and
  `${VAR:-default}` is fine under `set -u`.

### 2.3 BSD `mktemp` (planned from the operator's report and CI, not run here)

- macOS's `mktemp` accepts `mktemp [-d] template` with trailing X's. This
  form already runs in CI: `check-apple.sh`'s `swift test` runs on `macos-26`
  with `SCALE_LOG`, and step 24b's verification used it. The plan relies on
  `macos-26` CI to prove BSD accepts both the file and the `-d` forms.
- On macOS 27.2, the operator observed that `TMPDIR=/tmp/x mktemp -d` prints
  `/var/folders/.../T/tmp.…`, so the bare form ignores `TMPDIR`. With an
  explicit template the path is the template's, by definition. I could not
  fetch or run a macOS 27 `mktemp` from here. The operator's checklist item
  (section 7.3) is the check.
- **Avoid `-t`.** `mktemp -t prefix` means different things on GNU
  (deprecated: template relative to `TMPDIR`) and BSD (a prefix inside
  `_CS_DARWIN_USER_TEMP_DIR` or `TMPDIR`, depending on the release). Its
  BSD meaning is exactly what macOS 27 may have changed. The checker
  refuses it.

### 2.4 Dead ends

- **Do not normalise a trailing slash in `TMPDIR`** (for example with
  `${TMPDIR%/}`). It needs a second variable or a nested expansion. It also
  breaks the one fixed form the checker looks for. And a doubled slash is
  harmless on both systems.
- **Do not make `parse_swift.sh` export `TMPDIR` before `mktemp`, or use
  `mktemp -p`.** `-p` is GNU only on older macOS, and the brief asks for the
  template form.
- **Do not use `test_temporaries_are_removed` alone to catch the bug.** The
  old script passes it under the macOS 27 fake (section 2.2).
- **Do not scan `apps/ci/test_*.py`.** These files hold the bad forms
  deliberately, as test data and as the updated `test_check_apple.py`
  assertion.

### 2.5 Not checkable here

- That `make check` passes end to end on macOS 27.2. `lint` stopped at the
  first failure, so `check-cli` and `check-core` have not been seen to run
  on macOS 27. I found no other `TMPDIR` dependence in them (section 2.1).
  If something else fails there, the operator reports it as a new finding.
  It is not part of this step.
- `make check-apple` on macOS 27 with the new templates. It is expected to
  pass, because both calls are the plain template form.

## 3. Files

| File | Change |
|---|---|
| `apps/ci/parse_swift.sh` | The `work=` line, as in the table. Add one sentence to the header comment: the folder is made from an explicit template under the caller's `TMPDIR`, because on macOS 27 a bare `mktemp` ignores `TMPDIR`. |
| `apps/ci/check-core.sh` | The `SCALE_LOG=` line, as in the table. |
| `apps/ci/check-apple.sh` | The `SCALE_LOG=` line (37) and the `TMP=` line (71), as in the table. No other change. |
| `apps/ci/test_check_apple.py` | In `test_check_copy_is_in_tmp`, the `assertIn` on the `TMP=` line becomes the new form (section 4.4). Nothing else changes. |
| `apps/ci/test_parse_swift.py` | Add the class `ParseSwiftWithMacOS27MktempTests` (section 4.3). Existing code and assertions stay unchanged. |
| `apps/ci/test_tmp_templates.py` (new) | `MktempTemplateTests` (section 4.2). `make lint` picks it up through its existing `discover -p 'test_*.py'`. |
| `apps/LIVE-CHECKLIST.md` | A new section "Step 24c: Temporary folders on macOS 27" at the end (section 4.5). |

No other doc describes how these scripts make temporary files. README,
DESIGN and RELEASE say "temporary copy" but never say how it is made. So no
other doc changes. `apps/PLAN.md` stays as it is; the step loop sets the
status row.

## 4. Interfaces

### 4.1 The one allowed form

```
mktemp "${TMPDIR:-/tmp}/<name>.XXXXXX"
mktemp -d "${TMPDIR:-/tmp}/<name>.XXXXXX"
```

- `<name>` is the script's own name: `parse-swift`, `check-core-scale`,
  `check-apple-scale` or `check-apple`.
- There is exactly one space between the parts, the template is in double
  quotes, and there are exactly six X's at the end.
- The only option allowed is `-d`.

### 4.2 `apps/ci/test_tmp_templates.py`

Standard library only (`re`, `unittest`, `pathlib`). Module-level:

```python
HERE = Path(__file__).resolve().parent          # apps/ci
ROOT = HERE.parent.parent
CALL = re.compile(r"\bmktemp\b")
GOOD = re.compile(
    r'\bmktemp(?: -d)? "\$\{TMPDIR:-/tmp\}/[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\.XXXXXX"')

def scanned_files() -> list[Path]:
    """Every *.sh, *.py and *.yml directly in apps/ci except test_*.py,
    sorted, then ROOT / "Makefile"."""

def bare_calls(text: str) -> list[tuple[int, str]]:
    """(1-based line number, stripped line) for each line that is not a
    comment (lstrip() starts with "#") and on which the count of CALL
    matches differs from the count of GOOD matches."""
```

Class `MktempTemplateTests(unittest.TestCase)`:

- `test_scanned_files_include_the_scripts`: the names of `scanned_files()`
  include `parse_swift.sh`, `check-core.sh`, `check-apple.sh`, `ci.yml` and
  `Makefile`, and each exists. This stops a broken glob from passing an
  empty set.
- `test_every_mktemp_has_a_template`: for every scanned file,
  `bare_calls(text) == []`. On failure the message lists
  `file:line: text` for each hit.
- `test_scripts_still_use_mktemp`: the `CALL` counts are
  `parse_swift.sh` 1, `check-core.sh` 1, `check-apple.sh` 2. If someone
  deletes a call, the test above cannot pass by having nothing to check.
  If a later step adds a call, it updates this count.
- `test_old_forms_are_caught`: `bare_calls` reports one hit for each of
  these literal lines:
  - `work=$(mktemp -d)` (the old `parse_swift.sh` line, verbatim, as the
    brief requires)
  - `SCALE_LOG="$(mktemp)"`
  - `TMP="$(mktemp -d)"`
  - `x=$(mktemp -t earshot)`
  - `x=$(mktemp -d /tmp/x.XXXXXX)`
  - `x=$(mktemp "$TMPDIR/x.XXXXXX")`
  - `x=$(mktemp -u "${TMPDIR:-/tmp}/x.XXXXXX")`
  - `x=$(mktemp -d "${TMPDIR:-/tmp}/x.XX")`
- `test_new_forms_pass`: `bare_calls` reports nothing for the four new lines
  from the table, verbatim, or for `# a bare mktemp -d is wrong`.

### 4.3 `ParseSwiftWithMacOS27MktempTests` in `test_parse_swift.py`

A subclass of `ParseSwiftTmpdirTests`, so both existing tests run again
under the fake. Add `import shlex` to the imports.

```python
REAL_MKTEMP = shutil.which("mktemp")

FAKE_MKTEMP = """#!/bin/sh
# Emulates macOS 27: a mktemp with no template ignores TMPDIR.
for a in "$@"; do
  case "$a" in
    -*) ;;
    *) exec {real} "$@" ;;
  esac
done
echo "bare $*" >> {log}
TMPDIR={elsewhere} exec {real} "$@"
"""
```

- Fill the placeholders with `str.format` and `shlex.quote(...)` of the
  real path, the bare-call log path and the `elsewhere` path. Use
  `.format` or `.replace`, not an f-string: the `$` and `{}` in the shell
  text must stay literal. If you use `.format`, the shell text must contain
  no other braces.
- Decorate the class with `@unittest.skipUnless(REAL_MKTEMP, "needs mktemp")`.

`setUp`:

1. Call `super().setUp()`.
2. Make `self.elsewhere` with `tempfile.mkdtemp(prefix="parse-swift-elsewhere-")`
   and register `shutil.rmtree(..., True)` with `addCleanup`.
3. Set `self.bare_log = self.base / "bare-mktemp.txt"`.
4. Write `self.bin / "mktemp"` from the template and make it executable
   (mode `0o755`).

`run_script` is not overridden. The base one already puts `self.bin` first
on the `PATH`.

Tests:

- The inherited `test_swiftc_gets_a_private_tmpdir` and
  `test_temporaries_are_removed`, unchanged, under the fake.
- `test_mktemp_is_given_a_template`: `run_script()` returns 0, and
  `self.bare_log` does not exist. On failure, show its contents.
- `test_elsewhere_is_untouched`: after `run_script()`, `self.elsewhere` is
  empty.
- `test_fake_ignores_tmpdir_without_a_template`: this checks the fake
  itself. Run `subprocess.run([str(self.bin / "mktemp"), "-d"],
  env={..., "TMPDIR": str(self.caller_tmp)})`. The printed path starts with
  `str(self.elsewhere) + os.sep`, and `self.bare_log` now exists. Then run
  it with `"-d", f"{self.caller_tmp}/probe.XXXXXX"`. That path starts with
  `str(self.caller_tmp) + os.sep`. Remove both folders it made.

### 4.4 `test_check_apple.py`

In `test_check_copy_is_in_tmp`, line 138 becomes:

```python
self.assertIn('TMP="$(mktemp -d "${TMPDIR:-/tmp}/check-apple.XXXXXX")"', self.text)
```

The other two assertions in that test stay unchanged.

### 4.5 `apps/LIVE-CHECKLIST.md`

Append after the Step 24b section:

```
## Step 24c: Temporary folders on macOS 27

Run on your Mac (macOS 27) after step 24c is merged.

- [ ] `TMPDIR=/tmp/x mktemp -d` (no template). → It prints a path under
      `/var/folders/`, not `/tmp/x`: this macOS still ignores `TMPDIR` for a
      bare `mktemp`, so the next item tests the fix. (Remove the folder it
      printed with `rmdir`.)
- [ ] In the repo, run `make check`. → It exits 0; the `lint` part prints
      `swift syntax OK (N files)` and the unittest summary ends with `OK`, with
      no `test_swiftc_gets_a_private_tmpdir` failure.
- [ ] Run `ls -d "$TMPDIR"parse-swift.* "$TMPDIR"check-core-scale.* 2>/dev/null`.
      → It prints nothing (each run's temporaries were removed).
- [ ] Run `make check-apple`. → It ends with `check-apple: OK`.
```

On macOS, `$TMPDIR` ends with `/`, so the `ls` line has no slash after it.
Keep the item wording close to this. The verifier checks that the section
exists and holds these four checks.

## 5. Behaviour and edge cases

- **`${TMPDIR:-/tmp}`, not `$TMPDIR`.** The `:-` form covers both unset and
  empty, and is safe under `set -u`. All three scripts use
  `set -euo pipefail`.
- **The order in `parse_swift.sh` stays as it is.** `mktemp` runs with the
  caller's `TMPDIR`, and only then is `TMPDIR` exported as `$work/tmp`. Do
  not move the `export` above `mktemp`.
- **`check-apple.sh` cleanup is unchanged.**
  - Line 38's `trap 'rm -f "${SCALE_LOG}"' EXIT` and `cleanup()`
    (`rm -f "${SCALE_LOG:-}"`; `rm -rf "${TMP}"`) need no edit.
  - `TMP=""` stays initialised before `trap cleanup EXIT`.
  - The `TMP=` line stays a single physical line beginning `TMP="$(mktemp`,
    because `test_check_apple.py` matches it textually.
- **The checker rules.**
  - It ignores whole-line comments only. A trailing comment that mentions
    `mktemp` on a code line counts as a call, so do not write one.
  - It scans `*.sh`, `*.py` and `*.yml` directly in `apps/ci/` (not
    `__pycache__`, not `test_*.py`) plus the root `Makefile`.
  - Embedded shell in `ci.yml` `run:` blocks is covered.
- **Template names do not collide.** `check-apple.` and `check-apple-scale.`
  are distinct prefixes.
- **The fake `mktemp` is POSIX `sh`.** It must not use bash features, so it
  runs under `/bin/sh` on both Linux and macOS. The test is skipped only if
  there is no `mktemp` on the `PATH`; Linux CI and macOS both have one.

## 6. Tests

### 6.1 Brief criteria

| Criterion | Proof |
|---|---|
| Every `mktemp` call in `apps/ci/` and the `Makefile` passes an explicit template under `${TMPDIR:-/tmp}` | `MktempTemplateTests.test_every_mktemp_has_a_template`, `test_scanned_files_include_the_scripts` and `test_scripts_still_use_mktemp`. The reader checks the table of four lines. |
| Files and folders are still removed on exit | `ParseSwiftTmpdirTests.test_temporaries_are_removed` (unchanged) and its rerun in `ParseSwiftWithMacOS27MktempTests`. `test_check_apple.py`'s `rm -rf "${TMP}"` assertion stays. For `check-core.sh` and `check-apple.sh` scale logs, the trap lines are unchanged (read). Operator item 3 in 4.5. |
| `test_parse_swift.py` keeps its existing assertions unchanged | `git diff apps/ci/test_parse_swift.py` shows only additions: the import, the constants and the new class. |
| A new test fails on a bare `mktemp` or `mktemp -d`, and catches the old `parse_swift.sh` line | `MktempTemplateTests.test_old_forms_are_caught` (the literal `work=$(mktemp -d)`), plus `test_every_mktemp_has_a_template` on the real tree. Before the fix, the latter reports the four lines (section 2.2). |
| `test_check_apple.py`'s `TMP=` assertion is updated, not removed | `CheckAppleScriptTests.test_check_copy_is_in_tmp` with the new string (4.4). |
| On Linux the tests prove the template is honoured | `ParseSwiftWithMacOS27MktempTests`: the inherited `test_swiftc_gets_a_private_tmpdir` under the macOS 27 fake, plus `test_mktemp_is_given_a_template` and `test_elsewhere_is_untouched`. The probe shows the old script fails here. |
| macOS 27 behaviour on the operator's Mac | `LIVE-CHECKLIST.md` "Step 24c" (4.5). |
| `make check` and CI pass | Section 7. |

### 6.2 Criteria added by this plan

- **The fake really emulates macOS 27.** If the fake did not ignore
  `TMPDIR`, the emulation tests would prove nothing.
  `test_fake_ignores_tmpdir_without_a_template` covers this.
- **The checker refuses `-t`, `-u`, an absolute template outside `TMPDIR`,
  `$TMPDIR` without a default, and short X runs.** These are covered by
  `test_old_forms_are_caught`.
- **The scanned set cannot silently shrink.** This is covered by
  `test_scanned_files_include_the_scripts` and
  `test_scripts_still_use_mktemp`.

### 6.3 Fakes

- `FAKE_MKTEMP` is in `test_parse_swift.py`, next to the existing
  `FAKE_SWIFTC`. No sockets, no sleeps.
- The existing `timeout=300` on `subprocess.run` stays.

## 7. Verification

### 7.1 Sandbox

```
make check
python3 -I -m unittest discover -s apps/ci -p 'test_tmp_templates.py' -v
python3 -I -m unittest discover -s apps/ci -p 'test_parse_swift.py' -v      # 2 + 5 tests
python3 -I -m unittest discover -s apps/ci -p 'test_check_apple.py' -v
grep -rn 'mktemp' apps/ci/*.sh apps/ci/ci.yml Makefile                       # exactly the four new lines
bash -n apps/ci/parse_swift.sh apps/ci/check-core.sh apps/ci/check-apple.sh
TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/v.XXXXXX")" bash -c 'bash apps/ci/parse_swift.sh; ls -A "$TMPDIR"; rmdir "$TMPDIR"'   # "swift syntax OK"; ls prints nothing
git diff origin/apps -- apps/ci/test_parse_swift.py | grep '^-[^-]'          # empty: nothing removed
git diff --stat origin/apps -- .github apps/ci/ci.yml Makefile bin python tests etc install.sh apps/EarshotCore apps/Shared apps/iOS apps/macOS   # empty
git status --porcelain     # only the files of section 3 (and apps/PLAN.md, apps/steps/)
```

Regression proof: in a scratch clone, revert the `work=` line in
`parse_swift.sh` to `work=$(mktemp -d)` and run the two new test files.
`test_old_forms_are_caught` keeps passing, because it uses literals.
`test_every_mktemp_has_a_template` fails naming `parse_swift.sh:22`.
`ParseSwiftWithMacOS27MktempTests.test_swiftc_gets_a_private_tmpdir` and
`test_mktemp_is_given_a_template` fail.

### 7.2 CI

- `lint` (`ubuntu-latest`) runs:
  - `shellcheck -S warning` over the three edited scripts.
  - `MktempTemplateTests`.
  - `ParseSwiftWithMacOS27MktempTests`, so the emulation of macOS 27 runs
    in CI.
- `tests (macos-26)` is unaffected: it runs `tests/`.
- `apps (macOS, Xcode)` on `macos-26` runs `check-apple.sh`. That proves
  BSD `mktemp` accepts both new forms there: the file form for `SCALE_LOG`
  and the `-d` form for `TMP`. It ends `check-apple: OK`.
- No CI job runs on macOS 27.

### 7.3 Operator (UNVERIFIED until then)

On the Mac with macOS 27.2, on this step's commit, follow
`LIVE-CHECKLIST.md` "Step 24c":

1. Run `TMPDIR=/tmp/x mktemp -d`. → A `/var/folders/...` path is printed,
   which confirms the OS behaviour the fix targets. Remove the folder
   afterwards.
2. Run `make check`. → It exits 0, with no failure in `test_parse_swift`.
3. Run `ls -d "$TMPDIR"parse-swift.* "$TMPDIR"check-core-scale.*`. → It
   prints nothing.
4. Run `make check-apple`. → It ends with `check-apple: OK`.

If `make check` then fails somewhere else (in `check-cli` or `check-core`,
which had not run on macOS 27 before), report the lines; that is a new
finding, not part of this step.

## 8. Deviations

- **The brief's reason why CI passes is slightly off** (section 2.1).
  `test_parse_swift.py` runs only on Ubuntu in CI, not on macOS 26. This
  changes nothing in the plan, except that the macOS 27 fake becomes the
  only automated guard.
- **The plan adds a Linux test class that emulates macOS 27's `mktemp`**
  (`ParseSwiftWithMacOS27MktempTests`). The brief asks only that "the tests
  prove the template is honoured" on Linux. GNU `mktemp` honours `TMPDIR`
  even for a bare call, so the existing tests could not tell the old line
  from the new one. The fake makes them able to.
- **The checker also scans `apps/ci/*.py` (not the tests) and `ci.yml`.**
  This is broader than "scripts", and costs nothing; none of these files
  has a call today.
- **The checker allows only `-d` as an option.** The brief requires only a
  template. `-t` and `-u` behave differently on GNU and BSD, so they are
  refused.
- **No `DESIGN.md` edit.** The design contracts do not cover this.

## 9. Out of scope

- `tests/test_bash.sh`'s bare `mktemp -d`. It belongs to the command-line
  tool, which step 25 retires, and its location does not matter
  (section 2.1).
- Moving CI to a macOS 27 runner. That would need a host action on
  `.github/workflows/ci.yml`, when runners offer it.
- Any other macOS 27 failure found once `lint` passes on the operator's Mac.
