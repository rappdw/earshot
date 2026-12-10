# earshot apps: build plan

The plan `/step` runs. The design is `apps/DESIGN.md`; read it first. Each step
below is a brief: what must be true when the step is done. How to build it is
the planner's job, written to `apps/steps/NN-<slug>.md`.

## Status

| Step | Title | Depends on | Status |
|---|---|---|---|
| 01 | Core package and transport seam | G0 | done |
| 02 | earmark client: transcriptions | 01 | done |
| 03 | earmark client: summaries | 02 | done |
| 04 | Job runner | 02, 03 | done |
| 05 | Meeting folder format | 01 | done |
| 06 | Library queries: list, pending, search | 05 | done |
| 06a | Run the library scale tests on their own | 06 | done |
| 07 | Meeting bundle | 05 | done |
| 08 | earmark client: two-channel calls | 04, 05, G1 | done |
| 09 | Settings, connection check, retention | 02 | done |
| 10 | Xcode project skeleton | 01 | done |
| 11 | Apple platform layer: transport, Keychain, file protection | 02, 10 | done |
| 12 | Setup and settings screens | 09, 11 | done |
| 13 | iPhone recording | 05, 12 | done |
| 14 | iPhone upload and transcript | 04, 13 | done |
| 15 | iPhone library, reading and summaries | 03, 06, 14 | done |
| 16 | iPhone sharing and audio retention | 07, 09, 15 | done |
| 16a | iPhone settings out of backup; debug exit switch | 16 | done |
| 17 | iPhone milestone: release runbook and device checklist | 16a | done |
| 18 | Mac capture spike | 10 | done |
| 18b | Capture spike: input selection | 18 | done |
| 19 | Mac recorder | 05, 12, 18, G3 | done |
| 20 | Mac transcription pipeline | 04, 08, 19 | done |
| 20a | Make the transcript race test match the guarantee | 20 | done |
| 21 | Mac library window | 03, 06, 20 | done |
| 22 | Mac pending backlog and bundle import | 07, 21 | done |
| 22a | App icons; Release builds without debug menus | 22 | done |
| 23 | Mac milestone: release runbook and device checklist | 22a | done |
| 24 | Family onboarding | 17, 23, G2 | done |
| 24a | Pre-sitting fixes: Mac Keychain group, iPhone title | 24 | done |
| 24b | `make check-apple` on Xcode 27 and with the wrong toolchain | 24a | done |
| 24c | Temporary folders on macOS 27 | 24b | done |
| 24d | iPhone record controls that fit | 24c | done |
| 24e | Meeting rows and playback | 24d | done |
| 24f | Context selector | 24e | done |
| 24g | Fake mktemp on macOS 27 | 24c | done |
| 24h | Token AutoFill | 24g | done |
| 24j | Transcript cleanup race | 24g | done |
| 24i | Mac library layout | 24j | done |
| 24k | Move a meeting to another context | 24i | done |
| 24l | iPhone title keyboard | 24k | done |
| 24m | iPhone upload waiting status | 24l | done |
| 24n | Mac call microphone | 24m | done |
| 24o | Call transcript from the mix | 24n | done |
| 24p | Transcribe a call again | 24o | done |
| 24q | Warm the summary model | 24p, G6 | done |
| 24r | Context folders: layout and keys | 24q | done |
| 24r2 | Context folders: the Mac app | 24r | done |
| 24w | Call microphone after Start | 24r2 | done |
| 24s | Move a context's earlier meetings | 24r2 | done |
| 24u | Links: earmark client and iPhone library item | 24q, G7 | done |
| 24v | iPhone share extension | 24u, G8 | done |
| 24t | End-of-call prompt | 24w | done |
| 24x | Name the apps SoundMargin, with the new icon | 24v | done |
| 24y | Offer the share extension when a link comes with other items | 24x | done |
| 24z | Share extension: take the link every host app hands over, and say what was received | 24y | done |
| 24aa | Mac: close the menu window on Record | 24t | done |
| 25 | Retire the command-line tool | 23, 24c | done |

Status is `todo` or `done`. A step is ready when it is `todo` and everything it
depends on is `done`. A step inserted later takes a letter suffix (`07a`) so
existing numbers never move.

## Gates

A gate is something outside the loop: another project's work, or a check only
the operator can make. Only the operator or the main session flips a gate, and
never as part of a step.

| Gate | What | Who | Status |
|---|---|---|---|
| G0 | Loop setup: `.github/workflows/ci.yml` matches `apps/ci/ci.yml` on `main`, the `apps` branch exists on `origin`, CI is green on it | operator, from the Mac | done |
| G1 | earmark ships `POST /v1/calls` and `GET /v1/whoami` (contract 1.2, earmark step 39); `apps/contract/api-v1.md` is replaced with the 1.2 text | earmark, then main session | done |
| G2 | earmark ships per-person tokens (contract 1.3, earmark step 40); `apps/contract/api-v1.md` is replaced with the 1.3 text | earmark, then main session | done |
| G3 | The step 18 spike records system audio and the mic from the sandboxed Mac app on a real Mac | operator | done |
| G4 | The iPhone section of `apps/LIVE-CHECKLIST.md` passes on a TestFlight build; narrowed by the operator on 2026-12-04 to the items passed in that sitting (see "G4 sitting record" in `apps/LIVE-CHECKLIST.md`) | operator | done |
| G4a | The iPhone checks deferred or failed in the 2026-12-04 G4 sitting (listed in "G4 sitting record") pass on a TestFlight build, after issues #48 to #53 are dealt with | operator | waiting |
| G5 | The Mac section of `apps/LIVE-CHECKLIST.md` passes on a TestFlight build | operator | waiting |
| G6 | earmark's `POST /v1/summaries/warm` (contract 1.4, earmark step 42, `e0ca8be`) is live on the Spark: `GET /v1/whoami` says `"1.4"` and the route answers 202. The 1.4 text is already in `apps/contract/api-v1.md`. The operator ran both requests on 2026-12-08 after rebuilding the image: `"1.4"` and 202. Step 24q (issue #54) depends on it | operator | done |
| G7 | earmark ships `POST /v1/links` (contract 1.5, agreed with earmark on 2026-12-08): on the Spark `GET /v1/whoami` says `"1.5"` and the route answers 202; `apps/contract/api-v1.md` is replaced with the 1.5 text. earmark shipped it as its step 43 (`ef8aecd`) and the text was vendored by #69. The operator redeployed the Spark and ran earmark's link check on 2026-12-08 (a YouTube video and an Apple Podcasts episode both transcribed) and said "flip G7". Steps 24u and 24v depend on it | earmark, then operator and main session | done |
| G8 | The App Group and the share extension's App ID are registered in the Apple developer portal and the provisioning covers them, following the section step 24u adds to `apps/APPLE-SETUP.md`. Step 24v waits on it | operator | done |

Status is `waiting` or `done`.

## Loop settings

| Setting | Value |
|---|---|
| Integration branch | `apps` |
| Protected branch | `main` (the loop never pushes to it or merges into it) |
| Gate command | `make check` |
| CI | required |
| Failed verify rounds before stopping | 4 |

`CI: required` means a step's pull request is merged only after every workflow
run for its head commit has passed.

## Host actions

Some things cannot be done from the sandbox. When a step needs one, the loop
pauses with the pull request open and gives the operator the exact commands.

- **Workflow files.** `.github/workflows/` is read-only in the sandbox.
  `apps/ci/ci.yml` is the source for `ci.yml` and, since step 25,
  `apps/ci/release.yml` for `release.yml`; when a step changes either, the
  operator runs, on the Mac, in the repo:
  `cp apps/ci/ci.yml .github/workflows/ci.yml && cp apps/ci/release.yml .github/workflows/release.yml && git add .github/workflows/ci.yml .github/workflows/release.yml && git commit -m "ci: sync from apps/ci" && git push`
- **Anything needing Xcode, a device, signing or TestFlight.** These are
  written into `apps/LIVE-CHECKLIST.md` and checked at gates G3, G4 and G5.

## Conventions for every step

- **The gate is `make check`** and it must pass with nothing loosened: no
  skipped, deleted or weakened test, and no existing test edited unless the
  brief names it.
- **Every acceptance criterion has a test that would fail if the behaviour
  were removed.** A test that only exercises a fake proves nothing.
- **EarshotCore is Foundation only.** It imports Foundation (and
  FoundationNetworking under `#if canImport`), nothing else. It builds with
  Swift 6.0 on Linux in Swift 6 language mode. Its tools version stays 6.0.
- **No third-party dependencies** anywhere.
- **Tests use no sockets and no sleeps.** The network is reached through
  `HTTPTransport` and time through an injected clock; tests pass fakes. Shared
  fakes live in one place in the test target.
- **The thin-shell rule.** Code under `apps/Shared`, `apps/iOS` and
  `apps/macOS` holds views, platform APIs and wiring. Behaviour that can be
  decided without a platform API lives in EarshotCore with a test.
- **The privacy and security rules** of `apps/DESIGN.md` section 5 hold in
  every step.
- **App-layer steps** cannot be compiled in the sandbox. CI's macOS job is
  their compiler. Each one names, in its plan's Verification section, what the
  operator must check on a device, and the verifier lists those as UNVERIFIED.
- **The command-line tool keeps working** until step 25. Files under `bin/`,
  `python/`, `tests/`, `etc/` and `install.sh` are not touched unless the
  brief names them.
- **Stay inside the step.** Leave later steps' work alone even when it would
  be easy to do now.
- **Prose** in docs and user-facing strings is direct and plain, with no
  em-dashes.

---

## Step 01: Core package and transport seam

**Goal.** The shared Swift package exists, builds and tests in the sandbox and
in CI, and has the two seams every later step uses.

**Build.** `apps/EarshotCore/` (Package.swift, Sources, Tests).

**Acceptance.**
- `apps/EarshotCore` is a Swift package, tools version 6.0, one library product
  `EarshotCore`, one test target, no dependencies, Swift 6 language mode.
- `make check` runs its tests and they pass; with a deliberately failing test
  `make check` fails.
- `HTTPTransport`: a protocol for sending one request (method, URL, headers,
  body as bytes or as a file to stream) and getting back status, headers and
  body. `Clock`: a protocol for now and for waiting. Both have documented fakes
  in the test target that record calls and return scripted answers.
- A typed error for earmark failures carrying the HTTP status (or none when
  there was no response) and earmark's `detail` text.
- No Apple-only import in the package. A test or script in the gate fails if a
  source file under `Sources/EarshotCore` imports anything but Foundation or
  FoundationNetworking.

## Step 02: earmark client: transcriptions

**Goal.** EarshotCore can submit one audio file for transcription, check the
job, fetch the transcript and delete the job, per `apps/contract/api-v1.md`
sections 1, 2, 5, 6, 9 and 10.

**Research.** `python/earmark.py` is the working reference.

**Build.** EarshotCore sources and tests.

**Acceptance.**
- Submit builds a `multipart/form-data` request with exactly the fields `file`,
  `initial_prompt` (when given) and `language` (when given), with a correct
  Content-Length, and can write the body to a file so a platform uploader can
  stream it. A test parses the produced body.
- The bearer token is sent on every request and appears in no error text.
- The glossary is trimmed to 1000 characters after stripping, keeping the tail
  at a word boundary, matching `trim_prompt` in `python/earmark.py` on the same
  inputs.
- Job view, transcript and delete decode the contract's section 12 examples,
  used as fixtures, and ignore unknown fields. An unknown `kind` or `stage`
  value decodes without error.
- Errors map to distinct cases a caller can switch on: 401, 404, 409, 410,
  413, 415, 422, 503 (with Retry-After) and no response. `detail` is kept.
- DELETE treats a repeated 200 as success.

## Step 03: earmark client: summaries

**Goal.** EarshotCore can request a summary and fetch it, per contract
sections 3, 7 and 8.

**Research.** `python/summarize.py` (`summarize_earmark`, `SYSTEM_PROMPT`,
`_FAIL_HINTS`).

**Build.** EarshotCore sources and tests.

**Acceptance.**
- Submit sends JSON with exactly `transcript` and `instructions`, unaltered.
- The default instructions are the same text as `SYSTEM_PROMPT` in
  `python/summarize.py`. A test in the Python suite or the Swift suite fails if
  the two drift apart.
- Instructions over 20000 characters are refused before any request.
- The summary result exposes `model`, `text` and `warnings`. `text` is carried
  verbatim.
- A failed summary job's `error` maps to a typed reason for each section 8
  prefix (does not fit the context, cut off, not configured), each with a
  one-line hint for the user, and to a generic reason otherwise.
- 503 on submit maps to "summaries are not set up on earmark".

## Step 04: Job runner

**Goal.** One resumable state machine drives a job from submit to stored
result, for transcriptions and summaries, and survives the app being killed at
any point.

**Research.** `run`, `submit_jobs`, `wait_jobs` and the state file handling in
`python/transcribe.py`; `summarize_earmark` in `python/summarize.py`.

**Build.** EarshotCore sources and tests.

**Acceptance.**
- State is a Codable value the caller persists (the `.earmark.json` and
  `.earmark-summary.json` files of the meeting folder). Reloading a saved
  state at any phase continues without uploading again.
- A request key covers the inputs (audio identity, glossary, language, or
  transcript and instructions). Changed inputs submit a new job.
- Polling uses the injected clock. No response, 502, 503 and 504 are retried
  up to a limit; 404 and 410 on the job or its result resubmit, at most three
  times, then fail.
- A `failed` or `skipped` job ends with its error and clears its saved id.
- The remote job is deleted only after the caller confirms the result is
  stored. A failed delete is reported and does not fail the run.
- The runner reports progress (phase, status, elapsed) through a callback, and
  can be cancelled between polls leaving a resumable state.
- Tests cover every branch above with the fake transport and clock.

## Step 05: Meeting folder format

**Goal.** EarshotCore reads and writes a meeting folder exactly as the CLI
does, so both can work on the same archive.

**Research.** `cmd_record` in `bin/earshot` (the `meeting.json` it writes);
`write_outputs`, `resolve_inputs`, `find_audio` and `fmt_ts` in
`python/transcribe.py`; the notes footer in `python/summarize.py`.

**Build.** EarshotCore sources and tests; fixtures under `tests/fixtures/`;
`tests/test_python.py` may gain tests that pin the same fixtures.

**Acceptance.**
- Folder names follow `YYYY-MM-DD_HHMMSS[_slug]`, with the CLI's slug rule.
- `meeting.json` written by the CLI decodes, and one written by EarshotCore
  has every field the CLI writes. Unknown fields survive a read and rewrite.
- `transcript.json` (`schema: 1`) and `transcript.md` produced from a fixed
  set of segments are byte-identical to what `write_outputs` produces from the
  same input. The expected files are fixtures, and a Python test produces them
  from `write_outputs`, so neither side can drift alone.
- Speaker labels follow DESIGN 4.2: the user's name or `YOU`, `REMOTE`, `ROOM`.
- `notes.md` is the summary text plus the CLI's footer line format.
- Audio is found as `.flac` or `.wav`, FLAC first.
- Every write is atomic (write to a temporary file, then rename).
- Contexts: a meetings root holds `business/` and `personal/`; a meeting's
  context is inferred from its path as `infer_context_from_dir` does.

## Step 06: Library queries: list, pending, search

**Goal.** EarshotCore answers the questions the library screens ask.

**Research.** `python/meetings.py` (`list`, `pending`, `grep`), and
`.earshot-ignore`.

**Build.** EarshotCore sources and tests.

**Acceptance.**
- List: every meeting under the roots, newest first, with title, date, mode,
  duration, context, whether it has a transcript and notes, and audio size.
- Pending: meetings with audio and no transcript, excluding those marked with
  `.earshot-ignore` unless asked. Marking and unmarking are provided.
- Search: a case-insensitive query over transcripts and notes, returning the
  meeting, the matching line, its timestamp and neighbouring lines.
- A folder that is not a meeting, or has unreadable JSON, is skipped and
  reported, never fatal.
- A scan of 2000 synthetic meetings completes within a bound the plan sets.

## Step 06a: Run the library scale tests on their own

Added by the orchestrator in dark mode on 2026-11-30, after
`LibraryScaleTests` failed CI's macOS job on PR #21 (scan 13.8 s against a
5 s bound, search 17.2 s against 10 s) while about 900 other tests ran in
parallel on the same runner. On Linux the same work takes about 0.6 s, and
the macOS times have grown with the suite (7.8 s, 11.4 s, then over 30 s
including setup). The bounds are not loosened.

**Goal.** The scale bounds measure the library code, not the runner's load.

**Build.** `apps/EarshotCore/Tests`, `apps/ci/check-core.sh`,
`apps/ci/check-apple.sh`.

**Acceptance.**
- The main `swift test` run, on Linux and on CI's macOS job, does not run the
  scale tests' timed work, and says so in its output (a skip with a reason,
  not a silent omission).
- Both scripts then run the scale tests alone, in a second `swift test`
  invocation filtered to them, with the bounds unchanged (5 s scan, 10 s
  search), and fail the script if they fail.
- The switch between the two runs is an environment variable read by the
  tests, documented in the scripts. With the variable unset, a developer's
  plain `swift test` still runs the scale tests (so nothing is hidden by
  default); only the scripts' main run sets it.
- No test is weakened, deleted or loosened.

## Step 07: Meeting bundle

**Goal.** One meeting travels as a single `.earshotmeeting` file and is
imported safely, per DESIGN 4.4.

**Build.** EarshotCore sources and tests.

**Acceptance.**
- Export writes a standard ZIP with stored entries holding the meeting's
  files, with audio included or left out. `unzip -t` accepts it (a test runs
  it when `unzip` is present), and the reader round-trips it.
- State files (`.earmark*.json`) and `.earshot-ignore` are never exported.
- Import refuses, before writing anything: an entry whose path leaves the
  meeting folder or is absolute, an unknown file name, a duplicate entry, a
  compressed or encrypted entry, a CRC mismatch, an entry or total size over
  limits the plan sets, and a missing or undecodable `meeting.json`.
- Import into a root that already has that meeting neither overwrites nor
  fails silently: it reports the collision and can import under a new name.
- The archive is written and read as a stream; a 500 MB audio entry does not
  need 500 MB of memory.

## Step 08: earmark client: two-channel calls

**Goal.** EarshotCore sends a call's two channels to `POST /v1/calls` and
stores the merged transcript. Needs gate G1.

**Research.** Contract 1.2 in `apps/contract/api-v1.md`;
`tests/fixtures/harmonize.json` (earmark runs the rule; the client does not).

**Build.** EarshotCore sources and tests.

**Acceptance.**
- Submit sends `near`, `far`, and the optional `initial_prompt`, `language`
  and `harmonize`, as the contract states.
- A call is refused with a plain message before any upload when the server's
  `api_version` (from `whoami`) is below 1.2 or unknown.
- The transcript's per-segment `channel`, its `channels` block and its
  `harmonize` block decode from the contract's examples.
- Stored `transcript.json` maps near to the user's label and far to `REMOTE`,
  and its `channels` block records transcribed, skipped (with earmark's
  reason) and `harmonized_drops`, in the shape `python/transcribe.py` writes.
- A skipped channel produces a warning the UI can show ("the call channel was
  silent").
- The job runner drives a call job with the same resume, retry and delete
  behaviour as step 04.

## Step 09: Settings, connection check, retention

**Goal.** The rules behind the setup screen and the retention sweep exist and
are tested.

**Build.** EarshotCore sources and tests.

**Acceptance.**
- Server URL validation: `https` only, a host, no credentials in the URL, no
  query or fragment; a trailing slash is normalized.
- Connection check: `/healthz` answers, then an authenticated request shows
  the token is accepted. Each failure has its own result: cannot reach, not
  earmark, TLS failure, token rejected. The authenticated request is
  `GET /v1/whoami`, falling back to `GET /v1/jobs/<random id>` when `whoami`
  is a 404 (a server older than contract 1.2), as DESIGN 4.1 describes.
  Neither creates anything on earmark. The result carries the token's label
  and the server's API version when the server gives them.
- A settings value (name, glossary, language, default context, retention
  days defaulting to 14) is Codable, with validation of the language against
  the contract's section 11 codes.
- Retention: given meetings and today's date, a pure function returns the
  audio files to delete: older than N days and transcribed. Untranscribed
  audio is never returned. Zero days means never delete.

## Step 10: Xcode project skeleton

**Goal.** Both apps exist as empty, sandboxed SwiftUI apps that link
EarshotCore, and CI builds and tests them.

**Build.** `apps/project.yml`, `apps/iOS/`, `apps/macOS/`, `apps/Shared/`,
`apps/ci/check-apple.sh`, `.gitignore`, `apps/README.md`.

**Acceptance.**
- `apps/project.yml` (XcodeGen) defines an iOS 26 app, a macOS 26 app, and a
  test target for each. The generated project is ignored by git.
- `apps/ci/check-apple.sh` installs XcodeGen if missing, generates the
  project, builds both apps without signing, and runs both test targets (the
  iOS one in a simulator). CI's `apple` job is green on the pull request.
- The bundle identifier prefix and the development team come from an
  untracked local config file, with placeholders in a tracked example.
- Both apps are sandboxed. Entitlements hold only what later steps need and
  never an iCloud, CloudKit or ubiquity key; a script in `make check` fails if
  one appears in any entitlements file or in `project.yml`.
- Each app has a privacy manifest declaring no tracking and no collected data.
- `apps/README.md` says how to generate, build and run each app on the Mac.

## Step 11: Apple platform layer: transport, Keychain, file protection

**Goal.** The platform pieces both apps share exist behind EarshotCore's seams.

**Build.** `apps/Shared/` and its tests.

**Acceptance.**
- A URLSession-backed `HTTPTransport` that streams file bodies, with caching
  and cookies off.
- A background upload wrapper on iOS that hands a prepared body file to a
  background URLSession and reports completion to the job runner after a
  relaunch.
- A Keychain token store: save, read, replace, delete. The item is
  device-only (`ThisDeviceOnly`), not synchronizable, readable after first
  unlock. A simulator test round-trips a token and asserts the attributes.
- Helpers that mark a file or folder excluded from backup and set its data
  protection class, with a simulator test that reads the attributes back.
- No token and no meeting text in any log call. Logging goes through one
  wrapper that a test can inspect.

## Step 12: Setup and settings screens

**Goal.** A first run asks for the earmark URL and token, proves them, and
stores them; settings can change them later. Both apps.

**Build.** `apps/Shared/` views and view models, tests.

**Acceptance.**
- First launch with no stored server shows setup. Save is possible only after
  the step 09 connection check passes, and each failure shows its own plain
  message.
- The token field is a secure field. After saving, the token is only in the
  Keychain; the settings screen shows that a token is stored, never its value,
  and offers Replace.
- Settings edits name, glossary, language, default context and retention
  days. On the Mac, setup also asks for the meetings folder with an open
  panel starting at `~/Notes/meetings`, and stores a security-scoped bookmark.
- A 401 from any later request routes the user back to the token screen.
- The view models are tested in the simulator with fake transport and a fake
  token store; decisions they make live in EarshotCore.

## Step 13: iPhone recording

**Goal.** The iPhone records a room to a meeting folder, reliably, for hours,
with the screen locked.

**Build.** `apps/iOS/`, tests, `apps/LIVE-CHECKLIST.md` items.

**Acceptance.**
- Record, pause and stop, with a title field, elapsed time and an input level.
- Audio is written as 16 kHz mono FLAC to `far_remote.flac` in a new meeting
  folder in the app container, with `meeting.json` (mode `in-person`).
- Recording continues with the app in the background and the phone locked
  (audio background mode). An interruption such as a phone call pauses, and
  recording resumes into the same meeting when it ends.
- A recording survives the app being killed: what was captured up to that
  point is a valid file and the meeting appears in the list.
- The meeting folder is excluded from backup and protected until first
  unlock.
- The microphone permission prompt has a plain usage string; denial shows how
  to enable it.
- Checklist items cover: a 2-hour locked-screen recording, an interrupting
  call, low storage.

## Step 14: iPhone upload and transcript

**Goal.** When a recording stops, it uploads on its own and the transcript
appears.

**Build.** `apps/iOS/`, tests, checklist items.

**Acceptance.**
- Stopping a recording starts the upload through the background session, on
  any network, with no further tap.
- The job runner's state is saved in the meeting folder. Killing the app
  during upload or polling and reopening it continues the same job.
- The meeting row shows a plain status: uploading with progress, waiting,
  transcribing, done, or failed with the reason and a Retry button.
- When earmark is unreachable, the recording waits and retries when the app
  is next active; nothing is lost.
- On success `transcript.json` and `transcript.md` are written with the
  `ROOM` label, the job is deleted on earmark, and a local notification says
  the transcript is ready if the user allowed notifications.
- The transcript screen shows timestamps and text, selectable, as plain text.

## Step 15: iPhone library, reading and summaries

**Goal.** The iPhone lists and searches meetings and makes a summary on
request.

**Build.** `apps/iOS/`, tests.

**Acceptance.**
- A list of meetings, newest first, with title, date, duration and status;
  search across transcripts and notes using EarshotCore's search.
- Summarize on a transcribed meeting starts a summary job; the row shows its
  status; the result is written to `notes.md` and shown.
- A summary failure shows earmark's reason with the step 03 hint.
- Summary text is rendered as text. Links in it are not tappable.
- A meeting can be renamed and deleted (with confirmation). Deleting removes
  its folder and deletes any job still on earmark.

## Step 16: iPhone sharing and audio retention

**Goal.** A meeting leaves the phone only by the user's hand, and old audio
is cleaned up.

**Build.** `apps/iOS/`, tests, checklist items.

**Acceptance.**
- Share offers two choices: "Send to earshot on a Mac" (a `.earshotmeeting`
  bundle, with a switch for including audio) and "Share as text"
  (`transcript.md` and `notes.md`).
- The share sheet excludes the activity types that send data to a service
  (mail, messages, social posting and the like) as far as the system allows;
  the plan lists exactly which. AirDrop and Save to Files remain.
- The exported file is written to a temporary location that is itself
  excluded from backup, and removed after the share completes or is cancelled.
- On launch and daily while active, the retention rule of step 09 deletes
  expired audio. The meeting then shows "audio removed"; transcript and notes
  are unaffected.
- Checklist items cover AirDrop of a bundle to a Mac and Save to Files.

## Step 16a: iPhone settings out of backup; debug exit switch

Added by the orchestrator in dark mode on 2026-12-01, from the step 17
planner's findings, choosing the recommended option for each.

1. **Settings in backups.** On the iPhone the earmark address, the user's
   name, the glossary, the language and the retention days are kept in
   `UserDefaults`, which iOS always includes in iCloud and Finder backups.
   That conflicts with DESIGN section 2 decision 1 (nothing off user-owned
   hardware). Meeting files and the token are already excluded.
2. **U9 has no faithful check.** Apple documents that only an app calling
   `exit()` imitates the system ending it during a background upload.

**Goal.** No earshot setting leaves the phone in a backup, and the background
relaunch check can be run faithfully.

**Build.** `apps/EarshotCore`, `apps/Shared`, `apps/iOS`, tests,
`apps/LIVE-CHECKLIST.md` items.

**Acceptance.**
- On the iPhone, every setting earshot stores (the server address, name,
  glossary, language, default context, retention days, and any other
  preference key in `PreferenceKey`, plus the retention sweep date and any
  other value step 12 to 16 code writes to `UserDefaults.standard`) lives in
  a file in Application Support that is excluded from backup and protected
  until first unlock, written atomically. Nothing earshot writes is left in
  `UserDefaults.standard` on the iPhone.
- A first launch after updating moves any values already in
  `UserDefaults.standard` into the file, then removes them from
  `UserDefaults.standard`. The move is safe to repeat after a kill.
- The Mac is unchanged (its preferences stay in `UserDefaults`; a Mac backup
  is the operator's own Time Machine).
- A debug-only switch (absent from Release builds) makes the iPhone app call
  `exit(0)` a set time after an upload starts, so U9 can be run as Apple
  describes. The checklist's U9 item uses it.
- No new entitlement, Info.plist key or background mode.

## Step 17: iPhone milestone: release runbook and device checklist

**Goal.** The operator can put the iPhone app on their phone through
TestFlight and run every device check.

**Build.** `apps/RELEASE.md`, `apps/LIVE-CHECKLIST.md`, `apps/APPLE-SETUP.md`,
`README.md`.

**Acceptance.**
- `apps/RELEASE.md` gives the exact steps to archive the iPhone app, upload
  it, and install it as an internal tester, including version and build
  number rules and what Apple receives.
- The iPhone section of `apps/LIVE-CHECKLIST.md` holds every UNVERIFIED item
  from steps 11 to 16, each as an action and an expected result, in an order
  the operator can run in one sitting. Items no longer true are removed.
- The checklist includes: no traffic to any host but earmark (how to check),
  and the meeting files absent from an iCloud backup.
- `README.md` describes the iPhone app and links the runbooks.
- The step ends by telling the operator that gate G4 is theirs.

## Step 18: Mac capture spike

**Goal.** Learn, on a real Mac, whether the sandboxed app can record all
system audio and the mic. Gate G3 records the answer.

**Research.** Core Audio process taps (`AudioHardwareCreateProcessTap`,
aggregate devices) and ScreenCaptureKit audio, their entitlements and usage
strings, and what the App Sandbox allows. Fetch Apple's documentation; do not
plan from memory.

**Build.** `apps/macOS/` (a capture component and a debug screen),
entitlements, `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- A capture component with one interface: start (call or in-person), stop,
  and two output files. The debug screen starts and stops it and shows levels
  for both channels.
- Call mode records the mic to `near_me.flac` and all system audio, excluding
  the app's own output, to `far_remote.flac`, both 16 kHz mono, sample-aligned
  to within the tolerance the plan sets.
- The plan states which API it chose and why, and the fallback if the
  operator's check fails.
- The app builds sandboxed in CI with the entitlements and usage strings the
  chosen API needs.
- The checklist has a G3 section: build and run, play a video, speak, stop,
  and what the two files must contain; plus what to report back if it fails.

## Step 18b: Capture spike: input selection

Added by the operator on 2026-11-30, during the G3 run. The operator works
with the lid closed (the built-in mic is off) and uses a USB webcam mic or
AirPods.

**Goal.** Let the G3 run choose the mic without changing System Settings, and
make the report say which devices were used.

**Build.** `apps/macOS/` (the capture spike and its capture component), the
Core report if needed, `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- The Capture Spike window has a Near input picker listing the current input
  devices, defaulting to the system default input. In-person mode uses the
  same picker for the room mic. The list follows devices being added or
  removed. If the chosen device is gone at Start, Start refuses with a clear
  message instead of recording from another device.
- Far stays all system audio (the process tap); there is no Far picker. The
  window shows the current output device for information.
- The report names the input device and the output device, and in Combined
  mode which device's clock drives the aggregate.
- The capture component takes the input device as a parameter; it no longer
  reads the default input itself.
- The checklist's step 18 section says "the selected input, and speakers the
  mic can hear (not headphones)" instead of the built-in speakers, and gains a
  short AirPods run without pings: Near has only the operator's voice, Far has
  the video, and "alignment was not measured" is the expected result for that
  run only.

## Step 19: Mac recorder

**Goal.** The menu-bar recorder: start and stop a call or in-person
recording into the meetings folder. Needs gate G3.

**Build.** `apps/macOS/`, tests, checklist items.

**Acceptance.**
- A menu-bar item shows idle or recording with elapsed time. Its menu starts
  a call recording or an in-person recording, with a title field and a
  context choice defaulting from settings, and stops it.
- While recording, the menu-bar item is visibly different, and stays so.
- Stop writes the meeting folder under the chosen context root through the
  security-scoped bookmark: `near_me.flac` and `far_remote.flac` for a call,
  `far_remote.flac` alone for in-person, and `meeting.json` with the CLI's
  fields (stop reason `manual`).
- Quitting or a crash during recording leaves valid audio files and a
  meeting the pending backlog finds.
- The microphone can be chosen in settings and defaults to the system input.
- A lost bookmark (folder moved or deleted) is detected and sends the user to
  choose the folder again, with the recording kept in the app container until
  then.

## Step 20: Mac transcription pipeline

**Goal.** A stopped recording is transcribed without a further click.

**Build.** `apps/macOS/`, tests, checklist items.

**Acceptance.**
- A call goes to `/v1/calls`, an in-person recording to
  `/v1/transcriptions`, with the glossary and language from settings.
- Job state lives in the meeting folder; quitting and reopening resumes.
- The menu-bar menu and the library show a plain status per meeting, with the
  failure reason and Retry.
- Results are written as step 05 and 08 define; the job is deleted on
  earmark; a notification says the transcript is ready.
- A skipped channel shows the "call channel was silent" warning on the
  meeting.

## Step 20a: Make the transcript race test match the guarantee

Added by the orchestrator in dark mode on 2026-12-01. On CI's macOS job,
`MacTranscriberRaceTests.aCLIWriterRacingTheCleanupNeverLosesItsJSON` failed
twice in a row on PR #32 (a step that does not touch it):
`transcript.json` was missing after an iteration (NSCocoaErrorDomain 260 at
line 244). It passes on Linux. Step 20 accepted one residual window (a CLI
writer already inside an in-place `open("w")` of our json when we rename it
aside); the test may be asserting that window too, or it may have found a
different loss on APFS.

**Goal.** The concurrent test asserts exactly what the design guarantees,
passes reliably on Linux and macOS, and any remaining loss on macOS is
understood.

**Build.** `apps/EarshotCore/Tests` (and `apps/EarshotCore/Sources` only if
a real defect is found), the step 20 plan's notes.

**Acceptance.**
- The failure is diagnosed from the code and Darwin's file semantics
  (`Data.write(to:)` without `.atomic`, `rename`, `link`, `unlink` on APFS):
  either it is the accepted residual, or it is a different loss, which is
  then fixed in the source with a test.
- The concurrent test asserts no lost CLI json for every writer timing the
  design guarantees, and does not assert the accepted residual. On failure
  it reports the iteration, the writer mode, the delay, whether md was
  blocked, and the folder's contents (including hidden files).
- It passes 30 runs in a row on Linux; CI's macOS job runs it.
- No other test is weakened; the deterministic race tests are unchanged.

## Step 21: Mac library window

**Goal.** The window where meetings are browsed, searched, read and
summarized.

**Build.** `apps/macOS/`, tests.

**Acceptance.**
- A sidebar of contexts, a list of meetings, and a detail view with
  transcript and notes; search across all meetings.
- Summarize, rename, delete (with confirmation), Reveal in Finder.
- "Copy recording pointer" puts the `**Recording**: <folder>/` line on the
  clipboard, as `earshot rec` prints it today for thinkkit's take-notes.
- Meetings made by the CLI, with `.wav` audio and older transcripts
  (including `REMOTE-N` labels), display correctly.
- Changes made on disk by another program appear without a relaunch.
- Transcript and summary text is shown as text; nothing in it is executable
  or a live link.

## Step 22: Mac pending backlog and bundle import

**Goal.** The last two CLI features: the pending walk-through, and receiving
meetings from the iPhone.

**Build.** `apps/macOS/`, tests, checklist items.

**Acceptance.**
- A Pending view lists untranscribed recordings with length and size, and
  offers Transcribe, Delete recording and Ignore for each, as
  `earshot pending` does. Ignore writes `.earshot-ignore`.
- A `.wav` recording from the CLI archive is converted to 16 kHz mono FLAC
  for upload without changing the original.
- The app registers the `.earshotmeeting` type. Opening one (from AirDrop,
  Finder or drag and drop) asks for the context, imports it through step 07's
  validation, and shows the meeting. A collision or an invalid bundle is
  explained, and nothing is written for an invalid one.
- Checklist items cover an AirDrop from the iPhone landing in the library.

## Step 22a: App icons; Release builds without debug menus

Added by the orchestrator in dark mode on 2026-12-01, from the step 23
planner's finding: neither app has an app icon or asset catalog, so App
Store Connect refuses both uploads, which blocks gates G4 and G5. Step 19
also left the Mac's Debug menu (the Capture Spike window) in Release builds.

**Goal.** Both apps can be uploaded to TestFlight, and a TestFlight build
shows no developer-only menus.

**Build.** `apps/project.yml`, an asset catalog per app (or shared), a
generator script if the icon is drawn by code, `apps/ci/`, tests.

**Acceptance.**
- Each app has an `AppIcon` in an asset catalog that Xcode compiles into the
  bundle, with every size App Store Connect requires for an iPhone app and a
  Mac app (checked against Apple's current documentation). The icon is a
  plain, original design (no third-party artwork, no trademarks), committed
  as image files; if a script draws it, the script is committed and the
  images are reproducible from it.
- A check run by `make check` fails if an app's icon set is missing or
  lacks a required size, and CI's macOS job confirms the built bundles
  contain their icons (`CFBundleIcons` / `CFBundleIconName` / the compiled
  `Assets.car`).
- In Release builds of the Mac app the Debug menu and the Capture Spike
  window are absent; Debug builds keep them. A test proves both.
- No new entitlement, and no change to the privacy manifests.

## Step 23: Mac milestone: release runbook and device checklist

**Goal.** The operator can install the Mac app through TestFlight and run
every Mac check.

**Build.** `apps/RELEASE.md`, `apps/LIVE-CHECKLIST.md`, `README.md`.

**Acceptance.**
- `apps/RELEASE.md` covers archiving and uploading the Mac app.
- The Mac section of the checklist holds every UNVERIFIED item from steps 18
  to 22, as actions and expected results, including: a real call recorded
  with both channels, a 2-hour recording, no traffic to any host but earmark,
  and the existing archive opening unchanged.
- `README.md` presents the Mac app as the way to use earshot, with the CLI
  marked as being retired.
- The step ends by telling the operator that gate G5 is theirs.

## Step 24: Family onboarding

**Goal.** A family member can be set up, and cut off, without touching
anyone else. Needs gate G2.

**Research.** earmark's per-person token documentation, once G2 is done.

**Build.** `apps/FAMILY-SETUP.md`, `apps/Shared/`, EarshotCore, tests.

**Acceptance.**
- `apps/FAMILY-SETUP.md` is a runbook for the operator: a WireGuard peer
  limited to earmark's address, the CA profile, the TestFlight invitation,
  issuing and revoking a token on the Spark, and what to tell the person.
- A revoked token (401) sends the user to the token screen with a plain
  message, and loses no local data. Entering a rotated token resumes work.
- A job the token may not read (404) is treated as lost and never retried
  forever.
- The settings screen shows whose token is stored, from `whoami`'s label.
- The setup screen can take the URL from a link or QR code the operator
  makes. The token is never in that link.

## Step 24a: Pre-sitting fixes: Mac Keychain group, iPhone title

Added by the main session on 2026-12-02 from the operator's decisions
(decide-with-me, 2026-12-02). Gates G4 and G5 are run on a TestFlight build
made after this step is merged.

**Goal.** The Mac app always carries a provisioning profile and can use the
data protection keychain from an Xcode run, and the iPhone title field does
not carry a title into the next recording.

**Build.** `apps/macOS/Support/EarshotMac.entitlements`,
`apps/ci/apple_config.py` and its tests, `apps/iOS/App/Recording/`,
`apps/iOS/Tests/`, `apps/DESIGN.md` 4.5 ("The Keychain item"),
`apps/RELEASE.md` section 6, `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- Operator decision 1 (2026-12-02): the Mac entitlements add
  `keychain-access-groups` with exactly one value, earshot's own Mac group
  (`$(AppIdentifierPrefix)` followed by the Mac app's bundle identifier as
  `apps/project.yml` builds it). The iPhone entitlements are unchanged. The
  token's Keychain item is unchanged: no access group named in code, never
  synchronizable, `AfterFirstUnlockThisDeviceOnly`, data protection keychain.
- `apple_config.py --check` allows `keychain-access-groups` only for macOS
  and only with that single value; any other value, a second value, or the
  key in the iPhone file fails. A test proves each. The signed-entitlements
  comparison accepts the value as Xcode expands it (the team prefix
  substituted) and nothing broader.
- Operator decision 2 (2026-12-02): after a recording stops (and after a
  recovered recording is finished, if the field could hold its title then),
  the iPhone title field is empty; the title still reaches the meeting. A
  test proves it, including that a title typed during recording is saved.
- `DESIGN.md` 4.5, `RELEASE.md` section 6 and the troubleshooting line on
  ITMS-90889, and the LIVE-CHECKLIST items that describe the Keychain
  outcome (Mac items 6, 7, 10) and the title carry-over (iPhone items near
  21 and 22) are rewritten for the new behaviour, with expected results the
  app can actually produce in the state earlier items leave.
- Operator decision 4 (2026-12-02): the command-line tool is not changed.
- `make check` and CI pass.

## Step 24b: `make check-apple` on Xcode 27 and with the wrong toolchain

Added by the main session on 2026-12-02 from the operator's decisions
(2026-12-02), after the operator ran `make check-apple` on their Mac.

**Findings.**
- With Xcode 27.2 (operator's Mac), the Release, ad-hoc signed EarshotMac
  build in `apps/ci/check-apple.sh` fails: `"EarshotMac" requires a
  provisioning profile`. Step 24a's `keychain-access-groups` is a
  restricted entitlement, and Xcode 27 refuses to sign it without a profile.
  CI passed only because its runner has Xcode 26.6; it will fail the same
  way when runners move to Xcode 27. Archive and Xcode runs with the
  operator's team are unaffected.
- With `xcode-select` pointing at the Command Line Tools, `swift test` on
  EarshotCore fails with a wall of `plugin for module 'TestingMacros' not
  found` errors, which does not say what to do.

**Goal.** `make check-apple` passes on Xcode 26 and 27 without a team or
secrets, keeps checking the signed Mac app's sandbox and entitlements, and
stops early with a clear message when the toolchain is the Command Line
Tools.

**Build.** `apps/ci/check-apple.sh`, `apps/ci/apple_config.py` and its
tests if needed, `apps/README.md`, `apps/RELEASE.md` / `apps/APPLE-SETUP.md`
where they describe `make check-apple`, `apps/DESIGN.md` section 7 if it
describes the check build.

**Acceptance.**
- Operator decision A (2026-12-02): for the Release, ad-hoc signed EarshotMac
  build only, `check-apple.sh` writes a temporary copy of
  `apps/macOS/Support/EarshotMac.entitlements` with `keychain-access-groups`
  removed (every other key unchanged), builds with `CODE_SIGN_ENTITLEMENTS`
  pointing at it, and compares the signed entitlements against that copy.
  The signed comparison still fails on a missing sandbox, an extra key or a
  changed value. The temporary file is outside the repository and removed
  on exit. The real entitlements file is not changed, and `make check`
  still requires it to hold exactly earshot's one group.
- A test proves the stripping keeps every key except `keychain-access-groups`
  and fails (or refuses) if the source lacks the sandbox key; if the
  stripping is done in `apple_config.py`, it has its own CLI mode with
  tests.
- Operator decision (2026-12-02): before any build, `check-apple.sh` stops
  with exit 1 and one message naming the fix when the active developer
  directory (`xcode-select -p`, or `DEVELOPER_DIR` if set) is the Command
  Line Tools, or when `xcodebuild -version` fails. The message gives
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` and the
  `DEVELOPER_DIR=… make check-apple` alternative. A test (bash or Python)
  covers the detection logic without needing a Mac.
- The docs that describe `make check-apple` say it needs Xcode (not the
  Command Line Tools) and that the check build signs without the Keychain
  group, with Mac LIVE-CHECKLIST item 7 as the place the group is checked.
- `make check` and CI pass.

## Step 24c: Temporary folders on macOS 27

Added by the main session on 2026-12-03 from the operator's decision
("go", 2026-12-03), after the operator ran `make check` on their Mac.

**Finding.** On macOS 27.2 (operator's Mac), `make check` fails in `lint`:
`test_parse_swift.ParseSwiftTmpdirTests.test_swiftc_gets_a_private_tmpdir`
reports the script's folder at `/var/folders/.../T/tmp.CEu0nQ9x84/tmp`
instead of inside the test's `TMPDIR`. The operator confirmed the cause:
`TMPDIR=/tmp/x mktemp -d` prints `/var/folders/.../T/tmp.6h18gqE26E`. On
macOS 27 a bare `mktemp` (no template) ignores `TMPDIR`. CI passes because
the test runs only in the Ubuntu `lint` job, where GNU `mktemp` honours
`TMPDIR` (corrected by the planner).

**Goal.** Every temporary file or folder the check scripts make honours
`TMPDIR` on macOS 26, macOS 27 and Linux, and `make check` passes on the
operator's Mac.

**Build.** `apps/ci/parse_swift.sh`, `apps/ci/check-apple.sh`,
`apps/ci/check-core.sh`, any other script under `apps/ci/` or the
`Makefile` that calls a bare `mktemp`, and their tests
(`apps/ci/test_parse_swift.py`, `apps/ci/test_check_apple.py`). Docs only
where they describe how these scripts make temporary files.

**Acceptance.**
- Every `mktemp` call in `apps/ci/` and the `Makefile` passes an explicit
  template under `${TMPDIR:-/tmp}` (for example
  `mktemp -d "${TMPDIR:-/tmp}/parse-swift.XXXXXX"`), a form GNU and BSD
  `mktemp` both accept. Files and folders are still removed on exit as
  today.
- `test_parse_swift.py` keeps its existing assertions unchanged (the
  private folder is inside the caller's `TMPDIR`, and the caller's
  `TMPDIR` is left empty). Do not loosen them.
- A new test fails if any script under `apps/ci/` or the `Makefile` calls
  `mktemp` without a template (a bare `mktemp` or `mktemp -d`). It must
  catch the old line in `parse_swift.sh`.
- `test_check_apple.py`'s assertion on the `TMP=` line is updated to the
  new form, not removed.
- On Linux the tests prove the template is honoured; macOS 27 behaviour is
  for the operator's Mac (LIVE-CHECKLIST: `make check` passes on macOS 27).
- `make check` and CI pass.

## Step 24d: iPhone record controls that fit

Added by the main session on 2026-12-03 from the operator's decision
("go, do 24d first", 2026-12-03), after the operator installed TestFlight
build 0.1.0 (1) and sent a screenshot of the main screen. Gate G4 is run
on a build made after this step.

**Finding.** On the operator's iPhone (iOS 27, TestFlight build 0.1.0 (1)),
the record panel in `apps/iOS/App/Recording/PhoneHomeView.swift`
(`controls`) shows Record, Pause and Stop as three `.bordered` buttons, each
a `Label` (icon and word), side by side in one `List` row. The row is too
narrow, so each word wraps letter by letter ("Re / co / rd", "P / a / u / s
/ e", "St / o / p"). While idle, the disabled Pause and Stop look almost the
same as the enabled Record. The input level bar shows while nothing is
recording, and a short stray separator sits under the elapsed time.

**Goal.** The record panel reads cleanly on an iPhone at every Dynamic Type
size, from the default up to the accessibility sizes: no label ever wraps
inside a word, and the only controls shown are the ones that can be used.

**Build.** `apps/iOS/App/Recording/PhoneHomeView.swift`, and
`RecorderModel.swift` only if the panel needs a derived state from it;
tests in `apps/iOS/Tests/`; `apps/LIVE-CHECKLIST.md` (iPhone items that
describe the panel, and a "Step 24d" section); `apps/DESIGN.md` where it
describes the iPhone record panel. The Mac app is out of scope.

**Acceptance.**
- While idle (nothing recording, nothing finishing), the panel shows one
  Record button and no Pause, Resume or Stop. While recording, it shows
  Pause and Stop; while paused, Resume and Stop; Record is not shown while a
  recording is in progress. The enabled and disabled rules (`canStart`,
  `canPause`, `canResume`, `canStop`) are unchanged, and a button that is
  shown but cannot be used (for example while finishing) is visibly
  disabled.
- No button label wraps inside a word at any Dynamic Type size: each label
  stays on one line, and at sizes where the words do not fit the buttons
  stack vertically or show icon-only with the word kept as the
  accessibility label (`ViewThatFits` or an equivalent). VoiceOver still
  reads "Record", "Pause", "Resume" and "Stop".
- The input level bar shows only while recording or paused.
- The stray separator under the elapsed time is gone.
- Every behaviour the existing checklist items rely on is unchanged: the
  title field, the microphone-denied text and Open Settings, the notice
  text, and the buttons' actions.
- A unit test covers which controls the panel shows in each recorder state
  (idle, recording, paused, finishing), from a value the view reads, so the
  rule is tested without rendering.
- LIVE-CHECKLIST: a "Step 24d" section has the operator check the panel on
  the iPhone at the default text size and at the largest accessibility size
  (Settings > Accessibility > Display & Text Size > Larger Text), idle,
  recording and paused, with no letter-by-letter wrapping; iPhone items
  that name the buttons still match.
- `make check`, `make check-apple` and CI pass.

## Step 24e: Meeting rows and playback

Added by the main session on 2026-12-03 from the operator's decisions
(2026-12-03: "go with the two deletes, and go for 24e and 24f"), made
while the operator used TestFlight build 0.1.0 (1). Gates G4 and G5 are run
on builds made after steps 24e and 24f.

**Findings.**
- On the iPhone, a row that turns Done cannot be opened until the list is
  reloaded (relaunch, a new recording, a rename or delete). The
  transcription model sets the status, but nothing calls
  `RecorderModel.refreshList()` when a transcript is written, so the row's
  `hasTranscript` stays false and its `NavigationLink` is not built.
- Neither app can play a recording back.

**Goal.** On the iPhone, tapping a row opens its transcript as soon as the
row says Done; a long press offers what can be done with the meeting,
including playing it; and both apps can play a meeting's audio from the
meeting screen, with the transcript's timestamps as a way to jump in it.

**Build.** The iPhone recordings list and meeting screen
(`apps/iOS/App/Recording/PhoneHomeView.swift`,
`apps/iOS/App/Library/MeetingScreen.swift`, the transcription and library
models), the Mac meeting detail (`apps/macOS/App/Library/`), shared logic
in EarshotCore where it is not UI, tests, `apps/DESIGN.md` (the sections
on the iPhone library, the Mac library and retention), and
`apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- When a transcript is written (and when a status changes in a way that
  changes what a row can do), the iPhone list reloads, so a Done row opens
  its transcript on the first tap with no relaunch. A test proves the
  reload happens on the transcript being written.
- Tap on a row that has a transcript opens the meeting screen (its
  transcript), as today. A row without one stays as it is.
- Long press on an iPhone row shows a menu, in this order: Open transcript
  (when there is one), Play recording (when the audio is still on the
  phone), Rename, Share, Delete recording, Delete meeting. Only actions the
  row allows today (`canEdit`) appear while a recording is in progress or
  saving. Swipe actions stay as they are (Delete, Rename, Share).
- Operator decision (2026-12-03): two deletes only.
  - **Delete recording** removes the meeting's audio files and keeps the
    transcript, summary and `meeting.json`, exactly as audio retention
    removes them (the row then shows "Audio removed"). It is offered only
    when the meeting has a transcript and audio and no transcription job is
    in flight, so a transcript is never lost.
  - **Delete meeting** is today's Delete (folder and earmark's copy).
  - Each asks for confirmation with a message that says what is removed
    and what is kept.
  - On the Mac, the library's row context menu gains Delete recording with
    the same rule and confirmation; Mac Delete is otherwise unchanged.
- Playback, both apps, on the meeting screen: play and pause, a scrub bar,
  elapsed and total time, skip back and forward 15 seconds. Only local
  files are played; nothing is fetched from earmark or any other host. A
  meeting whose audio is gone shows "Audio removed" in place of the
  player. A call recording with more than one audio file plays its
  channels together, in sync. Playback cannot start while a recording is
  in progress, and starting a recording stops playback. Leaving the
  meeting screen stops playback. On the iPhone, playback uses an audio
  session that does not disturb a recording's session rules, and stops
  when the app goes to the background (no lock-screen playback).
- Tapping a transcript line's `[HH:MM:SS]` time jumps playback to that time
  (and starts it if it was stopped). Long-press selection and Copy of the
  transcript text still work (iPhone checklist item 20).
- No new entitlement, background mode, network call or dependency.
- Tests cover the menu's actions per row state, the Delete recording rule
  (refused while a job is in flight or with no transcript; keeps the
  transcript, summary and `meeting.json`), and the time-to-seek mapping.
  App test code follows DESIGN.md's rule and does not import EarshotCore.
- LIVE-CHECKLIST: a "Step 24e" section for the iPhone and the Mac
  (Done row opens at once; long-press menu; each delete; playback,
  scrubbing, skip, timestamp jump; call recording channels together;
  record while playing), and existing items that describe rows or Delete
  still match.
- `make check`, `make check-apple` and CI pass.

## Step 24f: Context selector

Added by the main session on 2026-12-03 from the operator's decision
("go for 24e and 24f", 2026-12-03).

**Finding.** The Mac recorder window has had a "Save to" picker since
step 19 (Business, Personal, Meetings folder) that resets to the settings'
default after every Stop. The iPhone stores the default context setting and
ignores it, keeping every meeting in one folder with no context. (The first
version of this brief said the Mac could change context only in Settings;
that was wrong, and the operator chose option A on 2026-12-03.)

**Goal.** Both apps choose the context of the next recording on the main
screen.

**Build.** The iPhone record panel (`apps/iOS/App/Recording/`), the Mac
recorder window (`apps/macOS/App/Recorder/`), EarshotCore where the
meeting record and the bundle import read or write the context, tests,
`apps/DESIGN.md` (the sections on contexts, the iPhone meeting folder, the
meeting record and import), and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- A Business / Personal selector on the iPhone record panel (next to the
  title). The Mac recorder window keeps its three choices (Business,
  Personal, Meetings folder). On both, it sets the context of the next
  recording, starts on the settings' default at launch, keeps the last
  choice after Stop (unlike the title), and cannot be changed while a
  recording is in progress.
- Mac: the recording goes to the chosen context's folder, exactly as the
  default context routes it today.
- iPhone: the meeting stays in the one meetings folder; its context is
  written to its `meeting.json` as an optional field, shown on its row,
  and carried in a shared bundle. Readers (EarshotCore and the CLI's
  `python/meetings.py`) tolerate the field's presence and absence; a
  meeting without it behaves as today.
- Mac import of a bundle that names a context presets the save location to
  that context instead of the settings' default; a bundle without one
  keeps today's preset.
- Settings' Default context keeps its meaning (the selector's start).
- Tests cover the selector's start, persistence across recordings and lock
  while recording, the field round trip, old meetings without it, and the
  import preset. App test code does not import EarshotCore.
- LIVE-CHECKLIST: a "Step 24f" section for both apps, and existing items
  that describe the panel or import still match.
- `make check`, `make check-apple` and CI pass.

## Step 24g: Fake mktemp on macOS 27

Added by the main session on 2026-12-03 after the operator's `make check`
on macOS 27 failed (pasted output, 2026-12-03).

**Finding.** `apps/ci/test_parse_swift.py`,
`ParseSwiftWithMacOS27MktempTests.test_fake_ignores_tmpdir_without_a_template`
fails on the operator's Mac:

    AssertionError: False is not true : /var/folders/pg/.../T/tmp.KU9YOrx1wJ

The step 24c fake `mktemp` emulates a bare `mktemp` by running the real one
with `TMPDIR` set to the "elsewhere" folder. On macOS 27 the real `mktemp`
ignores `TMPDIR` without a template (the very bug 24c works around), so the
fake's bare call lands in `/var/folders/...` instead. It passes on Linux CI
because GNU `mktemp` honours `TMPDIR`. The scripts under test are fine.

**Goal.** The fake places a bare call in the "elsewhere" folder on every
platform, without relying on `TMPDIR`, so `make check` passes on macOS 27.

**Build.** `apps/ci/test_parse_swift.py` (and any sibling test that uses the
same `TMPDIR` trick for a bare `mktemp`, e.g. `test_tmp_templates.py` or the
check-core / check-apple tests, if they do).

**Acceptance.**
- The fake passes an explicit template under the "elsewhere" folder for a
  bare call (e.g. appending `@ELSEWHERE@/tmp.XXXXXXXXXX`), keeping `-d` and
  other flags, and still logs the call.
- The test still proves what it was for: a bare call lands in "elsewhere"
  and a templated call lands where its template says.
- A test or check shows the fake does not depend on `TMPDIR` for the bare
  case (for example, run it with a `TMPDIR` that points somewhere else and
  confirm the result is still in "elsewhere").
- No change to the scripts under `apps/ci/` that the tests exercise.
- `make check` and CI pass. LIVE-CHECKLIST: the operator re-runs `make check`
  on macOS 27.

## Step 24h: Token AutoFill

Added by the main session on 2026-12-03 from the operator's decision
("go, do 24h now", 2026-12-03), after asking for a Bitwarden selector to fill
the token on the setup screen.

**Finding.** The setup screen's token field (`apps/Shared/Sources/SetupView.swift`,
`tokenField`) is a `SecureField` with no AutoFill hint, so neither system
offers a password manager for it.

**Goal.** On both apps the token field offers the system Password AutoFill,
so the operator can pick the earmark token from Bitwarden (or whichever
AutoFill provider is enabled), with no password-manager code in the app.

**Build.** `apps/Shared/Sources/SetupView.swift`, `apps/DESIGN.md` (the
setup / token section), `apps/LIVE-CHECKLIST.md`, and a test if one can
observe the hint without importing EarshotCore in app tests.

**Acceptance.**
- The token field on iOS and macOS carries `.textContentType(.password)`
  (or the platform's equivalent). Its other modifiers stay
  (`privacySensitive`, no autocapitalization, no autocorrection).
- No new entitlement, no associated domains, no Bitwarden SDK or other
  dependency, no network call. The token is still stored only in the
  Keychain as today.
- DESIGN.md says the field accepts AutoFill, that there is no associated
  domain (so the provider shows a search, not a matched entry), and that a
  "Save password?" offer after Save should be declined unless the provider
  is the operator's own (saving to Apple Passwords would sync the token
  through iCloud Keychain, against the no-iCloud rule).
- LIVE-CHECKLIST: a "Step 24h" section for both apps: the key / AutoFill
  offer appears on the token field, picking a Bitwarden entry fills it,
  Save and the setup check succeed, and any "Save password?" offer is noted
  and declined.
- `make check`, `make check-apple` and CI pass.

## Step 24j: Transcript cleanup race

Added by the main session on 2026-12-03 from the operator's decision ("run
in the order you feel is appropriate", 2026-12-03), after CI on step 24h's
pull request (#44, run 47230358441) failed twice in code 24h did not touch.

**Finding.** `EarshotCore` test
`MacTranscriberRaceTests.aCLIWriterRacingTheCleanupNeverLosesItsJSON`
(`MacTranscriberRaceTests.swift:355` and `:357`) fails on the CI macOS job,
on both attempts:

    transcript.json is missing: iteration 321, writer atomicConcurrent,
    delay 122us, md blocked true, folder [".earmark.json",
    ".transcript.json.discard-<UUID>", "far_remote.flac", "meeting.json",
    "transcript.md"]
    a discard file was left: (same iteration)

The Mac transcriber's cleanup, racing a command-line writer that writes
`transcript.json` atomically, can move the writer's fresh `transcript.json`
aside into a `.transcript.json.discard-*` file and leave it there. That loses
the writer's transcript JSON: a real, if rare, data-loss bug, not only a test
flake. It had passed on every earlier run; the timing on the current runner
now hits it reliably enough to block every merge.

**Goal.** The cleanup never loses a `transcript.json` that another writer
placed, and never leaves a discard file, under any interleaving the test
explores (and the specific one above).

**Build.** The Mac transcriber's cleanup path in `EarshotCore` (find it from
the test), the race test only if it must be made deterministic for the
failing interleaving (never weakened), and `apps/DESIGN.md` if the cleanup's
documented rule changes.

**Acceptance.**
- The root cause is identified and stated in the plan, with the exact
  interleaving that loses the file.
- A deterministic test reproduces that interleaving (fails before the fix,
  passes after), in addition to the existing randomized race test, which
  stays with its iteration count and assertions unchanged.
- The fix keeps the existing guarantees the race suite and cleanup tests
  check (no stale JSON of ours left behind, the user's Markdown left alone).
- The randomized test passes many times in a row locally (state how many),
  and `make check` and CI pass.

## Step 24i: Mac library layout

Added by the main session on 2026-12-03 from the operator's reports on the
TestFlight Mac build 0.1.0 (3) (macOS 27.2.1) and decision ("run in the
order you feel is appropriate", 2026-12-03). Lettered before 24j but run
after it, because 24j had to unblock CI first.

**Findings** (operator screenshot and words, 2026-12-03):
1. The meeting pane's top is drawn under the window toolbar: the player's
   scrub bar and times (and the skip-15 button) show through behind the
   toolbar buttons, and the meeting header above the player is not visible
   at all. The pane begins at the Transcript / Notes picker.
2. The sidebar (All meetings, Business, Personal, Other, Pending) is also
   pushed up: "Other" and "Pending" sit under the traffic-light buttons and
   the rest are out of view. The operator: "I think the whole ui is
   scrolling up out of the viewport", and "the classifications (left
   section) mostly scroll out of viewport to who knows where".
3. Clicking a meeting makes the middle list appear to re-sort or jump, so
   "it gets super confusing what meeting (center section) the transcript
   (right section) is for". The library's order is `MeetingLibrary.newestFirst`
   (start time), which does not depend on selection, so the cause is to be
   found (a rebuilt list that loses its scroll position, a selection that
   changes identity, a rescan triggered by opening a meeting, or the layout
   bug above).
4. The meeting toolbar holds five actions (Summarize, Rename, Delete, Reveal
   in Finder, Copy Recording Pointer) plus search; at a normal window width
   the last one overflows into `>>` and the buttons crowd the content.

**Goal.** The Mac library window lays out within its viewport at any window
size from its minimum (820 x 520) up, and clicking a meeting never moves the
list or loses track of which meeting is open.

**Build.** `apps/macOS/App/Library/` (MacLibraryView, MeetingDetailView,
PlainTextView as needed), `apps/Shared/Sources/Playback/PlaybackControls.swift`
only if its layout causes it, EarshotCore only if the list model is the
cause, tests, `apps/DESIGN.md` (the Mac window section), and
`apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- The cause of findings 1 and 2 is identified in the plan (for example
  content placed under the toolbar or title bar, or a pane whose ideal
  height exceeds the window and overflows upward), and fixed so that the
  sidebar, list and meeting pane all start below the toolbar, with the
  meeting header and player fully visible, at the minimum window size and
  larger.
- The cause of finding 3 is identified. Selecting a meeting keeps the list
  order and its scroll position; the selected row stays visible and
  highlighted; the right pane's header shows that meeting's title. A test
  pins whatever can be pinned (for example the list model's order and
  identity are unchanged by selection, opening a meeting does not trigger a
  rescan that reorders).
- The meeting toolbar shows Summarize and one "..." (More) menu holding
  Rename..., Delete..., Reveal in Finder and Copy Recording Pointer, with the
  same enablement as today; the row context menu is unchanged.
- App test code does not import EarshotCore.
- LIVE-CHECKLIST: a "Step 24i" section: window at minimum size and larger,
  sidebar fully visible, header and player visible, click several meetings
  (list stays put, header matches the row), the More menu actions work.
- `make check`, `make check-apple` and CI pass.

## Step 24k: Move a meeting to another context

Added by the main session on 2026-12-03 from the operator's request ("I also
need to be able to change a meeting classification (right now they are all
'other')") and decision ("run in the order you feel is appropriate",
2026-12-03), with the proposal put to the operator that day.

**Finding.** A meeting's context on the Mac is the folder it is in: the
meetings folder itself ("Other"), `business/` or `personal/`. The operator's
existing meetings were recorded by the CLI into the meetings folder itself,
so all show under Other. The Mac app chooses the folder only for new
recordings (Save to) and imports; nothing moves an existing meeting.

**Goal.** On the Mac, the operator can move one or several meetings to
Business, Personal or Other from the library.

**Build.** EarshotCore (a mover beside `MacMeetingEditor`, and whatever the
library, pending jobs and playback need to follow a move), the Mac library
(`apps/macOS/App/Library/`: the row context menu and step 24i's More menu,
which is built from `MeetingMoreAction` for this purpose; multi-selection in
the list if not already supported), tests, `apps/DESIGN.md` (the context /
library / editing sections) and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- A "Move to" submenu with Business, Personal and Other (the meetings folder
  itself), in the row context menu and in the More menu; the meeting's
  current context is shown and disabled. It applies to every selected
  meeting when several are selected (the list allows multi-selection for
  this).
- A move renames the meeting's folder between the meetings folder,
  `business/` and `personal/`, keeping everything in it (audio, transcript,
  notes, `meeting.json`, `.earmark.json` and other job state). The optional
  `context` field in `meeting.json` (step 24f) is set to the new context, or
  removed for Other, so the field and the folder never disagree.
- Refused, with a reason shown and nothing changed, while the meeting is
  recording or staged, transcribing, summarizing, uploading, being shared,
  or being imported. A folder of the same name at the destination is
  reported and both are left alone (the import's collision rule). A partial
  multi-move reports which meetings moved and which did not.
- Anything keyed by the meeting's location (pending transcription or
  summary jobs, playback, the open detail, the selection) follows the move
  or is safely reset; a pending earmark job resumes rather than restarting.
  The selection follows the moved meeting.
- The sidebar counts and lists update after a move.
- The move is crash-safe: an interruption leaves the meeting in exactly one
  of the two places, never both and never neither (state how, e.g. a single
  `rename(2)` on the same volume, `meeting.json` written atomically after).
- iPhone: out of scope (it has one folder; its context is chosen at
  recording, step 24f).
- App test code does not import EarshotCore.
- LIVE-CHECKLIST: a "Step 24k" section: move one meeting Other to Business,
  several at once to Personal, back to Other; a refused move while
  transcribing; a name collision; the moved meeting still plays, shows its
  transcript and notes, and the old CLI still lists it.
- `make check`, `make check-apple` and CI pass.

## Step 24l: iPhone title keyboard

Added by the main session on 2026-12-04 from issue #50 (G4 sitting finding)
and the operator's request ("I think automatically dismissing keyboard on
record press is the one issue that impacts usability (I want to get this into
the hands of my family). run step on that issue").

**Finding.** On the iPhone main screen (`apps/iOS/App/Recording/PhoneHomeView.swift`),
the title field's keyboard is dismissed only by Return, which is not obvious.
After typing a title and tapping Record, the keyboard stays up over the
recordings list while recording.

**Goal.** The keyboard gets out of the way on the iPhone main screen.

**Build.** The iPhone app (`apps/iOS/App/Recording/`), tests, `apps/DESIGN.md`
(the iPhone recording screen section) and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- Tapping Record (and Pause, Resume, Stop) lowers the keyboard. This is the
  operator's priority.
- The title field's Return key reads "Done" and lowers the keyboard, as now;
  the typed title is kept.
- Dragging the list down lowers the keyboard (`scrollDismissesKeyboard`).
- A title typed while recording (step 24a, "Call test") still becomes the
  row's title; nothing else about the title rules changes.
- The Mac is unchanged.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes; LIVE-CHECKLIST gains a "Step 24l" section with the
  device checks.

## Step 24m: iPhone upload waiting status

Added by the main session on 2026-12-06 from issue #48 (G4 sitting, item 25
failed). The operator chose option (a) on 2026-12-06 ("3. go").

**Finding.** When earmark's API is down behind its reverse proxy, the proxy
drops the connection (`NSURLErrorDomain -1005`) instead of answering 502.
`nsurlsessiond` retries the background upload silently and never tells the
app, so the row shows "Uploading 100%" for as long as earmark is down. When
earmark returns, the retry succeeds (one `POST /v1/transcriptions`) and the row
reaches Done. No data is lost; only the status misleads.

**Goal.** Once every byte of an upload has been sent and no answer has arrived
for a while, the row says so honestly, for example "Uploading… waiting for
earmark's answer", instead of a frozen percentage.

**Build.** The iPhone upload status (`apps/iOS/App/`, and EarshotCore's status
texts if that is where they live), tests, `apps/DESIGN.md` (the iPhone upload
status texts) and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- While bytes are still being sent, the row shows the percentage, as now.
- After all bytes are sent with no answer for a threshold the planner picks
  and justifies (the operator said "a minute or two"), the row shows a
  waiting-for-answer text instead of "Uploading 100%". The text says nothing
  is lost and that earshot keeps trying; it does not ask the user to act.
- When the answer arrives, the row moves on exactly as now (Done, or the
  existing error texts). No upload is cancelled, restarted or duplicated: the
  background session and its retries are untouched.
- The state survives the app being relaunched while the upload is still in
  `nsurlsessiond` (the row does not fall back to "Uploading 100%" for the
  whole threshold again if the time is known).
- No health check before handing an upload to iOS (that was option (b), not
  chosen). No new network calls.
- The Mac is unchanged.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` iPhone item 25 is rewritten to
  the new behaviour, and a "Step 24m" section lists the device checks.

## Step 24n: Mac call microphone

Added by the main session on 2026-12-06 from an operator report. The operator
chose option C on 2026-12-06 ("go C").

**Finding.** The operator recorded a call on the Mac in Call mode. earshot's
Microphone setting was "System default (MacBook Air Microphone)", but the call
app was using the webcam's microphone, so earshot's near channel did not carry
the operator's voice and the meeting had only the remote side. The operator
moves between workstations with different webcams, so neither a fixed device
in earshot's Settings nor the macOS default input is a fix: a fixed device is
missing a third to half of the time, and a chosen device that is not
connected refuses the recording (step 19).

**Goal.** In Call mode, earshot records the microphone the call is using,
without the operator choosing it.

**Build.** The Mac app (`apps/macOS/App/Recorder`, `apps/macOS/App/Capture`,
Settings), EarshotCore where the choice logic can live and be tested on
Linux, tests, `apps/DESIGN.md` (the Mac microphone and capture bullets) and
`apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- The Microphone setting gains "Automatic (the call's microphone)", which is
  the default for a new install and for anyone whose setting is absent (today
  "System default"). The existing choices ("System default" and a named
  device) stay and behave as now.
- With Automatic, at Start of a Call-mode recording, earshot records the
  input device that another process is using for input at that moment
  (Core Audio's process objects or device "running somewhere" state; the
  planner picks and justifies the mechanism). earshot's own process does not
  count.
- If no other process is using an input, earshot records the system default
  input and the recording screen says so in one line, naming the device (for
  example "No call microphone found; recording MacBook Air Microphone").
- If more than one input is in use by other processes, earshot picks one by
  a rule the planner states and tests, and the same one-line notice names the
  device it chose.
- The device chosen is what `meeting.json`'s `near_device` names, as now.
- In-person mode is unchanged (it records the chosen or default microphone).
- A switch of microphone by the call app during the recording is not
  followed; the device picked at Start is kept. DESIGN.md says so.
- No new entitlement and no new permission prompt. If the mechanism needs
  one, the planner stops and asks the operator. Nothing about other apps
  (their names or ids) is stored, logged or sent; only the chosen device's
  name is shown and written to `near_device`.
- **Silence warning** (operator, 2026-12-06: "yes, add the silence warning
  to 24n"). In a Call-mode recording, if the near (microphone) channel has
  been effectively silent for the first 30 seconds (the planner picks and
  justifies the level, consistent with earmark's -70 dBFS silence skip),
  the recording screen shows a warning while recording continues, naming
  the device being recorded and saying the operator's side is not being
  heard. It clears if sound arrives. Recording is never stopped or switched
  by the warning. In-person mode shows no such warning.
- The iPhone is unchanged.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes; LIVE-CHECKLIST gains a "Step 24n" section with the Mac
  checks (a call on a webcam microphone with Automatic; Record before the call
  starts; two inputs in use; the silence warning with the MacBook lid closed;
  In-person unchanged; a named device unchanged).

## Step 24o: Call transcript from the mix

Added by the main session on 2026-12-07 from an operator report and a trial
on four of the operator's calls. The operator read the trial output and said
"That reads right, go with step 24o" (2026-12-07).

**Finding.** Without headphones the microphone hears the call through the
speakers, so the remote people's words are transcribed on both channels and
appear twice, once wrongly under the operator's name. earmark's harmonize
rule (contract section 14) misses most of them: earmark returns lines of
about 30 seconds, cut differently on each channel, so a near line rarely
lines up with the far lines it repeats. Measured on the operator's calls:

- 83 to 89% of the words on the near channel were word-for-word runs of the
  far channel's text.
- The echo in the microphone is about as loud as the operator's own voice.
- Subtracting the echo from the microphone audio removed only about 9 dB,
  whatever the settings, so cleaning the audio is not an option.
- Dropping whole near lines is too coarse (a line often holds both echo and
  the operator), and removing matched words from near lines left remote
  words under the operator's name at turn changes.

The operator then proposed transcribing the audio as it plays back (both
channels together). In that mix every word is spoken once. A trial that took
the words from the mix and the labels from a comparison with the far
transcript read right on all four calls.

**Goal.** A call transcribed by the Mac app carries every spoken word once,
labelled with the operator's name (or `YOU`) or `REMOTE`.

**The design (pinned by the trial).** The reference is
`samples/reference/reference.py` (not committed; the planner restates the
whole rule in the step's plan and in `apps/DESIGN.md`, so the repo does not
depend on it). Its constants and tie-breaks are part of the design.

1. **What is uploaded.** A call still goes to `POST /v1/calls` as one job.
   `far` is the call audio, as now. `near` is the **mix**: the microphone
   file and the call-audio file added sample by sample at 16 kHz mono, the
   shorter one padded with silence; if the sum's peak is above 0.98 of full
   scale the whole mix is scaled so its peak is 0.98. `harmonize` is sent as
   `false`. The mix is a temporary file handled like step 22's converted
   uploads (written outside the meeting folder, removed when the submit
   ends, swept when left over). The meeting folder's audio is only read.
2. **The labels.** EarshotCore turns earmark's answer into the transcript:
   - The words and their order come from the `near` segments (the mix).
     The `far` segments are used only to decide labels and are not shown.
   - Text rule, exactly as `label_line` and `anchors` in the reference: per
     mix line, the far words are those of far lines within 10 s of it; the
     line's words are matched to them as in-order common runs of at least 3
     normalized words (contract section 14's normalization), chosen to
     maximise matched words with the reference's tie-breaks. Matched words
     are `REMOTE`. An unmatched run is the operator's only if it has at
     least 3 words and the audio shows enough local sound around its
     estimated time (at least 0.5 s and 0.12 s per word, within 2 s either
     side); otherwise it is `REMOTE`. A line with no matched words at all is
     the operator's when the audio shows local sound in it. A matched run
     of fewer than 5 words between two of the operator's runs is the
     operator's. A token with no letters or digits follows the token before
     it.
   - Audio referee, as `local_evidence` in the reference: 512-sample Hann
     frames every 256 samples, 16 mel-spaced bands from 150 to 7000 Hz; the
     echo's power in each band is predicted from the call audio's band
     power over 24 delayed frames with non-negative weights fitted to the
     recording itself (per 60 s block, with the reference's robust refit and
     fallbacks); a frame is local sound when the microphone's smoothed
     power is over 10 times its noise floor and over 6.3 times the predicted
     echo. This part is tested for behaviour on generated signals, not for
     equality with the reference's numbers.
   - Each run of one label within a line becomes a transcript segment. Its
     start and end are the line's times interpolated by token position. The
     operator's runs are labelled with the name from settings or `YOU` and
     carry `channel` `near`; `REMOTE` runs carry `channel` `far`, so
     existing readers of `transcript.json` keep working.
   - `transcript.json` records that the call was transcribed from the mix
     in a new optional field that older readers ignore (the planner names
     it). `harmonized_drops` is 0.
3. **When the audio cannot be analysed** (a file cannot be decoded, or is
   too short), the labels come from text alone (the reference's `local is
   None` branch: an unmatched run of 8 words or more is the operator's),
   the transcript says so in one warning line, and the transcription never
   fails for this reason.
4. **Silent channels.** A call whose microphone file is silent by earmark's
   rule (contract section 14, measured by earshot on the file) still shows
   "Your microphone was silent."; every word is then `REMOTE`. A call whose
   call audio earmark skips still shows "The call channel was silent.";
   every word is then the operator's.
5. **Jobs.** The request key of a mix job differs from the key of a job
   submitted the old way, is stable across a relaunch, and changes when
   either source file changes. An answer to a job submitted the old way is
   never labelled as if its `near` were the mix; the planner states what
   happens to such a job found at launch.

**Build.** EarshotCore (the mix arithmetic, the text rule, the audio
referee with a Foundation-only FFT, the transcript assembly, the request
key), the Mac app's transcription pipeline (`apps/macOS`, decoding with
AVFoundation, the temporary mix file), tests, a fixture generator
`apps/ci/call_labels.py` in the style of `apps/ci/request_key_cases.py`
(standard library only, `--check` run by `make lint`, the text rule only)
with its fixture under `apps/EarshotCore/Tests/Fixtures/`, `Makefile` (the
lint line), `apps/DESIGN.md` and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- A Mac call is submitted as point 1 says: one `/v1/calls` job, `near` the
  mix, `far` the call audio, `harmonize` `false`. Tests pin the mix
  arithmetic (sum, padding, the 0.98 peak rule, no change when the peak is
  lower) and that the meeting folder is not written to.
- The text rule matches the reference on a committed fixture of invented
  sentences (no words from any real meeting): all-remote lines, a line that
  is all the operator's, a line with both, one- and two-word differences
  between the transcripts, a longer unmatched run with and without local
  sound, a short matched run inside the operator's turn, a number written
  differently on the two channels, punctuation-only tokens, a far line
  outside the 10 s window, a line with no far words nearby, empty text, and
  the text-only branch. The fixture is generated by
  `apps/ci/call_labels.py`, and `make lint` fails when the two disagree.
- The audio referee, on generated signals: a stretch where the microphone
  holds only a delayed, filtered, reverberant copy of the call audio is not
  local sound (at least 90% of its frames); a stretch of microphone sound
  with the call audio quiet is local sound (at least 90% of its loud
  frames); the result holds when the echo's level changes half way through
  and when the delay is anywhere from 0 to 150 ms. With no echo at all
  (headphones) the operator's speech is local sound.
- Assembly: every token of every mix line appears exactly once in the
  transcript, in order; no far text appears; segment times never run
  backwards within a line; the labels, `channel` values, the new field and
  `harmonized_drops` are as point 2 says. `transcript.md` follows.
- Points 3, 4 and 5 each have tests.
- In-person recordings, the iPhone, the command-line tool, the contract and
  `tests/fixtures/harmonize.json` are unchanged. Meetings already
  transcribed are not touched (step 24p).
- Nothing new is logged or sent: no transcript words, no file names beyond
  what is logged today. The labelling runs off the main actor.
- **Samples check.** A test that runs only when the environment variable
  `EARSHOT_LABEL_SAMPLES` names a folder (and passes at once otherwise, so
  CI and `make check` are unaffected) reads each
  `<folder>/<name>/{near_me.wav, far_remote.wav, answer.json}` (16 kHz mono
  16-bit WAVs and a call answer whose `near` segments are the mix's), runs
  the audio referee and the labels, and prints per call the number of mix
  words, the operator's words, and each of the operator's runs as a time
  and a word count. It prints no words. The main session runs it on the
  operator's samples and compares with the reference; agents do not read
  the sample transcripts.
- App test code does not import EarshotCore.
- `make check` passes; DESIGN.md's call sections (4.2's transcript and
  request-key paragraphs and the Mac transcription section) say what is
  uploaded and how labels are made; LIVE-CHECKLIST gains a "Step 24o"
  section (a call without headphones reads once with right labels; a call
  with headphones; a silent microphone; a silent call; a relaunch during
  the job; how long labelling an hour-long call takes).

## Step 24p: Transcribe a call again

Added by the main session on 2026-12-07 with step 24o. The operator asked
that recordings made before step 24o can be fixed too.

**Goal.** A call the Mac transcribed the old way (two channels, with
duplicated words) can be transcribed again from the mix, from the audio the
Mac kept.

**Build.** EarshotCore (which meetings qualify, the backup rule), the Mac
library (`apps/macOS`), tests, `apps/DESIGN.md`, `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- A call meeting on the Mac that has both channel files and a transcript
  not made from the mix (step 24o's field is absent) offers "Transcribe
  Again" in its row menu and on its meeting screen. Other meetings do not
  offer it. If the library allows a multiple selection, the action applies
  to every qualifying meeting in it; if it does not, the planner says so
  and asks the operator whether a "transcribe all earlier calls" action is
  wanted.
- Choosing it asks for confirmation in plain words that say what is kept
  and what is replaced. On confirm, the old `transcript.json` and
  `transcript.md` are kept in the meeting folder under names the library
  ignores (never overwriting an earlier kept copy), and the meeting goes
  through step 24o's route like a pending call. Until the new transcript
  arrives the meeting shows the usual transcribing status, and a failure
  leaves the old transcript in place and readable.
- `notes.md` is not deleted. The meeting screen says in one line that the
  summary was written from the earlier transcript, until Summarize is run
  again. The planner checks what else hangs off the old transcript (edits,
  search) and the confirmation names anything the operator would lose.
- No audio leaves the Mac except to earmark, as in every transcription.
- The iPhone and in-person meetings are unchanged. App test code does not
  import EarshotCore.
- `make check` passes; LIVE-CHECKLIST gains a "Step 24p" section.

## Step 24q: Warm the summary model

Added by the main session on 2026-12-08 from issue #54, agreed with earmark
on 2026-12-04. The operator said go on 2026-12-08, after gate G6 passed, and
added the third trigger below the same day ("add it"): the model unloads 10
minutes after its last use, so for a long recording a request sent at submit
can be wasted by the time the transcript is back.

**Finding.** On the Spark the summary model unloads 10 minutes after its last
use. Loading it again takes about 80 seconds; a summary with it loaded takes
about 2.5 seconds. Contract 1.4 adds `POST /v1/summaries/warm`
(`apps/contract/api-v1.md` section 18), a hint that asks earmark to have the
model loaded.

**Goal.** By the time the user taps Summarize, the model is usually loaded,
because the app asked for it earlier. Nothing the user sees changes except
the wait.

**Build.** EarshotCore's earmark client (the warm call and a rule for when to
send it), the iPhone and Mac places that submit a recording and open a
meeting, tests, `apps/DESIGN.md` (4.1 and the sections for the screens
touched) and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- The app sends `POST /v1/summaries/warm` with no body (1) when a recording
  is submitted for transcription (iPhone upload start; every Mac submit,
  Transcribe Again included), (2) when the user opens a meeting that has
  a transcript and no summary, and (3) when a transcript arrives from
  earmark while the app is running. For (3) the app is not woken or kept
  running for the purpose: if the transcript is picked up at a later
  launch, no warm call is owed for it.
- It is fire-and-forget: one request, no retry, and nothing waits on it. The
  upload, the transcription and the meeting screen behave exactly as they do
  now whether the call succeeds, fails or never returns.
- Every outcome is ignored apart from one fixed log line: 202 with any
  `state` string (known or not), 401, 503, any other status, and any
  transport error. No text is shown and no notification is posted.
- It is skipped when earmark's `api_version` from `GET /v1/whoami` is below
  1.4, missing or unreadable. The planner decides how the version is known
  (kept from the connection check, or asked for) and justifies the number of
  extra requests; a warm call never costs more than one `whoami`.
- At most one warm call per 2 minutes per device, whatever triggers it. The
  planner decides whether that limit survives a relaunch and says why.
- Only the bearer token is sent. No transcript, title, length, meeting name
  or folder name goes in the request, and none goes in the log line.
- Summaries still happen only on a Summarize tap (DESIGN decision 15). The
  warm call never starts a summary, and Summarize does not wait for it.
- On the iPhone the warm call is an ordinary request, separate from the
  background upload session, and changes nothing about that session.
- No new entitlement, no new dependency.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24q" section
  with the device checks, including one that shows a summary tapped soon
  after a submit does not wait for a model load.

## Step 24r: Context folders: layout and keys

Added by the main session on 2026-12-08 at the operator's request ("we need
to specify directory per type of call/recording"; "per context anywhere on
disk, just for business and personal now, possibly my own named types in the
future"). The operator decided the open points the same day: meetings left
in an earlier folder stay in the library until moved, and decision 10 in
`apps/DESIGN.md` section 2 was amended by the main session on the operator's
word. The bulk move is step 24s, not this step.

**Goal.** On the Mac, Business and Personal each have a folder the user can
choose anywhere on the Mac. New meetings of a context go to its current
folder. A folder the context had before stays in the library, with its
meetings, until they are moved.

**Build.** EarshotCore (settings, the library scan and its keys, and every
rule that names `business/` or `personal/`), the Mac app (Settings, the
record panel, library, pending, search, move, import, Transcribe Again),
tests, `apps/DESIGN.md` (section 4 only), `apps/APPLE-SETUP.md` and
`apps/LIVE-CHECKLIST.md`.

**Split (2026-12-08).** The planner found the step too wide to verify safely
as one (about 20 EarshotCore files and 15 app files) and proposed two steps;
the main session adopted that. The plan for both is
`apps/steps/24r-context-folders.md`.

- **Step 24r is Part A of that plan:** the layout, the keys, the stored
  list, the choosing rules and refusals, the per-context delivery, and the
  layout-taking forms of every Mac core type, all in EarshotCore.
- **Step 24r2 is Part B:** the Mac app.

**Acceptance for step 24r alone.**
- EarshotCore holds everything Part A lists, with tests that fail without
  it.
- The Mac app still passes the meetings folder, so users see no change. On
  the default layout the keys, markers, preferences and files are byte for
  byte what they were, and no existing test is edited (or the plan names
  each one and why).
- `apps/DESIGN.md` section 4 describes the contracts Part A pins and says
  plainly which of them the app does not reach until step 24r2.
- No folder path is logged. No new entitlement, no new dependency.
- `make check` passes. Step 24r owes no device checks of its own.

**Acceptance for steps 24r and 24r2 together.**
- The Mac's Settings shows a folder for Business and one for Personal, each
  with a Choose button. They default to `business/` and `personal/` inside
  the meetings folder.
- An install that never chooses sees no change: the same folders, the same
  stored settings and state files, the same behaviour in every screen, and
  nothing is rewritten on upgrade. The existing tests for the default
  layout pass unchanged, or the plan names each one it must change and why.
- A chosen folder is kept as a security-scoped bookmark, as the meetings
  folder is. No new entitlement.
- After a choice, the context's current folder is where its new meetings
  go: recordings from the Save to picker, bundle imports, and Move to
  Context.
- The folder the context had before becomes an earlier folder of that
  context and stays in the library. Its meetings are listed under that
  context and work in place: read, search, the pending list and transcribe,
  Transcribe Again, Summarize, rename, delete, Delete Recording and
  playback. Changing the folder again keeps every earlier folder that still
  holds meetings.
- The library reloads on changes in a current or an earlier folder, as it
  does for the meetings folder and its two subfolders now.
- An earlier folder that holds no meetings is dropped from the list by
  itself, with no file touched. An earlier folder that cannot be reached is
  not an error in the library: Settings shows one line naming it, with a
  Remove button that only forgets it.
- Move to Context sends a meeting to the destination context's current
  folder, and a meeting in an earlier folder can be moved to its own
  context's current folder. The move is still one `rename(2)` and still
  refuses another volume (DESIGN 4.15), with a message that names the
  reason.
- Two meetings with the same folder name in different folders are both
  shown, and every action reaches the right one. The planner defines the
  keys so that, on the default layout, existing job state, queues and
  reservations keep working without migration.
- Choosing a folder is refused, with a message and nothing changed, at
  least for: the meetings folder itself, the other context's current
  folder, and a folder inside a meeting. The planner lists every refusal.
- A current folder that is missing (an unplugged drive) is reported in the
  library and at Record the way a missing meetings folder is now. Recording
  to that context is refused with a message; the other context and the
  meetings folder itself keep working.
- Contexts are stored as a list (name, current folder, earlier folders), so
  more named contexts later need no migration. This step offers Business and
  Personal only, and no screen to add one.
- "Meetings folder" stays as the third Save to choice, and meetings at the
  top level of the meetings folder are shown as now.
- The iPhone is unchanged. The CLI is unchanged; DESIGN says that it sees
  only the meetings folder and its two subfolders.
- The app does not check whether a chosen folder is in a synced place.
  `apps/APPLE-SETUP.md`'s warning about iCloud Drive, Desktop and Documents
  is extended to the context folders.
- No folder path is logged.
- No new entitlement, no new dependency.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24r" section
  with the device checks.

## Step 24r2: Context folders: the Mac app

Added by the main session on 2026-12-08 when step 24r was split. It is Part
B of `apps/steps/24r-context-folders.md`: the bookmarks, the Settings
section, the record panel and library notices, the watcher over several
folders, the import and move wiring, the app tests, `apps/APPLE-SETUP.md`
and the "Step 24r" section of `apps/LIVE-CHECKLIST.md`.

**Goal.** What step 24r built in EarshotCore is reachable in the Mac app.

**Acceptance.** Every item of "Acceptance for steps 24r and 24r2 together"
under step 24r holds. The planner writes
`apps/steps/24r2-context-folders-app.md` from Part B, corrected for what
step 24r actually built, and says where it differs.

## Step 24w: Call microphone after Start

Added by the main session on 2026-12-09. The operator said "go fix the wrong
mic selection issue" on 2026-12-08 and asked for it ahead of step 24s.

**Finding.** The operator recorded a 31-minute Zoom call on 2026-12-08 while
using an external webcam microphone in Zoom. `meeting.json` names the Mac's
built-in microphone as the near device, the near file is digital silence
from start to end, and the transcript holds the remote side only. earshot
picks the microphone once, at Start (`resolveAtStart`, step 24n). On
Automatic, when no call app holds a microphone at that moment, it falls back
to the default input, and nothing looks again. The silent-microphone warning
(step 24n) is shown only in the menu window, which was closed. The files do
not say whether the setting was Automatic or an explicit choice, so both
cases are covered below.

**Goal.** A call recorded on Automatic ends up on the microphone the call
app is using, even when the call app opens it after Start. Whatever the
setting, the user is told where they will see it when their side of the call
is not being heard, and can switch in one action.

**Build.** EarshotCore (the rule for looking again and for switching, the
texts), the Mac capture and recorder (`apps/macOS/App/Capture`, the recorder
model, the menu window, notifications), tests, `apps/DESIGN.md` (section 4)
and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- Call mode, microphone setting Automatic, and Start found no call
  microphone: earshot keeps looking while it records. When another app
  starts using a pickable microphone, the recording switches to it, chosen
  by step 24n's ordering.
- Call mode, Automatic, and the microphone in use has been silent since
  Start for the warning's 30 seconds while a call app is using a different
  microphone: the recording switches to that one.
- An explicit microphone choice is never switched by earshot on its own.
  When it has been silent for 30 seconds and a call app is using a different
  microphone, the warning names that microphone and offers one action that
  switches this recording to it. The setting itself is not changed.
- After a switch the recording stays on that microphone; it does not go
  back and forth. A microphone that disappears is handled as now.
- The near file stays one file whose timeline matches the far file sample
  for sample, as now. Time before the switch is kept as recorded or filled
  with silence; the planner says which and why. Nothing recorded on the far
  channel is lost or shifted by a switch.
- `meeting.json` names the microphone the recording ended on. Whether an
  earlier microphone is also recorded is the planner's choice; any new field
  is additive.
- The menu window's line says what happened in plain words: which
  microphone the recording moved to, in place of "No call microphone
  found".
- The silent-microphone warning is also posted as a notification, once per
  recording, with the same meaning as the line in the menu window. When
  notifications are not allowed, the line still shows, as now.
- What other apps are doing is held in memory for the choice only, as step
  24n says: never stored, never logged, never shown beyond a microphone's
  name.
- The planner says how earshot looks again (a Core Audio listener or a
  timer), what it costs, and that it stops when the recording stops.
- In-person recordings and the iPhone are unchanged.
- No new entitlement, no new dependency.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24w" section
  with the device checks, including: press Record before joining a call
  with the lid closed and an external microphone; and an explicit choice of
  a microphone that is silent.

## Step 24s: Move a context's earlier meetings

Added by the main session on 2026-12-08 at the operator's request ("a
button/menu item/something that moves all prior meetings (according to tag)
to the new folder selected"). The operator chose on 2026-12-08 that the
move stays on one volume: it is step 24k's rename, and a folder on another
volume is left to Finder.

**Goal.** One action moves every meeting from a context's earlier folders
into its current folder.

**Build.** EarshotCore (the bulk move, on step 24k's mover), the Mac
Settings screen and the sheet shown when a folder is chosen, tests,
`apps/DESIGN.md` and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- When the user chooses a new folder for a context and an earlier folder of
  that context holds meetings, a sheet asks whether to move the N existing
  meetings to the new folder, with Move and Not Now. It says that meetings
  not moved stay in the library where they are.
- While any earlier folder of a context holds meetings, Settings shows a
  "Move Meetings Here…" button beside that context, with the count. It
  takes meetings from every earlier folder of that context that can be
  reached. It is not shown when there is nothing to move.
- Each meeting moves with step 24k's mover: one `rename(2)`, the same
  refusals in the same order, the job state following the meeting.
  `meeting.json` is not rewritten when its context is already right.
  Nothing is copied and nothing is deleted.
- Meetings move one at a time and the window stays responsive. At the end
  one message says "Moved M of N meetings to <folder name>." with one line
  per meeting not moved (its title, verbatim, and the reason).
- An earlier folder on another volume gives one line for the folder, which
  says to move its meetings in Finder, not one line per meeting.
- The action can be run again and then takes only what is still left. An
  earlier folder is left in place when empty (step 24r then drops it from
  the list).
- The move is refused as a whole while an import is writing, as DESIGN 4.15
  says for a move.
- No folder path is logged.
- No new entitlement, no new dependency.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24s" section
  with the device checks.

## Step 24u: Links: earmark client and iPhone library item

Added by the main session on 2026-12-08 from issue #67. The operator asked
for earshot in the iPhone share sheet, so that a link (a YouTube video, a
podcast episode) is transcribed by earmark and the transcript lands in the
iPhone library; and said go the same day to earmark building contract 1.5,
to two new iPhone entitlements, and to the extension sending at once
(step 24v). This step is the half that needs no entitlement.

**Operator answers (2026-12-08).** The operator said go to all three:
- `apps/DESIGN.md` section 2, decision 1 gains two sentences about links
  (the main session wrote them in on the operator's word): only the link
  goes to earmark, and earmark then fetches the audio from the link's host.
- "Add Link…" is a visible feature in the iPhone library, not a test seam.
- This step and step 24v run ahead of the end-of-call prompt.

Gate G7 is done: the operator ran earmark's link check on the Spark on
2026-12-08. From earmark's notes on contract 1.5 (section 19 of
`apps/contract/api-v1.md`), which the planner should read in full:
- A link job has `kind` "transcription"; `source` ("apple_podcasts",
  "youtube" or "url") is what marks it as a link. `source` and `title` are
  present and null on upload, call and summary jobs.
- A link job can end `skipped` as well as `failed` or `done`, each with a
  fixed text; section 19 lists all 32 texts the route can return.
- A repeat of the same link inside earmark's dedupe window returns the same
  job; after it, the link is transcribed again.
- A link is sent exactly as the user gave it. The app does not escape or
  re-encode it.

**Goal.** earshot can send a link to earmark and keep the result: a library
item with a transcript, a title and the source link, and no recording.

**Build.** EarshotCore (the client for `POST /v1/links`, the version check,
tracking a link job, the meeting folder for a link item), the iPhone app
("Add Link…" in the library, the row and the meeting screen for an item
with no audio), tests, `apps/DESIGN.md` (section 4), `apps/APPLE-SETUP.md`
(the section the operator follows for gate G8, with the identifiers step
24v will use) and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- The iPhone library offers "Add Link…". It takes a link the user pastes
  or types, and offers the link on the clipboard only through the system's
  paste control, so earshot never reads the clipboard on its own.
- The request is `POST /v1/links` as contract 1.5 pins it: the URL exactly
  as given, the glossary prompt and the language, with the bearer token and
  nothing else.
- When earmark's `api_version` is below 1.5, missing or unreadable, or the
  route answers 404, nothing is sent again and the user sees one fixed
  message that this earmark cannot transcribe links yet.
- earmark's fixed refusal and failure texts are shown as it sends them.
- A link job is tracked like an upload: it survives a relaunch, is polled,
  and its transcript is stored. The row shows waiting, transcribing, done,
  or the failure text. The same link is not submitted twice while a job for
  it is known.
- The result is a meeting folder with `meeting.json` and the transcript
  files and no audio file. `meeting.json` carries the title, a new mode
  value for a link, the source link, the context (the settings' default
  context), the time it was added and the duration earmark reports. New
  fields are additive.
- The title earmark returns is untrusted text. It is shown as plain text on
  one line, never as a link or markup, and the folder name is made from it
  by the existing rules. With no title, the link's host is used.
- Every existing reader copes with a link item: the library and search on
  both platforms, Summarize, sharing as a bundle or as Markdown, the Mac's
  bundle import and the CLI's scan. The planner shows which rules had to
  change.
- Playback, Delete Recording and audio retention are not offered for an
  item with no audio.
- The warm call (step 24q) applies to a link as to an upload.
- Only `http` and `https` links are accepted in the app. The link goes only
  to earmark and is never logged.
- No new entitlement and no new dependency in this step.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24u" section
  with the device checks.

## Step 24v: iPhone share extension

Added by the main session on 2026-12-08 from issue #67. The operator
approved, on 2026-12-08, exactly two new iPhone entitlements for it: an App
Group and a shared Keychain access group; and chose that the extension
sends the link at once and queues it when earmark cannot be reached.

**Goal.** earshot appears in the iPhone share sheet for a link. Sharing
sends it to earmark at once, and the transcript is in the library when the
user next opens earshot.

**Build.** A share extension target in the iPhone project, the two
entitlements on the app and the extension, the App Group handoff, the token
in the shared Keychain group, `apps/ci/apple_config.py` and its tests,
`apps/RELEASE.md`, `apps/APPLE-SETUP.md`, `apps/DESIGN.md` (sections 4 and
5) and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- earshot is offered in the share sheet for a web link, at least from
  Safari, the YouTube app and Apple Podcasts, and not for photos, files or
  plain text. The planner pins the activation rule and says why.
- The app and the extension hold exactly the two approved entitlements
  beyond what the app has now. The entitlement allowlist and its tests are
  updated for them and for nothing else.
- The extension reads the token from the shared Keychain group. The token
  stays on the device (not synchronizable, this device only). An existing
  install keeps working without the token being typed again; until earshot
  has been opened once after the update, the extension says to open
  earshot first.
- On a share the extension sends `POST /v1/links` at once and shows one
  short confirmation, or earmark's fixed refusal text. It records the job
  in the App Group container, and the app tracks it from there as step 24u
  tracks a link job.
- When earmark cannot be reached within a short time the planner picks,
  the extension saves the link in the App Group container and says that
  earshot will send it later. The app sends saved links when it next
  becomes active.
- A link shared twice gives one library item.
- The extension does nothing else: no polling after the submit, no
  transcript handling, no other network request.
- When earshot is not set up, the extension says to open earshot.
- The App Group container holds only the saved links and the job handoff,
  never the token. It is protected and excluded from backup as the
  meetings folder is.
- The extension has its privacy manifest; no iCloud key appears anywhere;
  the apple config check passes.
- The link is never logged.
- The Mac is unchanged.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24v" section
  with the device checks, and `apps/RELEASE.md` covers the extra target.

## Step 24t: End-of-call prompt

Added by the main session on 2026-12-09. The operator asked on 2026-12-08:
"is it at all possible to hook meeting end from Teams, Zoom, etc. It would
be ideal to pop up a prompt to end the recording as the meeting ends". The
operator chose the same day that this step is briefed on the two-signal
design below when the microphone-indicator check in Zoom and Teams has not
been reported, which is the case, and that it runs after the links steps;
step 24v is waiting on gate G8, so this step goes first.

**Finding.** Zoom and Teams give no local signal that a meeting has ended;
their own events are cloud webhooks, which decision 1 rules out. earshot can
already see, through Core Audio, which other apps are using a microphone or
playing audio: step 24n reads it at Start, and step 24w looks again every 2
seconds while one of its rules could act.

**Goal.** When the call a Mac recording was capturing appears to have ended,
earshot asks whether to stop. It never stops a recording by itself.

**Build.** EarshotCore (the rule that decides a call has ended, the texts),
the Mac recorder model, the menu window and notifications, tests,
`apps/DESIGN.md` (section 4) and `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- Call mode only. While it records, earshot notes the other apps that hold
  a microphone, whether they held it at Start or took it later.
- The call is taken as ended when, for a time the planner picks and
  justifies (about 10 seconds), every such app has neither a microphone in
  use nor audio playing. An app that has quit counts as ended. Using both
  signals means an app that lets go of the microphone while muted does not
  end the call as long as it still plays the call's audio.
- earshot then asks, in two places: a notification with Stop and Keep
  Recording, and the same line with the same two buttons in the menu
  window. When notifications are not allowed, the menu window still asks.
- Stop ends the recording exactly as the Stop button does. Keep Recording,
  or no answer, leaves it recording. Nothing in this step stops a recording
  without the user's action (DESIGN decision 11 dropped auto-stop and this
  does not bring it back).
- If a call app takes a microphone again before the user answers, the
  question is withdrawn in both places.
- After Keep Recording, earshot asks again only when a call app has taken a
  microphone again and that call has ended in turn.
- No question is asked when no other app held a microphone at any time
  during the recording, and none for an in-person recording.
- One watcher serves this step and step 24w. The planner says how often it
  looks for this step's purpose, what it costs, and that it stops when the
  recording stops. Step 24w's behaviour is unchanged.
- What other apps are doing is held in memory for the decision only, as
  steps 24n and 24w say: never stored, never logged beyond counts, and the
  question does not name an app.
- The files of the recording are not affected until the user stops.
- The iPhone is unchanged.
- No new entitlement, no new dependency.
- App test code does not import EarshotCore (DEBUG seams only).
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24t" section
  with the device checks, including, for Zoom and for Teams: staying muted
  for a minute during a call asks nothing; leaving the call asks within a
  few seconds of the chosen time; Record pressed before joining; and Keep
  Recording.

## Step 24x: Name the apps SoundMargin, with the new icon

Added by the main session on 2026-12-09. The operator said that day: "I
also changed the name from earshot iOS and earshot Mac to SoundMargin iOS
and SoundMargin Mac (that's the name I'm going to start using for the
app)", and of the picture at `images/SoundMargin.png`: "Yes, use
images/SoundMargin.png as the icon". On identifiers the operator said: "I
think we can change the bundle identifiers, but I'm not worried about that
until I think we have a version that warrants a broader release". So this
step changes what people see and leaves every identifier alone.

**Goal.** Both apps and the iPhone share extension are called SoundMargin
wherever a person can see a name, and carry the operator's icon. An
installed copy updates in place: its meetings, settings, token and granted
permissions are all still there.

**What changes.** The name under the icon and in the share sheet, the Mac
app's name in Finder, the Dock, the menu bar, the app menu, window titles
and the System Settings privacy lists, every permission prompt's text,
every notification, and every sentence in either app or the extension that
names the app. The app icons. The documents a user follows
(`apps/FAMILY-SETUP.md`, `apps/APPLE-SETUP.md`, `apps/RELEASE.md`,
`apps/LIVE-CHECKLIST.md`), where they name the app a person sees.

**What does not change.** Bundle identifiers, the App Group, the Keychain
group and the stored token. Xcode target, scheme and module names and
`EarshotCore`. Preference keys, file and folder names on disk (the meetings
folder layout, `.earshot-links.json` and the like), log subsystems. The
repository, the `earshot` command-line tool, the plugin and the skills.
earmark and its contract. `apps/DESIGN.md` section 2. The step adds one
short passage to `apps/DESIGN.md` saying that the apps are called
SoundMargin and that the project, the repository and the command-line tool
keep the name earshot.

**Build.** `apps/project.yml`, the Info.plist texts, the text types in
`apps/Shared/Sources`, `apps/iOS` and `apps/macOS`, `apps/ci/app_icon.py`
and its tests, both asset catalogs, the documents above.

**Acceptance.**
- The display name of the iPhone app, the Mac app and the share extension
  is `SoundMargin`, set in one place.
- The Mac app shows as SoundMargin in Finder and the Dock as well as in its
  own menus. The planner says how (the product name or another way), keeps
  the module names the tests import, and says what the change does to an
  installed copy in `/Applications` and to the archive and release steps.
- No text a person can see in either app or the extension says "earshot".
  A test scans the sources for it, with a short list of allowed uses that
  the plan gives reasons for (identifiers, file names, the command-line
  tool where a text really means that tool).
- Every identifier in the "does not change" list is byte-for-byte what it
  was; the apple config check and its allowlists pass without being
  widened.
- The app icons are made from the operator's picture
  `images/SoundMargin.png`. That file is not edited and, on the operator's
  word of 2026-12-09, not committed: it carries a content-credentials
  record, and the repository is public. The repository holds a copy with
  the same pixels and without that record, at `apps/art/SoundMargin.png`.
  `apps/ci/app_icon.py` makes every size from the copy with the standard
  library only, the same pixels on every platform, and `make check` still
  fails when a catalog does not match the script.
- The iPhone icon is the full square at 1024 by 1024 with no alpha. For the
  Mac the planner picks the shape (the full square, or the rounded shape
  on Apple's Mac icon grid), says what macOS 26 does with each, and puts
  the look in the Dock and Finder on the device checklist.
- The picture is 1254 by 1254. The plan says how it is brought to each
  size and shows that small sizes (16 and 32 points) stay readable, or
  says plainly that they do not and what the operator could supply.
- Tests that assert a text containing the name are updated to the new
  text, not loosened.
- `apps/RELEASE.md` tells the operator the one thing to do outside the
  repository: the name in App Store Connect, which TestFlight shows.
- `make check` passes. `apps/LIVE-CHECKLIST.md` gains a "Step 24x" section:
  the name and icon in each place listed above on both devices, and that
  an update over an installed copy keeps the library, the settings, the
  token, and the microphone and audio-capture permissions without asking
  again.

## Step 24y: Offer the share extension when a link comes with other items

Added by the main session on 2026-12-09. The operator ran check V4 on an
iPhone with TestFlight build 0.1.0 (7) that day and reported: "SoundMargin
shows up in the shares for YouTube app and web pages in general... It does
not show up under more for Podcasts". So step 24v's goal of sharing an
Apple Podcasts episode is not met on a device.

**What is known, and how well.**
- Proven on the operator's iPhone: the extension is offered in Safari and in
  the YouTube app, and is absent from Apple Podcasts' share sheet, including
  its More list.
- From Apple's Info.plist key reference (App Extension Keys): the dictionary
  form of `NSExtensionActivationRule` at version 1, which is the default and
  what the extension uses, offers an extension "only when the app extension
  handles all of the asset types being offered by a host app item provider";
  version 2 offers it when it handles at least one. The same page says a
  rule can instead be a predicate string, evaluated against dictionary
  representations of the item providers.
- From one developer forum thread about six years old
  (developer.apple.com/forums/thread/75277): Apple Podcasts hands over an
  image together with a `public.url` item. This is the likely cause. It is
  not proven for today's Podcasts app: nobody has a device record of what
  it hands over.
- An Apple engineer has said of Apple Books that it offers its content to a
  fixed set of apps whatever the rule says
  (developer.apple.com/forums/thread/762784). If Podcasts did the same, no
  rule would help. This is thought unlikely and is also unproven.

**Found later on 2026-12-09, on the operator's iPhone, while the step was
being built.**
- Podcasts' share sheet does offer other third-party apps, so Podcasts does
  not keep to a fixed set of apps. The Books case does not apply.
- A Shortcut that receives the share and reports the type of its input
  shows one item, a URL. Shortcuts converts what it receives, so this is
  not the declared type list, but it makes a separate image item less
  likely than the forum thread suggests. The causes left are a link item
  that registers further types, or a link the share sheet does not
  recognise as a web URL. The rule this step writes covers both.

**Goal.** SoundMargin is offered whenever a share holds exactly one web
link (`http` or `https`), whatever other items come with it (an image, a
title as text), and it sends that link. It is still not offered for a share
with no web link.

**Build.** `apps/iOS/Support/EarshotShare-Info.plist` (the activation
rule), `apps/iOS/Share/ShareExtensionModel.swift` (which item it takes),
EarshotCore where the choice of link can be made testable off a device,
`apps/ci/apple_config.py` and `apps/ci/check-apple.sh` where they pin the
rule, `apps/DESIGN.md` 4.18, `apps/LIVE-CHECKLIST.md`.

**Acceptance.**
- The planner chooses the rule's form (a predicate string, or the
  dictionary at version 2 with the keys it needs) and gives the reason,
  from Apple's documentation, with the source named. The rule is written
  once and the apple config check pins it exactly.
- The rule is offered for: one web link alone; one web link with an image;
  one web link with text; one web link with an image and text; in any
  order, and whether the items are attachments of one extension item or of
  several.
- The rule is not offered for: a photo alone; a file alone (a file URL
  conforms to `public.url`, so the rule must tell a file URL from a web
  link); text alone; two or more web links. If the predicate language
  cannot express one of these, the plan says which, why, and what the
  extension then shows the user, and that case goes to the operator before
  implementing.
- The rule is not `TRUEPREDICATE` and adds no entitlement, App Group,
  Keychain group or capability.
- A test evaluates the committed rule, read from the plist, against
  dictionary representations of each case above, on macOS in CI (the
  planner says how, and says plainly what such a test cannot prove about
  the real share sheet).
- The extension takes the one `http` or `https` link among the items. It
  never takes a file URL, never loads the image or any other item's data,
  and does not depend on the order of the items. With no web link it shows
  the existing "no link" text. The choice is made by code a unit test
  covers with the same cases.
- Nothing else in step 24v changes: one `POST /v1/links`, the handoff
  file, the 10-second limit, the texts, the logs (no link, host or title
  in any line), the import rules in the app.
- `apps/DESIGN.md` 4.18 says when the extension is offered and what it
  takes. Section 2 is untouched.
- `apps/LIVE-CHECKLIST.md`: V4 is restated for this step with the
  operator's 2026-12-09 result recorded; V5 gains a file from Files and a
  photo with a caption; a new check covers a share of a link with an image
  from an app other than Podcasts if the planner can name one. The step's
  section says what to report if Podcasts still does not offer
  SoundMargin (offered or not, and nothing more; the link is never
  logged).
- `make check` passes.

**Not in this step.** A way to record on a device what a host app hands
over. If Podcasts still does not offer SoundMargin after this step, that
goes to the operator as its own question.

## Step 24z: Share extension: take the link every host app hands over, and say what was received

Added by the main session on 2026-12-10. Step 24y made the extension
stricter about which shared item it takes, and that broke the YouTube app.

**What is known, from the operator's iPhone on 2026-12-10, build with step
24y.**
- Apple Podcasts: SoundMargin is offered and an episode is sent. Works.
- The YouTube app: SoundMargin is offered, and the extension ends with
  "SoundMargin takes a web link only." (`ShareText.noLink`), so
  `ShareExtensionModel.webLinkText()` gave nothing. The operator: "where
  before it used to work". With step 24v's code the same share was sent.
- Copying the link from that same YouTube share sheet and pasting it into
  "Add Link…" transcribes. So the link is an ordinary web link that earmark
  accepts, and the fault is only in how the extension picks the item.

- A Shortcut that receives the YouTube app's share and reports the type of
  its input says "Text", one item. The same Shortcut said "URL" for Apple
  Podcasts. Shortcuts converts what it receives, so this is not the
  registered type list, but YouTube's link is at least primarily offered as
  text.

**What is not known.** What the YouTube app hands over. `webLinkText()` gives
nothing in three ways, and nobody knows which one happened: no attachment
passes `offersURL && !offersFileURL` as `NSItemProvider`'s
`hasItemConformingToTypeIdentifier` answers it in the extension (which need
not agree with the share sheet's `UTI-CONFORMS-TO` over
`registeredTypeIdentifiers`); the candidate does not load as a URL; or the
loaded texts are not exactly one `http` or `https` text (for example the
same link in two attachments, or a text that is a link only after the
cleaning `ShareSender` applies, which step 24v tolerated and step 24y's
prefix test does not).

**Goal.** The extension takes the link in every share where step 24v's code
took one and in every share where step 24y's code takes one. When it finds
no link, it says on screen what kinds of items it received, so the next
failure in any host app explains itself on a TestFlight build.

**Build.** `ShareLinkChoice` and its tests in EarshotCore,
`apps/iOS/Share/ShareExtensionModel.swift` and `ShareView.swift`,
`ShareText`, `apps/DESIGN.md` 4.18, `apps/LIVE-CHECKLIST.md`. The activation
rule does not change.

**Acceptance.**
- The choice is made by EarshotCore code that unit tests cover. It does not
  depend on `hasItemConformingToTypeIdentifier` agreeing with the activation
  rule. It is decided by what loads: every attachment the plan says may be
  tried is loaded as a URL value and nothing else, the `http` and `https`
  results are kept, and identical texts count once.
- Exactly one distinct web link: it is taken. None: the existing "no link"
  text, with the report below. Two or more distinct web links: the planner
  chooses between taking the first, as step 24v did, and refusing, gives the
  reason, and the text shown matches.
- For any share where step 24v's `firstURLText()` returned an `http` or
  `https` link and no second distinct web link is present, the extension
  takes that same link. The plan shows this by reasoning over both
  versions of the code, and a test pins each case the reasoning names
  (among them: the same link in two attachments; an attachment that answers
  yes for `public.file-url` yet loads a web link; a link attachment after an
  attachment that loads nothing).
- What counts as a web link is exactly what `ShareSender` accepts before
  sending (`LinkAddress.check`), not a separate prefix test: the first
  loaded value that passes that check is taken, so a value `ShareSender`
  would refuse never hides a good link that comes after it, and anything
  step 24v sent is still sent. A test asserts that the link taken is one
  `ShareSender` accepts, for every case.
- No image, movie or document content is read. The plan says which
  attachments are tried as a URL and why trying them cannot read such
  content; a file URL may be seen as a value and is dropped by its scheme,
  and the file is never opened. A text attachment may be handed to `URL`'s
  own decoder, as step 24v did; the extension receives a `URL` value or
  nothing. No shared text is shown, logged, stored or sent except the link
  itself. (The main session first allowed a separate text fallback here on
  2026-12-10 and then dropped it: step 24v obtained the YouTube link as a
  `URL` value without one.)
- **The report.** When the outcome is "no link", the extension shows, under
  the message, what it received: how many items, each attachment's
  registered type identifiers, and for each attachment tried whether it
  gave a URL and, if so, the scheme only and the outcome of the web
  link check as a reason code (for example no value, not http, too long,
  accepted). It never shows or logs a link, a
  host, a path, a title or any shared text, and the report itself is not
  logged. Its length is bounded. The operator can read it off the screen or
  copy it. It is in every build, not only Debug. The text is built by
  EarshotCore code with tests, including a test that a link's host and path
  cannot appear in it.
- Nothing else from steps 24v and 24y changes: the rule and its pins, one
  `POST /v1/links`, the handoff file, the 10-second limit, the other texts,
  the logs.
- The completion handler handed to `loadObject` stays `@Sendable`.
- `apps/DESIGN.md` 4.18 says what is taken and what the report shows.
  Section 2 is untouched.
- `apps/LIVE-CHECKLIST.md` gains a "Step 24z" section: the YouTube app,
  Apple Podcasts and Safari each send; a share that has no web link shows
  the report (the planner names a share the new rule offers that has none);
  the operator's 2026-12-10 results are recorded.
- `make check` passes.

## Step 24aa: Mac: close the menu window on Record

Added by the main session on 2026-12-10. The operator said that day: "When
I press record it should dismiss the window that opened from pressing the
menu bar icon". (An earlier request the same day, to edit the title while
recording, was withdrawn by the operator: "drop 24aa, the existing field is
fine". This brief replaces it under the same number.)

**Today.** Clicking the menu-bar icon opens the menu window
(`RecorderMenuView`). Clicking Record there leaves the window open: it shows
"Starting. macOS may ask for permission; answer within a minute.", then the
recording state, and it is also where a failed start shows its reason
(`startErrorText`).

**Goal.** Clicking Record closes the menu window. The recording carries on
and the menu-bar item shows it as now. A start that fails is never silent.

**Build.** `apps/macOS/App/Recorder/RecorderMenuView.swift` and
`MacRecorderModel.swift`, the app's scene where the menu-bar item is
declared, the EarshotCore types they use, `apps/DESIGN.md`,
`apps/LIVE-CHECKLIST.md`. The iPhone app does not change.

**Acceptance.**
- A click on Record (or Return in the form) closes the menu window. The
  planner says how a menu-bar window is closed from code on macOS 26, from
  Apple's documentation with the source named, and what the fallback is if
  that way does not work on a device.
- A start that fails reaches the user without their reopening the window.
  The planner chooses between reopening the window with the reason, a
  notification, or both, says what macOS allows reliably, and covers each
  way a start can fail today (a permission refused or not answered, no
  microphone, the folder unavailable, a capture error), using the texts the
  app already has.
- macOS permission prompts during a start still appear and can be answered
  with the window closed.
- Nothing else closes the window: Stop, the end-of-call question, the
  microphone switch button, and the form's other controls leave it as it is
  today. Clicking the menu-bar icon while recording opens the window on the
  recording state as now.
- The decision of when to close and what to show on failure is in
  EarshotCore with tests; the view and the scene only carry it out.
- No new entitlement. No text from earmark and no title is logged.
- `apps/DESIGN.md` says when the window closes and how a failed start is
  shown. Section 2 is untouched.
- `apps/LIVE-CHECKLIST.md` gains a "Step 24aa" section: the window closes
  on Record for a call and for an in-person recording; a start with the
  microphone permission refused, and one with the audio-capture permission
  not yet granted, each show what the plan says.
- `make check` passes.

## Step 25: Retire the command-line tool

**Goal.** The repo is the two apps.

**Gate G5 is no longer a dependency of this step**, on the operator's word.
On 2026-12-10 the operator said: "At this point, you can retire the command
line tool... I haven't used it in a week". The main session took G5 out of
this step's dependencies that day and added a note to decision 18 in
`apps/DESIGN.md` section 2 recording it. G5 itself stays `waiting`: the
operator has not reported the Mac section of `apps/LIVE-CHECKLIST.md` as
passed, and those checks are still owed. The command-line tool stays in the
history of this repository and on `main` until the operator merges `apps`
into it.

**Build.** Removes `bin/`, `python/`, `install.sh`, `etc/`, `tests/` (keeping
any fixture EarshotCore's tests use, moved under `apps/`); updates
`README.md`, `ROADMAP.md`, `Makefile`, `apps/ci/ci.yml`,
`skills/meeting-narrative/SKILL.md`, `.claude-plugin/plugin.json`.

**Acceptance.**
- No file refers to a removed command or path. `make check` and CI pass with
  the CLI gone.
- The fixtures shared with earmark (`harmonize.json`) keep their bytes and
  their hash; earmark is told the new path.
- `README.md` documents the apps only, with a short note on moving from the
  CLI (the archive needs no migration).
- `apps/ci/ci.yml` drops the CLI jobs; the plan lists the host action to sync
  the workflow file.
- The meeting-narrative skill's instructions match what the apps write.
- The plugin version is bumped; the plan says to what and why.
