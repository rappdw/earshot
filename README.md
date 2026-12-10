# earshot

[![ci](https://github.com/rappdw/earshot/actions/workflows/ci.yml/badge.svg)](https://github.com/rappdw/earshot/actions/workflows/ci.yml)

SoundMargin is a Mac app and an iPhone app for fully local meeting notes. The
apps record, and your own earmark, a transcription and summary server on a
machine you own, turns the audio into a transcript and notes. They exist to
replace cloud notetakers for meetings you would rather not send to a third
party. The repository and the Claude Code plugin are called earshot.

## What it does

**Mac.** A menu-bar recorder captures a call (all system audio plus your
microphone) or an in-person meeting. A library window lets you browse and
search meetings, summarize them, work through the Pending backlog of
recordings that have no transcript yet, and import meetings sent from the
iPhone.

**iPhone.** Record a room, add a link to a talk, video or podcast, and share a
meeting to a Mac or as Markdown.

## Privacy

Audio and transcripts never leave your hardware. The apps send audio only to
your earmark, over HTTPS on your home network or through WireGuard, and get
text back. earmark's jobs never email or notify anyone, and the apps delete
each job on earmark once the transcript is on the device. There is no iCloud,
analytics or crash reporting, and each person has their own earmark token,
kept in the Keychain and nowhere else.

## What you need

- An earmark with contract 1.5, reachable at one HTTPS URL (on WireGuard or
  your LAN).
- A personal earmark token from the person who runs it.
- macOS 26 or iOS 26.
- A TestFlight invitation.

## Getting the apps

Install them through TestFlight. Family members follow
[`apps/FAMILY-SETUP.md`](apps/FAMILY-SETUP.md). To build from source, see
[`apps/README.md`](apps/README.md), [`apps/APPLE-SETUP.md`](apps/APPLE-SETUP.md)
and [`apps/RELEASE.md`](apps/RELEASE.md).

## Where meetings live

Each meeting is a folder under the meetings folder (by default
`~/Notes/meetings`), inside `business/` and `personal/` or the context folders
you chose. A folder holds the audio, `meeting.json`, `transcript.json`,
`transcript.md` and, after a summary, `notes.md`. The files are described in
section 4.2 of [`apps/DESIGN.md`](apps/DESIGN.md).

## Moving from the command-line tool

Earlier versions of this repository held a command-line tool, also called
earshot.

- **The archive needs no migration.** In setup, choose the folder the tool
  wrote to (usually `~/Notes/meetings`) as the meetings folder. Old calls,
  `.wav` audio and old speaker labels open as they are, and meetings the tool
  never transcribed appear under Pending.
- **Settings.** Copy your name, glossary and language from the old config
  into the matching fields of SoundMargin's Settings.
- **The tool is no longer maintained.** Its code is in this repository's
  history before step 25. An installed copy keeps working until you remove it.
  To remove it by hand, in Terminal:

  ```
  rm -f ~/.local/bin/earshot
  rm -rf ~/.local/share/earshot
  rm -rf ~/.config/earshot
  ```

  The first line removes the command. The second removes its Python files
  (and the venv that releases before 0.5 left). The third removes the config
  folder, which holds an earmark token, any glossary file you kept there, and
  backups of the config; copy what you want to keep first. A config file you
  put in `/usr/local/etc` yourself can go too. A `PATH` line you added for
  `~/.local/bin` can stay. The token in the config stays valid on earmark
  until the person who runs it revokes it, so ask for that if it was your own
  token and no app uses it.
- **BlackHole and the Multi-Output Device** were for the command-line tool
  only; the Mac app captures system audio itself. Remove them (Audio MIDI
  Setup, and `brew uninstall blackhole-2ch`) if nothing else uses them.
  ffmpeg is no longer needed by earshot.

## Claude Code plugin (skills)

The repository doubles as a Claude Code plugin. Install it in Claude Code:

```
/plugin marketplace add rappdw/earshot
/plugin install earshot@earshot
```

Skills:

- **`/meeting-narrative <meeting-dir>`**: turns a SoundMargin meeting folder
  on the Mac (plus any notes you took live with thinkkit's `/take-notes`) into
  `narrative.md`: a topic-organized story of the meeting with decisions,
  action items, significant realizations, and open questions.

## Development

- `make check` runs the lint checks and the EarshotCore tests (Linux, or a Mac
  with Swift 6).
- `make check-apple` builds and tests both apps; it needs Xcode.
- The build plan is [`apps/PLAN.md`](apps/PLAN.md) and the design is
  [`apps/DESIGN.md`](apps/DESIGN.md).

## License

MIT. See [LICENSE](LICENSE).
