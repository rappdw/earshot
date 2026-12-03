# Step 24g: Fake mktemp on macOS 27

No section 2 decision changes and no operator question is open. **No
workflow, `apps/ci/ci.yml`, `Makefile` or `DESIGN.md` change; no host
action.** Nothing under `bin/`, `python/`, `tests/`, `etc/` or `install.sh`
changes. No script under `apps/ci/` changes; only a test file and the live
checklist.

## 1. Outcome

The fake `mktemp` in `apps/ci/test_parse_swift.py` places a bare call (no
template) in the test's "elsewhere" folder by handing the real `mktemp` an
explicit template under that folder, instead of setting `TMPDIR`. The test
`test_fake_ignores_tmpdir_without_a_template` passes on macOS 27 and Linux.
A new test runs the fake on top of an emulated macOS 27 `mktemp` (one that
ignores `TMPDIR` for a bare call), so Linux CI now proves the fake does not
depend on `TMPDIR`; that test fails against the step 24c fake. The live
checklist gains a short 24g section asking the operator to re-run
`make check` on macOS 27.

## 2. Findings

- **Only one fake.** `grep -n "mktemp\|TMPDIR" apps/ci/*.py` shows the
  `TMPDIR=@ELSEWHERE@ exec @REAL@ "$@"` trick only in
  `apps/ci/test_parse_swift.py` (`FAKE_MKTEMP`, line ~73).
  `test_tmp_templates.py` only scans text and `test_check_apple.py` only
  asserts one line of `check-apple.sh`; neither runs a fake `mktemp`. No
  other file needs to change.
- **The scripts are fine.** `parse_swift.sh`, `check-core.sh` and
  `check-apple.sh` all pass `"${TMPDIR:-/tmp}/<name>.XXXXXX"` (step 24c).
- **Reproduced the failure on Linux and checked the fix** (GNU coreutils
  `mktemp` 9.7, `/bin/sh` scripts in the scratchpad). I wrote a stub
  "system mktemp" that behaves like macOS 27: with any non-dash argument it
  runs the real `mktemp "$@"`; with none it runs the real
  `mktemp "$@" <sys>/tmp.XXXXXXXXXX`, ignoring `TMPDIR`. Over that stub,
  with `TMPDIR=<caller>`:
  - the step 24c fake (`TMPDIR=<else> exec STUB "$@"`) put `-d` in
    `<sys>/tmp.…` — the operator's failure, reproduced;
  - the new fake (`exec STUB "$@" <else>/tmp.XXXXXXXXXX`) put `-d` and a
    bare file call in `<else>/tmp.…`, and `-d <caller>/probe.XXXXXX` in
    `<caller>/probe.…`;
  - the new fake directly over GNU `mktemp` also put `-d` in `<else>`.
  The "bare …" log line was written for each bare call.
- **Template forms.** Options first, template last (`mktemp -d TEMPLATE`)
  is accepted by both GNU and BSD `mktemp` (step 24c relies on the same).
  An absolute template without `-t`/`-p` ignores `TMPDIR` on GNU; on macOS
  27 an explicit template is honoured (the 24c fix, confirmed on the
  operator's Mac). Ten `X`s is fine on both.
- **Dead end:** setting `TMPDIR` (or `unset`/`env -i`) in the fake in any
  form; macOS 27's bare `mktemp` ignores it. Do not use `-t` either: BSD and
  GNU give `-t` different meanings.
- Not checkable here: the run on macOS 27 itself. Planned from the
  operator's pasted output and the emulation above.

## 3. Files

- `apps/ci/test_parse_swift.py` — change `FAKE_MKTEMP`'s last line, move the
  fake's construction into a small helper so it can wrap a different "real"
  `mktemp`, and add one test (below). The existing tests and their
  assertions stay as they are.
- `apps/LIVE-CHECKLIST.md` — add a `## Step 24g: Fake mktemp on macOS 27`
  section after the step 24f section (or after 24c's if 24f has none; keep
  step order).

## 4. Interfaces

New `FAKE_MKTEMP` (placeholders substituted with `shlex.quote`d values, as
today):

```sh
#!/bin/sh
# Emulates macOS 27: a mktemp with no template ignores TMPDIR.
# A bare call goes to @ELSEWHERE@ through an explicit template, so this
# fake does not itself rely on TMPDIR.
for a in "$@"; do
  case "$a" in
    -*) ;;
    *) exec @REAL@ "$@" ;;
  esac
done
echo "bare $*" >> @LOG@
exec @REAL@ "$@" @ELSEWHERE@/tmp.XXXXXXXXXX
```

`@ELSEWHERE@/tmp.XXXXXXXXXX` must be quoted as one word: substitute
`shlex.quote(str(self.elsewhere) + "/tmp.XXXXXXXXXX")` for a placeholder
such as `@BARE_TEMPLATE@`, rather than quoting the folder and appending
`/tmp.XXXXXXXXXX` outside the quotes (both work for these paths, but the
single-quoted word is the unambiguous form).

Helper (module level or a method of the test class, implementer's choice):

```python
def write_fake_mktemp(path: Path, real: str, log: Path, elsewhere: Path) -> None
```

writes the fake to `path` with mode 0o755. `setUp` calls it with
`real=REAL_MKTEMP`, as today.

Emulated macOS 27 `mktemp` for the new test (a constant in the test file,
e.g. `MACOS27_MKTEMP`), written into a folder of the test's base that is
**not** on `PATH`:

```sh
#!/bin/sh
# Stands in for macOS 27's mktemp: a bare call ignores TMPDIR.
for a in "$@"; do
  case "$a" in
    -*) ;;
    *) exec @REAL@ "$@" ;;
  esac
done
exec @REAL@ "$@" @SYSTEM_TEMPLATE@
```

with `@SYSTEM_TEMPLATE@` = `shlex.quote(str(system) + "/tmp.XXXXXXXXXX")`,
where `system` is a third `tempfile.mkdtemp` folder (cleaned up), distinct
from `elsewhere` and `caller_tmp`.

## 5. Behaviour and edge cases

- Keep the flag handling: every argument is passed through (`-d`, `-u`, …)
  before the appended template. A call with any non-dash argument
  (`mktemp -d /x/y.XXXXXX`, `mktemp -t name`) still goes straight to the
  real `mktemp` unlogged, exactly as today.
- Keep logging a bare call to `@LOG@` before running; `test_mktemp_is_given_a_template`
  depends on the log file not existing.
- The fake must not set or read `TMPDIR` at all. The new test enforces this
  behaviourally; do not add a text check on the fake for the word `TMPDIR`
  (its comment mentions it).
- Do not loosen `test_fake_ignores_tmpdir_without_a_template`; it stays as
  is and now passes on macOS 27 because the fake no longer relies on
  `TMPDIR`.
- `ParseSwiftWithMacOS27MktempTests` subclasses `ParseSwiftTmpdirTests`, so
  the two inherited tests also run with the fake on `PATH`; leave that
  structure alone.
- No sleeps, no network; `timeout=` on each `subprocess.run` as the file
  already does.

## 6. Tests

All in `apps/ci/test_parse_swift.py`, class
`ParseSwiftWithMacOS27MktempTests`.

| Acceptance criterion | Proof |
|---|---|
| Fake passes an explicit template under "elsewhere" for a bare call, keeps `-d` and flags, still logs | `FAKE_MKTEMP` text (section 4); `test_fake_ignores_tmpdir_without_a_template` (bare `-d` lands in elsewhere and is a folder in use, log exists); new test below |
| Test still proves bare → elsewhere, templated → where its template says | `test_fake_ignores_tmpdir_without_a_template`, unchanged |
| Fake does not depend on `TMPDIR` for the bare case | new `test_fake_places_bare_call_without_tmpdir` |
| No change to scripts under `apps/ci/` | `git diff --stat` (Verification) |
| `make check` and CI pass | Verification; LIVE-CHECKLIST for macOS 27 |

New test `test_fake_places_bare_call_without_tmpdir`:

1. Make `system` (third temp folder) and write the emulated macOS 27
   `mktemp` into `self.base / "macos27" / "mktemp"` (0o755).
2. Write a second fake (`self.base / "fake-over-macos27" / "mktemp"`) with
   `write_fake_mktemp(..., real=<that stub>, log=self.bare_log, elsewhere=self.elsewhere)`.
3. With `TMPDIR=str(self.caller_tmp)`, run that fake with `-d`; register
   cleanup of the printed path; assert return code 0, the path starts with
   `str(self.elsewhere) + os.sep`, it is a directory, and `system` and
   `caller_tmp` are empty.
4. Run it with no arguments (bare file); same assertions, and it is a file.
5. Assert `self.bare_log` exists.

Own criterion: this test must fail with the step 24c fake. The implementer
checks this once by temporarily restoring the old last line
(`TMPDIR=@ELSEWHERE@ exec @REAL@ "$@"`) and seeing step 3 fail with a path
under `system`, then reverting. (I reproduced exactly that in the probe.)

No new fakes outside this file.

## 7. Verification

In the sandbox, from the repo root:

```sh
python3 -I -m unittest discover -s apps/ci -p 'test_*.py' -v 2>&1 | tail -30
python3 -I -m unittest apps.ci.test_parse_swift -v   # or: cd apps/ci && python3 -I -m unittest test_parse_swift -v
make check
git diff --stat main -- apps/ci bin python tests etc install.sh Makefile .github
```

Expect all tests OK including `test_fake_places_bare_call_without_tmpdir`;
the diff touches only `apps/ci/test_parse_swift.py` among those paths. Also
confirm the old-fake regression check from section 6 by reading the test
(or repeating it).

CI: the Ubuntu `lint` job runs these tests (via `make check`'s unittest
discover); the macOS job is unaffected. No host action.

Operator (LIVE-CHECKLIST section to add, macOS 27, after 24g is merged):

- [ ] In the repo, run `make check`. → It exits 0; the unittest summary
      ends with `OK`, with no `test_fake_ignores_tmpdir_without_a_template`
      failure.

## 8. Deviations

None. The brief's "e.g. appending `@ELSEWHERE@/tmp.XXXXXXXXXX`" is followed
exactly; the TMPDIR-independence check uses an emulated macOS 27 `mktemp`
rather than only a different `TMPDIR`, because on Linux a different
`TMPDIR` alone cannot tell the old fake from the new one (the old fake
overrides `TMPDIR` and GNU honours it).

## 9. Out of scope

Any change to `parse_swift.sh`, `check-core.sh`, `check-apple.sh`, the
`Makefile` or CI; other macOS 27 differences not reported by the operator.
