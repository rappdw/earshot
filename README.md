# earshot

[![ci](https://github.com/rappdw/earshot/actions/workflows/ci.yml/badge.svg)](https://github.com/rappdw/earshot/actions/workflows/ci.yml)

Meeting capture and notes for macOS, with transcription on your own GPU box.

earshot records your meetings, has them transcribed by
earmark on a machine you own (a DGX
Spark), and writes structured notes. It exists to replace cloud notetakers
(Granola, Circleback, and the like) for meetings you would rather not send to a
third party.

earshot is the thin front end: it records, keeps the meeting folders, and does
the meeting-specific logic (which channel is you, speaker bleed, the glossary).
earmark runs the models. The Mac and iPhone apps need nothing else installed.
The command-line tool (see below) needs only `python3` and `ffmpeg`; no ML
dependencies, no venv.

**The hard rule: audio and transcripts never leave your hardware.** Audio goes
from the Mac or iPhone app to earmark on your Spark over HTTPS (on your home
network, or through WireGuard), and from the command-line tool through an SSH
tunnel. It comes back as text. earmark's `/v1` jobs never email or notify anyone, and earshot deletes
each job on earmark once the transcript is on the Mac. The only optional
exception is `summarize --backend claude`, which is opt-in per run and warns
loudly.

## The Mac app

This is the way to use earshot on a Mac. A menu-bar recorder captures a call
(all system audio plus your microphone) or a room. A library window lets you
browse and search meetings, ask for summaries, rename and delete them, reveal
one in Finder and copy its recording pointer. A Pending list holds the
command-line tool's backlog, which you can transcribe, ignore or delete, and
`.earshotmeeting` bundles sent from the iPhone are imported into the library.

The app reads the command-line tool's `~/Notes/meetings` as it is, with no
migration. It is installed through TestFlight, needs macOS 26 or later, runs
in the App Sandbox, and contacts no host but earmark.

## The iPhone app

The iPhone app records a room on the phone's microphone. It keeps recording
while the phone is locked, through calls and app switches. When recording
stops it uploads to your earmark over WireGuard on its own, shows the
transcript, and makes a summary when you tap Summarize. You can search,
rename and delete meetings, and send one to a Mac by AirDrop or Save to Files
(a `.earshotmeeting` bundle or Markdown).

Audio is deleted from the phone after a set number of days (14 by default);
transcripts and notes stay. Each person has their own earmark token. The app
contacts no host but earmark: no iCloud, analytics or crash reporting. It is
installed through TestFlight and needs iOS 26 or later. It sends meetings to
the Mac app.

The two apps share these documents:

- [`apps/README.md`](apps/README.md): building the apps.
- [`apps/APPLE-SETUP.md`](apps/APPLE-SETUP.md): one-time Apple, Mac and iPhone setup.
- [`apps/RELEASE.md`](apps/RELEASE.md): TestFlight for both apps.
- [`apps/LIVE-CHECKLIST.md`](apps/LIVE-CHECKLIST.md): device checks.
- [`apps/DESIGN.md`](apps/DESIGN.md): design and privacy rules.

## The command-line tool (being retired)

The sections below describe the command-line tool. It keeps working until the
Mac app passes its milestone check (gate G5), and is then removed (step 25).
New users should use the Mac app. The archive needs no migration: the Mac app
opens the same meetings folder.

## How it works

Capture records two separate channels:

- `far_remote.wav` - the call audio (everyone but you), tapped from a BlackHole
  virtual output device.
- `near_me.wav` - your microphone (just you).

That split labels the transcript for free: your channel is `YOU` (or your
name), the call is `REMOTE`. There is no diarization; remote participants are
one `REMOTE` speaker, and an in-person recording is one `ROOM` speaker.

```
Zoom/Meet/Teams ─► Multi-Output ─┬─► your headphones (you hear)
                                 └─► BlackHole ─► far_remote.wav
your mic ──────────────────────────────────────► near_me.wav
                                 │
             16 kHz mono FLAC per channel, over an SSH tunnel
                                 │
                 earmark /v1 on the Spark (Whisper, GPU)
                                 │
         merge by time, drop speaker bleed (on the Mac)
                                 │
                  transcript.json  +  transcript.md
                                 │
             summarize (earmark, local model on the Spark)  ─► notes.md
```

## Requirements

- macOS (built and tested on Apple Silicon, macOS 14.4+ / 26).
- [`ffmpeg`](https://ffmpeg.org/) and [BlackHole 2ch](https://existential.audio/blackhole/):
  `brew install ffmpeg blackhole-2ch` (BlackHole is only needed for call
  capture; `--in-person` recordings skip it).
- `python3` (the system one is fine; every tool is stdlib only).
- earmark running on your Spark (step 36 or later, for the `/v1` API), SSH
  access to the Spark, and earmark's API token.
- For summarization: earmark step 37 or later, with a model server
  configured on the Spark (earmark's `EARMARK_LLM_*` settings). Optional;
  only needed for `summarize`.

## Install

```bash
git clone https://github.com/rappdw/earshot.git
cd earshot
./install.sh
```

This installs:

- `bin/earshot` -> `~/.local/bin/earshot`
- the Python tools -> `~/.local/share/earshot/`
- a config file -> `~/.config/earshot/earshot.conf` (your edits are preserved on
  reinstall; `--force` overwrites with a backup)

Then set two things in `~/.config/earshot/earshot.conf`:

```bash
EARSHOT_SPARK_HOST="dgx"            # an ssh alias for the Spark
EARSHOT_EARMARK_TOKEN="..."         # = EARMARK_API_TOKEN in earmark's .env
```

Make sure `~/.local/bin` is on your `PATH` (the installer tells you if it
isn't). Upgrading from 0.4 or earlier: the old venv at
`~/.local/share/earshot/venv` is no longer used and can be deleted.

## Audio setup (one time)

You need BlackHole wired so you can both *hear* a call and *capture* it.

1. **Multi-Output Device** (so call audio reaches both your ears and BlackHole):
   in Audio MIDI Setup, create a Multi-Output Device containing your output
   (headphones/speakers) plus `BlackHole 2ch`. Make the physical device the
   clock/primary and enable drift correction on BlackHole. Make one per output
   you use (e.g. `MultiOut-Dell`, `MultiOut-MBA`).
2. **Per meeting**: set macOS Output (and the meeting app's Speaker) to the
   matching Multi-Output; set the app's Microphone to your real mic.
3. **Headphones give the best speaker labels.** On speakers, remote audio leaks
   into your mic, so the same words land on both channels. Transcription
   harmonizes that bleed away (see below), which makes speaker-mode meetings
   work fine; headphones just avoid the problem at the source. Either way the
   call channel itself is unaffected: BlackHole is a digital tap, so
   `far_remote.wav` is identical whether you wear headphones or not.

No aggregate devices are needed; earshot records BlackHole and your mic as two
parallel processes, resolved by device name.

## Usage

```bash
earshot devices                       # list audio inputs and current indices
earshot rec                           # record (prompts for a title)
earshot rec -c personal -t "Mom"      # personal context, titled
earshot rec -t "Standup" -d 30        # stop after 30 minutes (prompted if omitted)
earshot rec --in-person -t "1:1 Sam"  # in-person meeting: mic only, no BlackHole
earshot transcribe DIR                # earmark -> transcript.json + .md
earshot offload DIR --summarize       # transcribe, then write notes.md
earshot summarize DIR                 # write notes.md (on earmark by default)
earshot list                          # pipeline status of recent meetings
earshot pending                       # meetings with audio but no transcript yet
earshot pending --offload             # work through that backlog one at a time
earshot grep "kong migration"         # search every transcript
earshot clean --apply                 # FLAC-compress old audio (dry-run w/o --apply)
earshot help
```

A recording stops on **Enter**, on **Ctrl-C**, or **automatically** once
**both** channels (the call and your mic) have been silent for the auto-stop
window, i.e. the meeting has actually gone quiet. Watching both sides means a
long monologue (you presenting while everyone else is muted) no longer cuts the
recording off early. `meeting.json` records the `stop_reason`
(`manual`/`silence`/`max-duration`/`interrupted`/`recorder-exited`) and
`duration_sec`, so an unexpectedly short recording is easy to diagnose after the
fact. See `earshot rec -h` and the config for the auto-stop knobs.

**Anticipated duration:** after the title, `rec` asks how long the meeting
should run and stops when that time is up (`stop_reason: max-duration`). Enter
means no limit; `-d N` answers up front. Meetings run over, so about two minutes
before the cutoff it warns you (and posts a notification): type `+15` and Enter
to give it fifteen more minutes. A plain Enter still stops immediately.

**Catching up on a backlog:** `earshot pending` scans your meeting folders
(base, business, and personal) for recordings that never got transcribed.
`earshot pending --offload` walks them one at a time and asks what to do with
each:

- **transcribe** (Enter) sends it to earmark and waits for the transcript
  before moving to the next;
- **delete recording** removes the meeting folder after a second confirmation;
- **ignore** leaves it alone for good: a `.earshot-ignore` marker keeps it out of
  `pending` (`earshot pending --all` still lists it; delete the marker to undo);
- **quit** stops the walk.

Extra arguments pass through to each offload (`--summarize`), and `-y`
transcribes everything unattended (it never deletes). A folder that's still
being recorded is left alone.

**In-person meetings:** `earshot rec --in-person` records only the mic, into
the far channel, because a room mic hears everyone (you included). No
BlackHole or Multi-Output device is involved, so it works on a bare Mac. The
transcript labels everyone `ROOM`, since one mic can't tell people apart.

**Auto-pipeline:** `earshot rec --then "offload --summarize"` (or
`EARSHOT_AFTER_REC` in the config) runs any earshot command on the meeting the
moment the recording stops: record, walk away, get notified when the notes
land.

**Accuracy and identity:** set `EARSHOT_PROMPT_FILE` to a glossary of your
product names, acronyms, and people (the biggest accuracy lever for jargon). It
goes to earmark as Whisper's initial prompt, trimmed to earmark's limit of 1000
characters. Whisper weighs the end of the prompt, so list the most important
terms last. `EARSHOT_MY_NAME`
labels your own channel with your name instead of `YOU`, and
`EARSHOT_LANGUAGE="en"` stops a quiet channel from being misdetected as another
language.

**Disk:** raw capture is ~700MB per meeting-hour. The stereo monitor copy is
off by default (`--monitor` to enable), and `earshot clean` FLAC-compresses or
purges audio older than N days (dry-run unless `--apply`; transcripts are
always kept, and every tool reads `.flac` transparently).

### Transcription on earmark

`earshot transcribe DIR` (which `offload` and `pending --offload` call):

1. opens an SSH tunnel to earmark's loopback port on the Spark (earmark listens
   on `127.0.0.1` only, so SSH keys are the only access path);
2. downmixes each channel to 16 kHz mono FLAC (Whisper's own rate, a quarter
   of the upload, no accuracy cost) and submits it to `POST /v1/transcriptions`
   with the glossary and language;
3. saves the job ids in `<meeting>/.earmark.json` and polls until the jobs
   finish;
4. fetches the transcripts, merges and harmonizes the channels, writes
   `transcript.json` and `transcript.md`;
5. deletes the jobs on earmark (`--keep-remote` to keep them) and closes the
   tunnel.

**Ctrl-C is safe.** The jobs keep running on earmark; run the same command
again and it resumes polling instead of uploading again. A changed glossary or
language, or `--force`, uploads afresh. If you have earmark behind a TLS proxy
on your network instead, set `EARSHOT_EARMARK_URL` and earshot skips the
tunnel.

**Channel handling.** Transcription knows what the two channels mean and
reconciles them:

- A channel that **recorded nothing** (a misrouted call channel, or a mic the
  meeting app held exclusively) is skipped, so it costs no GPU time and can't
  hallucinate text out of noise. The last remaining channel is always
  transcribed, quiet or not.
- **Speaker bleed is harmonized away.** Without headphones your mic also picks
  up the remote audio, so the same words land on both channels and the near copy
  gets attributed to you. Near segments that overlap far speech *and* match its
  text are dropped, keeping the far copy (the digital tap, always the better
  audio). Genuine simultaneous speech, like interrupting or a backchannel,
  survives because the text doesn't match. Disable with `--no-harmonize`.
- `--channels far|near|both` forces the choice when you know better, and
  `transcript.json` records what was transcribed, what was skipped and why, and
  how many bleed segments were dropped.

Headphones still give the cleanest result, since bleed never reaches the mic in
the first place. This makes speaker-mode meetings usable, not equivalent.

**Speed** is earmark's: the model, batching (`EARMARK_ASR_BATCH_SIZE`) and
compute type are set in earmark's `.env` on the Spark.

### Contexts (business vs personal)

Contexts route recordings to separate directories:

```bash
earshot rec -c business     # -> EARSHOT_OUT_ROOT_BUSINESS
earshot rec -c personal     # -> EARSHOT_OUT_ROOT_PERSONAL
```

### Summarization

`earshot summarize DIR` turns the transcript into `notes.md` with Summary,
Decisions, Action Items, Open Questions, and Notable Details.

```bash
earshot summarize DIR                      # earmark (default): local model on the Spark
earshot summarize DIR --keep-remote        # leave the job on earmark after fetching
earshot summarize DIR --backend ollama     # an Ollama server you run yourself
earshot summarize DIR --backend vllm       # any OpenAI-compatible server
earshot summarize DIR --backend claude     # opt-in; sends the transcript to Anthropic
```

The default sends the transcript over the same SSH tunnel as transcription to
earmark's `/v1/summaries`, which runs the operator's model server on the Spark
(earmark accepts only loopback or private addresses for it). earmark deletes
the transcript once the job ends, and earshot deletes the job once `notes.md`
is written. The model is whatever `EARMARK_LLM_MODEL` names on the Spark, so
`--model` applies only to the other backends. earmark never truncates: a
meeting longer than the model's context fails with a message saying so, and
the fix is a larger context on the Spark. An interrupted run resumes the same
job.

The `claude` backend is the one step that sends text off your hardware: it's
off by default, prints a loud warning, and needs `ANTHROPIC_API_KEY`. Don't
use it for sensitive meetings.

## Configuration

All settings live in `~/.config/earshot/earshot.conf` (see `etc/earshot.conf`
for the documented template): output roots and contexts, capture profiles (which
mic each maps to), auto-stop thresholds, the Spark host and earmark token, and
the summary backend.

## Output layout

```
~/Notes/meetings/<context>/YYYY-MM-DD_HHMMSS[_title]/
  far_remote.wav        the call (everyone but you)
  near_me.wav           your mic
  monitor_stereo.wav    L=remote, R=you (quick listen; --monitor)
  meeting.json          capture metadata
  transcript.json       segments, timestamps, speakers, channel report
  transcript.md         readable transcript
  notes.md              structured meeting notes (after summarize)
  .earmark.json         job ids while a transcription is in flight
```

## Honest limitations

- **No speaker separation within a channel.** Everyone on the call is
  `REMOTE`; everyone in an in-person room is `ROOM`. Summaries attribute action
  items by name only when the conversation itself makes the owner clear.
- **Needs the Spark.** With earmark unreachable (a plane, a client site),
  recordings simply wait; `earshot pending --offload` catches up later.
- **Segment-level timing.** earmark's `/v1` returns segments, not word
  timestamps.
- **Auto-stop** can trip early on a genuine multi-minute lull. Raise the
  threshold or use `--no-auto-stop` for meetings likely to go quiet.

## Claude Code plugin (skills)

The repo doubles as a Claude Code plugin carrying skills that work on earshot
output. Install it in Claude Code:

```
/plugin marketplace add rappdw/earshot
/plugin install earshot@earshot
```

Skills:

- **`/meeting-narrative <meeting-dir>`**: synthesize an earshot meeting (plus
  any notes you took live with thinkkit's `/take-notes`) into `narrative.md`:
  a topic-organized story of the meeting with decisions, action items,
  significant realizations, and open questions.

## Roadmap

- Convenience: auto-detect call start, hotkey trigger, calendar-based titling.

## License

MIT. See [LICENSE](LICENSE).
