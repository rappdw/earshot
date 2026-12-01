# Live checklist

Checks that need a real device, Xcode, or the real earmark. The operator runs
a section at its gate (G3, G4, G5 in `apps/PLAN.md`). Each item is an action
and the expected result (`→`). "Covers:" names the earlier check IDs it
carries (D, R, U, L, S from steps 11 to 16, P from step 16a; "step NN" for
older items), so each can be traced to its plan in `apps/steps/`.
Sub-bullets and code blocks inside an item are indented under its `- [ ]`
line, so only item lines start at the left margin.

## iPhone (gate G4)

One sitting of about 8.5 hours on one day, including a 2-hour recording (part
D) during which the phone is not used. Run the parts in order. You need: the
Mac with Xcode and the repo, the iPhone with a cable, the Spark, a second
phone that can call this one, wired headphones and AirPods, a podcast or
video on another device for talk, and this sentence to read aloud where
asked: "The notes are at www.example.com and example.com/notes." Watch
earmark's request log on the Spark throughout (POST, GET and DELETE lines are
how several items are judged). Part A uses the Xcode (Debug) build because it
needs device test runs, DEBUG-only hooks or the container; parts B to I use
the TestFlight build. Meeting titles named below ("Address test" and so on)
are used by later items.

### Before the sitting (about 30 minutes)

- [ ] **1.** Mac: `apps/local.xcconfig` set (bundle id prefix, team), then
      `make apple-project` and `make check-apple`. → ends with
      `check-apple: OK`.
      Covers: step 10.
- [ ] **2.** `RELEASE.md` section 3 (the app record and your tester group)
      must be done before item 15, which needs the group. Do its step 1 now.
      Its step 2 (run the app once from Xcode) must wait until after item 5,
      because it installs the current build; item 7 does it, so skip it
      unless the bundle ID is still unregistered after item 7. Do steps 3
      and 4 after item 7 if they are not done (an upload also creates the
      app record if it is missing). Upload a build as `RELEASE.md` section 4
      says, now, so Apple processes it during part A. → the upload completes; the processing
      email may come later.
      Covers: RELEASE.
- [ ] **3.** Spark: earmark 1.3 running with summaries on. Run `earmark token
      add alex-phone` (any label) and keep the token for items 5, 8, 16 and 17 (items 9 and 10 reuse what item 8
      entered). Then
      on the Mac run
      `curl -s -H "Authorization: Bearer <token>" https://<earmark-host>/v1/whoami`.
      → a JSON answer with the label `alex-phone` and `api_version` 1.3.
      Covers: step 09.
- [ ] **4.** iPhone: `APPLE-SETUP.md` sections 3 and 6 done (paired,
      Developer Mode, WireGuard On-Demand, your CA trusted). Do not delete
      earshot yet if it is on the phone (item 5 decides). Settings > Privacy
      & Security > App Privacy Report > Turn On App Privacy Report (if it is
      already on, leave it). Install TestFlight. → App Privacy Report shows
      it is recording.
      Covers: brief.

### A. The Xcode build (about 1.5 hours, cable connected)

- [ ] **5.** Update over a build from before step 16a. Decide which case
      applies:
    - earshot is not on the phone: write "first install" for this item and
      go to item 6. Its container half runs in item 12.
    - earshot is on the phone and is from step 16a or later (a build run
      from Xcode whose Settings shows a "Testing (Debug build)" section, or a
      TestFlight build uploaded on or after 2026-12-01): delete it, write
      "first install", and go to item 6.
    - earshot is on the phone from before step 16a (run from Xcode with no
      "Testing (Debug build)" section in Settings, or a TestFlight build
      uploaded before 2026-12-01): run this item.

    Open the old earshot. If it shows setup, enter the earmark URL and the
    item 3 token, Check, Save. In its Settings set your name to Alex and
    audio retention to 30 days, Save. In Xcode pick scheme EarshotiOS and
    your iPhone and press Cmd-R (this installs the current build over the
    old one). → the meetings list, not setup; Settings shows Alex, 30 days,
    "A token is stored on this device." and a "Testing (Debug build)"
    section. On the Mac:

    ```
    xcrun devicectl device copy from --device <iPhone name> --domain-type appDataContainer --domain-identifier <prefix>.earshot.ios --source Library/Preferences/<prefix>.earshot.ios.plist --destination /tmp/earshot-prefs.plist
    plutil -p /tmp/earshot-prefs.plist | grep '"earshot\.'
    xcrun devicectl device copy from --device <iPhone name> --domain-type appDataContainer --domain-identifier <prefix>.earshot.ios --source "Library/Application Support/Settings/preferences.json" --destination /tmp/earshot-preferences.json
    python3 -I -c 'import json,sys; print(sorted(json.load(open(sys.argv[1]))["values"]))' /tmp/earshot-preferences.json
    ```

    (If `--source` needs another form, `xcrun devicectl help device copy
    from` says.) → the first copy reports that the file does not exist, or
    `grep` prints nothing (no key starting `earshot.` is left in the
    preferences plist); the last line prints
    `['earshot.server-url', 'earshot.settings']` (so no token is in the
    file). Then delete earshot from the phone, so item 7 starts at setup.
    Covers: P2.
- [ ] **6.** In Xcode pick scheme EarshotiOS and your iPhone, press Cmd-U. →
      all tests pass; none of these is skipped: `KeychainItemTests`, the
      three `DeviceFileProtectionTests` (including
      `protectFolderSetsUntilFirstUnlock` and
      `newFileTakesFolderProtectionClass`),
      `recordingFolderIsProtectedUntilFirstUnlock`, the six
      `SharingWiringTests`, and `PhonePreferencesTests`
      (`migratesSuiteIntoExcludedFile`, `folderIsProtectedUntilFirstUnlock`,
      `appDefaultsHoldNoEarshotKeys`).
      Covers: D1, R6, S5 (tests), U10, P1, step 05.
- [ ] **7.** Press Cmd-R. → earshot installs under your team, is labelled
      "earshot" under the icon, and opens on the setup screen.
      Covers: step 10.
- [ ] **8.** Turn on Airplane Mode. Enter the earmark URL and the item 3
      token, tap Check. → "Could not reach earmark at this address. Check the
      address, and that WireGuard or the home network is connected." Turn
      Airplane Mode off.
      Covers: step 09.
- [ ] **9.** Settings > General > About > Certificate Trust Settings: turn
      off full trust for your CA. In earshot tap Check. → "The secure
      connection failed. Check that the certificate profile from the operator
      is installed and trusted on this device." Turn full trust back on.
      Covers: step 09.
- [ ] **10.** Tap Check, then Save. → "earmark accepted the address and the
      token.", then the main screen: a title field, Record, "No recordings
      yet." and a Settings button. Open Settings, set your name to Alex, Save
      (setup's Save writes only the earmark address; a Settings save writes
      the rest, so item 12 can see both). → Settings shows Alex.
      Covers: D3, P2 (container).
- [ ] **11.** Low storage. Product > Scheme > Edit Scheme > Run > Arguments:
      add `-earshot.debug.free-bytes 150000000`, Cmd-R, tap Record (allow the
      microphone). → "There is not enough free space to record. Free at least
      200 MB and try again." and no new row. Replace the argument with
      `-earshot.debug.free-bytes-after-start 40000000`, Cmd-R, Record and
      talk. → within about 10 s: "The recording stopped because storage is
      almost full. What was recorded is saved." and the meeting is listed with
      its audio. The Stop brings up the notification permission prompt: tap
      Allow, so items 12 and 13 are not interrupted (item 14 deletes this
      build, so the answer does not carry over). Remove the argument and
      press Cmd-R, because the override is read once at launch and would stop
      item 12's recording after about 10 s.
      Covers: R5.
- [ ] **12.** Files, settings file and outgoing shares. Record 30 s, Stop,
      wait for Done. On the Mac:
      `xcrun devicectl device info files --device <iPhone name> --domain-type appDataContainer --domain-identifier <prefix>.earshot.ios`
      (if it lists only the top level, `xcrun devicectl help device info
      files` names the option for a subfolder). → the meeting's folder under
      `Library/Application Support/Meetings/` holds `far_remote.flac`,
      `meeting.json`, `transcript.json` and `transcript.md`, and no
      `far_remote.wav` or `.earshot-recording`;
      `Library/Application Support/Settings/preferences.json` is listed. Run
      item 5's four commands. → the same results as item 5 expects. Then
      Share > Send to earshot on a Mac, and with the sheet open list again. →
      `tmp/Outgoing/<UUID>/` holds the `.earshotmeeting` file. Cancel and
      list. → `tmp/Outgoing` is empty. Share again, AirDrop to your Mac, wait
      for Sent, list. → empty.
      Covers: S5, R2 (files), P2 (container).
- [ ] **13.** Relaunch after earshot quits during an upload. In Xcode press
      Stop (Cmd-.), then open earshot from the Home screen (under Xcode's
      debugger iOS never suspends or ends the app, so this item must not run
      from Xcode). In earshot's Settings > Testing (Debug build) turn on
      "Quit 2 seconds after the next upload starts". Turn Wi-Fi off so the
      upload goes over cellular and is slow. On the Mac open Console, select
      the iPhone, search for subsystem `earshot`, choose Action > Include Info
      Messages, and start streaming. Record 30 minutes (check for item 2's
      email meanwhile) and Stop. → about 2 s after the row shows Uploading,
      earshot closes, and Console shows "debug exit: quitting after an upload
      started". Do not open earshot. Wait until earmark's log shows that
      upload's POST finished, then 1 more minute. → Console shows "background
      upload events arrived" from earshot (iOS relaunched it in the
      background). Open earshot from the Home screen. → the row is Waiting,
      Transcribing or Done, never Uploading from 0%; earmark's log has one
      POST /v1/transcriptions for it; Settings shows the switch off. Turn
      Wi-Fi on.
      Covers: U9.
- [ ] **14.** Delete earshot from the phone. → gone (this also resets its
      microphone and notification permissions for part B).
      Covers: R1.

### B. The TestFlight build, first run (about 20 minutes)

- [ ] **15.** When item 2's build has processed: TestFlight > earshot >
      Install. → TestFlight shows version 0.1.0 and the build number Xcode
      assigned; the Home screen label is "earshot". If the build is not
      offered, add it to the tester group by hand (`RELEASE.md` section 4
      step 7). The Home screen icon is a light dot and three arcs on dark
      blue-green, not a blank or grid placeholder.
      Covers: RELEASE.
- [ ] **16.** Open earshot. → the setup screen. Enter the URL and the item 3
      token, tap Check. → "earmark accepted the address and the token." No
      "Save Password" prompt and no password AutoFill on the token field at
      any point. Save. → the main screen with Settings. Swipe earshot away
      and reopen. → the main screen, not setup.
      Covers: D4, D3.
- [ ] **17.** Settings. → "A token is stored on this device." and no token
      text, and no "Testing (Debug build)" section anywhere in Settings.
      Replace with a wrong token, Check. → "earmark did not accept this
      token. Check it, or ask the operator for a new one." and Save stays
      off. Enter the right token, Check, Save. Set your name, set the
      language you will speak, leave retention at 14, Save, swipe earshot
      away, reopen Settings. → the values are kept.
      Covers: D5, P3.

### C. Recording and transcription (about 1.5 hours)

- [ ] **18.** Title "Address test", tap Record. → the microphone prompt shows
      "earshot records the room through the microphone so your meeting can be
      transcribed." Tap Don't Allow. → "earshot is not allowed to use the
      microphone. Tap Open Settings and turn on Microphone." with Open
      Settings, which opens earshot's page in Settings. Turn Microphone on.
      iOS restarts earshot when a privacy permission changes, so on return
      the title field is empty: type "Address test" again, tap Record. →
      recording starts. Turn Wi-Fi off. Read the
      address sentence and talk for a minute, Stop. → a notification prompt;
      tap Allow. The row shows Uploading with a rising percentage, then
      Waiting or Transcribing, then Done, with no tap. earmark's log shows
      one POST /v1/transcriptions answered 202, GETs of the job, the
      transcript GET and a DELETE. Turn Wi-Fi on.
      Covers: R1, U1, U6 (allow), step 02.
- [ ] **19.** Title "Banner test", record 30 s, Stop, and stay in earshot. → a
      banner "Transcript ready", "A recording has been transcribed. Open
      earshot to read it.", no title. The title field keeps the last title
      until earshot is swiped away, so type a new one each time: title it
      "Lock test", record 30 s, Stop, lock at once. → the same notification on
      the lock screen if the transcript finished within iOS's grace time,
      otherwise when earshot is next opened. Settings > Notifications >
      earshot off, title it "Silent test", record 30 s, Stop. → no
      notification; the row reaches
      Done. Turn notifications back on.
      Covers: U6.
- [ ] **20.** Open "Address test". → each transcript line shows `[HH:MM:SS]`
      and the text, which matches what you said; long-press selects a range
      and Copy works; the web address is plain text, not a link.
      Covers: U7, step 02.
- [ ] **21.** Title "Pause test". Record 30 s, Pause for 30 s (elapsed
      stops), Resume for 30 s, Stop. → one meeting of about 1:00 (its audio
      is checked in item 39).
      Covers: R8.
- [ ] **22.** Clear the title field (it keeps the last title, "Pause test"),
      so the meeting is untitled. Record, and during it plug in and remove
      wired headphones, then connect and disconnect AirPods, talking near the
      phone. Stop after 2 minutes. → the recording kept going (at most a
      short gap); the transcript has your words, so the phone's mic was used.
      Covers: R7.
- [ ] **23.** Interrupting calls. Title it "Call test" (replace the empty
      title). With earshot on screen recording, call the
      phone from the other phone, answer, talk 30 s, hang up. → recording
      resumes on its own. Then record, lock, call, answer, talk 30 s, hang
      up, wait 30 s, unlock, open earshot. → one meeting; note whether
      elapsed grew while locked (resumed by itself) or only once opened (iOS
      refused a background restart): either passes, report which. Set
      Settings > Apps > Phone > Incoming Calls to Banner, record, call,
      decline. → the recording does not pause.
      Covers: R3.
- [ ] **24.** Title "Kill test". Record 1 minute, swipe earshot away,
      reopen. → "A recording that was cut short when earshot closed has been
      saved." and the meeting listed with about 1:00 (its files are checked in
      item 39).
      Covers: R4.
- [ ] **25.** Stop earmark on the Spark, with the phone's network up (a
      background upload waits for a network that is down, so Airplane Mode
      would leave the row at Uploading). First wait until every earlier row is
      Done. Record 30 s, Stop. → "Waiting for
      earmark. earshot tries again when you open it." Start earmark again,
      leave earshot, open it. → it uploads and reaches Done, and the row's
      duration matches what was recorded (about 0:30).
      Covers: U3.
- [ ] **26.** Record 20 minutes, Stop; while the row says Uploading, swipe
      earshot away and reopen. → Uploading again from 0%. When it says
      Transcribing, swipe it away again, wait 2 minutes, reopen. → Done, with
      no new upload. earmark's log shows one POST /v1/transcriptions answered
      202 for it (the cut-off first transfer never completes), GETs for the
      same job id after the second reopen, and a DELETE. If Transcribing was
      too short to catch, repeat the second half with a longer recording.
      Covers: U4, U5.
- [ ] **27.** Record 5 minutes, Stop, and delete the meeting (swipe, Delete,
      confirm) while it says Uploading or Transcribing. → it disappears at
      once. When earmark has finished the job, open earshot again. → earmark's
      log shows a DELETE answered 409 while the job ran, then one answered
      200; no job is left.
      Covers: L7.

### D. The long recording (about 2.5 hours)

- [ ] **28.** Title "Long test", Record, lock the phone, leave it 2 hours
      where it hears talk. Unlock, open earshot. → still recording, about
      2:00:00, the meter moves. Stop. → "Saving" briefly, then the row with
      the title, the date and about 2:00:00. Lock the phone at once, wait 5
      minutes, unlock, open earshot. → Transcribing or Done, without a second
      upload (one POST for it).
      Covers: R2, U2.
- [ ] **29.** When "Long test" is Done: Summary, Summarize; while it says
      Summarizing, swipe earshot away, wait a minute, reopen. → the summary
      arrives; earmark's log has one POST /v1/summaries for it, or a second
      that returned the same job (deduplicated within 10 minutes).
      Covers: L8.
- [ ] **30.** Share "Long test", Send to earshot on a Mac with Include audio
      on, AirDrop to your Mac. → a progress state while it prepares, then
      Sent. On the Mac:
      `cd ~/Downloads && unzip -t <folder>.earshotmeeting && unzip -o -d /tmp/earshot-check <folder>.earshotmeeting`,
      then `afinfo /tmp/earshot-check/<folder>/far_remote.flac` and
      `grep -E '"(mode|stop_reason)"' /tmp/earshot-check/<folder>/meeting.json`.
      → no errors; flac, 1 ch, 16000 Hz, about 7200 s; mode `in-person`,
      stop_reason `manual`; no `far_remote.wav` in the archive. (That
      `tmp/Outgoing` is empty afterwards is read in item 12 on the Xcode build; a TestFlight build's
      container cannot be read, so it is not repeated here.)
      Covers: S9, R2 (audio).

### E. Library and summaries (about 30 minutes)

- [ ] **31.** Open earshot from the app switcher closed. → within about a
      second, the list shows every meeting newest first, each with title,
      date, duration and status; the untitled meetings (item 22 and the ones
      recorded after item 24) show their folder names.
      Covers: L1, step 06.
- [ ] **32.** Open "Address test", Summary, Summarize, go back to the list. →
      the row shows "Sending for a summary", then "Summary waiting" or
      "Summarizing", then "Summarized"; Summary shows the notes with the
      "generated by earshot" line; the web address and any `[text](url)` are
      plain text, tapping does nothing, long-press selects and Copy works;
      earmark's log shows the summary job's DELETE.
      Covers: L3, L4, step 03.
- [ ] **33.** Search a word said only in one meeting, then a word only in
      "Long test"'s summary. → each time that meeting with the matching line;
      clearing the field brings the list back.
      Covers: L2.
- [ ] **34.** On the Spark set `EARMARK_LLM_BACKEND=none` and restart
      earmark. Summarize a transcribed meeting with no summary. → "Summary
      failed: Summaries are not set up on earmark.", "earmark said: " with
      earmark's text, and the hint; no retry loop. Swipe earshot away,
      reopen. → the same failure; earmark's log shows nothing new until
      Summarize is tapped again. Restore the backend and restart earmark.
      Covers: L5, step 03.
- [ ] **35.** Swipe the "Banner test" meeting (item 19; it is the only
      one with that title), Rename, new title, Save. → the row shows it. Swipe it, Delete. → a confirmation; Cancel keeps it. Delete.
      → removed. Its jobs were already deleted when its transcript arrived,
      so earmark's log shows no request for it, or a DELETE answered 200 or
      404 if one was still recorded.
      Covers: L6.

### F. Sharing and the backup check (about 45 minutes)

- [ ] **36.** Open both share choices on "Address test". → AirDrop and Save
      to Files are offered; Mail, Messages, Copy, Print, Markup, Books,
      SharePlay, Reading List, Save Image and any social service are not; no
      row of suggested people; the notice "Choose AirDrop or Save to Files.
      Other apps can send it off this iPhone." is shown. Third-party apps or
      Notes may appear in the app row (the documented limit).
      Covers: S4.
- [ ] **37.** Share "Address test", Send to earshot on a Mac, Include audio
      on, AirDrop to your Mac. → `unzip -t` reports no errors and lists
      `meeting.json`, `transcript.json`, `transcript.md`, `notes.md` and
      `far_remote.flac` under one folder.
      Covers: S1.
- [ ] **38.** The same with Include audio off. → no audio file, a few KB to a
      few hundred KB.
      Covers: S2.
- [ ] **39.** AirDrop "Pause test" and "Kill test" with audio and extract both
      as in item 30. → `afplay` of Pause test's `far_remote.flac` lasts about
      1:00 with no paused part; `afinfo` reads Kill test's `far_remote.flac`,
      and its `meeting.json` has stop_reason `interrupted`.
      Covers: R8, R4.
- [ ] **40.** Share "Address test" > Share as text > Save to Files > On My
      iPhone > Save; then Send to earshot on a Mac > Save to Files > On My
      iPhone. → Files shows `<folder>-transcript.md`, `<folder>-notes.md` and
      the bundle; the Markdown opens with the same text as the meeting
      screen; the bundle's size matches item 37's.
      Covers: S3.

- [ ] **41.** Meetings and settings absent from an iCloud backup. If this
      iPhone uses iCloud Backup: on Wi-Fi, Settings > [your name] > iCloud >
      iCloud Backup > Back Up Now, and wait until it ends, so the backup
      includes this sitting. Then Settings > [your name] > iCloud > Storage
      (or Manage Account Storage) > Backups > this iPhone. → earshot is
      absent from the list, or its entry is well under 1 MB, while Settings >
      General > iPhone Storage > earshot shows Documents & Data well over 50
      MB. The list shows sizes only, and `preferences.json` is a few hundred
      bytes, so its absence rests on this figure together with item 6
      (`migratesSuiteIntoExcludedFile` read the `Settings` folder's backup
      exclusion on this phone) and items 5 and 12 (the settings are in
      `Settings/preferences.json` and not in the preferences plist, which iOS
      always backs up). If this iPhone does not use iCloud Backup, write
      "iCloud Backup off": nothing goes to iCloud, and item 6's
      `protectFolderExcludesFromBackup` and `migratesSuiteIntoExcludedFile`
      proved the exclusion. Do not turn iCloud Backup on for this check. This runs before part G
      because retention there removes the audio, and the figure must still
      include it.
      Covers: brief, U10, P2 (backup).

### G. Audio retention, with the clock moved (about 20 minutes)

- [ ] **42.** Turn the WireGuard tunnel off and its On-Demand off, then
      Airplane Mode on. Keep them so until item 45. Reason, in one sentence:
      WireGuard's server refuses handshakes older than one it has seen, so a
      handshake made with the clock ahead would lock the phone out after the
      clock is restored. → the tunnel is off and Airplane Mode is on.
      Covers: S6, S7, S8.
- [ ] **43.** earshot Settings: retention 0, Save. Settings > General > Date &
      Time: Set Automatically off, date 2 days ahead. Open earshot. → no row
      shows "Audio removed".
      Covers: S8.
- [ ] **44.** Record 30 s, Stop. → "Uploading" with no percentage, or "Waiting for
      earmark. earshot tries again when you open it." (offline, a
      background upload waits). Settings:
      retention 1, Save. Date 30 days ahead. Leave earshot and open it. →
      every transcribed meeting shows "Audio removed" and the new one does
      not; transcripts and summaries open unchanged; Share on an "Audio
      removed" meeting shows "Audio removed" instead of the Include audio
      switch.
      Covers: S6, S7.
- [ ] **45.** Set the date back to today by hand, then Set Automatically on,
      Airplane Mode off, WireGuard On-Demand on. Open earshot, so the waiting meeting
      retries ("Waiting for earmark" retries when the app is opened). → it
      uploads and reaches Done. AirDrop one "Audio removed" meeting's bundle;
      `unzip -l` lists no audio file. Set retention back to 14. If WireGuard
      will not connect, restart the tunnel on the server.
      Covers: S7, S6.

### H. A revoked token (about 10 minutes)

- [ ] **46.** On the Spark run `earmark token revoke alex-phone` (this also
      deletes that token's jobs, which is why it comes last). Record 30 s,
      Stop. → earshot shows the token screen: "earmark no longer accepts the
      stored token. Enter a new one from the operator." Enter the revoked
      token, Check. → "earmark did not accept this token. Check it, or ask
      the operator for a new one." Run `earmark token add alex-phone-2`, enter
      it, Check, Save. → the meeting uploads and reaches Done.
      Covers: U8, step 09, step 12 (401).

### I. Privacy evidence (about 30 minutes)

- [ ] **47.** No host but earmark. Settings > Privacy & Security > App
      Privacy Report > earshot. → under network activity only
      `<earmark-host>`; under data and sensor access only Microphone. Then
      Share the report, AirDrop it to the Mac, and run:

    ```
    python3 -I -c 'import json,sys
    for line in open(sys.argv[1]):
        try: d = json.loads(line)
        except ValueError: continue
        if d.get("type") == "networkActivity" and d.get("bundleID","").endswith(".earshot.ios"): print("domain", d.get("domain"))
        if d.get("type") == "access" and d.get("accessor",{}).get("identifier","").endswith(".earshot.ios"): print("access", d.get("category"))' ~/Downloads/<report>.ndjson | sort -u
    ```

    → only `domain <earmark-host>` and `access microphone`. Any other domain
    fails the item. (Uploads made by iOS's background transfer service may
    not be counted under earshot; that is expected.)
    Covers: brief.

### Report back

After item 47, for each item report pass or fail and what you saw, with a
screenshot of any unexpected message. Also report: item 5's case ("first
install" or the update was run); item 23's resume case; item 15's version and
build; item 47's output; item 41's figure or "iCloud Backup off". Replace any
personal name in device names or labels with "Alex".

### Passing G4

Every item passes. Item 5 passes as "first install" when no build from before
step 16a was on the phone; item 23 passes with either resume case. Then G4 is
done; the operator (or the main session) flips it in `apps/PLAN.md`.

Gate G4 is yours.

## Mac (gate G5)

Collected as steps merge; step 23 orders them into one sitting.

- [ ] (Step 06, at step 21.) Open the Mac library on your existing
      `~/Notes/meetings` archive. → every CLI meeting is listed, newest first,
      within about a second, with titles and lengths.
- [ ] (Step 08, at step 20, against earmark 1.3.) Transcribe a real call from
      the Mac app. → `whoami` reports 1.3, the call uploads as one `/v1/calls`
      job, and `transcript.json` labels your side with your name and the other
      side `REMOTE`, with a `channels` block.
- [ ] (Step 08.) Record a call with your mic muted the whole time. → the near
      channel is skipped and the app shows "Your microphone was silent."
- [ ] (Step 09.) With WireGuard off and away from home, tap Check. → "Could
      not reach earmark".
- [ ] (Step 09.) Against earmark 1.3 with a person's token, tap Check on the
      Mac setup screen. → accepted. With a revoked token → "did not accept
      this token".
- [ ] (Step 10.) Copy `apps/local.xcconfig.example` to `apps/local.xcconfig`,
      set your bundle id prefix and team, run `make apple-project` and open
      the project. → EarshotMac's Signing & Capabilities shows your team, App
      Sandbox with Outgoing Connections, Audio Input and User Selected File
      read/write, and no iCloud capability.
- [ ] (Step 10.) Run EarshotMac on My Mac. → a window titled "earshot" opens
      (since step 12 it shows the setup screen, D6); Activity Monitor's
      Sandbox column reads "Yes".
- [ ] (Step 10.) (Done in the iPhone sitting's item 1; repeat if the code
      changed.) On the Mac, run `make check-apple`. → it ends with
      `check-apple: OK`.
- [ ] D2, Mac: run the EarshotMac tests (Cmd-U) on My Mac. →
      `roundTripSaveReadReplaceDelete` and `storedItemIsDeviceOnly` run and
      pass. If they are skipped, run
      `codesign -d --entitlements - --xml <EarshotMac.app>` and report whether
      `com.apple.application-identifier` is present (step 12 then needs the
      `keychain-access-groups` decision).
- [ ] D6, Mac first run (TestFlight build): the folder panel opens at
      `~/Notes/meetings` with New Folder. Choose, Check, Save. → the main
      window; a relaunch goes straight there; Cmd-, shows `~/Notes/meetings`
      and no retention field; the token field offers no password AutoFill.
      The setup check is accepted on the Mac (the Mac half of D3).
- [ ] D7, Mac run from Xcode with your team: Save. → either it works, or it
      shows "earshot could not save the token in the Keychain (error
      -34018) ... Install earshot through TestFlight." and stays on setup
      without crashing. Report which; adding `keychain-access-groups` is your
      decision.
- [ ] D8, Mac lost folder: move or delete the meetings folder, relaunch. →
      "earshot can no longer open the meetings folder..." with Choose.
- [ ] A1 (Step 22a.) Upload a Mac build to App Store Connect (step 23's
      runbook). → The upload is accepted with no icon error (such as
      ITMS-90236 or ITMS-90717).
- [ ] A2 (Step 22a.) Install the Mac TestFlight build and open it. → The
      Dock, Finder and Launchpad show the dot-and-arcs icon in the system's
      rounded shape; the menu bar has no Debug menu, and Option-Command-R
      does nothing.
- [ ] A3 (Step 22a.) Run EarshotMac from Xcode (Debug). → The Debug menu has
      Capture Spike…, and Option-Command-R opens the Capture Spike window.
- [ ] M1 (Step 19.) Build and run EarshotMac from Xcode on your Mac (your
      team, Debug). → A waveform symbol appears in the menu bar. Click it.
      → A small window with Title, Call / In person, Save to (set to your
      Settings default context), "Microphone: System default (...)", Record,
      Open earshot, Settings… and Quit earshot.
- [ ] M2 (Step 19.) Choose Call, type "Weekly sync", Save to Business,
      press Record, allow the microphone and system audio prompts if asked.
      → The menu-bar item shows a filled record symbol and a time counting
      up. Click elsewhere so the menu closes, switch to another app and wait
      a minute. → The item still shows the record symbol and the time keeps
      counting.
- [ ] M3 (Step 19.) While recording, play a video with speech in Safari for
      20 seconds through speakers, then talk for 10 seconds. Open the menu,
      press Stop. → "Saving" briefly, then idle. In Finder,
      `~/Notes/meetings/business/` (or your meetings folder) has a new
      `<date>_weekly-sync` folder with `near_me.flac`, `far_remote.flac` and
      `meeting.json`. In Terminal there: `afinfo near_me.flac
      far_remote.flac` → both flac, 1 ch, 16000 Hz, the same length within a
      second; `afplay near_me.flac` has your voice, `afplay
      far_remote.flac` has the video and not your voice; `cat meeting.json`
      → mode "call", profile "mac", far_device "System audio", near_device
      your microphone, stop_reason "manual".
- [ ] M4 (Step 19.) In person, Save to Personal, record 20 seconds of
      talk, Stop. → `personal/<date>` (or `<date>_<slug>`) holds only
      `far_remote.flac` and `meeting.json` with mode "in-person".
- [ ] M5 (Step 19.) Start a call recording, play audio for 30 seconds, then
      Quit earshot from the menu. → The app quits within a few seconds. The
      new folder in the meetings folder has both FLACs; `meeting.json` has
      stop_reason "interrupted".
- [ ] M6 (Step 19.) Start a call recording, play audio for 30 seconds, then
      force-quit earshot (Option-Command-Esc). → Nothing new appears in the
      meetings folder yet. Relaunch earshot. → Within a few seconds the
      folder appears with both FLACs (about 30 s), stop_reason
      "interrupted", and the menu says "A recording that was cut short when
      earshot closed has been saved." With the command-line tool, `earshot
      pending` lists it.
- [ ] M7 (Step 19.) Start a recording, then close the library window (the
      "earshot" window). → The menu-bar item keeps recording and counting.
      If the app quits instead, report it (the recording should still be
      saved, with stop_reason "interrupted").
- [ ] M8 (Step 19.) Cmd-, (Settings) → a Recording section with a
      Microphone picker set to "System default (...)", listing your inputs.
      Plug in a USB mic. → it appears while Settings is open. Choose it,
      quit and relaunch earshot. → still chosen; the menu says "Microphone:
      <its name>". Unplug it and press Record. → "The microphone "<name>" is
      not connected. Connect it, or choose another one in earshot's
      Settings. Nothing was recorded." and no new folder.
- [ ] M9 (Step 19.) Start a recording, then in Finder move your meetings
      folder to another place on the same disk (for example the Desktop),
      then Stop. → The recording appears in the folder at its new place,
      and Settings shows the new path.
- [ ] M10 (Step 19.) Start a recording, then move the meetings folder to
      the Trash and empty it, then Stop. → The menu says "earshot cannot find
      the meetings folder. Your recording is kept in earshot until you
      choose the folder again." with "Choose Meetings Folder…"; the library
      window shows the folder chooser. Choose (or create) a folder. → The
      recording appears in it under its context folder, and the notice goes
      away. Put your real meetings folder back and choose it again in
      Settings.
- [ ] M11 (Step 19.) Choose your USB mic in Settings, start a call
      recording, talk for 20 seconds, then unplug the mic. → Within about 5
      seconds the menu-bar item goes back to idle and the menu says "The
      recording stopped because the microphone stopped sending audio. It may
      have been disconnected. What was recorded is saved."; the folder holds
      the 20 seconds with stop_reason "recorder-exited". Repeat with AirPods
      as the microphone, putting them back in their case. → the same.
- [ ] M12 (Step 19.) Debug > Capture Spike, Call, Start, then close the
      Capture Spike window. → Within a second the macOS microphone indicator
      (orange dot) goes away. The spike window no longer has a Clocking
      picker, and in In-person mode no "Play test tone" switch.
- [ ] M13 (Step 19.) Start a recording and put the Mac to sleep (Apple menu
      > Sleep), wake it. → The recording was saved with stop_reason
      "interrupted" and the menu says it stopped because the Mac went to
      sleep.
- [ ] T1 (Step 20.) With earmark 1.3 reachable, record a 1-minute call
      ("Weekly sync", Business) with a video playing and you talking, and
      Stop. Leave the menu closed. → Within a few minutes, with no click, a
      "Transcript ready" notification (allow notifications when asked after
      the first Stop); it names no meeting. The menu's Transcriptions section
      shows "Weekly sync" with Uploading, then Waiting or Transcribing, then
      Done. The folder has `transcript.json` and `transcript.md`; your lines
      are labelled with your Settings name (or YOU) and the video's REMOTE;
      earmark's log shows one `POST /v1/calls`, then a `DELETE` of that job.
- [ ] T2 (Step 20.) Record 30 seconds in person and Stop. → Done; every line
      in `transcript.md` is ROOM; earmark's log shows `POST /v1/transcriptions`.
- [ ] T3 (Step 20.) Record a 10-minute call, Stop, and when the row says
      Waiting or Transcribing, Quit earshot. Relaunch. → The row continues to
      Done with no second `POST` in earmark's log.
- [ ] T4 (Step 20.) Turn WireGuard off (or stop earmark), record 30 s, Stop.
      → The row reads "Waiting for earmark. earshot tries again every few
      minutes." Turn it back on and do nothing. → Within about 5 minutes the
      row reaches Done.
- [ ] T5 (Step 20.) Record a call with your microphone muted the whole time.
      → Done, with "Your microphone was silent." under the row. Record a call with no system audio playing.
      → "The call channel was silent."
- [ ] T6 (Step 20.) Revoke the Mac's token on the Spark, record 30 s, Stop.
      → The window goes to the token screen and the row waits. Enter a valid
      token. → The row reaches Done.
- [ ] T7 (Step 20.) Deny notifications in System Settings, record 30 s,
      Stop. → No notification; the row still reaches Done.
- [ ] T8 (Step 20.) Pick a CLI meeting in your archive with audio and no
      transcript (`earshot pending` lists it). Launch earshot and wait 5
      minutes. → It gets no `.earmark.json`, no transcript, no row, and
      earmark's log shows no upload for it.
- [ ] T9 (Step 20; since step 21 the window is the library, see L1.) Open
      the earshot window. → A meeting that is being transcribed shows its
      status in its list row and in its detail; a failed one has Retry in the
      detail.
- [ ] T10 (Step 20.) Close every earshot window, record a 20-minute call,
      Stop, and leave the Mac idle with the screen on (not asleep). → The
      transcript arrives as quickly as in T1 (App Nap does not hold it back).
- [ ] L1 (Step 21.) Open the earshot window with the existing CLI archive
      chosen as the meetings folder. → The sidebar shows All meetings,
      Business, Personal (and Other only if `~/Notes/meetings` has meetings
      of its own) with counts; the list matches `earshot list`.
- [ ] L2 (Step 21.) Open an old CLI call meeting with `.wav` audio and
      `REMOTE-1` labels. → Its duration shows; the transcript lines show
      `REMOTE-1`, `REMOTE-2` and `YOU` as written; the notes show as
      Markdown source.
- [ ] L3 (Step 21.) With Business selected, search a word you know is in an
      old personal meeting. → The personal meeting is found; clicking it
      opens it.
- [ ] L4 (Step 21.) Summarize a transcribed meeting. → "Sending for a
      summary", then the notes appear without a relaunch. Quit during it and
      reopen. → It resumes.
- [ ] L5 (Step 21.) Rename a meeting. → The new title shows in the list and in
      `meeting.json`; the folder name and `transcript.md` are unchanged.
- [ ] L6 (Step 21.) Rename a meeting while its transcription shows Waiting or
      Transcribing. → It finishes normally, with no second upload in
      earmark's log.
- [ ] L7 (Step 21.) Try Delete on a meeting while it shows Uploading or
      Transcribing. → Refused with "This meeting is being transcribed...".
- [ ] L8 (Step 21.) Delete a finished meeting. → A confirmation names it;
      after Delete the folder is gone from Finder and from the list.
- [ ] L9 (Step 21.) Start `earshot rec` in Terminal and try to delete its
      folder in the app while it records. → Refused with "This meeting is
      still being recorded...".
- [ ] L10 (Step 21.) Reveal in Finder. → Finder opens with the meeting folder
      selected.
- [ ] L11 (Step 21.) Copy Recording Pointer and paste into a text editor. →
      `**Recording**: /Users/<you>/Notes/meetings/<context>/<folder>/`, the
      same as `earshot rec` prints for that folder, with no extra line.
- [ ] L12 (Step 21.) With the window open, create a meeting folder from
      Terminal (copy an old one under a new name), edit its `notes.md` in
      another editor, then delete it in Finder. → Each change shows within a
      few seconds, without clicking anything; the open meeting's notes update
      in place. (This is also the FSEvents check inside the App Sandbox. If
      nothing updates until you click away and back, report it: the app then
      relies on its 60 second rescan, and the plan changes.)
- [ ] L13 (Step 21.) Rename the meetings folder in Finder while the app runs.
      → The library follows it (or, if it was moved to the Trash, the folder
      chooser appears).
- [ ] L14 (Step 21.) A transcript or notes line holding a URL or `<b>tags</b>`.
      → Shown as typed; clicking the URL does nothing; no link styling.
- [ ] L15 (Step 21.) Watch Little Snitch or `nettop` during L1 to L12. →
      Traffic only to the earmark host.
- [ ] B1 (Step 22.) Open earshot on the existing CLI archive and click
      Pending. → the same meetings as `earshot pending` in Terminal, with
      lengths and sizes in MB that match its columns (length in earshot's
      `H:MM:SS` form), and the hidden ignored count when there are ignored
      ones.
- [ ] B2 (Step 22.) Note `shasum` of an old CLI call's `near_me.wav` and
      `far_remote.wav`, then click Transcribe on it. → Uploading, Waiting,
      Transcribing, then the row leaves Pending and the library shows a
      transcript with your name and `REMOTE`. `shasum` and `ls -l` of both
      WAVs are unchanged; the folder has `transcript.json` and `transcript.md`
      and no `.earmark.json`; `~/Library/Containers/<bundle
      id>/Data/Library/Application Support/Transcription/Uploads` is empty.
- [ ] B3 (Step 22.) Transcribe an old in-person CLI recording. → speakers are
      `ROOM`.
- [ ] B4 (Step 22.) Transcribe a long CLI meeting and quit earshot while it
      shows Transcribing; relaunch. → it continues to Done without uploading
      again (earmark's log shows one upload).
- [ ] B5 (Step 22.) Ignore a pending meeting. → it leaves the list; `ls -a`
      shows `.earshot-ignore`; `earshot pending` no longer lists it. Turn on
      Show Ignored, click Stop Ignoring. → it is back and the marker is gone.
- [ ] B6 (Step 22.) Delete Recording… on a pending meeting. → the confirmation
      names it; after Delete the folder is gone from Finder.
- [ ] B7 (Step 22.) Click Ignore on a meeting showing Uploading or
      Transcribing. → no Ignore button is offered; from the library row delete
      is refused with "This meeting is being transcribed...".
- [ ] B8 (Step 22.) Start `earshot rec` in Terminal. → its folder does not
      appear in Pending while it records; it appears after you stop it.
- [ ] B9 (Step 22.) Transcribe the largest old CLI WAV meeting you have
      (ideally over an hour, 48 kHz). → it uploads (earmark does not answer
      413), the app stays responsive during the conversion, and Little Snitch
      or `nettop` shows traffic only to the earmark host.
- [ ] I1 (Step 22.) On the iPhone, share a transcribed meeting with "Include
      audio" on and choose AirDrop to this Mac. → On the Mac the file is
      received and earshot comes forward with an Import sheet showing the
      meeting's title and date, "With transcript", "With audio", and Save to
      preset to your default context. Click Import. → the library shows All
      meetings with the meeting selected and its transcript; Finder shows the
      folder under that context with `meeting.json`, `transcript.json`,
      `transcript.md` and the audio; the `.earshotmeeting` stays in Downloads.
- [ ] I2 (Step 22.) AirDrop an iPhone meeting that has no transcript yet (for
      example recorded with earmark unreachable). → it imports and appears in
      Pending as "In person"; it is not transcribed until you click
      Transcribe; then the speaker is `ROOM`.
- [ ] I3 (Step 22.) Open the same bundle again from Downloads. → "A meeting
      named ... is already in the library." Import as Copy → a `-2` folder;
      repeat and Cancel → nothing new in Finder.
- [ ] I4 (Step 22.) Close the library window (app still in the menu bar) and
      double-click a bundle in Finder. → the library window opens with the
      Import sheet. Quit earshot and double-click again. → earshot launches
      and shows the sheet.
- [ ] I5 (Step 22.) Drag a bundle onto the library window, then onto earshot's
      Dock icon while it is running. → the Import sheet both times. Drag a
      `.txt` file onto the window. → nothing happens.
- [ ] I6 (Step 22.) Make a damaged bundle (`cp` one, then change a byte in the
      middle with a hex editor, or rename a text file to `x.earshotmeeting`)
      and open it. → "earshot could not import this file: ... Nothing was
      added to the library." and `ls -a` of the meetings folder and both
      context folders shows no new folder and no `.import-*`.
- [ ] I7 (Step 22.) Finder Get Info on a `.earshotmeeting`. → Kind "earshot
      meeting", Open with earshot (default).
- [ ] I8 (Step 22.) Open a bundle while earshot shows its setup screen (for
      example after removing the token). → no sheet yet; after setup is saved
      the library appears with the Import sheet.

## Step 18: Mac capture spike (gate G3)

**Passed 2026-11-30 on macOS 27.2.1 with Separate clocking; Combined fails
on macOS 27. Results and step 19 follow-ups are in
`apps/steps/18-mac-capture-spike.md`, "G3 result".**

Step 19 removed Combined clocking; the Clocking items below are history and
the Capture Spike now records with Separate only.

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
