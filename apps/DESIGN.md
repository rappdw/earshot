# earshot apps: design

The design for earshot's native Mac and iPhone apps. `apps/PLAN.md` is the build
plan that `/step` runs; this file is what every step is built against.

Section 2 holds the operator's decisions. No agent may change those. A planner
that needs one changed stops and asks. Everything else here is a contract that a
planner may revise, listing each revision under Deviations in its step plan.

## 1. Context

earshot today is a command-line tool on the Mac (bash plus stdlib Python). It
records a meeting, sends the audio to earmark on the operator's DGX Spark for
transcription and summaries, and files the results under `~/Notes/meetings`.
earmark runs every model; earshot is a thin front end.

The apps replace the command-line tool:

- **iPhone app.** Records a room on the phone's mic, uploads to earmark, shows
  the transcript and the summary, and shares them to a Mac.
- **Mac app.** A menu-bar recorder plus a library window. Records a call (the
  mic and all system audio, as two channels) or a room, sends to earmark, and
  browses, searches and summarizes meetings. It fully replaces the CLI.

Both are for the operator and a few family members, who share the operator's
earmark.

## 2. The operator's decisions (2026-11-29)

1. **Nothing leaves user-owned hardware.** Audio, transcripts and notes go only
   to the configured earmark and stay on the device otherwise. No iCloud
   (Drive, CloudKit, Keychain sync, backup), no analytics, no crash reporting,
   no third-party service. Apple receives the app binary through TestFlight
   and nothing else. A link shared to earmark is sent only to earmark.
   earmark then fetches the audio from the link's host, so that host sees
   the Spark's address. *(The last two sentences were added by the operator
   on 2026-12-08 with step 24u.)*
2. **Audience.** The operator plus a few family members, personal use. They
   share the operator's earmark and reach it over the operator's WireGuard.
3. **Per-person tokens.** Each person has their own earmark token, issued and
   revocable by the operator. A job can be read or deleted only with the token
   that created it. This is an earmark change (gate G2).
4. **One private URL.** Both apps reach earmark at one HTTPS URL over WireGuard
   or the LAN. No SSH tunnel. On the iPhone, WireGuard's on-demand VPN brings
   the tunnel up; the app has no VPN code.
5. **Token handling.** A first-run setup screen asks for the URL and the token
   and checks them against earmark. The token is stored in the Keychain,
   device-only, and read from there when needed.
6. **Distribution.** TestFlight for both apps, so the Mac app is sandboxed.
   Paid Apple developer program.
7. **Minimum OS.** iOS 26 and macOS 26.
8. **Mac app shape.** A menu-bar recorder with a visible recording indicator,
   plus a library window.
9. **Mac capture.** All system audio, natively (no BlackHole), plus the mic.
10. **Mac storage.** A meetings folder chosen during setup, defaulting to
    `~/Notes/meetings`, in today's per-meeting layout. Business and Personal
    each have a folder of their own, which the user can set anywhere on the
    Mac; they default to `business/` and `personal/` inside the meetings
    folder. Meetings left in an earlier folder stay in the library until the
    user moves them. *(Changed by the operator on 2026-12-08 with step 24r.
    Before that, the two were always inside the meetings folder.)*
11. **Carried over from the CLI.** Recording (call and in-person), glossary,
    language, transcription, summaries, browse, search, contexts (business and
    personal), the pending backlog. **Dropped:** auto-stop on silence, the
    planned-duration limit, audio cleanup (`earshot clean`), diarization.
12. **Call transcripts from the mix.** Call recordings go to earmark as one
    job (`POST /v1/calls`). The Mac sends the mix of the two channels to be
    transcribed, so each word appears once, and labels the speakers itself.
    earmark's bleed removal is not used. *(Changed by the operator on
    2026-12-08 with step 24o. Before that, earmark merged the channels and
    the apps did not.)*
13. **iPhone upload.** Automatic when a recording stops, on any network.
14. **iPhone audio retention.** Audio is deleted from the phone after a set
    number of days (default 14, changeable). Transcripts and notes stay.
15. **Summaries.** Only when the user taps Summarize.
16. **Sharing from the iPhone.** The share action offers a meeting bundle that
    the Mac app imports, or plain Markdown. AirDrop is the intended path.
17. **Repo and build.** The apps live in `apps/` in this repo. Verified steps
    land on the `apps` branch through pull requests with CI required, and
    `apps` merges to `main` at milestones, by the operator.
18. **Full replacement.** The CLI is retired once the Mac app passes its
    milestone check (gate G5).

## 3. Architecture

Three layers. Logic lives as low as it can.

```
apps/
  EarshotCore/     Swift package, Foundation only. Builds and tests on Linux
                   (Swift 6.0) and on Apple platforms. All logic lives here.
  Shared/          Apple-only code both apps use: URLSession transport,
                   Keychain, setup and settings views.
  iOS/             The iPhone app: recording, screens, share sheet.
  macOS/           The Mac app: capture, menu bar, library window.
  project.yml      XcodeGen project description. The .xcodeproj is generated,
                   never committed.
  Earshot.xcconfig Tracked build settings: placeholder bundle id prefix and
                   team, then an optional include of local.xcconfig.
  local.xcconfig   Untracked: the operator's bundle id prefix and team.
                   local.xcconfig.example is the tracked template.
  contract/        earmark's API contract, vendored for reference.
```

`Shared/`, `iOS/` and `macOS/` each keep app code and test code in separate
folders (`Shared/Sources` and `Shared/Tests`; `iOS/App`, `iOS/Support` and
`iOS/Tests`; the same for `macOS/`). Entitlements live only in the tracked
`.entitlements` files under `Support/`, never in build settings, and
`apps/ci/apple_config.py` (run by `make check`) holds the allowlist of keys
each app may have.

Each app's icon is an `AppIcon` set in its own asset catalog
(`iOS/App/Assets.xcassets`, `macOS/App/Assets.xcassets`), drawn by
`apps/ci/app_icon.py` with the Python standard library; `make check` fails if
a set lacks a required size or its images differ from what the script draws.
Developer-only UI (the Mac's Debug menu and its Capture Spike window) is
compiled only under `#if DEBUG`, so Release and TestFlight builds never
contain it; `make check` checks the sources and CI's macOS job checks the
built binaries (step 22a).

- **EarshotCore** owns: the earmark client, the job runner, the meeting folder
  format, library queries (list, pending, search), the meeting bundle,
  settings and retention rules. It reaches the network only through an
  `HTTPTransport` protocol and time only through an injected clock, so every
  test runs without a socket or a sleep.
- **The thin-shell rule.** App-layer code (Shared, iOS, macOS) holds views,
  platform APIs and wiring. A branch or a loop that decides behaviour belongs
  in EarshotCore, where a test can reach it. The reason is practical: the
  sandbox that plans, builds and verifies each step can compile and test only
  EarshotCore.
- **No third-party dependencies** in any layer. Apple frameworks and
  Foundation only.
- **App test code does not import EarshotCore** (step 10). The test bundles
  reach it only through the host app, so a test cannot name an EarshotCore
  type. App-layer types therefore expose Foundation-typed seams that tests
  drive, and the EarshotCore-typed surface on top stays a few lines that are
  right by reading (step 11). A fake that must conform to an EarshotCore
  protocol (such as an in-memory token store) and the factories tests call
  live in `Shared/Sources` under `#if DEBUG`, so Release builds never contain
  them (step 12).

## 4. Contracts

### 4.1 earmark

`apps/contract/api-v1.md` is earmark's contract (version 1.5). The Python client
in `python/earmark.py` and `python/summarize.py` is the working reference for
behaviour until the CLI is retired.

- Transcription: `POST /v1/transcriptions` (multipart: `file`,
  `initial_prompt`, `language`), `GET /v1/jobs/{id}`,
  `GET /v1/jobs/{id}/transcript`, `DELETE /v1/jobs/{id}`.
- Summary: `POST /v1/summaries` (JSON: `transcript`, `instructions`),
  `GET /v1/jobs/{id}/summary`.
- Warming the summary model (contract 1.4, gate G6, step 24q):
  `POST /v1/summaries/warm` with no body, a hint that asks earmark to have
  the model loaded (it unloads 10 minutes after its last use, and loading
  takes about 80 s). EarshotCore's `SummaryWarmer` sends it when a recording
  is submitted for transcription (the iPhone's upload start; every Mac
  submit, Transcribe Again included), when the user opens a meeting that has
  `transcript.json` and no `notes.md`, and when a transcript from a finished
  job is written while the app runs (not for a skipped job). The app is
  never woken or kept running for it. It is fire-and-forget: one request, no
  retry, nothing waits on it, and every answer (202 with any `state`, 401,
  503, any other status, no response) is ignored apart from one fixed log
  line, `summary warm <trigger>: <result>` (both words from fixed lists).
  It is skipped unless `GET /v1/whoami` says `api_version` 1.4 or later: the
  version is asked for, not kept from the setup check (a server is upgraded
  after setup, as the Spark was for G6), and a version of 1.4 or later is
  remembered in memory per server URL for the life of the process, so a warm
  costs one `whoami` at most and usually none. At most one attempt per 2
  minutes per device, counted from the moment an attempt is claimed (a
  skipped one counts too); the time of the last attempt is kept in a file so
  the limit holds across a relaunch: `Meetings/.earshot-summary-warm.json`
  on the iPhone, `<Application Support>/Transcription/summary-warm.json` on
  the Mac, `{"sent_at": <whole seconds since 1970>}`. A time in the future
  (a clock moved back) or an unreadable file counts as due. The request and
  the `whoami` before it carry only the bearer token, and go through the
  plain transport, not `TokenRejectionWatch`, so a 401 changes nothing the
  user sees (4.5). On the iPhone it is an ordinary foreground request,
  never the background upload session. It never starts a summary and
  Summarize never waits for it (decision 15).
- Links (contract 1.5, gate G7, step 24u): `POST /v1/links` (JSON: `url`,
  `initial_prompt`, `language`), then the usual job view, transcript and
  DELETE. The link is sent as the user gave it, with only surrounding
  whitespace removed (earmark strips it too); nothing inside it is escaped
  or re-encoded, and JSON is written without escaping `/`. The glossary is
  trimmed as for an upload and left out when empty; the language is
  lowercased and left out when detected. Before each submit the client asks
  `GET /v1/whoami` and sends nothing when it answers 404, when its
  `api_version` is missing or not a version, or when it is below 1.5; a 404
  from `POST /v1/links` itself counts the same. All of these give one fixed
  message, "This earmark cannot transcribe links yet. Update earmark, then
  tap Retry." A link job's `source` and `title` (contract section 5) are
  read from the job view; the title is untrusted text (4.17).
- Calls (contract 1.2, gate G1): `POST /v1/calls` (multipart: `near`, `far`,
  `initial_prompt`, `language`, `harmonize`). The transcript adds a `channel`
  per segment, a `channels` block and a `harmonize` block.
  `tests/fixtures/harmonize.json` is the fixture both projects share for the
  bleed-removal rule; it is pinned by hash in earmark's tests and changes only
  in agreement with earmark.
  Before uploading a call the apps call `GET /v1/whoami` and refuse the call,
  with a plain message and nothing uploaded, when it answers 404, when its
  `api_version` is missing or not a version, or when it is below 1.2 (step 08).
- `GET /v1/whoami` (contract 1.2, gate G1) answers `{"label", "api_version"}`
  and creates nothing. It is the setup screen's token check, and
  `api_version` says whether the server has `/v1/calls` (1.2 or later).
  Against a server older than 1.2 it is a 404: the check then falls back to
  `GET /v1/jobs/<random id>` (404 means the token was accepted, 401 that it
  was not), and the server is treated as having no `/v1/calls`. `/healthz`
  stays unauthenticated (GET or HEAD, `{"status": "ok"}`).
- Tokens (contract 1.3, gate G2): each person has a token and sees only their
  own jobs; another person's job answers 404 like an unknown id. A revoked or
  wrong token answers 401. With a single token, `whoami`'s label is
  `operator`. A rotated token sees the same jobs; a revoked token's jobs are
  deleted. The apps (step 24): a 401 to any request that carried the token
  sends the app to the token screen and changes no local file or job state,
  so entering a rotated token resumes the same jobs on the next pass; a 404
  or 410 for a saved job (another holder's, or one deleted by a revocation)
  is resubmitted at most `JobRunnerPolicy.maxResubmits` (3) times, counted
  in the saved state across relaunches, then fails as lost and stays failed
  until the user clicks Retry; a deletion-queue entry answered 404 is
  dropped.
- A client ignores unknown fields, treats `kind` and `stage` as informational,
  and deletes its job on earmark once the results are stored on the device.
- The glossary is sent as `initial_prompt`, trimmed to 1000 characters keeping
  the tail, because Whisper reads the end of the prompt. Characters are
  Unicode code points and whitespace is Python's `str.isspace`, because that is
  how `trim_prompt` in `python/earmark.py` and earmark itself count.
- A job id from earmark is checked (letters, digits, `-` and `_` only) before
  it is put into a URL path. The client refuses a base URL that is not
  `https`, or that carries a user, password, query or fragment.
- earmark never truncates a summary input. A transcript too long for the
  model fails with a message the app shows as is, with a hint.
- A summary failure is recognised by earmark's text, as `_fail_hint` in
  `python/summarize.py` does: the contract's section 8 prefixes are matched as
  case-sensitive substrings, and a 503 on `POST /v1/summaries` means
  "summaries are not set up" only when its `detail` says summaries are not
  configured (any other 503 is transient). The default instructions are
  `SYSTEM_PROMPT` from `python/summarize.py`, kept equal by a check in
  `make lint`.

### 4.2 Meeting folder

One folder per meeting, named `YYYY-MM-DD_HHMMSS[_slug]`, under a context
folder on the Mac (4.6: `business/` or `personal/` inside the meetings folder,
or a folder the user chose for the context), or in the app container on the
iPhone.
Same files as the CLI writes today, so the existing archive and the thinkkit
skills keep working:

| File | Content |
|---|---|
| `meeting.json` | Title, mode (`call`, `in-person`, or `link` for a link item, 4.17), start time, duration, device names, files. The CLI's fields are kept; new fields are additive. |
| `near_me.flac` | The recorder's mic (calls only). |
| `far_remote.flac` | The call audio, or the room in an in-person recording. |
| `transcript.json` | `schema: 1`, as `python/transcribe.py` writes it. |
| `transcript.md` | One `**[HH:MM:SS] SPEAKER:** text` paragraph per segment. |
| `notes.md` | The summary, with the generated-by footer. |
| `.earmark.json`, `.earmark-summary.json` | Job state, so an interrupted run resumes. |
| `.earshot-ignore` | Marks a recording the user chose to leave untranscribed. |
| `earlier-transcript.json`, `earlier-transcript.md` | Mac only (step 24p, 4.16): byte-for-byte copies of `transcript.json` and `transcript.md` kept by Transcribe Again; a later copy is `earlier-transcript-2.json` and so on, never overwritten. Not meeting content: nothing reads them. |
| `.earshot-transcribe-again` | Mac only (4.16): empty; the user asked for this call to be transcribed again from the mix. Removed when the new transcript is in place. |
| `.earshot-earlier-notes` | Mac only (4.16): the SHA-256 (lowercase hex, then a newline) of `notes.md` as it was when Transcribe Again replaced the transcript. |
| `.earshot-recording` | Only in the app's own container (the iPhone's meetings folder, the Mac's recording staging folder): the recording in this folder is not finished (still recording, or cut short and not yet recovered). Removed last when the recording is finished (steps 13 and 19). Never in the Mac meetings folder. |

The job state files keep the CLI's shape: `.earmark.json` is
`{"jobs": {"<channel>": {"job_id", "key", "submitted_at"}}}` with channel `far`
or `near`, and `.earmark-summary.json` is `{"key", "job_id"}`. The apps add
their own fields (`phase`, `started_at`, `resubmits`, `failure`) and compute the
same request keys as `request_key` in `python/transcribe.py` and `_summary_key`
in `python/summarize.py` (SHA-256, in pure Swift), so the CLI and the apps
resume each other's jobs. A state file that cannot be read is ignored and the
job is submitted again, as the CLI does.

A call sent to `/v1/calls` is one job, saved under the channel name `call`
in `.earmark.json` (`{"jobs": {"call": {...}}}`). The CLI never makes such a
job and passes the entry over, but a CLI run that finishes deletes the whole
file, `call` entry included (step 20 says what the Mac does about it). Its request key is the SHA-256 (first 16 hex
digits) of the UTF-8 bytes `call|<near name>|<near size>|<near mtime>|<far
name>|<far size>|<far mtime>|<prompt>|<language>|<harmonize>`, with sizes and
whole-second mtimes as `request_key` reads them, the trimmed prompt and the
lowercased language (empty when none), and `true` or `false`.

A call the Mac sends from the mix (step 24o) has its own key: the
SHA-256 (first 16 hex digits) of the UTF-8 bytes `call-mix|<near
name>|<near size>|<near mtime>|<far name>|<far size>|<far mtime>|<prompt>|<language>`,
read from the meeting's own `near_me` and `far_remote` files (never
the mix), so it is stable across relaunches and changes when either
file changes. A `call` entry with the older key is a job sent before
step 24o: the next pass queues it for deletion and sends the call again
from the mix. Its answer is never read.

A call the Mac transcribes (step 24o) is built from the mix: the words
of earmark's `near` segments only, labelled as 4.11 "Call labels" says.
Each run of one label in a line is a segment, timed by token position
within the line. The user's runs are labelled with the user's name or
`YOU` and carry `channel` `near`; the others are `REMOTE` with
`channel` `far`. `channels` adds `"near_audio": "mix"` (last in
`channels`; absent on every other transcript), `harmonized_drops` is
0, `skipped.near` holds the Mac's own microphone-silence reason (4.11),
and a transcript labelled from text alone has the warning "earshot
could not analyse the audio, so speakers were labelled from the text
alone." Readers that do not know `near_audio` ignore it.

A call transcribed before step 24o (and every call the CLI made) was
built from earmark's merged answer (step 08): segments in earmark's
order (stably sorted by `start`), text stripped, `near` labelled with
the user's name or `YOU` and `far` with `REMOTE`; `channels` lists each
channel whose status is `transcribed` (near first), `skipped` maps each
skipped channel to earmark's `reason`, `harmonized_drops` is
`harmonize.dropped`, and `duration_s` holds each transcribed channel's
duration; `languages` holds each transcribed channel's language (empty
when earmark has none); `warnings` are earmark's, verbatim. A skipped
channel shows the notice "The call channel was silent." (far) or "Your
microphone was silent." (near).

Speaker labels: the near channel is the user's name from settings, or `YOU`;
the far channel of a call is `REMOTE`; an in-person recording is `ROOM`. Every
iPhone recording is in-person.

The apps read `.wav` as well as `.flac`, because the existing archive has both.
A channel's audio is looked up as `.wav` first, then `.flac`, as `find_audio`
in `python/transcribe.py` does: both exist only when an `earshot clean` was
interrupted, and then the `.flac` may be incomplete.

Formats, as the CLI writes them (pinned by `tests/fixtures/meeting-folder/`,
which a Python test and a Swift test both check):

- **Folder name.** `YYYY-MM-DD_HHMMSS` in local time, then `_` and the slug
  when the title gives one. The slug is the CLI's: ASCII capitals lowercased,
  each space becomes `-`, and everything but `a-z`, `0-9`, `-` and `_` is
  dropped. The apps cap the slug at 200 characters, and a new folder whose name
  is taken gets `-2`, `-3` and so on after the slug (`_2` when there is none).
- **`meeting.json`.** The CLI's fields in the CLI's order: `title`, `profile`,
  `mode`, `far_device`, `near_device`, `sample_rate`, `far_channels` and
  `near_channels` (strings), `started_at` and `ended_at`
  (`2026-11-28T09:00:00+0100`), `duration_sec` (whole seconds), `stop_reason`,
  and `files` (`far_remote`, `near_me`, `monitor_stereo`). A field that does
  not apply is `null`. Reading and rewriting keeps every field, known or not,
  in its place. One field of the apps' own (step 24f): `context`,
  `"business"` or `"personal"`, after `files`, written by the iPhone (4.3)
  and by the Mac's Move to (4.15, step 24k), which sets it to the new
  context or removes it for the meetings folder itself. It is optional: a reader treats a missing field, `null`, or any
  other value as no context, so a meeting without it behaves as before. The
  CLI never writes it and reads `meeting.json` only through `dict.get`, so
  it tolerates it. On the Mac the context of the folder a meeting is in decides
  its context (4.6);
  the field is read only to preset an import (4.4).
- **JSON layout.** Python's `json.dump(..., ensure_ascii=False, indent=2)`.
  `meeting.json` ends with a newline; `transcript.json` does not.
  `transcript.json`, `transcript.md` and `notes.md` are byte for byte what
  `write_outputs` and `summarize.py` write from the same input.
- **Writes are atomic.** Each file is written to a hidden temporary file in the
  same folder (`.<name>.tmp-<uuid>`) and renamed over the target. A rename
  makes a new file, so backup exclusion and data protection are set on the
  meeting folder (exclusion covers what it holds, and a new file takes its
  folder's protection class), not on each file. Steps 11 and 13 confirm this
  on a device. Recorded audio is the exception: it is streamed into the
  folder while recording (on the iPhone as `far_remote.wav`, section 4.3).

### 4.3 Audio

Recordings are stored and uploaded as 16 kHz mono FLAC, one file per channel:
lossless at the rate Whisper uses. Uncompressed that is about 115 MB per hour
per channel, and speech in FLAC is usually about half of it. The one
exception is the mix the Mac makes for a call (below), which exists only for
the upload and is sent as WAV, about 115 MB per hour.

Pinned by step 13 (iPhone recording):

- **Capture file.** While recording, the iPhone writes 16 kHz mono 16-bit
  PCM to `far_remote.wav` (a 44-byte header, then the samples), updating the
  header's sizes after every write, so the file is valid up to the last
  write if the app is killed. When the recording stops (or, after a kill,
  at the next launch) the WAV header is repaired to the bytes on disk, the
  audio is encoded to `.far_remote.flac.tmp-<UUID>.flac`, the encoded length
  is checked against the WAV (within 1600 frames), the file is renamed to
  `far_remote.flac`, `meeting.json`'s `files.far_remote` becomes
  `far_remote.flac`, the WAV is deleted, and `.earshot-recording` is
  removed last. Each step can be repeated, so a kill at any point is
  finished at the next launch. If encoding fails, `far_remote.wav` stays as
  the meeting's audio.
- **`meeting.json` on the iPhone.** Written when capture starts with `mode`
  `in-person`, `profile` `iphone`, `far_device` the input's name,
  `sample_rate` 16000, `far_channels` `"1"`, the near fields `null`, and
  `ended_at`, `duration_sec` and `stop_reason` `null` until it stops, and
  (step 24f) `context` the record panel's choice at Record. Finishing,
  launch recovery and rename keep it in place.
  `duration_sec` is the recorded audio in whole seconds (pauses and
  interruptions excluded). `stop_reason` is `manual`, `low-storage`,
  `recorder-exited` (the microphone or the file failed), or `interrupted`
  (the app was killed; `ended_at` is then the WAV's modification time).
- **Where.** `<Application Support>/Meetings/<folder>`, with no context
  folders. The `Meetings` folder and each meeting folder are excluded from
  backup and protected until first unlock before any file is written in
  them.
- **A recording with no audio** (stopped, or recovered, with zero frames)
  is removed with its folder. So is a recording whose `far_remote.wav` is
  shorter than its 44-byte header (a kill before the header was written,
  step 14).
- **Interruptions.** A system interruption (a call) pauses capture into the
  same file. When it ends with the system's "should resume" hint, capture
  restarts on its own; if restarting fails (iOS refuses it in the
  background), it is retried each time the app becomes active. Without the
  hint, or after a media services reset, the recording waits for Resume.
- **Record panel** (step 24d). The main screen's panel shows the title
  field, the elapsed time, and only the controls that apply, decided by
  EarshotCore's `RecordPanel` from the recorder's phase: while idle (also
  while a stopped recording is finishing or launch recovery runs) one Record
  button, disabled until a recording can start; while recording Pause and
  Stop; while paused or interrupted Resume and Stop. The input level bar
  shows only while recording, paused or interrupted. A button's word never
  wraps: the buttons sit side by side, stack when the words do not fit, and
  show only their icons when even one word does not fit, with the word kept
  for VoiceOver.
- **Title keyboard** (step 24l, iPhone). The title field's Return key reads
  Done and lowers the keyboard, keeping the text. Tapping Record, Pause,
  Resume or Stop lowers it first, and so does starting to drag the list.
  Lowering the keyboard never changes the title: what was typed, before or
  during the recording, is the meeting's title, and Stop empties the field
  as before.
- **Context selector** (step 24f; both apps, EarshotCore's `RecordingChoice`).
  It sets where the next recording goes. On the iPhone it is a Business /
  Personal segmented control in its own row right under the title field. On
  the Mac it is the menu window's "Save to" picker, which keeps its three
  choices: Business, Personal and Meetings folder (the meetings folder
  itself). At launch it starts on the settings' default context. When that
  default is the meetings folder itself, the Mac starts on Meetings folder
  and the iPhone on Business. Until the user picks in it, it follows the
  settings' default (read again when the iPhone's Settings sheet closes and
  when the iPhone list appears; on the Mac when the menu window opens). A
  pick holds for the rest of the process: Stop clears the title but keeps
  the choice. It cannot be changed, and does not follow the settings, while
  a recording is in progress (iPhone: the recorder's phase is not idle; Mac:
  the activity is not idle). It is not stored: the next launch starts again
  from the settings. A Mac recording goes to the chosen destination (staging
  `business`, `personal` or `root`) and is delivered to that destination's
  current folder, decided when it is delivered (see Delivery and 4.6); an
  iPhone recording stays in the one
  meetings folder and writes the choice to `meeting.json`'s `context`.

Pinned by step 19 (Mac recording):

- **Staging.** A Mac recording is made in the app container, in
  `<Application Support>/Recordings/<business|personal|root>/<folder>`, where
  the middle folder names the destination chosen at Start (`root` is the
  meetings folder itself). The live recording is never inside the meetings
  folder, so the library and the pending list never see it and the app
  passes no "currently recording" set. A staged folder appears only once its
  `.earshot-recording` marker exists: it is made as `.new-<uuid>`, marked,
  then renamed, and every listing of staging skips hidden names. Delivery also
  treats a source as delivered only when its marker names a real directory
  (not a link, not the source itself) whose files are real files with
  identical bytes, and ignores `..earshot-delivering.tmp-*` files.
- **Capture files.** One live-header WAV per track of the mode, as on the
  iPhone: a call writes `near_me.wav` (the microphone resolved at
  Start, 4.5; after a switch (4.5, step 24w) the same file continues
  from the new microphone, with the gap between the two filled with
  silence) and
  `far_remote.wav` (all system audio, from the process tap); in-person writes
  `far_remote.wav` (the microphone). Both channels are placed on one time 0
  (step 18's Separate clocking) and resampled to 16 kHz mono 16-bit.
- **Silence warning (Mac, step 24n).** In a call, once the near channel has
  30 s of audio and every near sample so far has a peak at or below
  -70.0 dBFS (earmark's silence-skip level, contract section 14, on the
  same 16 kHz samples: an Int16 magnitude of at most 10), the menu window
  shows "<device> has sent no sound for 30 seconds, so your side of the
  call is not being heard. earshot is still recording. Check the
  microphone (is the Mac's lid closed?), or stop and choose another
  microphone in earshot's Settings." It clears for the rest of the
  recording as soon as one louder sample arrives. It never stops the
  recording. After a switch of microphone it is measured again from the
  switch and names the new microphone. With an explicit microphone choice
  and another app using a different microphone, it reads "<device> has
  sent no sound for 30 seconds, so your side of the call is not being
  heard. Another app is using <other>. earshot is still recording." with a
  "Switch to <other>" button (step 24w). Once per recording, after earshot
  has looked at other apps, it is also posted as a notification when
  notifications are allowed. It is not written anywhere, and in-person
  recordings never show it. EarshotCore's `MacRecorder` decides it.
- **End-of-call question (Mac, step 24t).** During a call, earshot looks at
  Core Audio's process objects about every 2 s for the whole recording
  (the same look as step 24w, one read serving both). Every process other
  than earshot's that runs microphone input, at Start or later, is
  watched. When every watched process has, for 10 s, neither input nor
  output running (one that has quit counts), the menu window shows "The
  call seems to have ended. Stop the recording?" with Stop and Keep
  Recording, and, when notifications are allowed, a notification with the
  same two actions. Stop stops the recording as the Stop button does;
  Keep Recording or no answer leaves it running. A process taking a
  microphone again withdraws the question from both places. After Keep
  Recording, earshot asks again only after a microphone has been taken
  again and that has ended in turn. It never asks in person or when no
  other process ran input. Process ids are held in memory for the
  recording only; the only log lines are fixed words and counts.
  EarshotCore's `CallEndWatch` decides it.
- **`meeting.json` on the Mac.** Written when capture has started: `profile`
  `mac`, `mode` `call` or `in-person`, a call's `far_device` is
  `System audio` and `near_device` the microphone's name (after a switch, the
  microphone the recording ended on; then `near_device_at_start` names the
  first one and `near_switch_sec` the whole seconds of near audio before the
  switch, both appended and present only after a switch), in-person's
  `far_device` is the microphone's name and the near fields `null`,
  `sample_rate` 16000, channels `"1"`, `files` naming the WAVs.
  `duration_sec` is the longest channel's audio in whole seconds.
  `stop_reason` is `manual` (Stop), `interrupted` (quit, the Mac going to
  sleep, or recovered at launch after a crash) or `recorder-exited` (an input
  stopped delivering for 5 s or reported itself gone, or a WAV write
  failed).
- **Finishing** (at stop, at quit, or at the next launch): each channel's
  WAV is repaired and encoded to `.<base>.flac.tmp-<UUID>.flac`, length
  checked (1600 frames), and renamed to `<base>.flac`; `files` is updated;
  the WAVs are deleted; the marker is removed last. A recording in which any
  of its channels has no audio is removed. A failed encode keeps that
  channel's WAV.
- **Delivery.** The source in the container is removed only after the meeting
  is complete in its final place, on one volume or across volumes. A finished
  staged recording is copied (not moved) into the destination's current folder under a hidden
  name `.earshot-incoming-<folder>`; the copy is checked (same files, same
  sizes); the first free folder name is chosen (`-2`, `_2`); a marker
  `.earshot-delivering` holding the destination and that exact final name is
  written atomically into the staged source; the
  copy is renamed with a rename that refuses an existing destination; only
  then is the staged folder removed (its files first, the marker last). After
  a kill: a hidden copy whose staged source exists is an interrupted copy and
  is removed, and the recording is delivered again; a hidden copy with no
  source should not exist, and is kept and reported (the app says so once per
  run), never deleted. A staged source is removed as delivered only when its
  marker names a final folder of the same destination, that exact folder
  exists and has no `.earshot-incoming` prefix, and it holds every source file
  with the same size and identical bytes. A source with no marker is never
  taken as delivered, whatever the meetings folder holds; a marker naming a
  folder that is missing or different is removed and the recording is
  delivered again. A copy that fails the check is removed and the recording
  stays staged.
  Delivery runs after each stop, after launch
  recovery, and after the meetings folder is chosen again. When the meetings
  folder is unavailable (the bookmark does not resolve, access is refused,
  it resolves into a Trash folder, or it is not a directory), the recording
  stays in staging and the app sends the user to choose the folder again.

  Pinned by step 24r (context folders, EarshotCore; 4.5 says what the app
  reaches):
  - **The target is decided at delivery time.** A recording started while
    Business pointed at one folder and delivered after it pointed at another
    goes to the other, its current folder. The staging folder names stay
    `business`, `personal` and `root`. The standard `business/` and
    `personal/` folders are made when missing, as before. A folder the user
    chose is never made: missing means unplugged or deleted.
  - **The marker** keeps its two-line form, `<staging name>`, newline,
    `<final name>`, for the standard folders and the meetings folder. For a
    chosen folder it has a third line, that folder's location key (4.12,
    `business@<id>`), whose context is the destination's. A marker with any
    other form is no marker, as before.
  - **A chosen current folder that cannot be reached** keeps that recording
    staged and finished, with no route change and no call to "choose the
    meetings folder again"; the pass goes on with the other recordings, and
    the report names the context. The same holds for a marker that names a
    chosen folder that is in the list but cannot be reached now: marker and
    source are left alone, since delivering again would duplicate the
    meeting. A marker that names a chosen folder no longer in the list
    (forgotten with Remove) is removed, and the recording is delivered again
    to the current folder.
  - **Cleaning up** looks for `.earshot-incoming-*` in every reachable folder
    of the library's scan (4.6), earlier folders included.
  - **More triggers** (app): after a context folder is chosen or removed in
    Settings, and when the app becomes active or a volume mounts while a
    recording waits for a context folder. The record panel's line is read when
    the menu opens and after each delivery pass.
  - **Record** is refused before anything starts when the destination's
    current folder is a chosen one that cannot be reached: "The Business
    folder cannot be found. Reconnect its disk, or choose another folder for
    Business in earshot's Settings. Nothing was recorded." The other context
    and the meetings folder are unaffected.

Pinned by step 22 (Mac upload conversion):

- **Which files.** A meeting the Mac app did not record (no `profile` `mac`:
  the CLI's, the iPhone's, or one without a readable `meeting.json`) has each
  channel file it uploads converted, unless the file's header says it is
  already FLAC at 16000 Hz with one channel. `.wav` files are always
  converted; so is any other FLAC (the CLI's `earshot clean` kept the
  recording's rate and channel count) and any file whose header cannot be
  read. The Mac app's own recordings upload as step 20 sends them.
- **How.** The Mac reads the source with AVFoundation, mixes its channels to
  one by averaging, resamples to 16 kHz through the step 19 FLAC writer, and
  writes `near.flac` or `far.flac` (as `python/transcribe.py` names its
  upload) into `<Application Support>/Transcription/Uploads/convert-<UUID>/`.
  The written length must be within 1600 frames of the source's length at
  16 kHz. The folder is removed when the submit ends, whatever its outcome;
  a pass that starts with no job running removes every `convert-*` folder
  left there. The original file is only read: nothing in the meeting folder
  changes except the job state and the transcript files.
- **Request key.** Computed over the original files (name, size, mtime), as
  `request_key` in `python/transcribe.py` does, so the CLI and the app resume
  each other's single-channel jobs.

Pinned by step 24o (the call mix):

- **The mix.** For every call it sends, the Mac adds the microphone
  file and the call-audio file sample by sample at 16 kHz mono
  (decoded with AVFoundation from any rate or channel count, channels
  averaged), the shorter padded with silence. If the sum's peak is
  above 0.98 of full scale the whole mix is scaled so its peak is 0.98.
  It is written as a 16 kHz mono 16-bit WAV, `near.wav`, in a
  `convert-<UUID>` folder of the upload staging folder, removed when
  the submit ends and swept like step 22's folders. The meeting
  folder's audio is only read. For a meeting the Mac did not record,
  the call audio is converted for upload as step 22 says, and the mix
  is made from the originals.
- **Upload.** `near` is the mix, `far` the call audio, `harmonize`
  `false`, as one `/v1/calls` job in the `call` slot.

### 4.4 Meeting bundle

A single file with the extension `.earshotmeeting`: a standard ZIP archive with
stored (uncompressed) entries, holding one meeting folder's files. Audio is
optional. EarshotCore writes and reads it in pure Swift. An import validates
the archive (no path that leaves the meeting folder, known file names only,
size limits) before writing anything.

Pinned by step 07:

- **Layout.** Every entry is `<folder name>/<file>`, one level, under a single
  top-level folder named as the meeting folder (`2026-11-28_090000_weekly-sync`).
  The folder name parses as a meeting folder name, its slug uses only `a-z`,
  `0-9`, `-` and `_`, and it is at most 230 bytes. A directory entry for that
  folder is accepted on import and never written.
- **Files.** `meeting.json` (required), `transcript.json`, `transcript.md`,
  `notes.md`, and with audio at most one file per channel (`near_me`,
  `far_remote`, `.wav` or `.flac`, chosen as `find_audio` does). Nothing else:
  never `.earmark.json`, `.earmark-summary.json`, `.earshot-ignore`,
  `monitor_stereo`, temporary files or anything unknown (so never the
  `earlier-transcript` copies, `.earshot-transcribe-again` or
  `.earshot-earlier-notes` of 4.16).
- **Entries.** Method 0 (stored), general-purpose flags `0x0800` (UTF-8 names)
  only, no data descriptor, no ZIP64, no encryption, a fixed DOS time of
  1980-01-01 00:00, Unix mode 0644. Written and read in 1 MiB chunks.
- **Limits.** `meeting.json` 1 MiB; `transcript.json`, `transcript.md` and
  `notes.md` 64 MiB each; each audio file 2 GiB; all entries together
  4,000,000,000 bytes; at most 16 entries. Export refuses what import would
  refuse.
- **Import.** Every check (structure, names, flags, sizes, every CRC, and that
  `meeting.json` parses as a JSON object) passes before anything is written.
  The files are then copied into a hidden staging folder beside the
  destination and the folder is moved into place, so a meeting folder never
  appears half written.
- **Collision.** A folder of the same name in any folder the library scans
  (4.6: the meetings folder, `business/`, `personal/`, and every reachable
  chosen folder, current or earlier; step 24r) is reported and nothing is
  written. On request the import
  goes in under the next free name (`-2`, `-3`, ... after the slug, `_2` when
  there is none), as a new recording does.

Pinned by step 16:

- **Type.** The iPhone app's `Info.plist` exports one type,
  `UTTypeIdentifier` `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.meeting-bundle`
  (expanded at build time from the same xcconfig as the bundle ids),
  `UTTypeDescription` `earshot meeting`, `UTTypeConformsTo` `public.data`
  only, and `public.filename-extension` `earshotmeeting`. The iPhone declares
  no document type: it sends bundles and never opens them. The Mac app
  (step 22) exports the identical declaration and adds a `CFBundleDocumentTypes`
  entry whose `LSItemContentTypes` is that identifier, so the two match by
  identifier and by extension.

Pinned by step 22 (Mac import):

- **Declaration.** The Mac `Info.plist` holds the same
  `UTExportedTypeDeclarations` entry as the iPhone's, byte for byte in value,
  and one `CFBundleDocumentTypes` entry: `CFBundleTypeName` `earshot meeting`,
  `CFBundleTypeRole` `Viewer`, `LSHandlerRank` `Owner`, `LSItemContentTypes`
  the identifier. No `NSDocumentClass` and no new entitlement: a file the
  user opens or drops is reachable through the sandbox's user-intent grant.
  The only URL type is step 24's setup link (4.5), the same on both apps.
- **Receiving.** Finder, the Dock icon and AirDrop's "open" reach the app as an
  open-document event, which SwiftUI routes to the library `Window` scene
  (`handlesExternalEvents(matching: ["*"])` on the scene,
  `handlesExternalEvents(preferring: ["*"], allowing: ["*"])` and `onOpenURL`
  on its content), opening the window when it is closed. Drag and drop onto the
  library window uses `dropDestination(for: URL.self)`. Only file URLs whose
  extension is `earshotmeeting` (any case) are taken; a setup link (4.5,
  step 24) goes to `AppModel` instead; anything else is ignored.
  The app does not implement `application(_:open:)` and has no `DocumentGroup`.
- **Flow.** Files are queued and handled one at a time, only once the app is
  ready (4.5's launch routing). Each is inspected first (step 07's checks,
  writing nothing); an invalid one is explained and nothing is written. A
  valid one shows its title, date, and whether it has a transcript and audio,
  and asks where to save it: Business, Personal or the meetings folder itself,
  preset to the context its `meeting.json` names (`context`, 4.2; step 24f),
  else to the settings' default context. The bundle goes to the destination's
  current folder (step 24r). The bundle's files are written
  unchanged whatever the user picks, so a meeting saved elsewhere keeps its
  `context` field; on the Mac the folder decides. A chosen current folder
  that cannot be reached fails the import with "The Business folder cannot be
  found. Reconnect its disk, or choose the folder again in Settings. Nothing
  was added to the library." and writes nothing; a chosen folder is never
  made. The import refuses a collision
  (any of the three locations) and says so, offering "Import as Copy" (the
  next free name, `-2` and so on). On success the library shows All meetings
  with the new meeting selected. The bundle file is left where it is.
- **Leftovers.** Before each import, every `.import-*` folder directly in
  every folder the library scans (4.6; the meetings folder, `business/`,
  `personal/` and the reachable chosen folders; left by an import that a crash
  cut short) is removed. Imports never run two at a time.

### 4.5 Settings

- **In the Keychain:** the token. Device-only, not synchronizable, readable
  after first unlock so a background upload can finish on a locked phone.
- **In app preferences:** the earmark URL, the user's name, the glossary, the
  language, the default context, audio retention days, and on the Mac a
  security-scoped bookmark for the meetings folder (and, since step 24r, the
  folders chosen for Business and Personal, below). On the Mac these are
  `UserDefaults`; on the iPhone they are a file excluded from backup (step
  16a), because iOS always backs up `UserDefaults`.
- The URL must be `https`. The setup check calls earmark before saving.

Pinned by step 09:

- **Server URL.** `https` (any case), a host, an optional port and path
  prefix; no user, password, query or fragment (an empty `?` or `#` counts).
  Trailing slashes are dropped. Each refusal has its own reason and plain
  message. The stored form is the normalized URL text.
- **Connection check.** `GET /healthz` first, without the token: it must
  answer 200 with a JSON object whose `status` is `ok`. Then
  `GET /v1/whoami` with the token; a 404 there (a server older than 1.2) falls
  back to `GET /v1/jobs/<random 32 hex digits>`, where 404 means the token was
  accepted. Only `GET` is sent, so nothing is created. The outcome is
  accepted (with whoami's label and API version when given) or exactly one of:
  cannot reach (no response), TLS failure (`NSURLErrorDomain` codes -1200 to
  -1206, on `/healthz` only), not earmark (any answer earmark would not give),
  earmark unavailable (a 5xx), token rejected (401). No retry, no wait.
  Messages are the app's own text, never earmark's `detail`.
- **Preferences.** Three keys: `earshot.server-url` (the URL text),
  `earshot.settings` (the settings value as JSON: `user_name`, `glossary`,
  `language`, `default_context`, `audio_retention_days`), and on the Mac
  `earshot.meetings-folder-bookmark`. Reading is lenient per field, so a bad
  stored value falls back to its default and never blocks launch. Defaults:
  no name (`YOU`), no glossary, detect the language, context `business` (as
  `etc/earshot.conf` ships), 14 days. Retention days are 0 to 3650; 0 means
  never delete. Since step 24f the default context is where the record
  panel's context selector starts (4.3; the meetings folder itself starts
  the Mac on Meetings folder and the iPhone on Business) and the import preset for a bundle that names no context
  (4.4).

Pinned by step 24r (context folders, operator decision 10; Mac only):

- **What is built and what is not.** Step 24r built EarshotCore's side of
  everything in this block and in the other places 24r marks (4.3, 4.4, 4.6,
  4.11, 4.12, 4.15): the layout, the keys, the stored list, the refusals, the
  delivery rules, and the layout-taking form of every Mac core type. Step
  24r2 wires the Mac app: Settings, bookmarks, access, the watcher, the
  notices and the dropping of empty earlier folders.
- **The preference.** `earshot.context-folders` holds a list of contexts as
  UTF-8 JSON (`Data`), written compactly with sorted keys, no `/` escaped:
  `{"contexts":[{"current":{"bookmark":"<base64>","id":"0123456789ab",
  "path":"~/Work/Meetings"},"earlier":[{"bookmark":"...","id":"...",
  "path":"..."}],"name":"business"},{"earlier":[],"name":"personal"}],
  "schema":1}`. `name` is the context; `current` is absent while the context
  uses its standard folder; `earlier` lists chosen folders only. An `id` is 12
  lowercase hex characters, unique in the list, and never changes, so a
  folder keeps its meeting keys (4.12) from current to earlier and back. The
  `path` is display text kept so an unreachable folder can be named without
  resolving anything; it is never logged. The key is absent until the first
  choice, and absent means every context uses its standard folder; an
  install that never chooses a folder writes nothing, and its keys, markers,
  preferences and files are what they were. Reading is lenient: no data, bad
  JSON, a schema other than 1 or no `contexts` array reads as no list; a
  folder with a bad id, bad or empty base64 or a non-string path is dropped;
  a repeated id or a repeated context keeps the first; an entry that is not
  an object or names a context this version does not know is kept as it was
  read and written back, so a later version's named contexts survive. It is
  written only when the user chooses or removes a folder, when an empty
  earlier folder is dropped, or when a bookmark went stale. The Business and
  Personal names are the only ones offered; the list shape needs no
  migration for more.
- **The standard folders.** `business/` and `personal/` inside the meetings
  folder are always scanned, are never in the list, and are never dropped,
  even when empty: the CLI writes there and the library keeps showing what it
  writes. When a context's current folder is a chosen one, its standard
  folder is an earlier folder implicitly.
- **Choosing**: Settings has a "Folders" section with the meetings
  folder, a "Business folder" and a "Personal folder" row, each showing its
  current folder and a Choose button (an open panel for folders, New Folder
  allowed). The picked folder is checked, then kept as a security-scoped
  bookmark, as the meetings folder is, with no new entitlement. A bookmark is
  resolved with the security scope, without UI and without mounting a volume.
  A folder counts as reachable when the bookmark resolves, it is not in a
  Trash, access starts, and it is an existing directory; otherwise it is
  unreachable and its access is released. Choosing a folder the context had
  before makes it current again with its old id. Choosing the context's
  standard folder goes back to it. The panel's message is "Choose the folder
  for Business meetings." The decision is made against the layout with the
  context folders resolved again and the meetings folder as held. Access is
  held per folder, and a re-resolution that gives the same place keeps the
  access it has. A chosen current folder that is missing shows "This folder
  cannot be found." under its row, and Remove's help text is "earshot forgets
  this folder. Nothing in it is changed or deleted."
- **Refusals** (EarshotCore decides, nothing is changed, each with a plain
  message), in this order. The app first refuses a folder it cannot write
  to and one it could not keep a bookmark for. Then: in the Trash; the
  meetings folder itself; (the context's own standard, current or earlier
  folder is not a refusal: it means unchanged, standard or reselect); the
  other context's standard, current or earlier folder; a meeting folder, or a
  folder inside one (it or an ancestor holds `meeting.json`,
  `transcript.json`, `far_remote.wav` or `far_remote.flac`); inside the
  meetings folder; inside a known chosen folder of either context; holding
  the meetings folder or a known chosen folder. Folders are compared with
  links resolved, by path component, ignoring case (APFS is case-insensitive
  by default; on a case-sensitive volume this only refuses more). A folder
  that cannot be reached has no place to compare and is ignored. These rules
  keep every folder the library scans apart from the others, except the two
  standard folders inside the meetings folder, which is what makes one folder
  one key and keeps the meetings folder's passing over of `business/` and
  `personal/` the only one.
- **The meetings folder chooser** also refuses a folder that equals, is
  inside, or holds a reachable chosen folder: "This folder overlaps the folder
  for Business meetings. Choose another meetings folder." The first-run and
  lost-folder choosers run only when no layout is usable and are unchanged.
- **A folder that cannot be reached.** An earlier folder is skipped silently
  in the library; Settings shows one line, "Earlier Business folder <path>
  cannot be found.", with a Remove button that only forgets it and touches no
  file. A current folder shows a line in the library and on the record panel
  (4.12) and refuses Record, Move to and import for that context (4.3, 4.4,
  4.15); the library and the other contexts keep working. The app never sends
  the user to the meetings folder chooser for a context folder.
- **Earlier folders are dropped when empty** (decided by EarshotCore, done by
  the app): after a library scan, a chosen earlier folder that was
  reachable, was listed and holds no meeting is removed from the list, when
  the scan's layout is still the layout now and no delivery, import or move
  and no rename, delete or move of the library window is running. A rescan
  follows a drop, so the watcher lets go of the folder. Only the list changes:
  no file is touched. A current folder, a
  standard folder, one that could not be listed and one that was not
  reachable are never dropped.
- **Moving earlier meetings** (step 24s): Settings shows, under a context's
  row, "<N> meetings in earlier folders" and Move Meetings Here… while its
  reachable earlier folders hold meetings. N is counted by a scan of those
  folders only. After a choice that changes a context's folder, and when the
  button is pressed, a sheet asks "Move N existing <Context> meetings to
  <name>?" with Move and Not Now, and says that meetings not moved stay in
  the library where they are. While a move runs, the Folders section's
  buttons are disabled. See 4.15.
- **Logging.** Nothing about a context folder logs a path, a folder name, an
  id or a title: only fixed text and counts.
- **Retention.** A pure rule over library entries and the current time: a
  meeting's audio files (every `far_remote`, `near_me` and `monitor_stereo`,
  `.wav` or `.flac`) are due when it has `transcript.json`, has no
  `.earmark.json`, and its start time (else its newest audio file's
  modification time) is at least N times 86,400 seconds before now. A meeting
  with neither date, or without a transcript, keeps its audio. The rule runs
  on the iPhone (decision 14).

Pinned by step 11:

- **The Keychain item.** One generic password, service `earshot.earmark`,
  account `token`, the token's UTF-8 bytes. `kSecAttrAccessible` is
  `AfterFirstUnlockThisDeviceOnly`, `kSecAttrSynchronizable` is false on add
  and on every query, and `kSecUseDataProtectionKeychain` is true on both
  platforms (on the Mac the file-based keychain would ignore the accessibility
  class). No access group is named, so the app ID is the group. Save adds or
  replaces. EarshotCore's `TokenStore` is the seam; errors carry only the
  operation and the status. On the Mac the data protection keychain needs the
  app ID entitlement, which comes from a provisioning profile, and Xcode
  embeds a profile in a Mac app only when it signs a restricted entitlement.
  App Store Connect refuses a Mac build without one (ITMS-90889). So the Mac
  entitlements carry `keychain-access-groups` with exactly one value,
  `$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`: the
  app's own app ID (operator decision, 2026-12-02; step 24a). As the first
  group it is the default group, and it equals the app ID, so the item is
  stored where it was before and the code still names no group. No other app
  shares it. `apple_config.py --check` requires this value on the Mac. An
  Xcode build and a TestFlight build of the Mac app have the same app ID and
  share the token.
- **The iPhone's groups** (step 24v, 4.18). The iPhone app and its share
  extension carry exactly two entitlements, the same in both:
  `keychain-access-groups` with exactly
  `$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios` (the
  iPhone app's own app ID) and `com.apple.security.application-groups`
  with exactly `group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios`. As the
  app's first group the Keychain group is its default group and equals its
  app ID, so the token stays where every earlier build stored it, nothing
  moves it, and the code still names no group: a query without
  `kSecAttrAccessGroup` searches all of a process's groups, so the
  extension finds the token in the app's group. The Team ID is written
  nowhere; `$(AppIdentifierPrefix)` is filled in at signing.
  `apple_config.py --check` requires both values in both files and refuses
  any other iPhone entitlement.
- **The share setup** (step 24v). A second generic password beside the
  token, service `earshot.earmark`, account `share-setup`, with the same
  attributes (device-only, not synchronizable, after first unlock): JSON
  `{"initial_prompt","language","schema":1,"server"}`, the earmark URL and
  the options Add Link would send (4.17). The app writes it when it is
  ready and removes it when it is not; the extension reads it with the
  token. It is the only copy of a setting outside the preferences file,
  and it never holds the token.

Pinned by step 12:

- **Launch.** No stored server URL (or one that no longer parses) shows the
  first-run setup. A server URL with no token, or a token the Keychain cannot
  read, shows the token screen with a notice (a Keychain failure shows its
  status and a hint, never a crash). On the Mac, no meetings-folder bookmark,
  or one that no longer resolves, shows the folder chooser. Otherwise the app
  is ready. EarshotCore's `AppRouting` decides this.
- **Setup.** Save is enabled only while the connection check of the exact
  address and token now in the fields has passed (and, on the Mac's first run,
  a meetings folder is chosen). Any edit to either field undoes the check.
  Save writes the token to the Keychain first; only then the bookmark (Mac)
  and last the server URL, so a Keychain failure leaves nothing half saved.
  Changing the server from settings may leave the token field blank, which
  checks and keeps the stored token.
- **Token AutoFill** (step 24h). The token field is a `SecureField` with
  `.textContentType(.password)` on both apps, so the system offers
  Password AutoFill and the operator can fill the token from Bitwarden or
  any enabled AutoFill provider. The app has no associated domain and no
  password-manager code, entitlement or network call for this, so the
  provider shows a search rather than a matched entry. The token is still
  stored only in the Keychain item above. If the system offers to save the
  password after Save, decline it unless it saves to the operator's own
  provider: saving to Apple Passwords would sync the token through iCloud
  Keychain, against the no-iCloud rule (section 5).
- **401.** Every later earmark request goes through
  `TokenRejectionWatch`: a 401 answer to a request that carried
  `Authorization` sends the app to the token screen. The setup check uses the
  plain transport and shows its own "token rejected" message instead. The
  summary warm call and its `whoami` (4.1, step 24q) also use the plain
  transport: they are hints, so their 401 is only logged, and the next real
  request finds a rejected token.
- **Settings** are edited as a draft and saved with Save, after
  `EarshotSettings.validated()`. Audio retention days are shown on the iPhone
  only (decision 14); the Mac keeps the stored value untouched.
- **Meetings folder (Mac).** Chosen in an `NSOpenPanel` (folders only, New
  Folder allowed) that opens at `~/Notes/meetings` in the user's real home
  directory, else `~/Notes`, else home. Stored as an app-scoped
  security-scoped bookmark (`.withSecurityScope`, resolved relative to
  nothing) under `earshot.meetings-folder-bookmark`; no bookmarks entitlement.
  At launch the bookmark is resolved, access is started and held for the
  life of the process, and a stale bookmark is replaced. A bookmark that
  resolves into a Trash folder (a path component `.Trash` or `.Trashes`)
  counts as not resolving (step 19). The bookmark is resolved again before
  each delivery of a recording (step 19), so a folder moved on the same
  volume is followed and a deleted one is detected. When it is resolved
  again, access to the newly resolved folder is started before access to the
  previous one is stopped, so a transcription writing into the folder at that
  moment never finds itself without access (step 20).
- **Microphone (Mac, steps 19 and 24n).** `earshot.microphone` holds the
  choice. Absent means Automatic; `{"choice":"system-default"}` means the
  system default input; `{"name", "uid"}` means that device. Any other
  value reads as the system default. It is not in `PreferenceKey.all`
  (that list is the iPhone's migration list). The Settings picker
  (Automatic, System default, then each input) writes it at once, like the
  meetings-folder row. The choice is resolved at each Start (EarshotCore's
  `MicrophoneChoice.resolveAtStart`):
  - **A named device** that is not connected refuses the recording with a
    message naming it.
  - **System default** records the default input.
  - **Automatic, in person,** records the default input.
  - **Automatic, in a call:** earshot reads Core Audio's process objects
    once. It reads no bundle IDs or names. Processes other than its own
    that are running input count. For each, earshot takes the devices it
    reports in input scope that are inputs in the device list. A device
    outside the list (a private aggregate) stands for its first active
    sub-device that is an input without outputs, else its first input.
    - With none, earshot records the default input and the recording
      screen says "No call microphone found; recording <name>."
    - With one, earshot records it.
    - With more than one, earshot picks, in order: one used by a process
      that is also playing audio, then one that is not the default input,
      then by name. The screen says "More than one microphone is in use;
      recording <name>."

  **After Start (step 24w).** During a call, earshot looks again about
  every 2 s, and only while it could act:

  - Automatic after "No call microphone found";
  - any choice while the near channel is silent (the silence warning,
    4.3).

  Step 24t's end-of-call question shares these looks and makes them
  throughout a call (4.3); the follower still acts only in the cases
  above.

  A look is the same read as at Start. The rules are EarshotCore's
  `CallMicrophoneFollower`:

  - **Automatic that found none at Start** moves to the best microphone
    another app starts using (the order above), unless that is the one
    being recorded.
  - **Automatic** also moves when the near channel is silent and another
    app uses a different microphone.
  - **An explicit choice is never moved on its own.** The warning names
    the other microphone and offers "Switch to <name>". The setting is
    not changed.

  The line under the time then reads "The recording moved to <name>,
  the microphone the call is using.", or "earshot could not switch to
  <name>; still recording <old>." when the new device does not start.
  A recording switches at most once and never back.

  **How it switches.** The new device starts while the old one records.
  At its first buffer the old device's audio is closed, the near file
  is padded with zeros for the measured gap (or the overlap is
  dropped), and the old device is stopped. Earlier near audio is kept
  as recorded, and the far channel is untouched, so `near_me` and
  `far_remote` stay aligned sample for sample. If the new device fails
  or gives no audio within 2 s, the old one carries on.

  **Loss.** The recording is watched for loss on the microphone it is
  now using.

  **Privacy.** `near_device` names the microphone the recording ended
  on. Nothing about other processes is stored or sent. The only log
  lines are the outcome words and one count of other process objects
  (steps 24n, 24w).
- **Privacy manifest.** Both apps declare `NSPrivacyAccessedAPICategoryUserDefaults`
  with reason `CA92.1` (the app's own defaults). The iPhone keeps it after
  step 16a: its migration still reads and removes its own old keys.

Pinned by step 16a:

- **iPhone preferences file.** On the iPhone every preference key
  (`PreferenceKey.all`, and Debug builds' own keys) lives in
  `<Application Support>/Settings/preferences.json`, through EarshotCore's
  `FilePreferenceStore`, never in `UserDefaults`. The `Settings` folder is
  excluded from backup and protected until first unlock (step 11's
  `DeviceFileProtection.protectFolder`) at every launch, before the file is
  written. The file is
  `{"schema":1,"values":{"<key>":{"string":"<text>"}|{"data":"<base64>"}}}`,
  keys sorted, written with `AtomicFile`. A missing or unparseable file reads
  as empty; a file that exists but cannot be read (before first unlock) reads
  as empty and is never overwritten until it can be read.
- **Migration.** At the first use of the iPhone store in each process,
  `PreferenceMigration` copies each `PreferenceKey.all` value found in
  `UserDefaults.standard` that the file lacks (the file wins), in one atomic
  write, and only then removes from `UserDefaults.standard` exactly the keys
  it read as a String or Data value in that run. It never removes from a
  store that reads empty (a relaunch before first unlock), and it leaves a
  value of another type in place. It runs on every launch, so a kill at any
  point is finished by the next. The Mac never migrates.
- **Debug launch arguments** (`-earshot.debug.free-bytes` and the like) stay
  in `UserDefaults`' argument domain, which is volatile and never written.

Pinned by step 24 (family onboarding):

- **Setup link.** `earshot://setup?url=<percent-encoded earmark URL>`. Both
  `Info.plist` files declare one `CFBundleURLTypes` entry
  (`CFBundleURLName` `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.setup-link`,
  `CFBundleTypeRole` `Editor`, `CFBundleURLSchemes` `earshot`); no
  entitlement. EarshotCore's `SetupLink.parse` accepts a link only when it
  is at most 2048 bytes, its scheme is `earshot` and host `setup` (any
  case), it has no user, password, port, path or fragment, its query is
  exactly one item named `url` with a non-empty value of printable ASCII
  (0x21 to 0x7E), and that value passes `ServerAddress.parse`. Anything
  else is refused and nothing is filled. The link never carries a token;
  a `token` (or any other) item makes it invalid.
- **Where a link applies.** Only on the first-run setup screen
  (`SetupLink.disposition`): it fills the address field with the
  normalized URL and shows a notice to check it; it never runs the check
  or saves. While the app is still loading it is held until the route is
  known. On any other screen it is refused with "earshot is already set
  up" and the stored address is not changed, so a link can never send the
  stored token to another host.
- **Whose token.** The settings screen asks `GET /v1/whoami` each time it
  loads (through `TokenRejectionWatch`) and shows `TokenHolder`'s text: the
  label verbatim (trimmed; not shown when empty, over 64 scalars, or
  holding a control, format or separator character), or a fixed text for
  an old server (404), no answer or 5xx, a refused token (401) or any
  other answer. The label is not stored.
- **Resuming after a new token.** On the iPhone every route change runs
  the transcription and library passes (step 14); on the Mac the token's
  Save relaunches the route, whose delivery pass runs the transcription
  pass, the library refresh and (since step 24) the summary pass.

### 4.6 Library queries

The rules of `python/meetings.py`, so the apps and the CLI agree on what is in
the archive and what is pending:

- **Where.** A meetings folder's own entries, then `business/`, then
  `personal/`, one level deep each (always, as the CLI scans), then, on the
  Mac since step 24r, each context's reachable chosen current folder and its
  reachable chosen earlier folders (4.5), one level deep each. A chosen folder
  that is unreachable or missing is skipped silently, never an error;
  one that exists and cannot be listed is a problem the Mac does not show.
  The scan reports how many meetings it found in each folder it listed, zero
  included (the Mac drops an empty earlier folder by it, 4.5). The context is
  the context of the folder a meeting was found in (none for one directly in
  the meetings folder). **The CLI sees only the meetings folder and its two
  subfolders**, so it does not list a meeting in a chosen folder. The scan also
  reads `meeting.json`'s optional `context` (4.2, step 24f) as the entry's
  record context; it changes no rule here.
- **A link item** (4.17) is a meeting by its `meeting.json` and
  `transcript.json`. It has no audio, so it is never pending, retention and
  Delete Recording have nothing to remove, and playback has nothing to play.
  Its `mode` is `link`; every rule here that reads `mode` already treats a
  value other than `in-person` as "not in person", and none of them is
  reached without audio. The CLI's scan (`python/meetings.py`) lists it and
  never counts it as pending (step 24u checks this in `apps/ci`).
- **A meeting** is a folder holding any of `meeting.json`, `transcript.json`,
  `far_remote.wav`, `far_remote.flac` as a file. Hidden entries and the
  `business` and `personal` folders are passed over silently; any other folder
  is reported as "not a meeting". A `meeting.json` that cannot be read is
  reported, and the meeting is still listed with what its folder name and
  files give.
- **Newest first** by `started_at`, else the date in the folder name; then by
  folder name, descending.
- **Pending:** no `transcript.json`, at least one channel audio file
  (`far_remote` or `near_me`, `.wav` or `.flac`) of 1024 bytes or more, not
  marked with `.earshot-ignore` (unless asked), and not still recording. A
  folder is still recording when the app says so, or when it has no
  `meeting.json` (or one with no `ended_at`) and its newest channel audio was
  modified less than 600 seconds ago.
- **Search** is a plain-text, case-insensitive phrase match over each
  segment of `transcript.json` and each line of `notes.md` (its
  generated-by footer excluded). Not a regular expression.

### 4.7 Platform layer

Pinned by step 11 (`apps/Shared/Sources`):

- **Transport.** `URLSessionTransport` is EarshotCore's `HTTPTransport` on an
  ephemeral session with no URL cache, cookie store or credential store,
  cookies neither sent nor accepted, TLS 1.2 at least, and every redirect
  refused (the 3xx is returned). `.file` bodies stream from disk.
  `Content-Length` is left to URLSession, which reserves it. A cancelled
  request throws `CancellationError`; other URL errors pass through unchanged.
- **Background uploads.** One background session per app,
  `earshot.uploads`, not discretionary, allowed on cellular, expensive and
  constrained networks (decision 13), with no cache or cookies. Background
  sessions follow redirects on their own (the delegate is not asked); that is
  accepted because they carry only uploads to the validated earmark URL. Each
  task carries an `UploadTicket` (meeting reference, job slot, staged body
  file name) in its `taskDescription`. The meeting reference is the job's
  request key, never a folder name or a title, because the description is
  handed to the system's transfer service (step 14). While a background
  upload runs, its request, `Authorization` header included, is held by the
  system's transfer service (another process), not only by earshot; the app
  never writes the token to a file. `JobRunner.prepareUpload` saves the
  `submitting` state and stages the body; `JobRunner.recordUpload` turns the
  answer into `waiting` (accepted), `failed` (413, 415, 422) or leaves
  `submitting` (anything else), so `run` resumes by polling. The staged body
  is deleted after the answer is recorded.
- **File protection.** On the iPhone, meeting folders and the upload staging
  folder are excluded from backup and set to "complete until first user
  authentication" (not "complete": a background upload must read its body on
  a locked phone). Never on the Mac: backup exclusion would drop the archive
  from Time Machine. The simulator neither sets nor reports protection
  classes, so that part is checked on a device.
- **Logging.** All logging goes through EarshotCore's `AppLogger`. Its
  `LogMessage` accepts only fixed text, integers, doubles, booleans and
  String-backed `CaseIterable` enums, so a token, a path, a title or earmark
  text cannot be interpolated. `Shared/Sources/OSLogSink.swift` is the only
  file that uses `os.Logger`.

### 4.8 iPhone transcription

Pinned by step 14. EarshotCore's `PhoneTranscriber` decides; the app wires it.

- **When.** A pass runs when a recording has been saved, after launch
  recovery, whenever the app becomes active with the server and token set
  up, and on Retry. A pass uploads every meeting in the phone's meetings
  folder that has no `transcript.json`, is finished (no `.earshot-recording`),
  is not ignored, and has far-channel audio of 1024 bytes or more. Nothing
  else starts work: an upload that could not reach earmark waits for the next
  pass.
- **Upload.** Always through the background session (4.7), never the
  foreground transport. The body is staged in `<Application Support>/Uploads`,
  which is excluded from backup and protected until first unlock before any
  body is written. A staged body that no running upload names is removed at
  the start of each pass.
- **Polling, result and DELETE** use the foreground transport behind
  `TokenRejectionWatch` while the app runs. The job state is the `far` slot
  of `.earmark.json`. The transcript is written with the speaker `ROOM` for
  every iPhone recording, then the job is deleted on earmark. A job earmark
  `skipped` is written as a transcript with no segments and the CLI's
  warning (`far: earmark skipped the job (<reason>)`), as `python/transcribe.py`
  does.
- **Settings at upload time.** The glossary and language are read when a
  job is prepared. A job whose request key no longer matches the settings is
  started over (its old job deleted), as the CLI does.
- **Statuses.** Uploading (with a percentage once bytes move), Uploading,
  waiting for earmark's answer (below), Waiting, Transcribing, Done,
  Waiting for earmark (could not reach it, or the token was refused;
  retried on the next pass), or Failed with the reason and Retry. A failure earmark gave (`failed`, refused, lost) is stored in the
  job state and survives a relaunch; Retry starts the job over.
- **Waiting for the answer** (step 24m). When a proxy in front of earmark
  drops the connection instead of answering, iOS retries the background
  upload by itself and tells earshot nothing. So once an upload's progress
  has reported every byte sent and no answer has come for 2 minutes, the row
  says "Uploading, waiting for earmark's answer. Nothing is lost; earshot
  keeps trying." instead of "Uploading 100%", with no Retry. 2 minutes
  because earmark answers within seconds of the last byte, and iOS's quick
  retries are spent by then. The time every byte was first sent is kept per
  upload in `Meetings/.earshot-upload-sent.json` (upload ids and times only),
  so a relaunched earshot shows the text at once, or after the rest of the 2
  minutes; an upload's entry is removed when its answer arrives or it is no
  longer running. Nothing is cancelled, restarted or sent again, and no
  request is added. When the answer comes, the row moves on as above.
- **Files changed** (step 24e). `PhoneTranscriberEnvironment.filesChanged`
  (default: nothing) is called with the folder name after a transcript is
  stored (once the job's state is finished or cleared) and after a resumed
  finish clears `.earmark.json`, so the list can be scanned again.
- **Notification.** When a transcript is written and the user allowed
  notifications: title "Transcript ready", body "A recording has been
  transcribed. Open earshot to read it." No meeting title or transcript text.
  Shown in the foreground too.
- **Warming the summary model** (step 24q, 4.1).
  `PhoneTranscriberEnvironment.warmSummaryModel` (default: nothing) is
  called with `submit` once the background session has taken an upload,
  and with `transcript` after a finished job's transcript is stored; not
  for a skipped job, a resumed finish or an upload that could not start.
  It returns at once; the transcriber never waits for the warm call, and
  its `hasWork` and `waitForIdle()` do not count it, so the grace time in
  the background is never kept for it.
- **Orphan jobs** (step 15). An upload answer for a meeting that no longer
  exists, and a superseded upload's job, go to the deletion queue (4.9), not
  a single DELETE: a job that is still queued on earmark answers DELETE with
  409.

### 4.9 iPhone library

Pinned by step 15. EarshotCore decides; the app wires it.

- **List.** The scan of the phone's meetings folder, newest first (4.6). A
  row shows the title (`meeting.json`'s, else the folder name), the date, the
  duration (`H:MM:SS` or `M:SS`, blank when unknown), the context (step
  24f: "Business" or "Personal" from the folder, else from `meeting.json`'s
  `context`; nothing when neither names one), the recorder's state
  (Recording, Saving), the transcription status (4.8) and the summary status.
  A row with `transcript.json` opens the meeting screen (transcript and
  summary). The list is scanned again whenever the transcriber changes a
  meeting's files (step 24e: `PhoneTranscriberEnvironment.filesChanged`,
  called after a transcript is stored and after a finished job's
  `.earmark.json` is cleared), so a row that turns Done opens on the first
  tap.
- **Links** (step 24u, 4.17). The list's toolbar has "Add Link…". Links
  that are not yet a meeting are rows of their own above the meetings,
  newest first: the link's host, the time it was added, and its status.
  A link item that is done is an ordinary meeting row: its title on one
  line, "Link" in place of a recorder state, and never "Audio removed".
- **Row menu** (step 24e). A long press on a row shows EarshotCore's
  `MeetingRowMenu`, in this order: Open Transcript (with `transcript.json`),
  Play Recording (with channel audio; disabled while a recording is in
  progress), Rename, Share, Delete Recording (4.14's rule), Delete Meeting.
  A row that is recording or saving shows no menu. Swipe actions stay
  Delete (the meeting), Rename and Share. Play Recording opens a player
  sheet that starts playing and stops when it closes.
- **Search** is `LibrarySearch` over the phone's meetings (4.6), as the user
  types, with no context lines and the default limit of 500 hits. A result
  shows the meeting and its first hit, verbatim.
- **Summaries** (decision 15). Only a tap on Summarize submits. The input is
  `MeetingFolder.summaryInput()`, the instructions `SummaryInstructions.default`,
  the job state `.earmark-summary.json`. A pass (when the app becomes active)
  resumes a job the user started (a saved state that is not failed, whose key
  still matches the transcript), finishes a saved `deleting` state, and shows
  a saved failure; it never submits a summary the user did not ask for. On
  success `notes.md` is written, then the job is deleted. Statuses: sending,
  waiting, summarizing, waiting for earmark, failed. A failure shows the step
  03 message, earmark's text verbatim, and the step 03 hint. Summarize again
  replaces `notes.md`. The summary is shown as its Markdown source, as plain
  text in a read-only text view with no data detectors. Opening the meeting
  screen asks `SummaryWarmer` to warm the summary model when the meeting has
  `transcript.json` and no `notes.md` (step 24q, 4.1); nothing on the screen
  depends on it.
- **Rename** rewrites `meeting.json`'s `title` (control characters removed,
  stripped, not empty), every other field in place. The folder name and an
  existing transcript keep the old title. Refused while the recording is
  unfinished or when `meeting.json` is missing or unreadable.
- **Delete** (Delete Meeting in the row menu), after a confirmation, refused while the recording is
  unfinished: the app stops the transcriber's and summarizer's work on the
  meeting; every job id in `.earmark.json` and `.earmark-summary.json` is
  added to the deletion queue (written before anything is removed); the
  folder is renamed to `.deleting-<UUID>` beside it (hidden, so it leaves
  the list at once) and removed. A `.deleting-*` folder left by a failed
  removal is removed at the next pass. An upload still running is not
  cancelled: its answer finds no meeting and its job is queued (4.8).
- **Deletion queue.** `<meetings folder>/.earmark-deletions.json`,
  `{"jobs": [{"job_id", "queued_at"}]}` (`queued_at` ISO 8601 UTC, seconds),
  written atomically. It is drained on every pass and after each delete: one
  DELETE per job, in order. Deleted, 404 and 410 remove the entry; 409 (the
  job is still queued or running) and other answers keep it; no response, a
  transient status or 401 keep it and stop the drain. An entry still not
  deleted after an answer that was neither transient nor 401, 30 days after
  it was queued, is dropped. An unreadable file counts as empty.

### 4.10 iPhone sharing and audio retention

Pinned by step 16. EarshotCore decides (`MeetingShare`, `PhoneAudioRetention`);
the app wires them.

- **Share** (decision 16) offers "Send to earshot on a Mac" (a
  `.earshotmeeting` bundle, 4.4, with an "Include audio" switch, on by
  default when the meeting has audio) and "Share as text" (copies of
  `transcript.md` and `notes.md`, bytes unchanged, named
  `<folder name>-transcript.md` and `<folder name>-notes.md`, only those that
  exist). Refused while the recording is unfinished. A link item (4.17)
  has no audio: the switch is not shown, and neither is "Audio removed".
- **Outgoing files.** Each share is prepared in
  `<tmp>/Outgoing/<UUID>/`. `Outgoing` and the share's folder are excluded
  from backup and protected until first unlock before any file is written,
  and the class is set again on the written files. The share's folder is
  removed when the share sheet completes or is cancelled; anything left in
  `Outgoing` is removed at launch.
- **Share sheet.** `UIActivityViewController` with file URLs. Excluded: every
  `UIActivity.ActivityType` constant Apple documents except `airDrop`
  (`addToHomeScreen`, `addToReadingList`, `assignToContact`,
  `collaborationCopyLink`, `collaborationInviteWithLink`, `copyToPasteboard`,
  `mail`, `markupAsPDF`, `message`, `openInIBooks`, `postToFacebook`,
  `postToFlickr`, `postToTencentWeibo`, `postToTwitter`, `postToVimeo`,
  `postToWeibo`, `print`, `saveToCameraRoll`, `sharePlay`), and the people
  suggestions row (`excludedActivitySectionTypes = .peopleSuggestions`).
  Save to Files has no constant and stays. App extensions (Apple's and third
  parties') have no documented constant and cannot be excluded; the options
  screen says to choose AirDrop or Save to Files.
- **Retention** (decision 14) applies 4.5's rule to the phone's meetings
  folder, and also keeps the audio of a meeting whose recording is unfinished
  (`.earshot-recording`) or that a share is reading. A summary job does not
  keep audio: its input is the transcript. `meeting.json` is not changed
  (as `earshot clean --purge-audio` leaves it). A sweep runs when the app
  becomes active and at least 86,400 seconds have passed since this
  process's last sweep (the first activation always sweeps; a clock moved
  back counts as due), and an hourly check while the app stays active runs
  the same test. A row shows "Audio removed" when the meeting is not a link
  item (4.17) and has
  `transcript.json` and no `far_remote` or `near_me` audio. Delete Recording
  (4.14) removes the same files, through the same `PhoneAudioRetention`
  actor, so it never runs during a sweep or while a share holds the meeting.

### 4.11 Mac transcription

Pinned by step 20. EarshotCore's `MacTranscriber` decides; the app wires it.

- **Which meetings.** Only the app's own recordings: a meeting in a folder
  the library scans (the meetings folder's own entries, `business/`,
  `personal/` and, since step 24r, the reachable chosen folders, as 4.6 scans
  them, so hidden folders such as `.earshot-incoming-*` are never seen) whose
  `meeting.json` is readable and has `profile` `mac`, with no
  `transcript.json`, no `.earshot-recording`, no `.earshot-ignore`, and the
  route's channel audio at 1024 bytes or more each. Meetings the CLI or the
  iPhone made are left alone, pending or not, until the user clicks
  Transcribe in the pending view (4.13). From then on the meeting is taken in
  this process, and after a relaunch it stays taken while the route's slot in
  `.earmark.json` holds a state the app wrote (it has `started_at`, as 4.12
  uses for summaries). A pass reads the `.earmark.json` of such a meeting
  only when the scan says it has one, and never touches one the CLI is still
  recording into (4.6). It is routed by the rule below with `mode` read from
  `meeting.json` (a missing or unreadable record counts as a call, as the CLI
  does), and its audio is converted for upload (4.3, step 22; a call's mix,
  step 24o, is always made). A call with `.earshot-transcribe-again` (4.16)
  is also taken, whoever recorded it, and is treated as having no
  transcript while that file is there and its `transcript.json` is not
  made from the mix.
- **When.** A pass runs after every delivery pass of the recorder (so after
  each stop, after launch recovery and after a folder is chosen), on Retry,
  when the app becomes active, when the Mac wakes, and every 300 seconds while
  a meeting is waiting for an unreachable earmark. Only while the app's route
  is ready.
- **Route.** A meeting whose `mode` is not `in-person` and that has both
  channels (each `find_audio`'s file, 1024 bytes or more) goes to
  `POST /v1/calls` as one job in the `call` slot, sent from the mix (4.3,
  step 24o) and labelled as "Call labels" says. Otherwise the one usable channel goes
  to `POST /v1/transcriptions` in its own slot (`far` or `near`): far is
  `ROOM` in person and `REMOTE` for a call, near is the user's label. Against
  a server without `/v1/calls` a call is refused with step 08's message and nothing is
  uploaded, until Retry.
- **Upload.** Foreground, through `JobRunner.run` and the app's
  `TokenRejectionWatch` transport. The Mac app is never suspended, so the
  background session is not used; the token stays in earshot's own process.
  Staged bodies are in `<Application Support>/Transcription/Uploads` in the
  container, and a pass that starts with no job running removes every file
  there. Quitting during an upload costs that upload: the state stays
  `submitting` and the next launch sends it again. While jobs run, the app
  holds a `userInitiatedAllowingIdleSystemSleep` activity so App Nap does not
  slow them.
- **Settings at upload time** as on the iPhone (4.8): glossary and language
  are read for each pass; a changed request key starts the job over, and the
  old job id goes to the deletion queue first.
- **Results.** As step 05 (single channel) and step 08 (call) write them,
  with the injected clock and time zone. If `transcript.json` appeared while
  the job ran (the CLI wrote it), it is kept, not overwritten, the app's job
  is still deleted, and no notification is shown. Every transcript write
  (a result or a skipped single channel) goes through one path that never
  replaces a file, except the result of Transcribe Again (4.16), which
  replaces `transcript.json` and `transcript.md` only once a kept copy
  holds their exact bytes: transcript.json and then transcript.md are each published
  by linking a temporary file into place, and an existing file at either name
  means someone else wrote it, so both files are kept and the job still ends
  with no notification. If transcript.md cannot be written after the app's
  own transcript.json was published, that json is removed, only while it is
  still the same file and holds exactly the bytes the app wrote (a writer that
  rewrites a file in place keeps its inode), so the folder is not read as
  finished. The app never unlinks at the public name: it renames its json to
  a hidden `.transcript.json.discard-<UUID>` in the same folder and checks it
  there. If it is ours it is unlinked; if not (a writer replaced or rewrote
  it), it is linked back to `transcript.json`, and if something new has
  appeared there it stays hidden under that name, visible to the user and
  never deleted. The temporary file that published the app's
  `transcript.json` keeps its link to it until the write ends (step 24j), so
  while the app may still rename or remove that file it has a second name: an
  atomic writer that follows a singly-linked file to its current path
  (Foundation's `Data.write(.atomic)` on macOS 26 does) then writes
  `transcript.json` itself, never the hidden name. When the app removes its
  json, that kept link goes just before the hidden name; in every other
  outcome it goes when the write ends. Before each write the app removes only its own
  `.transcript.json.tmp-*` and `.transcript.md.tmp-*` files that a crash left
  and that are older than a minute. Where the volume cannot make hard links (link fails with
  ENOTSUP, EOPNOTSUPP, EPERM, EXDEV, EMLINK or ENOSYS), the app checks that the
  target is absent and renames the temporary file onto it, and logs one fixed
  line. A crash between the json and md writes leaves a json-only folder,
  which the next pass treats as already transcribed. After a transcript is
  written, every other entry of `.earmark.json` (`near`, `far` or `call` jobs
  another run left) has its job id queued for deletion and is removed. Then
  the job is deleted on earmark and the notification of 4.8 is shown (same
  text, asked for after the first recording is saved, shown in the
  foreground too). A `skipped` single-channel job is written as on the
  iPhone; a `skipped` call is a failure.
- **Call labels** (step 24o; EarshotCore's `CallLabels`, `CallReferee`,
  `TranscriptDocument.fromMix`). The words come from the mix's (`near`)
  segments; `far` segments only decide labels and are never shown. Per
  mix line, the far words are those of the far lines that end at or
  after 10 s before its start and start at or before 10 s after its end.
  Words are contract section 14's normalization, per token for the
  line and per line for the far text. The line's words are matched to
  the far words as in-order, non-overlapping common runs of at least 3
  words, chosen to maximise matched words (ties: the shortest run that
  reaches the maximum; on the way back, a run when recorded, else the
  earlier mix word is dropped first). Matched words are `REMOTE`. An
  unmatched run is the user's when it has at least 3 words and the
  audio shows at least max(0.5 s, 0.12 s per word) of local sound
  within its estimated time (token position within the line) widened by
  2 s each side. A line with no matched words is the user's when the
  line's own time holds at least min(0.5 s, 0.1 s per word) of local
  sound. Then a matched run of fewer than 5 words between two of the
  user's runs is the user's. A token is the user's when more than half
  of its normalized words are; a token with none follows the token
  before it (the first is `REMOTE`). Without audio evidence (a file
  cannot be decoded, or either is shorter than 200 frames, about 3.2 s)
  an unmatched run is the user's from 8 words, and a line with no
  matched words is the user's when it has 8 words or no far words near
  it; the transcript then carries one warning. The exact rule is
  `apps/ci/call_labels.py`, whose fixture the Swift tests match.
- **Local sound** (the audio referee). The microphone file and the
  call-audio file are cut into 512-sample Hann frames every 256 samples
  (16 ms) and summed into 16 mel-spaced bands from 150 to 7000 Hz. The
  echo's power in each band is predicted from the call audio's band
  power over 24 frames starting 2 frames before the lag of best
  envelope correlation (-10 to 40 frames), with non-negative weights fitted
  by least squares to the recording itself, three rounds that leave out
  frames much louder than the prediction, per 60 s block over a window
  of the neighbouring blocks when the call audio is active there for at
  least 300 frames, else over the whole recording. A frame is local
  sound when the microphone's power above its noise floor (10th
  percentile per band), averaged over 12 frames, is over 10 times the
  summed floor and over 6.3 times the averaged predicted echo. It runs
  off the main actor and the transcriber's actor.
- **Silent channels.** The microphone is silent when the peak of its
  first 300 s, in dBFS rounded to one decimal, is at or below -70.0 and
  the call audio's is above it (earmark's rule, measured by the Mac on
  the files); the reason (`silent (peak -91.0 dB)` or `silent (no
  signal)`) goes into `skipped.near`, the row shows "Your microphone was
  silent." and every word is `REMOTE`. When earmark skips the call
  channel every word is the user's and the row shows "The call channel
  was silent.".
- **Statuses** are 4.8's, with Mac wording: "Waiting for earmark. earshot
  tries again every few minutes." and "click Retry". A call refused for an
  old server shows step 08's message. A done meeting shows the skip notices
  of its `transcript.json` (step 08). The menu shows the three newest rows;
  the library window (4.12) shows each meeting's status in its row and its
  detail, with Retry.
- **Warming the summary model** (step 24q, 4.1).
  `MacTranscriberEnvironment.warmSummaryModel` (default: nothing) is called
  with `submit` when a pass starts a job that uploads (the plan's `upload`
  step, Transcribe Again included, not a job that resumes polling or one a
  Transcribe Again limit defers), and with `transcript` when the app
  publishes its own transcript of a finished job (not a skipped channel,
  not a transcript someone else wrote meanwhile). It returns at once and is
  never part of `hasWork`.
- **Deletion queue** (4.9's rules) is
  `<Application Support>/Transcription/earmark-deletions.json`, drained at
  every pass. A job whose meeting folder disappears while it runs is queued.
  A job whose `.earmark.json` entry the CLI removed while the app was not
  running is not known to the app and stays on earmark.

### 4.12 Mac library

Pinned by step 21. EarshotCore decides (`MacMeetingsLocation`,
`MacLibrarySection`, `MacLibraryRow`, `MacMeetingDetail`, `RecordingPointer`,
`LibraryChanges`, `MacMeetingEditor`, and `PhoneSummarizer` with a
`MeetingLocator`); the app wires it.

- **Window.** A sidebar (All meetings, Business, Personal, and Other for
  meetings directly in the meetings folder, shown only when there are any),
  each with its count; the list of the chosen section, newest first (4.6); a
  detail with the transcript and the notes. The scan is 4.6's over the
  meetings folder.
- **Key.** A meeting is known as `business/<folder>`, `personal/<folder>` or
  `<folder>`, as `MacTranscriptionItem` keys it (4.11), and, in a folder the
  user chose (step 24r), as `business@<id>/<folder>` or `personal@<id>/<folder>`,
  where `<id>` is the 12 lowercase hex characters of 4.5. The part before the
  `/` is the meeting's location key. Two meetings with the same folder name in
  different folders have different keys, are both listed, and every action
  reaches the one its key names. A key never changes when the user changes
  folders: the standard folder keeps `business` whether it is current or
  earlier, and a chosen folder keeps its id from current to earlier and back,
  so a running job, a reservation, a held status or a selection survives the
  change. On the standard layout every key is what it was, so no saved state
  needs migrating (no key is stored on disk). A key that comes back
  from the screen is parsed and checked before any file is touched: one
  optional location key (`business`, `personal`, `business@<id>` or
  `personal@<id>`), then a name that is not empty, holds no `/` or
  NUL, does not start with `.`, and is not `business` or `personal` at the
  top level; the location must be one of the layout's reachable folders, and
  the key names an existing directory in it.
- **Row.** Title (`meeting.json`'s, else the folder name), date, duration,
  context, and one status line: the transcription status (4.11, Mac wording)
  while one is shown and not Done; else the summary status (Mac wording);
  else "Not transcribed" without `transcript.json`; else "Summarized" with
  `notes.md`; else nothing. A meeting waiting to be transcribed again
  (4.16) whose transcription status is none or Done shows "Waiting" as its
  transcription status. The status line is always one line (blank
  when empty), truncated with the full text as a tooltip, so a row's height
  never changes with its status (step 24i).
- **Detail.** The transcript is `transcript.json` as `TranscriptPage` lines
  (speaker labels verbatim, `REMOTE-1` and the like included, shown when
  there is more than one speaker); when `transcript.json` is missing or
  cannot be read, `transcript.md` verbatim; the notes are `notes.md` verbatim,
  as its Markdown source. A done meeting shows its skip notices (step 08).
  Under them the detail shows 4.16's lines: the offer with its Transcribe
  Again… button, the waiting line, or the earlier-summary line.
  Transcript and notes are shown in a read-only plain-text `NSTextView`: not
  rich text, no link detection, no data detection, no text checking, set
  through `string`; every other user or earmark string is `Text(verbatim:)`.
- **Search** is `LibrarySearch` over the whole meetings folder whatever the
  sidebar shows, as the user types (after a 250 ms pause), with no context
  lines and the default limit of 500 hits, as on the iPhone (4.9).
- **Summaries** as 4.9, by key, through `PhoneSummarizer` with
  `MeetingLocator.mac`, and with Mac wording ("click", and "earshot tries
  again every few minutes"). A pass runs when the library starts, when the app
  becomes active, when the Mac wakes, after each delivery pass of the
  recorder (step 24: so after a new token is saved), and every 300 seconds
  while a summary waits for an unreachable earmark. On the Mac a pass resumes or finishes only a saved
  summary state an app wrote (it has `started_at`); a state the CLI wrote is
  left to the CLI until the user clicks Summarize. Selecting one meeting in
  the list (or revealing it after an import) asks `SummaryWarmer` to warm
  the summary model when it has `transcript.json` and no `notes.md` (step
  24q, 4.1); a reload of the detail does not.
- **Rename** is 4.9's: `meeting.json`'s `title` only. It is also refused while
  the CLI is still recording into the folder (4.6's still-recording rule). It
  never touches the folder name or `.earmark.json`; a running transcription
  job keeps its state, since its request key reads only the audio files.
- **Delete**, after a confirmation, is refused when the folder is gone, when
  the recording is unfinished (`.earshot-recording`), while the CLI is still
  recording into it (4.6), while it is being delivered (a staged recording's
  `.earshot-delivering` marker names this folder in this destination, 4.3), or
  while it is being transcribed (`MacTranscriber` has a task for it). The
  transcription check reserves the meeting, so no pass starts a job for it
  until the delete ends. Then the summarizer forgets it and 4.9's delete runs
  with the Mac's deletion queue (4.11): job ids queued first, the folder
  renamed to `.deleting-<UUID>` beside it and removed (not moved to the
  Trash). A transcriber pass then drains the queue. `.deleting-*` leftovers in
  every folder the library scans (4.6) are removed at each library refresh.
- **Delete Recording…** (step 24e) in a row's context menu, shown only when
  4.14's rule offers it and no transcription status is in flight, after a
  confirmation: refused as Delete is (gone, unfinished, the CLI recording,
  being delivered, being transcribed, with the transcriber's reservation held
  while the files are removed), then 4.14's removal. Delete is otherwise
  unchanged. The Pending view's "Delete Recording…" (4.13) still deletes the
  whole folder: those meetings have no transcript.
- **Link items** (step 24u, 4.17). The detail of a meeting whose
  `meeting.json` has `mode` `link` shows "Link: <source_url>" (verbatim,
  one line, selectable, never a link) in place of the player, and never
  "Audio removed".
- **Player** (step 24e). The detail shows 4.14's player above the
  Transcript / Notes picker, or "Audio removed" when the meeting has no
  channel audio. A click on a transcript line's `[HH:MM:SS]` jumps there.
- **Layout** (step 24i). The window's minimum is 820 x 520 and everything
  lays out within it: no column has a minimum height that depends on its
  text. The detail's title is at most 2 lines and each status, notice or
  failure line at most 2 lines, each truncated with the full text as a
  tooltip; the detail is top-aligned and the transcript or notes view takes
  the rest. Selecting a meeting never rescans and never changes the list's
  order.
- **Toolbar** (step 24i). The open meeting's toolbar holds Summarize and a
  More ("…") menu: Rename…, Move to (a submenu, 4.15), Copy Recording
  Pointer, Reveal in Finder, a divider, Delete…. The row's context menu is
  separate; since step 24k it also has Move to (4.15), and since step 24p
  Transcribe Again… (4.16). Summarize is disabled while a meeting waits to
  be transcribed again.
- **Reveal in Finder** selects the meeting folder in Finder.
- **Copy recording pointer** puts exactly `earshot rec`'s line on the
  pasteboard: `**Recording**: ` then the meeting folder's absolute path as the
  app resolved the meetings folder, then `/`, with no newline.
- **Changes on disk.** An FSEvents stream on the meetings folder
  (directory-level events, 1 s latency, `WatchRoot`, CF types, on a private
  serial queue) feeds `LibraryChanges`: an event in a meeting folder reloads
  the list and, when it is the open meeting, its detail; an event in the
  meetings folder or a context folder reloads the list. Since step 24r the
  rules in EarshotCore take a list of locations, and an event belongs to the
  longest location its path equals or is under, so the stream can watch the
  meetings folder and every reachable chosen folder (the app: one stream
  over the meetings folder and every reachable chosen folder, rebuilt when that
  set changes, and a rescan on a volume mount or unmount); on the standard
  layout this is the rule above; hidden names are
  ignored; a path outside the folder, coalesced or dropped events reload
  everything; a changed root resolves the bookmark again (a lost folder sends
  the user to the folder chooser) and starts a new stream. A changed root that
  leaves the meetings folder usable resolves the context folders again at the
  rescan, and never opens the folder chooser. Rescans are
  coalesced (one runs, one more is queued). The list is also reloaded when the
  app becomes active. If the stream cannot start, the library also reloads
  every 60 seconds.
- **A chosen folder that cannot be reached** (step 24r and 24r2): the
  library shows one line above the list for each context whose current folder
  is a chosen one and cannot be found, "The Business folder (<path>) cannot be
  found. Reconnect its disk, or choose the folder again in Settings. Recording
  to Business is off until then." and the record panel shows a line for the
  selected Save to destination, ending "Choose another place in Save to, or
  reconnect the disk." Nothing else in the library changes.

### 4.13 Mac pending backlog

Pinned by step 22. EarshotCore decides (`MacPendingRow`, `MacPendingActions`,
`MacTranscriber.transcribe(id:)`); the app wires it.

- **Where.** A "Pending" item in the library sidebar, below the sections, with
  the count of pending meetings that are not ignored. Selecting it lists them;
  selecting a row opens the meeting's detail as any other row does.
- **List.** `LibraryPending.select` over the library scan (4.6), in its order,
  with no "recording" set (the app's own recordings are never in the meetings
  folder while live). A row shows the title (else the folder name), the date,
  the length (`RecordingTimeText.elapsed` of 4.6's duration, else "Length
  unknown"), the size of its channel audio as `earshot pending` prints it
  (bytes / 1,000,000, rounded half to even, then ` MB`), call or in person,
  the context, and the transcription status (4.11, Mac wording) when there is
  one. Below the list: "N ignored recordings hidden." when there are any, and
  a "Show Ignored" switch that adds them, marked "Ignored".
- **Actions** of a row that is not ignored and whose status is none, failed or
  waiting for earmark: Transcribe, Ignore, Delete Recording…. A row being
  uploaded, waiting or transcribed offers none. An ignored row offers Stop
  Ignoring and Delete Recording….
- **Transcribe** is refused, with a message, when the folder is gone, the
  recording is unfinished or the CLI is still recording into it (4.6), it is
  being delivered (4.12), it has a transcript, it is ignored, or it has no
  channel audio of 1024 bytes or more. Otherwise `MacTranscriber` takes the
  meeting (4.11) and runs a pass with a retry for it, so a saved failure
  starts over.
- **Ignore** writes `.earshot-ignore` (step 06), as `earshot pending`'s
  ignore does. It is refused while the folder is gone, unfinished, recorded
  into by the CLI, or being transcribed (the transcriber's reservation, 4.12,
  is held while the marker is written), and it drops the transcriber's
  request. **Stop Ignoring** removes the marker.
- **Delete Recording** is the library's delete (4.12), with the same
  confirmation and refusals: the whole meeting folder goes, as `earshot
  pending`'s delete does.

### 4.14 Delete Recording and playback

Pinned by step 24e. EarshotCore decides (`MeetingAudioRemoval`,
`MeetingRowMenu`, `MeetingPlayback`, `MeetingPlaybackFiles`,
`TranscriptSeekMap`); the apps wire them.

- **Delete Recording** removes a meeting's audio files (every `far_remote`,
  `near_me` and `monitor_stereo`, `.wav` or `.flac`, as retention does, 4.5)
  and keeps `meeting.json` (unchanged), `transcript.json`, `transcript.md`,
  `notes.md` and `.earmark-summary.json`. It is offered only when the
  meeting has `transcript.json`, has channel audio, has no `.earmark.json`
  and its transcription status is not uploading, waiting or transcribing
  (Mac: and it has no `.earshot-transcribe-again`, 4.16).
  At the time of the delete the same facts are read again from disk and a
  failed one refuses, in this order: gone, unfinished recording,
  (Mac: the CLI recording, being delivered,) no transcript, being
  transcribed (`.earmark.json`, `.earshot-transcribe-again`, an in-flight
  status, or the Mac transcriber's task), no audio; on the iPhone also while a share holds the
  meeting. A file that cannot be removed does not stop the others; the
  delete then reports that some audio may be left. The confirmation says
  what is removed and what is kept.
- **Which files play.** `far_remote` then `near_me`, each `find_audio`'s
  file (4.2), only local files. Nothing is fetched from earmark or any
  other host. With none, the player is replaced by "Audio removed", except
  for a link item (4.17), which shows its source link instead.
- **Player.** Play and pause, a scrub bar, elapsed and total time
  (`RecordingTimeText.elapsed`), back and forward 15 seconds. Total is the
  longest channel. A call's channels are `AVAudioPlayer`s started together
  with `play(atTime:)` on one device time; a seek pauses them and starts
  them again together; a channel shorter than the position is not started.
  Play at the end starts from 0. A player the system stopped (a phone call)
  shows paused.
- **Recording wins.** Play is refused while a recording is in progress
  (iPhone: the recorder is not idle; Mac: the recorder's activity is not
  idle), and Record stops playback before it starts the capture.
  Leaving the meeting screen (or the Mac detail, or the iPhone's player
  sheet) stops playback.
- **iPhone session.** Playback sets the audio session to `.playback`, mode
  `.spokenAudio`, when it starts, and deactivates it (notifying others)
  when playback is closed, before a recording starts, and when the app goes
  to the background, where playback stops. No Now Playing information and
  no remote commands, so nothing shows on the lock screen. No new
  background mode: the existing `audio` mode is the recorder's.
- **Timestamps.** A tap (iPhone) or a single click without a selection
  (Mac) on a transcript line's `[HH:MM:SS]`, brackets included, seeks to
  that segment's `start` (0 when missing, not finite or negative, clamped
  to the total) and starts playing when stopped. The transcript stays
  plain text set as a string, with no link attribute; selection and Copy
  work as before. A `transcript.md` shown because `transcript.json` is
  missing has no timestamps to tap.

### 4.15 Moving a meeting to another context (Mac)

Pinned by step 24k. EarshotCore decides (`MacMeetingMover`,
`MeetingMoveMenu`, `MacTranscriber.moved(from:to:)`,
`PhoneSummarizer.reserve(folderName:)` and `moved(from:to:)`); the app wires
it. The iPhone has one folder and no move.

- **Where.** A "Move to" submenu with Business, Personal and Other (the
  meetings folder itself), in the More menu (4.12) and in the list's context
  menu. A destination is a context's current folder (step 24r): its standard
  folder or the folder the user chose. The list allows several selected rows (Shift and Command click); the
  context menu acts on the selected rows when the clicked row is one of them,
  else on the clicked row. With one row it holds the usual items with Move to
  after Rename…; with several, only Move to, and the detail says "N meetings
  selected.". A destination is disabled when every meeting acted on is
  already in its current folder; a meeting in an earlier folder of a context
  can be moved to that context's current folder. Search and Pending keep single selection.
- **What a move is.** The meeting folder is renamed with one `rename(2)`
  from its folder (the meetings folder, `business/`, `personal/` or a chosen
  folder) to the destination's current folder, which is created first when
  missing if it is a standard folder; a folder the user chose is never
  created. Nothing is copied, so a
  crash leaves the folder in exactly one of the two places. `FileManager`'s
  move is not used: it copies across volumes. A destination on another
  volume (`EXDEV`) is refused. Then `meeting.json`, when it exists and can be
  read, is rewritten atomically with `context` set to the new context, or
  removed for the meetings folder itself, every other field in place; it is
  not written when already right, and never created. If that write fails the
  folder is renamed back and the move fails with nothing changed. A crash
  between the rename and the write leaves the old `context`; the folder
  decides on the Mac (4.6), and the next move writes it.
- **Refusals**, each with its message and nothing changed. The app first
  refuses the whole move while an import is writing (4.4), and a meeting that
  another move, a delete, a Delete Recording or a rename of this window is
  still changing (those refuse while a move holds it). Then, per meeting, in
  this order: the folder is gone; the destination's current folder is a chosen
  one that cannot be reached ("The folder for that context cannot be found.
  Reconnect its disk, or choose the folder again in earshot's Settings.
  Nothing was changed.", which the app also checks first for the whole move);
  it is already in the destination's current folder (by location, so a meeting
  in an earlier folder is not); the recording is
  unfinished or the CLI is still recording into it (4.6); it is being
  delivered (4.12); a folder named `business` or `personal` would go to the
  meetings folder itself; the destination already has an entry of that name
  (reported, both left alone); a transcription job runs for it (the
  transcriber's reservation, 4.12, taken for the old and the new key); a
  summary job runs for it (the summarizer's reservation, taken the same
  way); the destination is on another volume (found by the rename). The Mac
  has no Share, so nothing else holds a meeting.
- **Several meetings** move one at a time, in the list's order. When some are
  refused the alert says "Moved M of N meetings to <destination>." and one
  line per refused meeting (its title, verbatim, and the reason). Those
  already in the destination are left as they are and counted as moved.
- **What follows the move.** The job state files move with the folder (as
  do 4.16's kept copies, `.earshot-transcribe-again` and
  `.earshot-earlier-notes`, so a waiting Transcribe Again continues under
  the new key), and
  request keys read only file names, sizes and mtimes, which a rename does
  not change, so a saved transcription or summary job resumes (the CLI's
  too). The transcriber moves its in-process request (4.13's Transcribe) and
  held status to the new key and drops the old row; the summarizer moves its
  held and shown status. Passes keep the requests and held statuses of
  reserved keys. Playback of a moved meeting is closed before the move; the
  detail reopens under the new key with a new player. The selection follows:
  each moved key is replaced by its new key, unless the user changed the
  selection meanwhile. The list, the sidebar counts, a running search, a
  transcription pass and a summary pass are run again.
- **The CLI.** It lists the meetings folder, `business/` and `personal/` (the
  default roots), so it lists a moved meeting in its new place and resumes
  its `.earmark.json`; it does not see a meeting moved into a chosen folder. A CLI command that is running on the folder while it
  moves loses its path: its next write fails and it stops; the job stays on
  earmark and is collected by running the command again on the new path.
  The app cannot see such a run, so it cannot refuse it.

Pinned by step 24s (moving a context's earlier meetings). EarshotCore
decides (`EarlierMeetings`, `EarlierMeetingsPlan`, `MacEarlierMeetingsMover`,
`EarlierMeetingsReport`, `EarlierMeetingsText`); the app wires it.

- **Scope.** Only the reachable earlier folders of one context
  (`MeetingsLayout.earlierLocations`): the standard folder when the current
  one is chosen, and the chosen earlier folders. A meeting is what the scan
  counts (4.6). The current folder, the other context's folders and the top
  level of the meetings folder are not read. An earlier folder that cannot be
  reached is neither counted nor moved.
- **Order.** Folders in layout order, meetings by folder name ascending.
- **Each meeting goes through the mover above**, one `rename(2)`, so every
  refusal and its order are the ones listed there. Nothing is copied,
  deleted or removed: an emptied folder stays on disk, and a chosen one is
  then dropped from the list (4.5).
- **Whole refusals**, with nothing tried: the destination's current folder
  cannot be reached, an import is writing (4.4), another run is going, or a
  planned meeting is being changed by a rename, delete or move of the window.
  The run asks again before each later meeting and stops between meetings,
  leaving the rest where they are, when an import has begun or the task is
  cancelled.
- **Volumes.** An earlier folder whose `st_dev` differs from the
  destination's is not tried. `EXDEV` from the first rename is the backstop.
  Either way the folder gets one line saying to move its meetings in Finder,
  never one line per meeting, and nothing in it is touched. Its meetings
  count in N and not in M.
- **The message** is always shown: "Moved M of N meetings to <folder name>."
  (also for 1), then one line per refused meeting (title verbatim, reason),
  one per moved meeting whose `meeting.json` still names the old context, one
  per other-volume folder, and one stop line when it stopped between
  meetings. With nothing to move it says so.
- **Interruption.** Each meeting is in exactly one place at every moment, so
  quitting or a crash between meetings loses nothing. Quit is not delayed.
  The plan is made fresh from disk each run, so a second run takes only what
  is left.
- **One at a time.** One run at a time, app-wide, and Move to is refused
  meanwhile ("This meeting is being changed. Try again in a moment.").
- **Logging.** One line of counts: "earlier meetings moved M of N, refused R,
  other disk F". No path, folder name, key or title.

### 4.16 Transcribe Again (Mac)

Pinned by step 24p. EarshotCore decides (`TranscriptOrigin`,
`MacTranscribeAgain`, `MacTranscribeAgainSurvey`,
`MacTranscribeAgainActions`, the transcribe-again files of `MeetingFolder`,
and `MacTranscriber`); the app wires it. A call transcribed before step 24o
(by the Mac or the CLI) has duplicated words; this makes its transcript
again from the mix, from the audio the Mac kept. The iPhone is unchanged.

- **Which meetings.** A meeting of the Mac library that is not in person (a
  missing or unreadable `meeting.json` counts as a call, as in 4.11), whose
  4.11 route is a call (both channel files, 1024 bytes or more each), with
  a `transcript.json` that can be read and is not made from the mix
  (`channels.near_audio` is not `"mix"`, 4.2), no `.earmark.json` and no
  `.earshot-transcribe-again`. `.earshot-ignore` does not matter. To list
  the offer, the library reads only the head of `transcript.json` (to the
  top-level `"segments"` line, at most 64 KiB, as earshot and the CLI
  write it) and parses the whole file only when the head does not decide.
- **Where.** "Transcribe Again…" in a row's context menu after Summarize
  when the row qualifies; with several rows selected, after Move to, when
  at least one qualifies, and then it acts on the qualifying ones only. The
  open meeting shows "This transcript was made before earshot transcribed
  calls from the mix, so some words may appear twice." with a Transcribe
  Again… button. Search and Pending have no such item.
- **Confirmation** (`MacTranscribeAgain.confirmationTitle` and
  `confirmationMessage`): "Transcribe “<title>” again?" or "Transcribe N
  meetings again?", a message saying that the audio goes to earmark again,
  that the current `transcript.json` and `transcript.md` are kept as
  `earlier-transcript` copies and replaced when the new transcript is ready,
  that nothing is deleted, that hand edits to the transcript files stay
  only in the copies, and, when a meeting has `notes.md`, that the summary
  is kept but was written from the earlier transcript. Buttons Transcribe
  Again and Cancel.
- **On confirm**, per meeting in the list's order: refused when the folder
  is gone, the recording is unfinished or the CLI is recording into it,
  it is being delivered, a transcription task runs for it (the
  transcriber's reservation), a summary task runs for it (the
  summarizer's reservation), or, read again from disk with both
  reservations held, it no longer qualifies (each with its message, as 4.15
  reports several). Otherwise the transcript is kept (below), then
  `.earshot-transcribe-again` is written, and the reservations end. One
  transcriber pass follows. The old transcript stays at `transcript.json`
  and `transcript.md`, so a quit at any point leaves a readable meeting.
- **Kept copies.** `earlier-transcript.json` and `earlier-transcript.md`,
  then `earlier-transcript-2.*` up to `-99`, numbered after the highest
  present, each published without replacing a file (4.11's link). When the
  highest-numbered pair already holds exactly the current `transcript.json`
  and `transcript.md` (both absent counting as equal), it is used and
  nothing is copied. The library, search, Pending, bundles, Delete
  Recording, the CLI and the skills read only the exact names, so the
  copies are never meeting content; they move with the folder (4.15) and
  go with Delete.
- **The job.** The transcriber treats the meeting as a pending call (4.11,
  step 24o's mix and labels) while `.earshot-transcribe-again` is there and
  `transcript.json` is not made from the mix; a request on a meeting whose
  route is no longer a call is dropped (the file is removed). At most one
  Transcribe Again job runs at a time; the others show "Waiting", and a
  pass follows each such job's end (unless it ended waiting for earmark).
  A transcribe-again result posts no notification.
- **Meanwhile** the old transcript is shown; the row and the detail show the
  transcription status, or "Waiting" when there is none; the detail says
  "Transcribing again from the mix. The earlier transcript is shown until
  the new one is ready."; Summarize is disabled; Delete Recording is not
  offered and is refused. Rename, Move and Delete work as usual (Move and
  Delete are refused only while a task runs).
- **Replacing.** When earmark answers: if `transcript.json` is already made
  from the mix it is kept (4.11's "written meanwhile"). Otherwise the
  transcript is kept again (usually the pair made at confirm is reused);
  `.earshot-earlier-notes` is written with the SHA-256 of `notes.md`, or
  removed when there is none; `transcript.json` is read again and, only if
  it still holds the kept bytes, replaced (atomic rename), then
  `transcript.md`. Any failure before `transcript.json` is replaced leaves
  the folder's transcript as it was and shows "earshot could not save the
  transcript." with Retry. Then `.earshot-transcribe-again` is removed and
  the job is deleted on earmark.
- **Finishing after a quit.** A pass that finds `.earshot-transcribe-again`
  with a `transcript.json` made from the mix rewrites `transcript.md` from
  it, only when `transcript.md` is missing or holds exactly the
  highest-numbered kept `transcript.md`, then removes the file.
- **Failure.** A failed job leaves `transcript.json` and `transcript.md`
  untouched and readable, shows the failure with Retry, and keeps
  `.earshot-transcribe-again`.
- **The summary.** `notes.md` is never touched. The detail says "This
  summary was written from the earlier transcript. Click Summarize again
  to update it." while `.earshot-earlier-notes` holds the SHA-256 of the
  current `notes.md`, `transcript.json` is made from the mix and no request
  is waiting; a new summary changes `notes.md`, so the line goes.
- **What else changes.** The new transcript takes the title from
  `meeting.json` now and the user's name, glossary and language from
  Settings now. Search reads `transcript.json` each time (there is no
  index), so it finds the new words at once. Nothing else is derived from
  the transcript.
- **Privacy.** The audio goes only to the configured earmark, as in every
  transcription. The new log lines are fixed text with no title, name or
  words.

### 4.17 Links (iPhone)

Pinned by step 24u. EarshotCore decides (`LinkAddress`, `LinkTitle`,
`LinkJob`, `LinkLedger`, `LinkTranscriber`, `LinkPlan`, `LinkStatus`,
`LinkMeeting`, the link half of `EarmarkClient`); the app wires it. The Mac
has no Add Link, but reads a link item that arrives in a bundle (4.4).

- **Add Link…** in the iPhone list's toolbar opens a sheet with a text
  field (URL keyboard, no autocorrection or capitalization) and the
  system's paste control (`PasteButton`). earshot never reads the
  clipboard itself: no `UIPasteboard` call exists in the iPhone app.
  The sheet says that only the link goes to earmark, and that earmark then
  fetches the audio from the link's site, which sees the Spark's address
  (decision 1).
- **Which links.** After surrounding whitespace is removed: at most 2048
  Unicode code points; starts with `http://` or `https://` (any case); a
  non-empty host; no whitespace, control, or line or paragraph separator
  anywhere in it. Anything else is refused in the sheet with a fixed
  message and nothing is saved or sent. Everything else is earmark's to
  judge (4.1). The text that passed is what is sent, stored and shown.
- **The ledger.** A link that is not yet a meeting is an entry of
  `Meetings/.earshot-links.json` (hidden, so the library never lists it;
  excluded from backup and protected like the meetings folder):
  `{"links":[{"added_at","context","folder","id","initial_prompt","job",
  "language","url"}],"schema":1}`, keys sorted, written atomically. `id`
  is a UUID; `job` is a job state as in `.earmark.json` (4.2); `context`,
  `initial_prompt` and `language` are fixed when the link is added (the
  settings' default context, mapped as the record panel maps it, 4.3; the
  trimmed glossary; the lowercased language), so a job started elsewhere
  keeps its key. An entry with `job.phase` `submitting` and no job id is a
  link waiting to be sent; one with a job id is a job to follow, whoever
  sent it. A file that exists and cannot be read, or has another `schema`,
  is never overwritten; one that is not JSON reads as empty. An entry
  with a bad id or a link that fails the rule above is dropped.
- **One entry per link and per job.** Add refuses a link whose text is
  already an entry. When a submit answers with a job id another entry
  already holds (earmark's dedupe, contract section 19), the later entry
  is removed and the job is followed once.
- **The job.** `JobRunner` drives it with the entry as its state store,
  exactly as an upload's job: polled while the app runs, resumed after a
  relaunch, resubmitted on 404 or 410 at most 3 times. The submit is an
  ordinary foreground request through `TokenRejectionWatch`, never the
  background session. The request key is the SHA-256 (first 16 hex
  digits) of the UTF-8 bytes `link|<url>|<prompt>|<language>`.
- **Statuses.** Sending to earmark, Waiting, Transcribing, Waiting for
  earmark (unreachable, or the token was refused; retried on the next
  pass), or a failure. A failure shows earmark's text verbatim when earmark
  gave one (a job's `error` when it ended `failed` or `skipped`, a refusal's
  `detail`), else a fixed text; a version too old shows 4.1's fixed message
  and nothing is sent again until Retry. A failed row offers Retry (which
  starts over with the settings now) and Remove. Remove, on any link row
  and after a confirmation, forgets the entry and queues its job id for
  deletion (4.9).
- **The meeting.** When the job is done, earshot builds the meeting in a
  hidden `Meetings/.link-<id>` folder (protected and excluded from backup
  before anything is written) and renames it into place under the first
  free name (4.2's rules, from the time the link was added and the title),
  then deletes the job on earmark and removes the entry. The folder name
  is saved in the entry before the rename, so a kill at any point never
  makes a second meeting. It holds `meeting.json`, `transcript.json` and
  `transcript.md`, and no audio. `meeting.json` has the CLI's fields in
  the CLI's order: `title` (below), `profile` `iphone`, `mode` `link`,
  `far_device`, `near_device`, `sample_rate`, `far_channels`,
  `near_channels` and `stop_reason` `null`, `started_at` the time the link
  was added, `ended_at` the time the meeting was made, `duration_sec`
  earmark's `duration_s` in whole seconds (rounded down; `null` when
  unknown), `files` with three `null`s; then `context`, `source_url` (the
  link as sent) and `source` (earmark's kind when it is 1 to 32 of `a-z`,
  `0-9` and `_`, else `null`). The transcript is 4.8's single-channel
  transcript of the far channel with the speaker `SPEAKER` (the CLI's
  label for a file that is not a recording).
- **The title** is earmark's job `title`, cleaned: control characters,
  line and paragraph separators and bidirectional controls removed, other
  whitespace made one space, stripped, at most 200 code points. With
  none, the link's host (lowercased, without user, password or port). It
  is shown as plain text on one line, never as a link or markup.
- **When.** A pass runs when the app becomes active with the server and
  token set up, when the route becomes ready, after Add and on Retry. A
  pass first imports what the share extension left in the App Group
  (4.18).
- **Warm and notify.** `warmSummaryModel(.submit)` when a submit is
  accepted in a run, `(.transcript)` after the meeting is made (4.1). The
  notification "Transcript ready", "A link has been transcribed. Open
  earshot to read it." when the meeting is made and notifications are
  allowed.
- **Privacy.** The link goes only to earmark. No log line holds the link,
  its host or its title; the log has fixed text and counts.

### 4.18 Share extension (iPhone)

Pinned by step 24v. EarshotCore decides (`ShareSetup`, `ShareHandoff`,
`ShareInbox`, `ShareSender`, `ShareImport`, `ShareText`); the extension and
the app wire it. The Mac has no share extension.

- **The target.** `EarshotShare`, an app extension of the iPhone app,
  bundle ID `<prefix>.earshot.ios.share`, extension point
  `com.apple.share-services`. Its name in the share sheet is the app's
  display name (`INFOPLIST_KEY_CFBundleDisplayName`, set once for the
  project). It links EarshotCore and four files of `Shared/Sources`
  (Keychain item, transport, log sink, file protection).
- **When it is offered.** The activation rule is exactly
  `NSExtensionActivationSupportsWebURLWithMaxCount` = 1: one web (`http`
  or `https`) URL. No text, image, movie, file or web-page key, so it is
  not offered for photos, files or plain text.
- **What it does.** It takes the first URL the host app hands it, checks it
  with 4.17's rule, reads the token and the share setup (4.5), writes a
  handoff file, sends one `POST /v1/links` (no `whoami` first; a 404 means
  an earmark older than 1.5) with a 10-second request timeout, and shows
  one line: sent; earmark's refusal text verbatim (413, 415, 422; the
  file is then removed); or, for anything else (no answer in time, 5xx,
  401, 404), that earshot will send the link later (the file stays). With
  no token, no share setup, or no App Group folder it says to open
  earshot first and sends nothing. It never polls, never fetches a
  transcript, and makes no other request.
- **The App Group** `group.<prefix>.earshot.ios` holds one folder,
  `Library/Application Support/Shares/`, made and protected by the app on
  a pass (excluded from backup, "complete until first user
  authentication", as the meetings folder). The extension never makes it:
  a missing folder means earshot has not been set up since it was
  installed. It holds one file per share, `<id>.json`,
  `{"id","initial_prompt","job_id","language","schema":1,"shared_at",
  "url"}` (keys sorted, written atomically): `job_id` `null` is a link
  waiting to be sent, else a job to follow. Nothing else, never the
  token. The extension writes the file before the request and rewrites it
  with the job id after a 202; only the extension writes these files and
  only the app deletes them.
- **The import.** At the start of a pass the app reads every handoff,
  oldest first, and compares links by their identity (below). For each:
  a job id another entry follows is dropped; a link already in the ledger
  is merged (dropped, its job queued for deletion when the entry follows
  another job; an entry still waiting to be sent takes the handoff's job
  when its prompt and language match and it is not running; while it is
  running the file waits for the next pass); a link that is already a
  meeting (`source_url`) is dropped, its job queued for deletion; anything
  else becomes a ledger entry with the handoff's
  id, time, prompt and language, `waiting` with its job id or
  `submitting` without. The file is removed once the ledger holds the
  result. So a link shared twice, or shared and added, is one item.
- **Link identity** (`LinkIdentity`), what earmark treats as the same link
  (contract section 19): a YouTube video's 11-character id (hosts
  `youtu.be`, `youtube.com`, `www.`, `m.` and `music.youtube.com`,
  `youtube-nocookie.com`; forms `youtu.be/<id>`, `watch?v=<id>`,
  `/shorts/`, `/live/`, `/embed/`, `/v/`; other query items ignored); an
  Apple Podcasts episode's store, show and episode
  (`podcasts.apple.com` or `itunes.apple.com`,
  `/<cc>/podcast/[<slug>/]id<show>?i=<episode>`); anything else, or a
  YouTube or Apple link that does not fit exactly, is its text without the
  `#fragment`. It is computed from the stored text whenever compared, so
  no file format changes. 24u's ledger check for Add Link stays on text.
- **Privacy.** The link goes only to earmark. The extension logs fixed
  lines only (category `share`).

## 5. Privacy and security rules

Every step is held to these. The verifier checks them.

1. No network destination other than the configured earmark URL. No analytics,
   crash reporting, telemetry or remote configuration.
2. No iCloud: no ubiquity or CloudKit entitlement or API, no synchronizable
   Keychain item. On the iPhone, every meeting file and the preferences file
   are excluded from backup and protected until first unlock or stronger, and
   nothing earshot writes is kept in `UserDefaults` on the iPhone (step 16a).
   The App Group folder holds only waiting links and job handoffs, is
   excluded from backup and protected the same way (step 24v).
3. The token exists only in the Keychain and in memory. Never in a file,
   preferences, a log line, an error message or a test fixture that looks real.
4. No transcript text, summary text or audio content in a log line. All
   logging goes through `AppLogger` (section 4.7); `make check` refuses any
   other logging call, and any synchronizable Keychain item.
5. Text from earmark (transcripts, summaries, error details) is untrusted. It
   is shown as text and never interpreted as a link target, HTML or a command.
6. No live identifiers in the repo: no real hostname, address, token or
   person's name. Use `earmark.example.invalid`, `192.0.2.x` and `Alex`.
7. No third-party dependency.

## 6. How steps are verified

| What | Where it is proven |
|---|---|
| EarshotCore | `make check` in the sandbox (the verifier runs it) and CI on Linux. |
| That both apps compile, and their simulator tests | CI on a macOS runner (`make check-apple`). Not runnable in the sandbox. |
| Recording, system-audio capture, Keychain on a device, background upload, AirDrop, TestFlight | A real device, by the operator, from `apps/LIVE-CHECKLIST.md` at the milestone gates. |

CI's iOS simulator tests are signed ad hoc, because an unsigned app has no
entitlements and the Keychain refuses it. The Mac test host stays unsigned, so
its Keychain round trip runs only in a team-signed run on the operator's Mac.
Data protection classes cannot be read in the simulator; those tests run on a
device. Since step 24v the simulator run signs the iPhone app and its
extension from a temporary empty entitlements file, exactly what both were
signed with before: the App Group and Keychain group need a team's profile
to mean anything, and the default Keychain group is the app ID either way.
The two groups are checked in the files by `make check` and on a device.

The Release Mac app in `make check-apple` is signed ad hoc too, from a
temporary copy of its entitlements without `keychain-access-groups`: Xcode
27 will not sign that restricted entitlement without a provisioning
profile, and the check has no team (operator decision, 2026-12-02; step
24b). Its signed entitlements are compared with that copy, so the sandbox
and the other entitlements are still checked in the built app. The group
is checked in the file by `make check`, and in a team-signed build by Mac
item 7 of `LIVE-CHECKLIST.md`. `make check-apple` needs Xcode selected and
stops before building when the Command Line Tools are.

A step whose behaviour needs a device still merges on the verifier's PASS and
green CI. The verifier lists what it could not check as UNVERIFIED, and the
orchestrator adds those items to `apps/LIVE-CHECKLIST.md`.

`.github/workflows/` is read-only in the sandbox. The workflows only call
`make` targets, so steps change the Makefile and never a workflow file.
`apps/ci/ci.yml` is the source for `.github/workflows/ci.yml`; the operator
copies it into place from the Mac when it changes.

## 7. Risks and tensions

- **Sandboxed system-audio capture** is the main technical risk. Step 18 is a
  spike the operator runs on a real Mac (gate G3) before the recorder is built
  on it.
- **Family meetings sit on the operator's Spark** while a job runs, and the
  operator could read them. Accepted for family use. The apps delete each job
  from earmark once its results are on the device.
- **No auto-stop.** A forgotten recording runs until stopped. The menu-bar
  indicator and the iPhone's recording indicator are the safeguards. During a call,
  earshot asks whether to stop once the call seems to have ended (step
  24t); it still never stops on its own.
- **Two toolchains.** EarshotCore must compile with Swift 6.0 on Linux and
  with Xcode's compiler (26 on CI's runner, 27 on the operator's Mac). The package's tools version stays at 6.0.
- **CI is the first compiler the app layer meets.** A red macOS job caused by
  a step's own diff goes back to the implementer as a failed round.
- **Backup exclusion is guidance, not a guarantee.** On the iPhone, meeting
  folders, uploads and (since step 16a) the settings file are kept out of
  iCloud and Finder backups only through `isExcludedFromBackup`, which Apple
  describes as guidance to the system, not a mechanism that guarantees an
  item never appears in a backup. Outgoing shares are in `tmp` and the token
  is a device-only Keychain item. A backup's contents cannot be listed file by
  file from the phone, so the gate G4 sitting checks earshot's size in the
  iCloud backup list, and the device tests check that the folders are
  marked.
- **A Mac TestFlight upload needs a provisioning profile** (found by step
  23; ITMS-90889). Step 24a added Keychain Sharing with the app's own group
  (4.5, "The Keychain item"), so Xcode embeds one. Gate G5's item 5
  confirms it. Both apps got their icons in step 22a, which App Store
  Connect also requires.
- **A Mac meetings folder in a synced place leaves the Mac.** The meetings
  folder is the user's choice. Inside iCloud Drive, or inside Desktop or
  Documents while "Desktop & Documents Folders" sync is on, meetings would
  go to iCloud. `APPLE-SETUP.md` tells the operator not to choose such a
  folder; the app does not check.

## 8. Decisions made by the agent, open to revision

These are not the operator's. A planner may change one with a reason.

- XcodeGen generates the Xcode project from `apps/project.yml`.
- The bundle is a stored ZIP, not a custom container.
- Tests use Swift Testing; XCTest only where a simulator test needs it.
- HTTPS only. A private CA is installed on the device per `APPLE-SETUP.md`;
  the apps do no certificate pinning.
- 16 kHz mono FLAC is also the archive format, not only the upload format.
- The Mac app captures system audio with a Core Audio process tap (a private,
  mono, global tap that excludes the app's own process) read through a
  private aggregate device that holds only the tap, and the mic on its own
  device, both placed on one host-time origin ("Separate" clocking). Gate G3
  confirmed it on macOS 27; the "Combined" clocking (mic and tap in one
  aggregate) delivered only zeros there and was removed in step 19.
- App icons are flat, opaque PNGs in asset catalogs (one 1024 px image for
  the iPhone, the ten macOS sizes for the Mac), not an Icon Composer `.icon`
  file (step 22a). A script can draw PNGs reproducibly in the sandbox; the
  `.icon` format is made with Icon Composer on a Mac, and the system builds
  the Liquid Glass layers from a flat image.
- The call mix (step 24o) is uploaded as 16-bit WAV, not FLAC, so
  EarshotCore writes it with Foundation and a Linux test pins its bytes.
  It is twice the size of FLAC (about 115 MB per hour), well inside
  earmark's per-file cap.
- The summary warm call (step 24q, 4.1) asks `whoami` rather than keeping
  the setup check's version, and remembers only a version of 1.4 or later,
  per server URL, in memory: a server upgraded after setup is warmed
  without running setup again, an older server costs one `whoami` per
  attempt and is never sent the route, and a warm 404 (a server moved back
  to an older earmark) forgets the remembered version. Its 2-minute limit
  is kept in a file so it survives a relaunch: iOS ends suspended apps
  often and relaunches earshot for background-session events, so a limit
  kept only in memory would let one open-and-relaunch send two calls in a
  minute. The file holds a time only.
- Links (step 24u, 4.17) are tracked in a ledger file, not in a meeting
  folder, and the meeting is made only when the transcript is ready: the
  folder is named from earmark's title, which is not known when the link
  is sent, and folder names never change after they are made (the iPhone's
  Rename changes only the title). The submit is a small JSON request in
  the foreground beside `PhoneTranscriber`, which stays as it is: the
  background session exists for large uploads that must outlive the app,
  and a link job is followed by polling, as an upload's is after its
  answer. A link's transcript is labelled `SPEAKER`, as the CLI labels a
  file that is not a recording, since `ROOM` would be wrong for a podcast.
- Transcribe Again (step 24p, 4.16) runs one job at a time, so a backlog
  selected at once never stages more than one mix or decodes more than one
  call, and it posts no notification, so a backlog does not raise one per
  meeting. The old transcript is copied, not moved, at confirm, so the
  meeting always has a readable transcript.
- The share extension (step 24v, 4.18) keeps its copy of the earmark URL,
  glossary and language in a second device-only Keychain item, not in the
  App Group, which holds only waiting links and job handoffs. Each share
  is its own small file, written only by the extension and removed only
  by the app, so the two processes never write the same file and need no
  lock. The extension sends `POST /v1/links` without asking `whoami`
  first: one request keeps it inside its 10-second limit, and an older
  earmark answers 404, which the app turns into 4.1's fixed message.
