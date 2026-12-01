# Live checklist

Checks that need a real device, Xcode, or the real earmark, collected from the
verifiers' UNVERIFIED lists as each step merges. The operator runs them at the
milestone gates (G3, G4, G5 in `apps/PLAN.md`). Steps 17 and 23 reorganize
this list into one runnable sitting per app.

Each item is an action and the expected result.

## Step 02: earmark client: transcriptions

- [ ] Submit a short real audio file through `EarmarkClient` to your earmark
      (for example from the first app build that uploads). → earmark answers
      202 with a `job_id`; the job view, the JSON transcript and `DELETE` all
      succeed, and the transcript text matches the audio.

## Step 03: earmark client: summaries

- [ ] Ask for a summary of a real transcript through the client. → earmark
      answers 202 with a `job_id`, then the summary fetch returns 200 with
      `model`, `text` and `warnings`; `text` reads as meeting notes.
- [ ] With summaries switched off on the Spark (`EARMARK_LLM_BACKEND=none`),
      ask for a summary. → the app says summaries are not set up on earmark
      (a 503 mapped to `.summariesNotConfigured`), with no retry loop.

## Step 05: Meeting folder format

- [ ] On an iPhone build (steps 11 and 13), write a meeting file through
      `AtomicFile` into a meeting folder. → the renamed file is still excluded
      from backup and has the folder's data protection class.

## Step 06: Library queries

- [ ] (At step 21.) Open the Mac library on your existing `~/Notes/meetings`
      archive. → every CLI meeting is listed, newest first, within about a
      second, with titles and lengths.
- [ ] (At step 15.) The same on the iPhone, including through the chosen
      folder's bookmark. → similar speed.

## Step 08: earmark client: two-channel calls

- [ ] (At step 20, against earmark 1.3.) Transcribe a real call from the Mac
      app. → `whoami` reports 1.3, the call uploads as one `/v1/calls` job,
      and `transcript.json` labels your side with your name and the other
      side `REMOTE`, with a `channels` block.
- [ ] Record a call with your mic muted the whole time. → the near channel
      is skipped and the app shows "Your microphone was silent."

## Step 09: Settings, connection check, retention

- [ ] (At step 12.) On an iPhone without your CA profile, enter the earmark
      URL and a token and tap Check. → the TLS message, not "could not
      reach".
- [ ] With WireGuard off and away from home, tap Check. → "Could not reach
      earmark".
- [ ] Against earmark 1.3 with a person's token, tap Check. → accepted, with
      that person's label and API version 1.3. With a revoked token → "did
      not accept this token".

## Step 10: Xcode project skeleton

- [ ] Copy `apps/local.xcconfig.example` to `apps/local.xcconfig`, set your
      bundle id prefix and team, run `make apple-project` and open the
      project. → EarshotMac's Signing & Capabilities shows your team, App
      Sandbox with Outgoing Connections, Audio Input and User Selected File
      read/write, and no iCloud capability.
- [ ] Run EarshotMac on My Mac. → a window titled "earshot" opens (since
      step 12 it shows the setup screen, D6); Activity Monitor's Sandbox
      column reads "Yes".
- [ ] Run EarshotiOS on the iPhone. → it installs under your team, opens on
      the setup screen (D4), and is labelled "earshot" under the icon.
- [ ] On the Mac, run `make check-apple`. → it ends with `check-apple: OK`.

## Step 11: Apple platform layer

- [ ] D1, iPhone: with `apps/local.xcconfig` set, run the EarshotiOS tests
      (Cmd-U) on the phone. → all pass; `KeychainItemTests` and all three
      `DeviceFileProtectionTests` run (none skipped), including
      `newFileTakesFolderProtectionClass`. This also closes the step 05 item.
- [ ] D2, Mac: run the EarshotMac tests (Cmd-U) on My Mac. →
      `roundTripSaveReadReplaceDelete` and `storedItemIsDeviceOnly` run and
      pass. If they are skipped, run
      `codesign -d --entitlements - --xml <EarshotMac.app>` and report whether
      `com.apple.application-identifier` is present (step 12 then needs the
      `keychain-access-groups` decision).
- [ ] D3, both, after step 12: the setup check against your earmark is
      accepted. → the token reaches earmark through the app's transport and
      your private CA is trusted.

## Step 12: Setup and settings screens

- [ ] D4, iPhone first run: install fresh, enter the earmark URL and your
      token, tap Check, then Save. → "earmark accepted the address and the
      token.", then the main screen with a Settings button; no "Save
      Password" prompt or password AutoFill on the token field; a relaunch
      goes straight to the main screen.
- [ ] D5, iPhone settings: open Settings. → "A token is stored on this
      device." and no token text. Replace with a wrong token → the rejected
      message and Save stays off; the right token saves. Name, language and
      retention edits survive a relaunch.
- [ ] D6, Mac first run (TestFlight build): the folder panel opens at
      `~/Notes/meetings` with New Folder. Choose, Check, Save. → the main
      window; a relaunch goes straight there; Cmd-, shows `~/Notes/meetings`
      and no retention field; the token field offers no password AutoFill.
- [ ] D7, Mac run from Xcode with your team: Save. → either it works, or it
      shows "earshot could not save the token in the Keychain (error
      -34018) ... Install earshot through TestFlight." and stays on setup
      without crashing. Report which; adding `keychain-access-groups` is your
      decision.
- [ ] D8, Mac lost folder: move or delete the meetings folder, relaunch. →
      "earshot can no longer open the meetings folder..." with Choose.

## Step 13: iPhone recording

- [ ] R1, permission. Install fresh, finish setup, tap Record. → the
      microphone prompt shows "earshot records the room through the
      microphone so your meeting can be transcribed." Tap Don't Allow. →
      "earshot is not allowed to use the microphone. Tap Open Settings and
      turn on Microphone." with Open Settings; it opens earshot's page in
      Settings. Turn Microphone on, return, tap Record. → recording starts.
- [ ] R2, 2 hours locked. Type a title, tap Record, lock the phone, leave it
      for 2 hours in a room with talk (a podcast on another device is fine).
      Unlock, open earshot. → still recording, elapsed about 2:00:00, the
      meter moves. Tap Stop. → "Saving" briefly, then the row shows the
      title, the date and about 2:00:00. In Xcode, Window > Devices and
      Simulators > earshot > Download Container; in the container's
      `Library/Application Support/Meetings/<folder>` run `afinfo
      far_remote.flac`. → flac, 1 ch, 16000 Hz, about 7200 s; no
      `far_remote.wav` or `.earshot-recording`; `meeting.json` has mode
      `in-person` and stop_reason `manual`.
- [ ] R3, an interrupting call. Record, lock the phone, call it from another
      phone, answer, talk 30 s, hang up, wait 30 s, unlock and open earshot.
      → one meeting; report whether the recording resumed by itself after
      the call (elapsed grew while locked) or only when earshot was opened
      (iOS may refuse a background restart). Repeat with earshot open on
      screen. → it resumes on its own when the call ends. With "Incoming
      calls: Banner" set, a declined call does not pause the recording.
- [ ] R4, killed. Record for 1 minute, swipe earshot away in the app
      switcher, reopen. → "A recording that was cut short when earshot
      closed has been saved." and the meeting is listed with about 1:00.
      Download the container. → `far_remote.flac` reads with `afinfo`;
      `meeting.json` stop_reason `interrupted`.
- [ ] R5, low storage. Run from Xcode (Debug) with the launch argument
      `-earshot.debug.free-bytes 150000000` and tap Record. → "There is not
      enough free space to record. Free at least 200 MB and try again." and
      no new row. Run again with only
      `-earshot.debug.free-bytes-after-start 40000000`, tap Record and talk.
      → within about 10 s the recording stops with "The recording stopped
      because storage is almost full. What was recorded is saved." and the
      meeting is listed with its audio.
- [ ] R6, file protection. Run the EarshotiOS tests (Cmd-U) on the phone. →
      `recordingFolderIsProtectedUntilFirstUnlock` runs (not skipped) and
      passes.
- [ ] R7, input changes. While recording, plug in and remove wired
      headphones, and connect and disconnect AirPods. → the recording keeps
      going (at most a short gap); the room mic is still used (talk near the
      phone, not the headset).
- [ ] R8, pause. Record 30 s, Pause for 30 s (elapsed stops), Resume for
      30 s, Stop. → one meeting of about 1:00, and `afplay far_remote.flac`
      (after Download Container) has no paused part.

## Step 14: iPhone upload and transcript

- [ ] U1, cellular. Turn Wi-Fi off (WireGuard on demand over cellular). Record
      1 minute, Stop. → the row shows Uploading with a rising percentage, then
      Waiting or Transcribing, then Done, with no tap.
- [ ] U2, locked upload. Record 10 minutes, Stop, lock the phone at once, wait
      5 minutes, unlock and open earshot. → the row is Transcribing or Done
      without a second upload (earmark's log shows one POST for it).
- [ ] U3, unreachable. Turn off WireGuard (or stop earmark). Record 30 s, Stop.
      → the row shows "Waiting for earmark. earshot tries again when you open
      it." Turn WireGuard back on, leave earshot and open it again. → it
      uploads and reaches Done; the recording plays the same length.
- [ ] U4, killed while uploading. Record 20 minutes, Stop, and while the row
      says Uploading, open the app switcher and swipe earshot away. Open it.
      → the row uploads again (Uploading from 0%) and reaches Done once;
      earmark has no job left for it afterwards.
- [ ] U5, killed while polling. Record 5 minutes, Stop, wait for Transcribing,
      swipe earshot away, wait 2 minutes, open it. → Done without a new upload
      (no second POST in earmark's log); `GET /v1/jobs/<id>` resumes for the
      same id.
- [ ] U6, notification. Allow notifications when asked after the first Stop.
      Record 30 s, Stop, and stay in earshot. → a banner "Transcript ready"
      with "A recording has been transcribed. Open earshot to read it." and no
      meeting title. Record 30 s again, Stop, and lock the phone at once. →
      the same notification on the lock screen if the transcript finished
      within iOS's grace time; otherwise it appears when earshot is next
      opened. Deny notifications in Settings and repeat: no notification, the
      row still reaches Done.
- [ ] U7, transcript screen. Tap a Done meeting. → each line shows
      `[HH:MM:SS]` and the text; long-press selects a range and Copy works; a
      URL spoken into the recording is plain text, not a link.
- [ ] U8, token revoked. Revoke the phone's token on earmark, record 30 s,
      Stop. → earshot goes to the token screen; after entering a valid token
      the meeting uploads and reaches Done.
- [ ] U9, relaunch delivery. Run a Debug build on the phone from Xcode once,
      then Product > Stop. Open earshot from the Home screen (the debugger
      stops iOS from suspending or ending the app). In Settings turn on "Quit
      2 seconds after the next upload starts". Turn Wi-Fi off so the upload
      goes over cellular and is slow. On the Mac, open Console, select the
      phone, filter on subsystem `earshot`, and turn on Action > Include Info
      Messages. Record 30 minutes and Stop. → about 2 seconds after the row
      shows Uploading, earshot closes. Do not open it. Wait until earmark's
      log shows the upload's POST finished, then 1 minute. → Console shows
      "background upload events arrived" from earshot, which means iOS
      relaunched it in the background. Open earshot. → the row is Waiting,
      Transcribing or Done; earmark's log shows one POST for it; the switch in
      Settings is off.
- [ ] U10, protection. On a device, while an upload runs, check (Run tests on
      device, or Files via Xcode container download) that
      `Library/Application Support/Uploads` is excluded from backup with
      protection "complete until first user authentication".

## Step 15: iPhone library

- [ ] L1, list. With five or more meetings, open earshot. → newest first, each
      row with title, date, duration and its status; a row without a title
      shows its folder name.
- [ ] L2, search. Type a word said in one meeting, then a word only in another
      meeting's summary. → each time the matching meeting appears with the
      line that matched; clearing the field brings the list back.
- [ ] L3, summarize. Open a transcribed meeting, Summary, tap Summarize, go
      back to the list. → the row shows "Sending for a summary", then "Summary
      waiting" or "Summarizing", then "Summarized"; the Summary tab shows the
      notes with the "generated by earshot" line; earmark has no job left for
      it.
- [ ] L4, no links. Record a meeting where someone says a web address,
      transcribe and summarize it. → in the summary the address and any
      `[text](url)` are plain text; tapping does nothing; long-press selects
      and Copy works.
- [ ] L5, failure. With summaries turned off on earmark (or a meeting too long
      for its model), tap Summarize. → "Summary failed: Summaries are not set
      up on earmark." (or the too-long message), "earmark said: " with
      earmark's text, and the hint. Close and reopen earshot. → the same
      failure shows; nothing is sent until Summarize is tapped again.
- [ ] L6, rename and delete. Swipe a meeting, Rename, enter a new title, Save.
      → the row shows the new title. Swipe, Delete. → a confirmation appears;
      Cancel keeps the meeting; Delete removes it, and earmark's log shows the
      DELETE of its jobs.
- [ ] L7, delete while working. Record 5 minutes, Stop, and delete the meeting
      while it says Uploading or Transcribing. → it disappears at once. Open
      earshot again after earmark has finished the job. → earmark has no job
      left for it (a 409 was answered first, then 200).
- [ ] L8, resume. Tap Summarize on a long meeting, swipe earshot away while it
      says Summarizing, wait a minute, open earshot. → the summary arrives
      without a second job in earmark's log (one POST, or a deduplicated
      second one within 10 minutes).

## Step 16: iPhone sharing and audio retention

- [ ] S1, AirDrop a bundle to a Mac. Open a transcribed and summarized
      meeting, Share, leave Include audio on, Send to earshot on a Mac,
      AirDrop, choose your Mac, and keep the sheet open until it says Sent.
      → On the Mac, `~/Downloads/<folder>.earshotmeeting` exists; `unzip -t`
      reports no errors and lists `meeting.json`, `transcript.json`,
      `transcript.md`, `notes.md` and `far_remote.flac` under one folder.
      (Step 22 imports it.)
- [ ] S2, bundle without audio. Same, with Include audio off. → The archive
      lists no audio file and is a few KB to a few hundred KB.
- [ ] S3, Save to Files. Share, Share as text, Save to Files, On My iPhone,
      Save. Then the same with Send to earshot on a Mac. → Files shows
      `<folder>-transcript.md`, `<folder>-notes.md` and the bundle; the
      Markdown files open with the same text as the meeting screen; the
      bundle's size in Files matches what S1 produced.
- [ ] S4, the share sheet. Open each share choice. → AirDrop and Save to Files
      are offered; Mail, Messages, Copy, Print, Markup, Books, SharePlay,
      Reading List, Save Image and any social service are not; no row of
      suggested people. The notice "Choose AirDrop or Save to Files. Other
      apps can send it off this iPhone." is shown. (Third-party apps or Notes
      may appear in the app row; that is the documented limit.)
- [ ] S5, cleanup and protection. Run the iOS tests on the device (Xcode, the
      phone as destination): `SharingWiringTests` and
      `DeviceFileProtectionTests` pass. Then start a share and, with the sheet
      open, download the app container (Xcode, Devices, the app, Download
      Container): `tmp/Outgoing/<UUID>/` holds the file. Cancel the sheet and
      download again. → `tmp/Outgoing` is empty. Repeat after a completed
      AirDrop. → empty.
- [ ] S6, retention. In Settings set audio retention to 1 day. Pick a
      transcribed meeting recorded more than a day ago (or turn off automatic
      date and time and set the date 2 days ahead), then bring earshot to the
      foreground. → The row shows "Audio removed"; the transcript and summary
      open unchanged; Share shows "Audio removed" instead of the switch, and a
      bundle holds no audio. Restore automatic date and time.
- [ ] S7, retention keeps pending audio. With WireGuard off, record 30 seconds
      and stop (it waits for earmark). Set the date 30 days ahead and open
      earshot. → No "Audio removed" on that row. Restore the date and turn
      WireGuard on. → It uploads and is transcribed.
- [ ] S8, retention off. Set retention to 0 days and repeat S6's date change.
      → No audio is removed.
- [ ] S9, a long share. Share a 2-hour meeting with audio by AirDrop to the
      Mac. → The sheet shows a progress state while it prepares, the transfer
      completes, `unzip -t` passes on the Mac, and `tmp/Outgoing` is empty
      afterwards.

## Step 16a: iPhone settings out of backup

- [ ] P1, protection. Run the iOS tests on the phone (Xcode, the phone as
      destination). → `PhonePreferencesTests.folderIsProtectedUntilFirstUnlock`
      runs (not skipped) and passes.
- [ ] P2, update keeps settings. On a phone set up with a build from before
      step 16a, set your name to Alex and audio retention to 30 days. Install
      this build over it and open earshot. → the meetings list (not setup);
      Settings shows Alex and 30 days, and the stored token. Download the
      container (Xcode, Devices, earshot, Download Container). Run
      `plutil -p "Library/Preferences/<bundle id>.plist"`. → no key starting
      `earshot.`. `Library/Application Support/Settings/preferences.json`
      exists and holds `earshot.server-url` and `earshot.settings`, and no
      token.
- [ ] P3, Release build. Install the TestFlight (Release) build and open
      Settings. → no "Testing" section.

## Step 18: Mac capture spike (gate G3)

**Passed 2026-11-30 on macOS 27.2.1 with Separate clocking; Combined fails
on macOS 27. Results and step 19 follow-ups are in
`apps/steps/18-mac-capture-spike.md`, "G3 result".**

One sitting of about 30 minutes, on your Mac with macOS 26, in a quiet room.
Record from the selected input, and play through speakers the mic can hear
(not headphones), except in the AirPods run. Each item is an action and the
expected result.

Setup
- [ ] Do the step 10 setup if you have not (`apps/local.xcconfig`), then run
      `make apple-project`, open `apps/Earshot.xcodeproj`, pick the
      EarshotMac scheme and My Mac, and press Cmd-R. → The earshot window
      opens.
- [ ] Choose Debug > Capture Spike (Option-Command-R). → A "Capture Spike"
      window shows a Near input picker set to your system default input, and
      the output device.
- [ ] Open the Near input picker, then plug in or unplug a USB audio device
      (or connect AirPods). → The list gains or loses it within a few
      seconds, without changing your choice.
- [ ] Choose a device in the picker, unplug it, and press Start. → Start
      refuses with "The input ... is not connected", and nothing records.
      Plug it back in.

Call, combined
- [ ] Mode Call, Clocking Combined, Near input your USB webcam mic, Pings
      played on. Press Start. Allow the microphone prompt, then the system
      audio recording prompt (answer within a minute). → The state reads
      Recording and the time counts up.
- [ ] Play a video with speech in Safari for 20 seconds. → The Far meter
      moves with the video.
- [ ] Pause the video and talk for 10 seconds. → The Near meter moves and
      Far stays at the bottom.
- [ ] Switch on Play test tone for 5 seconds, then off. → You hear a tone;
      Far stays at the bottom.
- [ ] Stay quiet and run in Terminal:
      `for i in 1 2 3 4 5; do afplay /System/Library/Sounds/Ping.aiff; sleep 3; done`
      (if that file is missing, use any file from `ls /System/Library/Sounds`).
      → Both meters jump at each ping.
- [ ] Press Stop. → The window shows RESULT: PASS.
- [ ] Press Show in Finder, then in Terminal in that folder run
      `afinfo near_me.flac far_remote.flac`, `afplay near_me.flac` and
      `afplay far_remote.flac`. → Both are "flac", 1 ch, 16000 Hz. Near
      has your voice. Far has the video and the pings, but not your voice and
      not the test tone.

Call, separate
- [ ] Repeat the Call items with Clocking Separate. → RESULT: PASS.

In-person
- [ ] Mode In-person, Room input your USB webcam mic, Start, talk for 20
      seconds, Stop. → RESULT: PASS, the report's "room input" line names
      that mic, and the folder holds only `far_remote.flac`, with your voice.

AirPods (no pings)
- [ ] Connect AirPods as the output. Mode Call, Clocking Combined, Near
      input AirPods, Pings played off. Start, play a video for 20 seconds,
      pause it, talk for 10 seconds, Stop. → The only problem line is
      "alignment was not measured" (expected for this run only). "near
      input" and "aggregate clock" name the AirPods, and "output" names
      them too. `afplay near_me.flac` has only your voice, and
      `afplay far_remote.flac` has the video. If Start fails or Near is
      silent, repeat with Clocking Separate and report both.

Long run
- [ ] Mode Call with the clocking that passed (Combined if both did). Start,
      play 15 minutes of a podcast or video, pause it, run the ping loop
      again, Stop. → RESULT: PASS, and "diag far exact-zero runs over 2 s"
      is 0.

Optional, for step 19
- [ ] Start a call recording, play audio for 30 seconds, then force-quit the
      app (Option-Command-Esc). Run `afinfo` on both files in the newest
      folder under Show in Finder's parent. → Note whether they read.

Passing G3: the in-person items pass, the long run passes, and the Call
items pass for at least one clocking.

Report back, pass or fail: press Copy report after each run and paste every
report into your reply. Replace any personal name in a device name with
"Alex". Say which item failed and what you saw, with a screenshot of any
macOS prompt or error. Also give the System Settings > Privacy & Security
state for Microphone and for Screen & System Audio Recording (the "System
Audio Recording Only" list), and the result of the optional item. Every
report's header names the input, the output and, for Combined, the
aggregate clock; check that they are the devices you chose.
- [ ] (Also from step 18's verifier.) Close the Capture Spike window while a
      recording is running. → note whether the capture keeps running with no
      window; step 19 must stop it. If the app crashes the moment you press
      Start in Call mode, report it: it points at an over-release in
      `SystemAudioTap.probePermission`.

## Gates G1 and G2: earmark 1.2 and 1.3 on the Spark

- [ ] Rebuild earmark on the Spark (schema 8). → `GET /healthz` answers
      `{"status": "ok"}` without a token, and `GET /v1/whoami` with the
      operator token answers `{"label": "operator", "api_version": "1.3"}`.
- [ ] Send a real two-channel call to `POST /v1/calls`. → the job finishes,
      the transcript has `channel` on each segment, and `harmonize.dropped`
      is plausible for a call without headphones.
- [ ] `earmark token add <label>` on the Spark, then `whoami` with that
      token. → it answers the label; a `GET /jobs` with it is 403, and the
      operator token gets 404 on that person's job ids.
- [ ] `earmark token revoke <label>`. → the token gets 401 everywhere.
