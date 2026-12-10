# Step 25: Retire the command-line tool

**For the operator: one question has to be answered before this step is
implemented.**

1. **Decision 18 in `apps/DESIGN.md` section 2 still says "The CLI is
   retired once the Mac app passes its milestone check (gate G5)."** G5 is
   `waiting`, so this step contradicts section 2 as it is written. The
   operator's words of 2026-12-10 ("At this point, you can retire the
   command line tool... I haven't used it in a week") are recorded in
   `apps/PLAN.md`, but section 2 is the operator's, and no agent may edit
   it. Options:
   - **(a) Recommended.** The operator, or the main session on the
     operator's recorded word, adds a note to decision 18 in the style of
     decisions 10 and 12, for example: "*(Changed by the operator on
     2026-12-10: the CLI is retired by step 25 before G5 passes. G5's
     checks are still owed.)*". Then the step is implemented as planned.
   - (b) Keep decision 18 and wait for G5 before implementing.
   The implementer does not start until (a) or (b) is settled and never
   edits section 2.

Everything else can be planned as briefed. No entitlement, bundle
identifier, marketing version or on-disk format changes. One host action
syncs two workflow files (7.3). The planner has already edited
`apps/DESIGN.md` sections 1, 4 and 6 (not section 2); see Deviations.

## 1. Outcome

The repository holds the two apps, the shared package, their checks, the
plugin and its skill. `bin/`, `python/`, `etc/`, `tests/` and `install.sh`
are gone. The fixtures EarshotCore's tests read from `tests/fixtures/` are
under `apps/EarshotCore/Tests/Fixtures/meeting-folder/`, byte for byte, and
the fixture shared with earmark is at `apps/contract/fixtures/harmonize.json`
with the same bytes and hash. The three fixtures that the CLI's Python used
to regenerate are frozen: a new `make lint` check pins every frozen file by
SHA-256. Another new `make lint` check fails when a tracked file names a
removed path, a file the CLI installed, a CLI environment variable or an
`earshot` subcommand, outside an exempt set and an allowlist. `README.md`
documents the apps, with a short note on moving from the CLI and removing
an installed copy by hand. `ROADMAP.md` is rewritten for the apps.
`apps/ci/ci.yml` has no CLI job, and a new `apps/ci/release.yml` replaces
the release workflow's CLI test job; the operator syncs both. The
meeting-narrative skill describes what the apps write, a Swift test ties
it to EarshotCore's constants, and the plugin version is 0.5.0.

## 2. Findings

Checked in this sandbox on the branch `apps-step-25-retire-cli`, with
`git ls-files`, `grep`, `sha256sum`, and by running the scripts named.

1. **Tracked paths the step removes** (`git ls-files bin etc python tests
   install.sh`): `bin/earshot`, `etc/earshot.conf`, `install.sh`,
   `python/earmark.py`, `python/meetings.py`, `python/summarize.py`,
   `python/transcribe.py`, `tests/run.sh`, `tests/test_bash.sh`,
   `tests/test_python.py`, and 24 files under `tests/fixtures/`
   (`harmonize.json` and 23 under `meeting-folder/`, `.gitattributes`
   included).

2. **Who reads `tests/fixtures/`.**
   - `meeting-folder/`: EarshotCore's tests, through
     `RepoFiles.sharedFixtures` (`Tests/EarshotCoreTests/Support/RepoFiles.swift:15`)
     and `MeetingFixtures.directory` (`Support/MeetingFixtures.swift:8`);
     users are `TranscriptFixtureTests`, `SummaryInputTests`,
     `SpeakerLabelTests`, `MeetingRecordTests`, `MeetingFolderNameTests`,
     `TranscriptReadTests`, `MeetingFolderTests`, `NotesFileTests` and
     `Support/LibraryFixtures.swift`. Each reads with `Data(contentsOf:)`,
     which throws on a missing file, and the case-table tests assert a
     minimum count (`cases.count >= 2`, `table.count >= 10` and so on), so
     a wrong path fails rather than passing empty. `tests/test_python.py`
     also read them; it goes. The folder's `.gitattributes` is `* -text`
     and must move with it.
   - `harmonize.json`: only `tests/test_python.py`
     (`test_harmonize_fixture_cases`). No Swift code reads it: the apps
     send `harmonize` false (decision 12). earmark keeps its own copy at
     earmark's `tests/fixtures/calls/harmonize.json`; contract section 14
     (`apps/contract/api-v1.md:696`) quotes its sha256. That path is
     earmark's and the contract text is not edited.

3. **`harmonize.json`.** Old path `tests/fixtures/harmonize.json`, new path
   `apps/contract/fixtures/harmonize.json`, sha256
   `cb48664528fca496e508ee32fa6029d16e72a9f6c3cb10056646e5a037829eb5`,
   equal to the hash contract section 14 quotes. It goes beside the
   contract because it is shared with earmark and no EarshotCore test reads
   it. Telling earmark is the main session's job after the merge.

4. **Hashes of everything moved or frozen** (sha256, now):

   | Path (relative to `tests/fixtures/meeting-folder/` unless shown) | sha256 |
   |---|---|
   | `.gitattributes` | `705fd4d6451a31d36b3df7de96f83f30ac976c9b4a6d1e51671d8e2f33e2d0da` |
   | `cases.json` | `1162616721122ebd209ac333bc6fd4eb184c0ea0b58857239778358338b9b1f8` |
   | `cli/call/meeting.json` | `a547a6f39797f921217d54f1b9cefeadd3b71b4c724c801469af0154a7c5e88f` |
   | `cli/in-person/meeting.json` | `fdfa64bb1da7d3dddfb0d8029050711be72ed27d95e1ca69a415516dc6218b2b` |
   | `notes/no-model.md` | `7072e5fea5b04654eb080522e934ce041f34320c7b5d8ce9ead0f97563aa60d6` |
   | `notes/qwen.md` | `7867bb7e78a959440710572d683ecfc516ce37821d32170b69ea7a1760cf14e2` |
   | `pipeline/call/summary-input-json.txt` | `d4ff79dd8d811ee85d9efcdb216ac25bb3cb71c1b6293c2ed3bfb3e4f62f830e` |
   | `pipeline/call/summary-input-md.txt` | `38f3e72615694c45a40ceeab330c69779fbf7e52baa886c9f374132dc76d81a2` |
   | `pipeline/call/transcript.json` | `c6b2ebb70e9b62cfde54b3068ead264e6f713cba8354349fa00933ed3cd5b9f5` |
   | `pipeline/call/transcript.md` | `064416caf9598d9684165752eed2c5cca4e999fc79fb3a35a63827ca6f1fcf45` |
   | `pipeline/far-skipped/summary-input-json.txt` | `6874ec44ab098aef2f22c36e9f7cc4292bcf4087c240f71a54225e0c046c3f99` |
   | `pipeline/far-skipped/summary-input-md.txt` | `db058fdf572bc841f3c962479ab20425311c0c329c8653659a27abcc8aee04db` |
   | `pipeline/far-skipped/transcript.json` | `cf1e0e6e8acc12647b465f4ecb5a7b015123188325e789213e2285ad776c81f4` |
   | `pipeline/far-skipped/transcript.md` | `db058fdf572bc841f3c962479ab20425311c0c329c8653659a27abcc8aee04db` |
   | `pipeline/in-person/summary-input-json.txt` | `133af4ab93f4b871d0e73db160d118f0a043bfd7fb10f9c32def8300245befb8` |
   | `pipeline/in-person/summary-input-md.txt` | `e8cdc2382e3186389abd97046c91760f579eaaca45e846674b73bd01a2215847` |
   | `pipeline/in-person/transcript.json` | `cca8b55af5a60960695412c97fb24ade01c116151aa1d4536da306926b7b6699` |
   | `pipeline/in-person/transcript.md` | `e8cdc2382e3186389abd97046c91760f579eaaca45e846674b73bd01a2215847` |
   | `slugs.json` | `0240e4efdfaf3d2b385697ca218d47171f443887819a3e2b62cf8fff49c30de8` |
   | `writer/odd-values/transcript.json` | `0238ba7928ad01d50fdeb967921a12bd0934417f2899e291ca1ed76f257439c6` |
   | `writer/odd-values/transcript.md` | `9e0338405f222ca2487dcd2581a9a809b6599073557a239e032deb4e561524e2` |
   | `writer/titled/transcript.json` | `59a3716ab8788e9bf4bc733f0c4d31264f6eb3314c081b71ed819015a2098277` |
   | `writer/titled/transcript.md` | `b04495c4c55111b78ebd29a6063dbc823343d9050c7efd38d13b4e2ad3c473f4` |
   | `apps/EarshotCore/Tests/Fixtures/trim-prompt-cases.json` | `6564034b64eae26b6ad322337da817f023e6132c99a6e96a2d4769f39e81528a` |
   | `apps/EarshotCore/Tests/Fixtures/summary-reference.json` | `eafefe52a6029119bb6f2d6e4286b25bb95efe6b1986456bdea391656b0f0761` |
   | `apps/EarshotCore/Tests/Fixtures/request-key-cases.json` | `19e7f2e1f72d19c94df0a2ca9bf9bb70834fecd3dc5f2b867cb84c0407f7c2a2` |

   Two pairs have equal content (`far-skipped/summary-input-md.txt` and
   `far-skipped/transcript.md`; `in-person/summary-input-md.txt` and
   `in-person/transcript.md`), so git's rename detection may pair them
   crosswise. The verification therefore compares bytes path by path
   (7.1, V4), not git's rename list.

5. **The parity checks in `make lint` read the CLI's Python.**
   `apps/ci/trim_prompt_cases.py`, `summary_reference.py` and
   `request_key_cases.py` each put `python/` on `sys.path`, import the
   CLI's modules, regenerate a fixture under
   `apps/EarshotCore/Tests/Fixtures/` and compare it with the committed
   copy. All three pass now (run with `--check`). With `python/` gone they
   cannot run. Their fixtures stay; the Swift tests that read them
   (`InitialPromptTests.matchesPythonTable` asserts `cases.count >= 150`;
   `RequestKeyTests` and `SummaryInstructionsTests` through
   `Support/RequestKeyCases.swift` and `Support/SummaryReference.swift`)
   keep running against them. Source of truth from now on: the committed
   fixture, frozen, with its sha256 pinned by `apps/ci/frozen_fixtures.py`.
   The three generator scripts are deleted, so no check is left that would
   pass with nothing to compare.
   `apps/ci/call_labels.py` is not a CLI parity check (it is the rule
   itself, step 24o) and stays as it is.

6. **Other readers of removed paths.**
   - `RecordingPointerTests.cliPrintsTheSameLine` reads `bin/earshot`. It
     is deleted; the line's format stays pinned by
     `lineIsPrefixPathAndSlash` and the other tests in that file, and the
     new skill test (6.2) ties the skill to `RecordingPointer.prefix`.
   - `apps/ci/test_link_meeting_cli.py` imports the CLI's `meetings`,
     `summarize` and `transcribe` and sets a CLI environment variable to
     check that the CLI's scan handles a link item. It is deleted; it
     tested the CLI. Its fixture (`Fixtures/link-meeting`) stays, as
     `LinkMeetingTests` reads it.
   - The Makefile's `SH_FILES`, `check-cli` and `py_compile` lines (5.4).
   - No other EarshotCore test or `apps/ci` script reads a removed path:
     `RepoFiles.repoRoot` is otherwise used only by
     `PhonePreferencesSourceTests` (reads `apps/`); `check-apple.sh`,
     `check-core.sh`, `check-xcode.sh`, `parse_swift.sh`,
     `apple_config.py`, `app_icon.py`, `app_name.py` and their tests read
     only `apps/`, the Makefile and `apps/art/`.
   - `EARSHOT_TTY` is read only by `tests/run.sh`; nothing in `apps/`
     names it. After this step `make check` needs no environment variable.

7. **What `install.sh` put on a Mac.** It copies (`install -m`, never a
   symlink): `bin/earshot` to `~/.local/bin/earshot`; the four Python
   files to `~/.local/share/earshot/`; `etc/earshot.conf` to
   `~/.config/earshot/earshot.conf` (kept if present; `--force` left
   `earshot.conf.bak.<time>` backups). Older releases left a venv at
   `~/.local/share/earshot/venv`. It installs no launch agent and edits no
   shell file; it only prints a suggested `PATH` line for `~/.local/bin`.
   The config holds `EARSHOT_EARMARK_TOKEN` (an earmark token) and may
   point at a glossary file, by the shipped comment
   `~/.config/earshot/glossary.txt`. `bin/earshot` also reads a config at
   `/usr/local/etc/earshot.conf` if one exists, and older releases kept
   speaker libraries under `~/.config/earshot`.
   **Because the installed command is a copy**, it keeps working after
   `bin/` leaves the operator's checkout (the same folder as this one):
   it finds its Python in `~/.local/share/earshot`, not in the checkout.
   It stops working from the checkout only if the operator runs
   `./bin/earshot` directly, has the checkout's `bin` on `PATH`, or made a
   symlink by hand. The sandbox cannot see the Mac's home folder, so this
   was read from `install.sh` and `bin/earshot` (`resolve_tool` looks in
   `~/.local/share/earshot` first, then the checkout's `python/`), not
   observed.

8. **CI between the merge and the sync.** For a `pull_request` run GitHub
   uses the merge commit (`refs/pull/N/merge`; GitHub's "Events that
   trigger workflows" page: `pull_request` runs "in the context of the
   merge commit"), so the PR runs the workflow file as committed in the
   repo, which this step cannot change. The old `.github/workflows/ci.yml`
   (it differs from `apps/ci/ci.yml` only in `macos-latest` against
   `macos-26` for the test matrix; that sync was never done) behaves like
   this with the CLI gone:
   - `test`: the Python step is guarded by `[ -d tests ] && ls
     tests/test_*.py` and prints "no python tests"; the bash step exits 0
     on `[ ! -f tests/test_bash.sh ]`. Green, and proves nothing.
   - `lint`: runs `make lint` from the PR's Makefile, so it runs the new
     checks. `actions/checkout@v5` leaves a `.git`, so `git ls-files`
     works for `retired_cli.py`.
   - `core`, `apple`: unchanged scripts. Green when the step is right.
   So the old workflow does **not** go red on this step's own commit, and
   the loop's "never merge a pull request whose checks are not green" can
   be met before or after the host sync. A push to `apps` after the merge
   also runs the old workflow (green, vacuous `test` job) until the sync.
   `.github/workflows/release.yml` (tag pushes only) runs
   `python3 -m unittest discover -s tests` and `tests/test_bash.sh` with no
   guard, so a `v*` tag pushed after this step and before the sync would
   fail. That is why `apps/ci/release.yml` exists (5.5).

9. **Documents that tell a reader to run the CLI or name a removed path.**
   A prototype of the scan in 4.2 over `git ls-files` found hits in:
   `Makefile`, `README.md` (49), `ROADMAP.md` (6), `apps/DESIGN.md` (23,
   all but one fixed by the planner, see Deviations), `apps/LIVE-CHECKLIST.md`
   (16), `apps/ci/ci.yml`, `apps/ci/app_name.py`, the three generator
   scripts, `apps/ci/test_link_meeting_cli.py`, `skills/meeting-narrative/SKILL.md`,
   and comments in `InitialPrompt.swift`, `MacPending.swift`,
   `MeetingChannel.swift`, `MultipartForm.swift`, `RecordingPointer.swift`,
   `RequestKey.swift` (2), `SummaryInstructions.swift`,
   `TranscriptDocument.swift`, `MeetingAudioTests.swift`,
   `RecordingPointerTests.swift`, `Support/MeetingFixtures.swift`,
   `Support/RepoFiles.swift`. `apps/RELEASE.md:271` and
   `apps/LIVE-CHECKLIST.md:1119` say step 25 runs after G5. No hit in
   `apps/README.md`, `FAMILY-SETUP.md`, `APPLE-SETUP.md`, the frozen
   fixtures or `.claude-plugin/`. `.claude/agents/*.md` name `bin/`,
   `python/` and so on (exempt, 5.2). `apps/contract/api-v1.md` names
   earmark's own `tests/fixtures/calls/harmonize.json` (exempt).

10. **The apps and the CLI.** No app code runs the CLI or falls back to it.
    One user-visible string names it: the Mac's meetings-folder panel,
    `Shared/Sources/MeetingsFolderAccess.swift:86`, "…keeps your meetings.
    The command-line tool uses ~/Notes/meetings." Nothing tests that
    string (`grep` over the repo: only the source and old step plans).
    The Mac still refuses Transcribe, Ignore, Delete and Transcribe Again
    while "the CLI is still recording" into a folder (audio written
    recently, no end in `meeting.json`). That rule protects any meeting
    whose recorder is still writing and stays; an installed CLI copy may
    still be used. Many comments say "the CLI's" order, label or fields
    as the origin of a format; they name no path and stay.

11. **Skills that read a meeting folder.** The repo's only skill is
    `skills/meeting-narrative/SKILL.md`; it says "`earshot rec` prints the
    same line on stop" and describes the CLI's labels only. The thinkkit
    plugin (a separate project, installed here as 0.11.0) has a
    take-notes skill that detects earshot by
    `~/.config/earshot/earshot.conf` and suggests `earshot rec`; after a
    user removes the config as the README says, that part of thinkkit
    stops firing (its marker detection by `meeting.json` keeps working).
    That is thinkkit's to change, not this step's.

12. **What the apps write** (for the skill), read from `DESIGN.md` 4.2,
    4.11, 4.17 and EarshotCore: `SpeakerLabel.you` `YOU` (or the user's
    name from Settings) on `near`, `SpeakerLabel.remote` `REMOTE` on
    `far` of a call, `SpeakerLabel.room` `ROOM` for every in-person and
    iPhone recording, `LinkMeeting.speaker` `SPEAKER` for a link item;
    `MeetingMode` raw values `call`, `in-person`, `link`; a call
    transcribed from the mix carries `"near_audio": "mix"` in `channels`
    and its near/far split is inferred (4.11), with a warning when labels
    came from the text alone; `TranscribeAgainFiles.keptTranscriptBaseName`
    `earlier-transcript` copies are not meeting content; context folders
    `MeetingContext.business`/`.personal` (`business/`, `personal/`, or a
    folder the user chose); `meeting.json` may carry `context`,
    `source_url`, `source`; `RecordingPointer.prefix` `**Recording**: `,
    produced by the Mac's Copy Recording Pointer.

13. **Root files outside the brief's list.**
    - `local-notetaker-kickoff-prompt.md`: untracked and git-ignored (the
      operator's personal notes). Not part of the repository; nothing to
      do, not read.
    - `ROADMAP.md`: CLI hardening history; rewritten (5.7).
    - `LICENSE`: unchanged.
    - `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`:
      version and descriptions (5.9).
    - `.gitignore`: unchanged on purpose. Its CLI-era entries
      (`speakers*.json`, `earshot.local.conf`, `.venv/`, the kickoff
      prompt) keep personal files out of commits if they are still in a
      checkout; `__pycache__/` is still needed for `apps/ci`.
    - `skills/`: stays; the skill is updated.
    - `.claude/`: stays and is not changed in this step (5.2).
    - `.github/`: read-only here; host action.
    - `samples/`, `images/`, `meeting.md`: untracked, not touched, not read.

14. **Plugin version.** `.claude-plugin/plugin.json` is `0.4.0`, the last
    tag is `v0.4.0`; `marketplace.json` has no version. Both descriptions
    say "diarized transcripts", which no longer exist (decision 11).

## 3. Files

**Removed** (exactly these, 38 paths):

```
bin/earshot
etc/earshot.conf
install.sh
python/earmark.py
python/meetings.py
python/summarize.py
python/transcribe.py
tests/run.sh
tests/test_bash.sh
tests/test_python.py
tests/fixtures/harmonize.json                      (moved, below)
tests/fixtures/meeting-folder/** (23 files)        (moved, below)
apps/ci/trim_prompt_cases.py
apps/ci/summary_reference.py
apps/ci/request_key_cases.py
apps/ci/test_link_meeting_cli.py
```

**Moved, bytes unchanged** (use `git mv`):

| From | To |
|---|---|
| `tests/fixtures/harmonize.json` | `apps/contract/fixtures/harmonize.json` |
| `tests/fixtures/meeting-folder/<rel>` (all 23, `.gitattributes` included) | `apps/EarshotCore/Tests/Fixtures/meeting-folder/<rel>` |

**Added:**

| Path | Purpose |
|---|---|
| `apps/ci/frozen_fixtures.py` | Pins the frozen fixtures by SHA-256 (4.1). |
| `apps/ci/test_frozen_fixtures.py` | Its tests. |
| `apps/ci/retired_cli.py` | Fails on a reference to the retired tool (4.2). |
| `apps/ci/test_retired_cli.py` | Its tests. |
| `apps/ci/test_plugin_manifest.py` | Plugin version and descriptions (4.4). |
| `apps/ci/release.yml` | Source for `.github/workflows/release.yml` (5.5). |
| `apps/EarshotCore/Tests/EarshotCoreTests/MeetingNarrativeSkillTests.swift` | Ties the skill to EarshotCore's constants (4.3). |

**Changed:**

| Path | Change |
|---|---|
| `Makefile` | 5.4. |
| `apps/ci/ci.yml` | Drop the `test` job; header comment names `release.yml` too (5.5). |
| `apps/ci/app_name.py` | Reason texts of the two footer entries only (5.10). |
| `README.md` | Rewritten for the apps (5.6). |
| `ROADMAP.md` | Rewritten (5.7). |
| `skills/meeting-narrative/SKILL.md` | 5.8. |
| `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json` | 5.9. |
| `apps/README.md` | Lines 5 and 6: drop "and the command-line tool" (the project and the repository keep the name earshot). |
| `apps/RELEASE.md` | Line 270-271, 5.11. |
| `apps/LIVE-CHECKLIST.md` | 5.11. |
| `apps/DESIGN.md` | Done by the planner (Deviations). The implementer changes nothing in it unless `retired_cli.py` finds a hit the planner missed, and never section 2. |
| `apps/EarshotCore/Tests/EarshotCoreTests/Support/RepoFiles.swift` | Remove `sharedFixtures` and its comment. |
| `apps/EarshotCore/Tests/EarshotCoreTests/Support/MeetingFixtures.swift` | `directory` is `RepoFiles.fixtures.appendingPathComponent("meeting-folder")`; doc comment: "Tests/Fixtures/meeting-folder/: hand-written cases.json, and everything else written by the retired command-line tool's Python, frozen since step 25 (apps/ci/frozen_fixtures.py)." |
| `apps/EarshotCore/Tests/EarshotCoreTests/RecordingPointerTests.swift` | Delete `cliPrintsTheSameLine` only. |
| `apps/EarshotCore/Tests/EarshotCoreTests/MeetingAudioTests.swift` | Line 31 comment only: "both exist only after an interrupted clean by the command-line tool". |
| EarshotCore comments (5.12) | `InitialPrompt.swift`, `MacPending.swift`, `MeetingChannel.swift`, `MultipartForm.swift`, `RecordingPointer.swift`, `RequestKey.swift`, `SummaryInstructions.swift`, `TranscriptDocument.swift`. Comments only. |
| `apps/Shared/Sources/MeetingsFolderAccess.swift` | Line 86 panel message (5.13). |

Nothing else changes. In particular not `apps/PLAN.md` (the main session
updates its status), not `.claude/`, not `.gitignore`, not
`apps/project.yml`, `apps/Earshot.xcconfig` or any Info.plist (marketing
version and bundle identifiers stay), not any entitlements file, not
`apps/contract/api-v1.md`, and nothing under `samples/` or `images/`.

## 4. Interfaces

### 4.1 `apps/ci/frozen_fixtures.py`

```
python3 -I apps/ci/frozen_fixtures.py --check [--root DIR]
exit 0: fine; 1: one line per problem on stderr; 2: bad usage
```

Module-level names (tests import them):

```python
ROOT: Path                       # Path(__file__).resolve().parents[2]
FROZEN: dict[str, str]           # repo-relative POSIX path -> lowercase sha256 hex; 27 entries:
                                 # the 23 meeting-folder files at their new paths, the three
                                 # Fixtures/*.json of Findings 4, and HARMONIZE
FROZEN_DIRS: tuple[str, ...]     # ("apps/EarshotCore/Tests/Fixtures/meeting-folder",)
HARMONIZE = "apps/contract/fixtures/harmonize.json"
CONTRACT = "apps/contract/api-v1.md"
def problems(root: Path) -> list[str]
def main(argv: list[str] | None = None) -> int
```

The hashes are those of Findings 4, written into `FROZEN` as literals
(computed now with `sha256sum`, never at run time from git).

`problems(root)` reports, in this order, and never prints file contents:

1. `FROZEN` is empty, or a `FROZEN_DIRS` entry has no `FROZEN` path under
   it: `"frozen_fixtures.py: table is empty"` and the like.
2. Each `FROZEN` path that is not a regular file:
   `"<path>: missing"`.
3. Each whose sha256 differs: `"<path>: sha256 <actual>, pinned <pinned>"`.
4. Each regular file under a `FROZEN_DIRS` directory (walked recursively,
   dot-files included) that is not in `FROZEN`: `"<path>: not pinned"`.
5. The contract quote: in `CONTRACT`, the 64-hex-digit strings within 400
   characters after the first occurrence of `harmonize.json` must be
   exactly one, and equal to `FROZEN[HARMONIZE]`; else
   `"apps/contract/api-v1.md: harmonize.json hash <found or none> differs from the pinned <pinned>"`.
   A missing contract is a problem too.

Module docstring states the rule of DESIGN section 6, "Frozen references":
a frozen file changes only together with its pinned hash, on purpose,
said in a step plan; `harmonize.json` only in agreement with earmark.

### 4.2 `apps/ci/retired_cli.py`

```
python3 -I apps/ci/retired_cli.py --check [--root DIR]
exit 0: fine; 1: one line per problem on stderr; 2: bad usage
```

```python
ROOT: Path
PATTERNS: list[tuple[str, re.Pattern[str]]]
EXEMPT: tuple[str, ...]          # path prefixes, matched with str.startswith
@dataclass(frozen=True)
class Allowed:
    path: str     # repo-relative
    text: str     # an exact substring of the line
    reason: str   # non-empty
ALLOWED: list[Allowed]
def listed_files(root: Path) -> list[str]
def problems(root: Path) -> list[str]
def main(argv: list[str] | None = None) -> int
```

`PATTERNS` (case-sensitive), name then regex:

| Name | Regex |
|---|---|
| `bin` | ``(?<![\w./-])bin/earshot\b`` or `` `bin/` `` |
| `python` | ``(?<![\w./-])python/`` |
| `etc` | ``(?<![\w./-])etc/earshot`` or `` `etc/` `` |
| `tests` | ``(?<![\w./-])tests/(fixtures|run\.sh|test_)`` or `` `tests/` `` |
| `install` | ``\binstall\.sh\b`` |
| `home` | ``\.local/(bin|share)/earshot|\.config/earshot`` |
| `command` | ``\bearshot (rec|record|devices|transcribe|tx|summarize|sum|list|ls|grep|search|clean|pending|offload|process|diarize)\b`` |
| `env` | ``\bEARSHOT_(AFTER_REC|AUTOSTOP_SILENCE|BLACKHOLE_NAME|CLAUDE_MODEL|CLEAN_DAYS|CLI|CONF|DEFAULT_CONTEXT|DEFAULT_PROFILE|EARMARK_HOST|EARMARK_PORT|EARMARK_PROMPT_MAX|EARMARK_TOKEN|EARMARK_URL|FIXTURE_TITLE|LANGUAGE|MAX_MINUTES|MONITOR|MY_NAME|OLLAMA_MODEL|OLLAMA_URL|OPENAI_API_KEY|OPENAI_MODEL|OPENAI_URL|OUT_ROOT|OUT_ROOT_BUSINESS|OUT_ROOT_PERSONAL|POLL_SECS|PROMPT_FILE|PYTHON|ROOTS|SAMPLE_RATE|SILENCE_DB|SILENT_DB|SPARK_HOST|SSH_OPTS|SUMMARY_BACKEND|SUMMARY_MAX_TOKENS|TTY)\b`` (every variable the CLI, its config and its tests read; `EARSHOT_BUNDLE_ID_PREFIX`, `EARSHOT_SKIP_SCALE_TESTS`, `EARSHOT_DERIVED_DATA` and `EARSHOT_LABEL_SAMPLES` are the apps' and do not match) |
| `check-cli` | ``\bcheck-cli\b`` |

`EXEMPT`, each with its reason in a comment:

```
"apps/steps/"                  # step plans are history
"apps/PLAN.md"                 # step briefs are history
"apps/contract/"               # earmark's text, vendored verbatim; its paths are earmark's
".claude/"                     # the build loop's own agents; changed by the main session
".github/"                     # read-only in the sandbox; synced from apps/ci by the operator
"apps/ci/retired_cli.py"       # holds the patterns
"apps/ci/test_retired_cli.py"  # holds sample hits
```

`ALLOWED` (exactly these four; a fifth needs a reason the verifier can
judge):

```
Allowed("apps/DESIGN.md", "audio cleanup (`earshot clean`)",
        "decision 11 in section 2, the operator's words; agents do not change section 2")
Allowed("README.md", "rm -f ~/.local/bin/earshot", "how to remove an installed copy by hand")
Allowed("README.md", "rm -rf ~/.local/share/earshot", "how to remove an installed copy by hand")
Allowed("README.md", "rm -rf ~/.config/earshot", "how to remove an installed copy by hand")
```

`listed_files(root)`: when `root/.git` exists, `git -C <root> ls-files -z`
(tracked and staged files only, so untracked files in the operator's
checkout are never read); otherwise every regular file under `root`
except inside `.git`. `git` missing or failing is a problem, not a pass.

`problems(root)`:
- `"retired_cli.py: no files scanned"` when the list, after `EXEMPT`, is
  empty.
- Each listed file not under `EXEMPT` is read as UTF-8; a file that does
  not decode is skipped (images, icons). For each line and each pattern
  that matches: excused when an `ALLOWED` entry for that path has `text`
  in the line; otherwise `"<path>:<line number>: <pattern name>"`. The
  line's text is not printed.
- Each `ALLOWED` entry that excused nothing: `"<path>: stale allowlist entry: <text>"`.
- An `ALLOWED` entry with an empty reason is a problem.

### 4.3 `MeetingNarrativeSkillTests.swift`

```swift
struct MeetingNarrativeSkillTests {
    // RepoFiles.repoRoot/skills/meeting-narrative/SKILL.md, read as UTF-8.
    @Test func skillIsWhereThePluginLooks()        // exists; front matter has "name: meeting-narrative"
    @Test func namesEverySpeakerLabelTheAppsWrite() // contains "`\(x)`" for SpeakerLabel.you, .remote, .room, LinkMeeting.speaker
    @Test func namesEveryMode()                     // contains "\"\(m.rawValue)\"" for MeetingMode.call, .inPerson, .link
    @Test func namesTheRecordingPointer()           // contains "`" + RecordingPointer.prefix trimmed of trailing spaces + "`"
    @Test func namesTheMixMarker()                  // Fixtures/call-transcript/mix.transcript.json's "channels" has key "near_audio",
                                                    // and the skill contains "`near_audio`"
    @Test func namesTheEarlierTranscriptCopies()    // contains TranscribeAgainFiles.keptTranscriptBaseName
    @Test func namesTheContextFolders()             // contains "`\(c.rawValue)/`" for MeetingContext.business, .personal
}
```

Use the EarshotCore constants, never literals, except `near_audio` (no
constant; the fixture anchors it). Failure messages name the missing
token, not the file's text.

### 4.4 `apps/ci/test_plugin_manifest.py`

`unittest` tests: `plugin.json` parses, `name` is `earshot`, `version` is
`0.5.0`; the plugin's `description` equals `marketplace.json`'s
`plugins[0].description`; neither contains `diarized`; `marketplace.json`
`plugins[0].name` is `earshot`.

## 5. Behaviour and edge cases

### 5.1 Order of work

1. `git mv` the 24 fixture files (5.3), change `RepoFiles` and
   `MeetingFixtures`, run `swift test` (via `make check-core`): all pass.
2. Add `frozen_fixtures.py` with the Findings 4 hashes at the new paths;
   delete the three generator scripts and `test_link_meeting_cli.py`.
3. `git rm` `bin/`, `python/`, `etc/`, `tests/run.sh`, `tests/test_*`,
   `install.sh`. Check `tests/` is then gone (`git ls-files tests` empty
   and no directory left).
4. Makefile, `ci.yml`, `release.yml`.
5. Documents, comments, skill, manifests; then `retired_cli.py` and run it
   until it reports nothing.

### 5.2 `.claude/`

Not changed. Its agent files say `bin/` and `python/` are the working
reference and must not be touched; after this step the first is stale and
the second is moot. Editing the loop's own agents inside a step would
change the verifier of this step while it runs. The plan recommends that
the main session update `.claude/agents/step-planner.md` (lines 15 and
59 to 61), `step-implementer.md` (47 and 48) and `step-verifier.md`
(55 and 56) after the merge.

### 5.3 The moves

`git mv tests/fixtures/meeting-folder apps/EarshotCore/Tests/Fixtures/meeting-folder`
moves the 23 files including `.gitattributes` (`* -text`, so no line
ending is touched). `apps/EarshotCore/Tests/Fixtures/` is outside the
test target's source folder (`Tests/EarshotCoreTests/`), so SwiftPM does
not see the files; tests read them through `#filePath`, as they already
read the other fixtures there. Then
`mkdir -p apps/contract/fixtures && git mv tests/fixtures/harmonize.json apps/contract/fixtures/harmonize.json`.
Do not open and re-save any moved file.

### 5.4 Makefile

Exactly:

```make
# earshot gates. `make check` is what the /step build loop and its verifier
# run in the sandbox. CI runs the same scripts (apps/ci/ci.yml).
.PHONY: check check-core check-apple apple-project lint

SH_FILES := $(wildcard apps/ci/*.sh)

check: lint check-core

# The shared Swift package.
check-core:
	@bash apps/ci/check-core.sh

# (check-apple and apple-project unchanged)

lint:
	@test -n "$(SH_FILES)" || { echo "lint: no shell scripts found" >&2; exit 1; }
	@for f in $(SH_FILES); do bash -n "$$f" || exit 1; done; echo "bash syntax OK"
	(shellcheck line unchanged)
	@python3 -I apps/ci/frozen_fixtures.py --check && echo "frozen fixtures match their pinned hashes"
	@python3 -I apps/ci/retired_cli.py --check && echo "nothing names the retired command-line tool"
	(call_labels, unittest discover, parse_swift, apple_config, app_icon, app_name and manifests lines unchanged, in their order)
```

The `py_compile`, `trim_prompt_cases`, `summary_reference` and
`request_key_cases` lines and the `check-cli` target go. The gate command
stays `make check`.

### 5.5 Workflows

`apps/ci/ci.yml`: delete the `test` job entirely; keep `lint`, `core`,
`apple` unchanged. Header comment: "Source for .github/workflows/ci.yml
(and apps/ci/release.yml for release.yml)…".

`apps/ci/release.yml` (new):

```yaml
# Source for .github/workflows/release.yml. That directory is read-only in
# the build sandbox; the operator copies this file into place from the Mac
# (see apps/PLAN.md, "Host actions"). Pushing a v* tag creates the GitHub
# release with generated notes once the checks pass. There are no build
# artifacts: the repository is the Claude Code plugin, and the apps ship
# through TestFlight.
name: release

on:
  push:
    tags: ["v*"]

permissions:
  contents: write

jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - name: lint
        run: |
          sudo apt-get update -q && sudo apt-get install -y -q shellcheck make
          make lint

  core:
    runs-on: ubuntu-24.04
    container: swift:6.0.3
    steps:
      - uses: actions/checkout@v5
      - name: swift test
        run: bash apps/ci/check-core.sh

  release:
    needs: [lint, core]
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - name: create GitHub release
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          gh release create "$GITHUB_REF_NAME" \
            --verify-tag \
            --title "earshot $GITHUB_REF_NAME" \
            --generate-notes
```

### 5.6 `README.md`

Rewritten. Sections, in this order; plain prose, no em-dashes, no real
host, token, team or prefix:

1. `# earshot` and one paragraph: SoundMargin, a Mac and iPhone app pair
   for fully local meeting notes, transcribed and summarized by your own
   earmark. The repository and the plugin are called earshot.
2. **What it does**: Mac (menu-bar recorder for calls, with system audio
   and the mic, and in-person meetings; library window: browse, search,
   summarize, pending backlog, import from the iPhone); iPhone (record a
   room, add a link, share a meeting to a Mac or as Markdown).
3. **Privacy**: decision 1 in one paragraph.
4. **What you need**: earmark with contract 1.5 reachable at one HTTPS URL
   (WireGuard or the LAN), a personal earmark token from the operator,
   macOS 26 or iOS 26, a TestFlight invitation.
5. **Getting the apps**: TestFlight; family members follow
   `apps/FAMILY-SETUP.md`; building from source: `apps/README.md`,
   `apps/APPLE-SETUP.md`, `apps/RELEASE.md`.
6. **Where meetings live**: one folder per meeting under the meetings folder
   (default `~/Notes/meetings`) with `business/` and `personal/` or chosen
   context folders; the files (link to `apps/DESIGN.md` section 4.2).
7. **Moving from the command-line tool**:
   - The archive needs no migration. Choose the folder the tool wrote to
     (usually `~/Notes/meetings`) as the meetings folder in setup; old
     calls, `.wav` audio and old speaker labels open as they are, and
     meetings the tool never transcribed appear under Pending.
   - Copy your name, glossary and language from the old config into
     SoundMargin's Settings (name the settings by their labels in the app,
     not by the config's variable names).
   - The command-line tool is no longer maintained; its code is in this
     repository's history before step 25. An installed copy keeps working
     until you remove it. To remove it by hand, in Terminal:
     ```
     rm -f ~/.local/bin/earshot
     rm -rf ~/.local/share/earshot
     rm -rf ~/.config/earshot
     ```
     Say, in prose after the block, without repeating a path: the first
     line removes the command, the second its Python files (and the venv
     of releases before 0.5), the third the config folder, which holds an
     earmark token, any glossary file you kept there, and backups of the
     config; copy what you want to keep first. Also: a config file you
     put in `/usr/local/etc` yourself can go too; a `PATH` line you added
     for `~/.local/bin` can stay. The token in the config stays valid on
     earmark until the operator revokes it, so ask for that if it was your
     own token and no app uses it.
   - BlackHole and the Multi-Output Device were for the command-line tool
     only; the Mac app captures system audio itself. Remove them (Audio
     MIDI Setup, and `brew uninstall blackhole-2ch`) if nothing else uses
     them. ffmpeg is no longer needed by earshot.
   These three `rm` lines are the README's only hits for 4.2 and match the
   `ALLOWED` texts exactly.
8. **Claude Code plugin (skills)**: the existing install lines
   (`/plugin marketplace add …`, `/plugin install earshot@earshot`) and the
   meeting-narrative description, saying it works on a SoundMargin meeting
   folder on the Mac.
9. **Development**: `make check` (lint and EarshotCore on Linux or a Mac
   with Swift 6), `make check-apple` (needs Xcode); the build plan is
   `apps/PLAN.md`, the design `apps/DESIGN.md`.
10. **License**: MIT, see `LICENSE`.

### 5.7 `ROADMAP.md`

Rewritten, short: the apps' build plan is `apps/PLAN.md` (steps and
gates); what is open (gates G4a and G5, the owed device checks); ideas not
scheduled, from the old README's roadmap line (auto-detect a call's start,
a hotkey, titles from the calendar); and a "History" paragraph: until step
25 the repository also held the earshot command-line tool (tags `v0.1.0`
to `v0.4.0`, then the 0.5 thin front end); its code, tests and hardening
roadmap are in git history. No removed path, command or variable.

### 5.8 `skills/meeting-narrative/SKILL.md`

Keep the structure, the output document, the writing style and the
take-notes pairing rules. Change:

- Front matter `description` and `argument-hint`: "a SoundMargin meeting
  folder (earshot's format)" in place of "an earshot meeting". Keep
  `name`, `user-invocable`, `allowed-tools`.
- Inputs, the meeting directory: made by SoundMargin on the Mac, or
  imported from the iPhone, under the meetings folder, in `business/`,
  `personal/` or a folder the user chose for a context; also the archive
  the command-line tool wrote, in the same format.
- `transcript.json`: `segments[]` with `speaker`, `channel`, `start`,
  `end`, `text`. Labels: the user's own segments are `YOU` or the name set
  in Settings; everyone else on a call is one `REMOTE` speaker; in-person
  and iPhone recordings are `ROOM` (the user is in there too); a link
  item is `SPEAKER`. Older meetings may carry `REMOTE-N` or real names
  from diarization, used as given.
- A call whose `channels` has `` `near_audio` `` `"mix"` was transcribed
  from the mix and the apps split the user from the others by matching
  words, so short stretches can be misattributed; when `warnings` says
  speakers were labelled from the text alone, treat the split as weak.
- `meeting.json`: `title`, `started_at`, `ended_at`, `mode` one of
  `"call"`, `"in-person"`, `"link"`; optional `context`; a link item has
  `source_url` and `source` and is a talk, video or podcast, not a meeting
  the user attended, so there is no `YOU` and no take-notes file to look
  for unless the user says so.
- `notes.md` as before (weak prior). `earlier-transcript.json`,
  `earlier-transcript.md` and numbered copies are older transcripts kept by
  Transcribe Again: ignore them.
- Pointer: replace "and `earshot rec` prints the same line on stop for
  hand-pasting" with "and SoundMargin's Mac library puts the same line on
  the clipboard (Copy Recording Pointer in the meeting's menu) for
  pasting". The pointer is shown as `` `**Recording**:` ``. Keep the
  thinkkit sentence, worded "thinkkit's `/take-notes` may write one".
- "Before writing: reconcile speakers": `YOU` or the user's name; `SPEAKER`
  joins `REMOTE` and `ROOM` as labels that can lump several people.

### 5.9 Plugin manifests

`plugin.json` `version` `0.4.0` to `0.5.0`. Why: the skill's instructions
changed (they describe the apps' output, a new label, link items, mix
transcripts and the pointer's new source), and the repository stopped
shipping the CLI. The meeting folder format the skill reads did not
change and old meetings still work, so this is a minor bump, not 1.0.
Both descriptions become identical: "Skills for earshot, the fully-local
meeting notes of the SoundMargin apps: turn a meeting's transcript and
your live notes into a meeting narrative, with more meeting-intelligence
skills to come". (A colon, not a dash.) Nothing else changes; `name`,
`owner`, `author`, `repository`, `license`, `source` stay.

### 5.10 `apps/ci/app_name.py`

The footer's words do not change, and neither does any `ALLOWED_SWIFT`
literal. Only two reason strings:
- `LibrarySearch.swift` entry: "notes footer of the archive (written by
  the command-line tool) and of NotesFile; search skips it".
- `NotesFile.swift` entry: "notes footer format the archive carries,
  pinned by the frozen meeting-folder fixtures".

### 5.11 `apps/LIVE-CHECKLIST.md` and `apps/RELEASE.md`

The checklists keep their item numbers. An item whose purpose was the CLI
becomes, in place, `- [ ] **<id>.** Retired in step 25: it checked the
command-line tool, which is gone.` followed by its original `Covers:`
line with ` (retired)` appended. For each covered ID, check that another
item still covers it; if none does, append "Not covered elsewhere." to the
retired line. Changes:

| Where | Now | Becomes |
|---|---|---|
| Mac intro (line 526-528) | "The archive is your CLI meetings folder, `~/Notes/meetings` unless your earshot conf sets `EARSHOT_OUT_ROOT` (then read…" | "The archive is the meetings folder the command-line tool wrote, `~/Notes/meetings` unless it wrote elsewhere (then read…" |
| Item 2 | "with no `earshot rec` or `offload` running:" and the `earshot list … earshot pending …` line | "with nothing recording into it:" and, in place of that line, commands that write `~/earshot-list.txt` (every meeting folder: `find . -mindepth 1 -maxdepth 2 -type d -name '20??-??-??_*' \| sort`) and `~/earshot-pending.txt` (those with a `far_remote` or `near_me` `.wav`/`.flac` and no `transcript.json`, each followed by ` ignored` when it has `.earshot-ignore`). Keep the rest of item 2. |
| Item 17 | "the list matches `~/earshot-list.txt`" | "its meetings are the folders in `~/earshot-list.txt`" |
| Item 20 | "the meetings of `~/earshot-pending.txt`, … a size in MB matching the CLI's, …; when the CLI shows ignored ones," | "the meetings of `~/earshot-pending.txt` not marked ignored, … a size in MB (the channel audio's bytes from `ls -l`, divided by 1,000,000), …; when that file marks some ignored," |
| Item 28 | "; `earshot pending` lists it." | "." |
| Item 40 | ", as `earshot rec` prints for that folder" | "" |
| Item 49 | "; `earshot pending` no longer lists it" | "" |
| Item 50 | the item | retired (Covers: B8, L9, B6) |
| Passing G5 (line 1117-1119) | "…flips it in `apps/PLAN.md`, and step 25 retires the command-line tool." | "…flips it in `apps/PLAN.md`. Step 25 retired the command-line tool before G5, on the operator's word of 2026-12-10; these checks are still owed." |
| F11 | the item | retired |
| Step 24k intro | "Keep `earshot list` working in Terminal for M6." | removed |
| M6 | "In Terminal, `earshot list` shows the meeting under its new folder." | removed |
| P6 | "; `earshot list` and `earshot grep <word>` in Terminal show the meeting once" | "" |
| R13 | the item | retired |
| U11 | "In Terminal `earshot list` shows it with audio `-`; `earshot pending` does not list it." | "It is not under Pending." |

`apps/RELEASE.md` line 270-271: "When G5 passes, step 25 retires the
command-line tool." becomes "Step 25 retired the command-line tool before
G5, on the operator's word of 2026-12-10; G5's checks are still owed."

### 5.12 EarshotCore comments

Comments only; no code changes. Say what the CLI did in the past tense,
without a path or command, and point at the frozen fixture where one pins
it. For example `RecordingPointer.swift:3`: "The line that pairs
hand-taken notes with a recording (the command-line tool printed it when a
recording stopped)." `RequestKey.swift:35`: "request_key of the retired
command-line tool; pinned by Tests/Fixtures/request-key-cases.json."

### 5.13 The panel message

`MeetingsFolderAccess.swift:86`: "Choose the folder where
\(AppInfo.displayName) keeps your meetings. The usual place is
~/Notes/meetings." The default folder is unchanged
(`MeetingsFolderLocation.panelStartDirectory`).

### 5.14 Things not to do

- Do not change the notes footer, any file name on disk, `meeting.json`
  fields, the request keys, or the "CLI still recording" refusal.
- Do not edit `apps/contract/api-v1.md`, `.claude/`, `.github/`,
  `apps/PLAN.md` or section 2 of `apps/DESIGN.md`.
- Do not regenerate or reformat a frozen fixture.
- Do not add an entitlement or change a bundle identifier or version.

## 6. Tests

### 6.1 Acceptance criteria

| Criterion | Proven by |
|---|---|
| No file refers to a removed command or path. Worded: no tracked file outside `EXEMPT` names a removed path, a file the CLI installed, a CLI environment variable or an `earshot` subcommand, except the four `ALLOWED` lines. Step plans and briefs are history and are not rewritten. | `make lint` runs `retired_cli.py --check`; `test_retired_cli.py` (6.2) shows it catches each pattern and is not vacuous. |
| `make check` and CI pass with the CLI gone. | V1, V2; CI on the PR (7.2). |
| `harmonize.json` keeps its bytes and hash; earmark is told the new path. | `frozen_fixtures.py` pins `cb4866…` at the new path and checks it against the contract's quote; V4 compares bytes with the base commit. Old path, new path and hash are in Findings 3 for the main session. |
| `README.md` documents the apps only, with the note on moving from the CLI. | Read (V7); the removal lines are exactly the `ALLOWED` entries, which go stale and fail if the note loses them. |
| `ci.yml` drops the CLI jobs; host action listed. | `grep -c "test_bash\|tests/" apps/ci/ci.yml` is 0 (V6); 7.3. |
| The skill's instructions match what the apps write. | `MeetingNarrativeSkillTests` (4.3). |
| Plugin version bumped. | `test_plugin_manifest.py`. |
| Added: no fixture EarshotCore reads was lost in the move. | The existing meeting-folder tests pass at the new path (they throw on a missing file); V4. |
| Added: nothing else was deleted. | V3. |
| Added: no parity check passes vacuously. | The three generator scripts are gone; `frozen_fixtures.py` fails on an empty table or an unpinned frozen directory (`test_empty_table_fails`). |
| Added: no version or identifier changed. | V5. |

### 6.2 New tests

`apps/ci/test_frozen_fixtures.py` (each builds a temporary root with copies
of the needed files, then calls `problems(root)` or `main`):
- `test_repository_passes`: `problems(ROOT) == []`.
- `test_table_covers_the_frozen_files`: `FROZEN` has 27 entries, including
  the three `Fixtures/*.json`, `HARMONIZE`, and 23 under `FROZEN_DIRS[0]`
  with `.gitattributes` among them; every value is 64 lowercase hex.
- `test_harmonize_hash_is_the_contracts`: `FROZEN[HARMONIZE]` equals
  `cb48664528fca496e508ee32fa6029d16e72a9f6c3cb10056646e5a037829eb5`.
- `test_changed_byte_fails`: flip one byte in a copy of a meeting-folder
  file, and separately in `trim-prompt-cases.json`; one problem naming
  that path each.
- `test_missing_file_fails`.
- `test_unpinned_file_in_frozen_dir_fails`: add `extra.json`.
- `test_contract_quote_mismatch_fails`: change the hash in the copied
  contract.
- `test_empty_table_fails`: patch `FROZEN` to `{}`.
- `test_bad_usage_exits_2` (no `--check`, unknown flag).

`apps/ci/test_retired_cli.py` (temporary roots without `.git` use the
walk; one test uses a temporary `git init` root when `git` is available):
- `test_repository_passes`: `problems(ROOT) == []`.
- `test_each_pattern_is_caught`: one file with one sample line per
  pattern (including `` `tests/` ``, `install.sh`, `~/.config/earshot`,
  `earshot pending`, `EARSHOT_ROOTS`, `make check-cli`); exactly one
  problem per line, naming the right pattern.
- `test_near_misses_pass`: `/bin/bash`, `/usr/bin/python3`,
  `apps/ci/x.py`, `Tests/Fixtures`, `EARSHOT_BUNDLE_ID_PREFIX`,
  `EARSHOT_SKIP_SCALE_TESTS`, `earshot records`, `/usr/local/etc/earshot.conf`
  produce no problem.
- `test_exempt_paths_are_skipped`: a hit under `apps/steps/` and in
  `apps/contract/` gives no problem.
- `test_allowlisted_line_passes_and_stale_entry_fails`.
- `test_no_files_is_a_problem`.
- `test_git_root_reads_only_tracked_files`: an untracked file with a hit
  in a `git init` root is not reported; once `git add`ed it is.
- `test_undecodable_file_is_skipped`.
- `test_bad_usage_exits_2`.

`apps/ci/test_plugin_manifest.py`: 4.4.

`MeetingNarrativeSkillTests.swift`: 4.3. Each test would fail if the skill
dropped that token.

### 6.3 Removed and changed tests

- Removed: `RecordingPointerTests.cliPrintsTheSameLine` (read `bin/earshot`),
  `apps/ci/test_link_meeting_cli.py` (tested the CLI), the whole CLI suite
  (`tests/`, 123 shell tests and the Python tests). Deviations says why.
- Swift count: 2873 - 1 + 7 = 2879 expected in the main run's summary.
- No other existing test changes; `MeetingAudioTests.swift` changes in a
  comment only.

No fakes are needed. Tests use temporary folders and no sockets or sleeps.

## 7. Verification

### 7.1 In the sandbox

Run from the repository root.

- **V1.** `make check` exits 0. The output has "frozen fixtures match their
  pinned hashes" and "nothing names the retired command-line tool", and no
  "check-cli", "python compiles" or parity lines. Swift's summary reports
  about 2879 tests.
- **V2.** `make lint` fails when the step is undone in small ways (then
  restore with `git checkout -- <file>`): append a byte to
  `apps/contract/fixtures/harmonize.json`; append the line
  `` see `bin/earshot` `` to `apps/README.md` and `git add` it (then
  `git reset` and checkout).
- **V3, nothing else deleted.**
  ```
  BASE=$(git merge-base origin/apps HEAD)
  git diff --name-status --no-renames "$BASE" HEAD | awk '$1=="D"{print $2}' | sort > "$TMPDIR/deleted"
  { printf '%s\n' bin/earshot etc/earshot.conf install.sh python/earmark.py python/meetings.py \
      python/summarize.py python/transcribe.py tests/run.sh tests/test_bash.sh tests/test_python.py \
      tests/fixtures/harmonize.json apps/ci/trim_prompt_cases.py apps/ci/summary_reference.py \
      apps/ci/request_key_cases.py apps/ci/test_link_meeting_cli.py
    git ls-tree -r --name-only "$BASE" tests/fixtures/meeting-folder; } | sort > "$TMPDIR/expected"
  diff "$TMPDIR/expected" "$TMPDIR/deleted" && echo "deletions as planned"
  git diff --name-status --no-renames "$BASE" HEAD | awk '$1=="A"{print $2}' | sort
  ```
  The diff prints nothing; the added list is the 23 meeting-folder files
  at their new paths, `apps/contract/fixtures/harmonize.json`, the seven
  files of section 3 "Added", and this plan if not already on `apps`.
- **V4, moved bytes unchanged.**
  ```
  for p in $(git ls-tree -r --name-only "$BASE" tests/fixtures/meeting-folder); do
    n="apps/EarshotCore/Tests/Fixtures/meeting-folder/${p#tests/fixtures/meeting-folder/}"
    [ "$(git show "$BASE:$p" | sha256sum)" = "$(sha256sum < "$n")" ] || echo "DIFFERS $p"
  done
  [ "$(git show "$BASE:tests/fixtures/harmonize.json" | sha256sum)" = "$(sha256sum < apps/contract/fixtures/harmonize.json)" ] || echo "DIFFERS harmonize"
  sha256sum apps/contract/fixtures/harmonize.json
  ```
  No `DIFFERS`; the hash is `cb4866…829eb5`. Also `sha256sum` of the three
  `Fixtures/*.json` equals Findings 4.
- **V5.** `git diff "$BASE" HEAD -- apps/project.yml apps/Earshot.xcconfig 'apps/*/Support/*.plist' 'apps/*/Support/*.entitlements' apps/contract/api-v1.md .claude .github .gitignore samples images` prints nothing; section 2 of
  `apps/DESIGN.md` differs only by an operator note on decision 18, if
  the operator chose (a).
- **V6.** `grep -n "test\b\|tests/\|test_bash" apps/ci/ci.yml` shows no job
  named `test` and no `tests/`; `python3 -I -c 'import json; print(json.load(open(".claude-plugin/plugin.json"))["version"])'` prints `0.5.0`.
- **V7.** Read `README.md`, `ROADMAP.md`, `skills/meeting-narrative/SKILL.md`
  and the `LIVE-CHECKLIST.md` rows of 5.11 against this plan; no em-dash
  added (`git diff "$BASE" HEAD | grep '^+' | grep -c '—'` is 0); no real
  hostname, token, Team ID or prefix.

### 7.2 CI

On the pull request, before the sync, the old workflow runs: `test`
(vacuous, green), `lint` (the new checks), `core`, `apple` (compiles the
Shared panel-message change and runs the EarshotCore tests on macOS,
including `MeetingNarrativeSkillTests`). After the sync the new workflow
runs `lint`, `core`, `apple`. Merge only when every run on the head commit
is green.

### 7.3 Host action

The loop pauses with the pull request open. On the Mac, in the repo:

```
git fetch && git checkout apps-step-25-retire-cli && git pull
cp apps/ci/ci.yml .github/workflows/ci.yml && cp apps/ci/release.yml .github/workflows/release.yml && git add .github/workflows/ci.yml .github/workflows/release.yml && git commit -m "ci: sync from apps/ci (step 25)" && git push
```

Expected: a new run on the pull request with jobs `lint`, `EarshotCore
(linux)` and `apps (macOS, Xcode)` and no `tests (...)` job, all green.
If the sync is done after the merge instead (on `apps`), nothing goes red
in between, but no `v*` tag should be pushed until it is done.
The main session should add `release.yml` to the "Workflow files" bullet
of `apps/PLAN.md`'s Host actions.

### 7.4 On a device (UNVERIFIED in the sandbox)

- On the Mac, with the TestFlight or Xcode build after this step, choose
  Settings > meetings folder > Change (or run setup without a folder).
  Expected: the panel reads "Choose the folder where SoundMargin keeps your
  meetings. The usual place is ~/Notes/meetings."
- In Claude Code on the Mac, `/plugin` update, then `/meeting-narrative`
  on a call recorded by the Mac app. Expected: the narrative treats the
  user's label and `REMOTE` correctly and does not mention a command-line
  tool.
- If the operator removes the installed CLI with the README's three lines:
  `command -v earshot` prints nothing and SoundMargin still lists the
  archive.

## 8. Deviations

1. **`apps/DESIGN.md` edited by the planner** (not section 2): section 1
   says the CLI is retired and drops it from the names that keep "earshot";
   the footer sentence says why it keeps its words; 4.1, 4.2, 4.3 (step 22
   part), 4.5, 4.6, 4.8, 4.10, 4.12 and 4.13 describe the CLI's functions in
   the past tense without paths or commands and point at the frozen
   fixtures; 4.1 gives `harmonize.json`'s new path and hash; section 6
   names `release.yml` as a workflow source and adds "Frozen references" and
   "No path to the retired tool". The one remaining hit is decision 11's
   `earshot clean`, allowlisted.
2. **Decision 18** conflicts with doing this step before G5 (top of plan).
3. **A test is deleted** (`cliPrintsTheSameLine`) and an `apps/ci` test file
   (`test_link_meeting_cli.py`) is deleted although the conventions forbid
   deleting tests: both read files the brief removes. Their checks have no
   subject once the CLI is gone.
4. **Parity checks become hash pins.** `make lint` no longer proves the
   fixtures equal what the CLI computes; it proves they are unchanged since
   the CLI last generated them (their current content passed those checks on
   this branch).
5. **Files outside the brief's Build list** change: `apps/ci/app_name.py`
   (reasons), `apps/README.md`, `apps/RELEASE.md`, `apps/LIVE-CHECKLIST.md`,
   EarshotCore comments, the Shared panel message, and a new
   `apps/ci/release.yml`. Each is needed for "no file refers to a removed
   command or path", or keeps a release tag from failing.
6. **Exempt from the scan:** step plans, `apps/PLAN.md`, `apps/contract/`,
   `.claude/`, `.github/`. History is not rewritten; the criterion is
   worded as in 6.1.

## 9. Out of scope

- Updating `.claude/agents/*.md` (main session, after the merge, 5.2).
- Telling earmark the new `harmonize.json` path (main session).
- Flipping G5 or editing `apps/PLAN.md` status and Host actions.
- thinkkit's take-notes, which still looks for the CLI's config and
  suggests its command (a separate project).
- Removing the app's "CLI still recording" refusal.
- Anything on the user's machine: the README tells the user; nothing here
  runs there.
- Merging `apps` into `main` and tagging a release (the operator).

## Operator answers (2026-12-10)

Added by the main session.

1. **Decision 18: option (a).** The operator said on 2026-12-10: "At this
   point, you can retire the command line tool... I haven't used it in a
   week". On that word the main session added a dated note to decision 18
   in `apps/DESIGN.md` section 2 (quoting the operator, and saying the
   checks of gate G5 are still owed) and took G5 out of this step's
   dependencies in `apps/PLAN.md`. Both edits are already in the working
   tree and are the main session's, not the implementer's. The implementer
   makes no other change to section 2. The step is implemented as planned.
2. **The planner's `apps/DESIGN.md` edits** (sections 1, 4 and 6, see
   Deviations 1) are already applied in the working tree, carried over
   from the planner's run. The implementer checks them against the plan
   and does not apply them a second time.
3. **`apps/PLAN.md` Host actions** already names `apps/ci/release.yml`
   (main session). The status table is the main session's to change.
4. **This step was planned before steps 24z and 24aa merged.** They
   changed the share extension, the Mac recorder menu, `apps/DESIGN.md`
   4.3 and 4.18, and `apps/LIVE-CHECKLIST.md`. If any file list, line
   number or hash in this plan no longer matches the tree for that reason,
   the tree wins: re-derive it, and note it under a heading of your own.
5. **The host action** is given to the operator by the main session, which
   words it for the operator's own checkout. The plan's 7.3 text is not
   copied into any document a user follows.


## Implementer notes (step 25)

Added by the implementer.

1. **The old workflow equals `apps/ci/ci.yml`.** Finding 8 says they differ in
   `macos-latest` against `macos-26`. They do not: `git show
   HEAD:.github/workflows/ci.yml` and `apps/ci/ci.yml` (before this step's
   edit) are byte-identical, with jobs `test`, `lint`, `core`, `apple`. The
   conclusions of Finding 8 hold, checked against the workflow text:
   - `test` (ubuntu-latest and macos-26): the Python step runs `[ -d tests ]
     && ls tests/test_*.py`. A CI checkout has no `tests/` directory (git does
     not track empty ones), so it prints "no python tests". The bash step
     exits 0 on `[ ! -f tests/test_bash.sh ]`. Green, proves nothing.
   - `lint`: installs shellcheck and runs `make lint` from this tree: bash
     syntax and shellcheck of `apps/ci/*.sh`, the two new checks, the unit
     tests under `apps/ci`, `parse_swift.sh`, the apple, icon and name
     checks, the manifests. `retired_cli.py` uses `git ls-files` (checkout
     leaves a `.git`).
   - `core`: `apps/ci/check-core.sh`, which reads nothing removed (the
     fixtures moved under `Tests/Fixtures`).
   - `apple`: `apps/ci/check-apple.sh`, unchanged, compiles the Shared
     panel-message change.
2. **Test count.** 2905 Swift tests ran, not 2879: steps 24z and 24aa added
   tests after the plan's count. The new suite is
   `MeetingNarrativeSkillTests` (7 tests); `cliPrintsTheSameLine` is gone.
3. **Line numbers in `apps/LIVE-CHECKLIST.md`** had moved after 24z and 24aa;
   the edits were made by item id, not line number. Item 50's covered IDs
   (B8, L9, B6) appear nowhere else, so its line says "Not covered
   elsewhere." F11 and R13 had no `Covers:` line.
4. **Untracked bytecode caches** (`python/__pycache__`, `tests/__pycache__`,
   git-ignored) and the empty `tests/fixtures` directory are still on disk in
   this checkout. They are untracked and were not touched; a fresh clone has
   none of them.
5. **`test_retired_cli.py`** patches `ALLOWED` to empty in temporary roots
   (they hold none of the allowlisted lines) and uses the real list only in
   the repository test and the count test.
6. **V2 was run on a scratch copy** with `--root`, not on the working tree,
   because the checkout is the operator's and `git checkout` and `git reset`
   are not allowed here. A byte appended to `harmonize.json` gave exit 1
   naming the path; removed again, exit 0. A `bin/earshot` line in
   `apps/README.md` gave `apps/README.md:98: bin`, exit 1.
