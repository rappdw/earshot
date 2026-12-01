# Step 06a: Run the library scale tests on their own

No operator decision is needed. `apps/ci/ci.yml` and `.github/` do not change
(no host action). `apps/DESIGN.md` does not change.

## 1. Outcome

`LibraryScaleTests` carries a suite-level trait that skips it, with a stated
reason, when the environment variable `EARSHOT_SKIP_SCALE_TESTS` is exactly
`1`, and serializes its three tests so the two timed ones never overlap each
other. `apps/ci/check-core.sh` and `apps/ci/check-apple.sh` each run the whole
package once with the variable set (scale suite reported as skipped), then a
second `swift test` filtered to `EarshotCoreTests.LibraryScaleTests` with the
variable removed from the environment, so the 5 s scan and 10 s search bounds
are measured with nothing else running. Either run failing fails the script.
A developer's plain `swift test` still runs everything, scale tests included.

## 2. Findings

All checked in this sandbox on 2026-11-30 with Swift 6.0.3
(`swift-6.0.3-RELEASE`, aarch64 Linux), using a throwaway package in the
scratchpad with a suite `ScaleTests` (two tests) and a suite `OtherTests`.

- **`swift test --help` (6.0.3)**: `--filter <filter>` "Run test cases
  matching regular expression, Format: `<test-target>.<test-case>` or
  `<test-target>.<test-case>/<test>`"; `--skip <skip>` "Skip test cases
  matching regular expression". `--parallel` defaults to off but governs XCTest
  only; Swift Testing runs tests in parallel regardless.
- **Trait shape that compiles and works on 6.0.3**:
  `@Suite(.serialized, .disabled(if: <Bool expr>, "<string literal>"))`.
  `.disabled(if:_:)` takes an autoclosure condition and an optional `Comment`;
  a plain string literal is the comment (no interpolation, per the brief).
  `.serialized` exists in 6.0.3 and combines with it.
- **Skip is reported, not silent.** With the variable set the output contains
  `✘ Suite ScaleTests skipped: "<comment>"` and one `✘ Test a() skipped:
  "<comment>"` line per test; exit status 0.
- **Environment reaches the test process.** `PROBE_SKIP_SCALE=1 swift test`
  skipped the suite; without it the suite ran. Read at run time, so the second
  invocation reuses the build (no rebuild between runs).
- **`--filter LibTests.ScaleTests`** (and the bare `--filter ScaleTests`) ran
  only that suite's tests: `Test run with 2 tests passed`.
- **Dead end to avoid: a filter that matches nothing exits 0.** `--filter
  NoSuch` printed `warning: No matching test cases were run` and `Test run with
  0 tests passed`, exit 0. A misspelt filter would silently drop the scale
  tests, so the verifier checks the second run's output (section 7) and the
  filter string is written once, exactly as below.
- `apps/project.yml` lists only `EarshotiOSTests` and `EarshotMacTests` as test
  targets, so `xcodebuild test` never runs `EarshotCoreTests`; the only macOS
  run of them is the `swift test` at line 30 of `check-apple.sh`.
- `env -u NAME cmd` is supported by GNU coreutils `env` and by macOS's BSD
  `env`, so the second run can remove an inherited value portably.

Not checkable here: Xcode 26.6's toolchain. `.disabled(if:_:)`, `.serialized`
and `--filter` are unchanged public API from Swift 6.0 onward, so the same
code is expected to compile there; CI's macOS job proves it.

## 3. Files

| File | Change |
|---|---|
| `apps/EarshotCore/Tests/EarshotCoreTests/LibraryScaleTests.swift` | Add the `@Suite(...)` attribute (and a short comment above it naming the variable and the scripts). Nothing else in the file changes. |
| `apps/ci/check-core.sh` | Replace the single `swift test` with the two runs and a comment documenting the variable. |
| `apps/ci/check-apple.sh` | Same two runs inside the existing `if [ "${GENERATE_ONLY}" -eq 0 ] && ...` block (currently line 30), same comment. |
| `apps/PLAN.md` | Step 06a status `todo` to `done` at the end (the loop's normal bookkeeping). |

## 4. Interfaces

Environment variable: `EARSHOT_SKIP_SCALE_TESTS`. Only the exact value `1`
skips; unset, empty or any other value runs the suite.

Suite attribute, placed directly above `struct LibraryScaleTests`:

```swift
@Suite(.serialized,
       .disabled(if: ProcessInfo.processInfo.environment["EARSHOT_SKIP_SCALE_TESTS"] == "1",
                 "timed scale tests; the check scripts run them alone after the main run"))
struct LibraryScaleTests {
```

The comment is a single string literal (the exact wording may differ, but it
must say why and contain no `\(`).

Script lines, identical in both scripts apart from the package path variable
(`${PKG}` in check-core.sh, `${APPS}/EarshotCore` in check-apple.sh):

```bash
# EARSHOT_SKIP_SCALE_TESTS=1 makes LibraryScaleTests skip (reported with a
# reason) in the main run, so their time bounds are not measured while the
# rest of the suite runs in parallel. They then run alone, bounds unchanged.
# A plain `swift test` (variable unset) runs them with everything else.
EARSHOT_SKIP_SCALE_TESTS=1 swift test --package-path "${PKG}"
echo "check-core: running the library scale tests alone"
env -u EARSHOT_SKIP_SCALE_TESTS swift test --package-path "${PKG}" \
  --filter EarshotCoreTests.LibraryScaleTests
```

(`check-apple:` prefix in the echo of check-apple.sh.)

## 5. Behaviour and edge cases

- The trait is on the suite, so `listDoesNotParseTranscripts` (untimed) also
  moves to the second run. That is intended: one switch, one place, and it
  still runs on every check.
- `.serialized` keeps scan and search from timing each other in the second
  run; it also applies in a plain `swift test`, which is harmless.
- Both scripts use `set -euo pipefail`; no pipe or `|| true` around either
  `swift test`, so a failure in either run exits non-zero.
- The second run uses `env -u` so a developer who exported the variable still
  gets the scale tests from `make check`.
- `--filter` only; do not use `--skip` in the main run (the brief wants the
  skip visible as a reported skip, which only the trait gives).
- Bounds (`.seconds(5)`, `.seconds(10)`), meeting counts and every `#expect`
  stay byte-for-byte as they are.
- `check-apple.sh --generate-only` still runs no tests.

## 6. Tests

No new Swift tests. The existing three are the tests; the criteria are proved
by the scripts' output and by the diff.

| Acceptance criterion | Proof |
|---|---|
| Main run does not run the scale tests' timed work and says so | V2: output of the first run in `check-core.sh` contains `Suite LibraryScaleTests skipped:` with the reason, and `scan2000Meetings()`, `search2000Meetings()`, `listDoesNotParseTranscripts()` each appear as skipped, not passed. macOS: same lines in CI's apple job log. |
| Scripts then run the scale tests alone, filtered, bounds unchanged, failing the script on failure | V2: second run's output shows exactly `LibraryScaleTests.scan2000Meetings`, `.search2000Meetings`, `.listDoesNotParseTranscripts` passed and `Test run with 3 tests passed`. V4 (failure propagates). V5 (bounds unchanged). |
| Switch is an env var read by the tests, documented in the scripts; unset, plain `swift test` runs them | V3: plain `swift test` shows the three scale tests passed, none skipped. V6: both scripts contain the comment block and the variable name. |
| No test weakened, deleted or loosened | V5: the diff of `LibraryScaleTests.swift` adds only the attribute and its comment lines. |
| (added) An inherited `EARSHOT_SKIP_SCALE_TESTS=1` does not drop the scale tests from the scripts | V7. |

No fakes needed.

## 7. Verification

In the sandbox, from the repo root:

1. `make check` passes.
2. `bash apps/ci/check-core.sh 2>&1 | tee /tmp/core.log; echo "exit ${PIPESTATUS[0]}"`
   exits 0; `grep -c 'LibraryScaleTests skipped' /tmp/core.log` is 1;
   after the `running the library scale tests alone` line the log shows
   `Test run with 3 tests passed` and the three test names passed.
3. `swift test --package-path apps/EarshotCore 2>&1 | grep -E 'scan2000Meetings|search2000Meetings|listDoesNotParseTranscripts'`
   shows three `passed` lines and no `skipped`.
4. Temporarily change `.seconds(5)` to `.nanoseconds(1)` in the working tree,
   run `bash apps/ci/check-core.sh`, confirm a non-zero exit with the first
   (main) run passing; then `git checkout apps/EarshotCore/Tests/EarshotCoreTests/LibraryScaleTests.swift`
   and re-apply nothing (verify the file is back to the committed version).
5. `git diff apps -- apps/EarshotCore/Tests/EarshotCoreTests/LibraryScaleTests.swift`
   (base is the `apps` branch) shows only added lines (the attribute and its
   comment), no removed lines, and the added comment string contains no `\(`.
6. `grep -n EARSHOT_SKIP_SCALE_TESTS apps/ci/check-core.sh apps/ci/check-apple.sh`
   shows the comment and both runs in each; `shellcheck -S warning` on both is
   clean (part of `make lint`).
7. `EARSHOT_SKIP_SCALE_TESTS=1 bash apps/ci/check-core.sh 2>&1 | tail -5`
   still ends with `Test run with 3 tests passed`.
8. `git status` shows no change under `.github/`, `apps/ci/ci.yml`, `bin/`,
   `python/`, `tests/`.

CI's macOS job (`apple`, `check-apple.sh`) proves the trait compiles and
behaves on Xcode 26.6's toolchain: its log shows `Suite LibraryScaleTests
skipped:` in the first `swift test`, then the filtered run with the three
tests passing within the unchanged bounds. CI's Linux `core` job shows the
same via `check-core.sh`.

Operator on a device: nothing.

## 8. Deviations

None from the brief. One addition: `.serialized` on the suite, so the two
timed tests do not contend with each other in the isolated run. It changes
scheduling only, not any assertion.

## 9. Out of scope

- Any change to the bounds or to the scale tests' bodies.
- A guard that fails the script when the filter matches zero tests (SwiftPM
  exits 0 then; the verifier checks the output instead).
- Isolating any other timing-sensitive test; none other measures elapsed time.
- `apps/ci/ci.yml` and `.github/workflows/`.

## Orchestrator additions

- Close the zero-match gap (section 9's first out-of-scope bullet no longer
  applies). In both scripts the filtered run is piped through `tee` to a temp
  file (`pipefail` keeps the exit status) and the script fails unless the
  output matches `Test run with [1-9][0-9]* tests? `, so a misspelt filter
  fails the script. The output stays visible. Proved by misspelling the filter
  in a scratch copy of `check-core.sh`.
