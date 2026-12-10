# Live checklist

Checks that need a real device, Xcode, or the real earmark. The operator runs
a section at its gate (G3, G4, G5 in `apps/PLAN.md`). Each item is an action
and the expected result (`→`). "Covers:" names the earlier check IDs it
carries (D, R, U, L, S from steps 11 to 16, P from step 16a; in the Mac
section D from steps 11 and 12, M from step 19, T from step 20, L from step
21 (not step 15's L), B and I from step 22, A from step 22a; "step NN" for
older items), so each can be traced to its plan in `apps/steps/`.
Sub-bullets and code blocks inside an item are indented under its `- [ ]`
line, so only item lines start at the left margin.

Since step 24x the apps are called SoundMargin. In sections written before it,
an expected result that quotes earshot as a name, a label or a message on
screen reads as SoundMargin, and the icon is the SoundMargin picture (green
bars and three light lines on dark blue-green). Identifiers (bundle IDs, the
`earshot` log subsystem, `.earshotmeeting`) keep their names.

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
      token.", then the main screen: a title field, a Business / Personal selector with
      Business selected, 0:00, one Record
      button (no Pause, Stop or level bar), "No recordings yet." and a
      Settings button. Open Settings, set your name to Alex, Save
      (setup's Save writes only the earmark address; a Settings save writes
      the rest, so item 12 can see both). → Settings shows Alex.
      Covers: D3, P2 (container), 24d.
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
      iOS may offer Passwords / AutoFill on the token field (using it, as in
      Step 24h H1, is fine). If iOS offers to save a password, choose Not Now
      (no iCloud). Save. → the main screen with Settings. Swipe earshot away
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
      earshot to read it.", no title; the title field is empty again after
      Stop. Type "Lock test", record 30 s, Stop, lock at once. → the same
      notification on the lock screen if the transcript finished within iOS's
      grace time, otherwise when earshot is next opened. Settings >
      Notifications > earshot off, type "Silent test", record 30 s, Stop. →
      no notification; the row reaches Done. Turn notifications back on.
      Covers: U6, 24a.
- [ ] **20.** Open "Address test". → each transcript line shows `[HH:MM:SS]`
      and the text, which matches what you said; long-press selects a range
      and Copy works; the web address is plain text, not a link.
      Covers: U7, step 02.
- [ ] **21.** Title "Pause test". Record 30 s, Pause for 30 s (elapsed
      stops), Resume for 30 s, Stop. → one meeting "Pause test" of about 1:00
      (its audio is checked in item 39), and the title field is empty.
      Covers: R8, 24a.
- [ ] **22.** Leave the title field empty (item 21's Stop emptied it), so the
      meeting is untitled. Record, and during it plug in and remove
      wired headphones, then connect and disconnect AirPods, talking near the
      phone. Stop after 2 minutes. → the recording kept going (at most a
      short gap); the transcript has your words, so the phone's mic was used.
      Covers: R7, 24a.
- [ ] **23.** Interrupting calls. With the title field empty, tap Record, then
      type "Call test" while it records. With earshot on screen, call the
      phone from the other phone, answer, talk 30 s, hang up. → recording
      resumes on its own. Stop. → the row is titled "Call test" and the title
      field is empty. Title "Lock call test", Record, lock, call, answer,
      talk 30 s, hang up, wait 30 s, unlock, open earshot, Stop. → one
      meeting "Lock call test"; note whether elapsed grew while locked
      (resumed by itself) or only once opened (iOS refused a background
      restart): either passes, report which. Set Settings > Apps > Phone >
      Incoming Calls to Banner, title "Declined call test", Record, call,
      decline. → the recording does not pause. Stop.
      Covers: R3, 24a.
- [ ] **24.** Title "Kill test". Record 1 minute, swipe earshot away,
      reopen. → "A recording that was cut short when earshot closed has been
      saved." and the meeting listed with about 1:00 (its files are checked in
      item 39); the title field is empty.
      Covers: R4, 24a.
- [ ] **25.** Stop earmark's API on the Spark and leave its reverse proxy
      running, with the phone's network up (a background upload waits for a
      network that is down, so Airplane Mode would leave the row at
      Uploading). First wait until every earlier row is Done. Record 30 s,
      Stop, and keep earshot on screen (touch it now and then so the phone
      does not lock). → the row shows Uploading with a percentage, and about
      2 minutes after it reaches 100% it says "Uploading, waiting for
      earmark's answer. Nothing is lost; earshot keeps trying." with no Retry
      button. (If the proxy answers with an error instead of dropping the
      connection, the row says "Waiting for earmark. earshot tries again when
      you open it." That also passes; note which.) Start earmark again, leave
      earshot, and open it again after a few minutes (iOS chooses when to
      retry; it can take longer). → it reaches Done, the row's duration
      matches what was recorded (about 0:30), and earmark's log has one
      POST /v1/transcriptions answered 202 for it.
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

### G4 sitting record (2026-12-04)

TestFlight build 0.1.0 (3), built from `apps` at step 24k; Xcode Debug build
for part A. The operator narrowed G4 to the items that passed and moved the
rest to gate G4a.

Passed (G4):
- Items 1 to 18. Item 5: first install. Item 9: the operator's certificate
  is publicly issued, so the TLS message was produced by checking against the
  Spark's IP address instead (issue #53). Item 13: the debug quit fired, iOS
  kept and retried the upload across a VPN outage, one POST, Done; the two
  log lines could not be read because they are info level (issue #52) and
  Console did not stream from the phone.
- Items 20, 21 and 24. Item 22 with AirPods only (no wired headphones).
- Step 24h H2 and H3 (Check and Save worked; nothing new in Passwords).

Failed (G4a, after the fix):
- Item 25: "Uploading 100%" instead of "Waiting for earmark"; it finished
  with one POST when earmark returned (issue #48).
- Step 24h H1: Bitwarden is not offered on the token field (issue #49).

Deferred (G4a):
- Items 19, 23, 26 to 47.
- Step 24d (largest text sizes, VoiceOver), step 24e E1 to E9, step 24f F1
  to F5, step 24 F1 to F4, F6, F8 and F9 (iPhone).

Other findings: issues #50 (title field keyboard), #51 (test plists left in
the container), #53 (checklist wording for items 9, 13 and 25).

### Gate G4a

Run the "Failed" and "Deferred" items above on a TestFlight build made after
issues #48, #49 and #53 are closed, with items 9, 13 and 25 as reworded.
Every one passes; then the operator (or the main session on the operator's
word) sets G4a to done in `apps/PLAN.md`.

## Mac (gate G5)

One sitting of about 9.5 hours, including a 2-hour recording (part I) during
which the Mac is not used. Parts run in order; you may pause between parts
(each says the state it starts with) but not inside one. You need: the Mac
with Xcode, the repo and your meetings archive; the Spark; the iPhone with
earshot from TestFlight and its own token (the iPhone sitting leaves
`alex-phone-2`); a USB microphone or webcam (the one from G3); AirPods;
someone to call (a family member, or the second phone from the iPhone
sitting); a podcast or video of at least 2 hours. Watch earmark's request log
on the Spark throughout. Part A uses the Xcode (Debug) build, the only one
with the Debug menu and Capture Spike (the Capture Spike items of the step 18
section need it too; the TestFlight build has neither); parts B to K use the
TestFlight build, never both at once. The archive is the meetings folder the
command-line tool wrote, `~/Notes/meetings` unless it wrote elsewhere (then
read that path wherever `~/Notes/meetings` is written). Meetings the sitting
records are titled as written below and are deleted in item 61. Each new
device gets its own earmark token; never use or revoke the operator token.

### Before the sitting (about 45 minutes)

- [ ] **1.** Mac: `apps/local.xcconfig` set, `make apple-project`, `make
      check-apple`. → ends with `check-apple: OK`.
      Covers: step 10.
- [ ] **2.** Archive baseline. Make sure a backup of the archive exists (Time
      Machine or a copy on your own disk). Then, with nothing recording into it:
      ```
      cd ~/Notes/meetings && find . -type f ! -name .DS_Store -print0 | sort -z | xargs -0 shasum -a 256 > ~/earshot-archive-before.txt; wc -l < ~/earshot-archive-before.txt
      find . -mindepth 1 -maxdepth 2 -type d -name '20??-??-??_*' | sort > ~/earshot-list.txt
      while read -r d; do [ -z "$(ls "$d"/far_remote.wav "$d"/far_remote.flac "$d"/near_me.wav "$d"/near_me.flac 2>/dev/null)" ] && continue; [ -f "$d/transcript.json" ] && continue; if [ -e "$d/.earshot-ignore" ]; then echo "$d ignored"; else echo "$d"; fi; done < ~/earshot-list.txt > ~/earshot-pending.txt
      ```
      → a file count (hashing a large archive takes minutes). Write down, from
      the archive and `~/earshot-pending.txt`: an old CLI call with `.wav`
      audio and `REMOTE-1` labels (item 18); a word said only in one old
      personal meeting (19); pending CLI meetings you are happy to have
      transcribed: a call with `near_me.wav` and `far_remote.wav` (47), an
      in-person one (48), the largest WAV meeting, ideally over an hour at 48
      kHz (36), one to ignore and restore (49), an in-person one to copy (51);
      a small transcribed meeting with `notes.md`, in any context (41). Prefer
      pending meetings with no `.earmark.json` (`ls -a` in the folder): the
      app removes a stale one from a meeting it transcribes, which item 61's
      diff would show.
      Covers: brief (archive unchanged).
- [ ] **3.** Spark: earmark 1.3 running with summaries on. `earmark token add
      alex-mac`; on the Mac `curl -s -H "Authorization: Bearer <token>"
      https://<earmark-host>/v1/whoami`. → label `alex-mac`, `api_version`
      1.3. The iPhone keeps its own token (if the iPhone sitting has not been
      run, `earmark token add alex-phone` and set the phone up as `RELEASE.md`
      section 5 says).
      Covers: step 08, step 09.
- [ ] **4.** Clean start. Quit any earshot (menu-bar item > Quit earshot). In
      Finder, Go > Go to Folder… `~/Library/Containers`, move the folder named
      earshot (Finder shows `SoundMargin` or `<prefix>.earshot.mac`) to the
      Trash, allowing it if macOS asks. In Terminal: `tccutil reset All
      <prefix>.earshot.mac`. Do `RELEASE.md` section 7.1 if not done. → no
      earshot container; `tccutil` reports the reset (if it refuses the form,
      remove earshot from System Settings > Privacy & Security > Microphone
      and Screen & System Audio Recording instead, and report). Reason: an
      earlier run's settings would skip first-run setup and its permissions
      would hide the prompts.
      Covers: RELEASE.
- [ ] **5.** Archive, Validate App and upload as `RELEASE.md` section 7.2
      says, now, so Apple processes it during part A. → validation passes and
      the upload is accepted with no icon error (such as ITMS-90236 or
      ITMS-90717). If validation or upload is refused (an icon error,
      ITMS-90889 "missing a provisioning profile", ITMS-90296), stop the
      sitting and report the message: the next step is a decision or a code
      change.
      Covers: RELEASE, A1.

### A. The Xcode build (about 30 minutes)

Starts with: no container, no permissions, scheme EarshotMac with no run
arguments, earmark up.

- [ ] **6.** EarshotMac target > Signing & Capabilities. Look only; change
      nothing here. → your team; Provisioning Profile shows a profile ("Xcode
      Managed Profile"), not "None Required", and no signing error; App
      Sandbox with Outgoing Connections (Client), Audio Input and User
      Selected File Read/Write; Keychain Sharing with exactly one group, the
      app's own (shown as `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac` or with
      your prefix filled in); no iCloud capability. If Xcode shows a signing
      error (for example that this Mac is not registered), use the button it
      offers (Register Device or Try Again) and report the message. Then in
      Terminal, in the repo, `git status --porcelain apps/macOS`. → prints
      nothing (Xcode did not rewrite the entitlements file).
      Covers: step 10, D7, 24a.
- [ ] **7.** Cmd-U on My Mac. → all tests pass; `queriesAreDeviceOnly`,
      `roundTripSaveReadReplaceDelete`, `storedItemIsDeviceOnly` and
      `storedItemUsesTheAppIDGroup` run (not skipped) and pass. Product >
      Show Build Folder in Finder, then
      `codesign -d --entitlements - --xml <Products/Debug/SoundMargin.app> | plutil -p -`
      and `ls <Products/Debug/SoundMargin.app>/Contents/embedded.provisionprofile`.
      → `com.apple.application-identifier` is `<team ID>.<prefix>.earshot.mac`;
      `keychain-access-groups` lists exactly that one value; the profile file
      is listed. If the Keychain tests are skipped or fail, stop and report
      with this output.
      Covers: D2, 24a.
- [ ] **8.** Cmd-R. → a waveform symbol in the menu bar; a window titled
      "earshot" with the setup screen: "earmark address", "Token", "Meetings
      folder" with "Not chosen" and "Choose…", Check and Save; the menu bar,
      with that window frontmost, has a Debug menu that lists "Capture Spike…"
      (this Debug build only); Activity Monitor (View > Columns > Sandbox)
      shows Yes for SoundMargin.
      Covers: step 10, M1, A3.
- [ ] **9.** Turn Wi-Fi off (unplug Ethernet if used). Enter the earmark URL
      and the item 3 token, Check. → "Could not reach earmark at this address.
      Check the address, and that WireGuard or the home network is connected."
      Turn Wi-Fi back on.
      Covers: step 09.
- [ ] **10.** Check. → "earmark accepted the address and the token." Choose…,
      press Shift-Command-H, New Folder `earshot-xcode`, Choose; Save. → the
      library window (an empty list, "No meetings here."), with no Keychain
      error. Cmd-, → "A token is stored on this device." Close Settings.
      Covers: D7, 24a.
- [ ] **11.** Press Option-Command-R. → the Capture Spike window opens (the
      Debug menu's "Capture Spike…" does the same). Mode Call, Start; allow
      the microphone and system audio prompts. When it records, close the
      Capture Spike window. → within a second the orange microphone dot goes
      away. Reopen it: no Clocking picker; in In-person mode no "Play test
      tone" switch.
      Covers: M12, A3.
- [ ] **12.** Quit earshot (menu-bar item > Quit earshot). Xcode: Product >
      Clean Build Folder. Repeat item 4's container move and `tccutil` reset,
      and move `~/earshot-xcode` to the Trash. Do not run earshot from Xcode
      again in this sitting. → no earshot container. The token item 10 saved
      stays in the Keychain: the TestFlight build has the same app ID and can
      read it, and item 15's Save replaces it.
      Covers: RELEASE (7.3 step 5), 24a.

### B. The TestFlight build, first run (about 20 minutes)

Starts with: no container, no permissions, no Xcode copy, item 10's token
in the Keychain (replaced in item 15), earmark up.

- [ ] **13.** When item 5's build has processed: TestFlight for Mac > earshot
      for Mac > Accept, Install. → version 0.1.0 and Xcode's build number.
      Then `mdfind "kMDItemCFBundleIdentifier == '<prefix>.earshot.mac'"`. →
      exactly one path; report it (expected under `/Applications`). Ignore any
      path under `~/Library/Developer/Xcode/Archives`: that is the `.app`
      inside item 5's `.xcarchive`.
      Covers: RELEASE.
- [ ] **14.** In a Terminal window you leave open until item 60: `nettop -L 0
      -s 1 -n -p SoundMargin > ~/earshot-nettop.csv`. → it runs with no output.
      Covers: brief (no host but earmark), L15.
- [ ] **15.** Open earshot. → the setup window as in item 8; menu-bar
      waveform; Activity Monitor Sandbox Yes; the Dock (while it runs), Finder
      (Applications) and Launchpad show the SoundMargin icon (green bars and three
      light lines on dark blue-green) in the system's rounded shape, not a
      blank or generic one; with the earshot window
      frontmost the menu bar has no Debug menu, and Option-Command-R opens
      nothing. Choose… → the panel opens in `~/Notes/meetings` with New
      Folder; choose `~/Notes/meetings`. Enter the URL and the item 3 token
      (macOS may offer password AutoFill on the token field; using it, as in
      Step 24h H4, is fine; if it offers to save a password, decline), Check → "earmark
      accepted the address and the token.", Save → the library window. Quit
      earshot and open it again → straight to the library. Cmd-, → Meetings
      folder `~/Notes/meetings`, "A token is stored on this device.",
      Microphone "Automatic (the call's microphone)", no Audio (retention)
      section.
      Covers: D6, D3 (Mac), step 09, step 10, A2.
- [ ] **16.** Settings: Your name Alex, Language the one you speak, Default
      context Business, Save. Close Settings, reopen. → the values kept.
      Covers: D6.

### C. The existing archive (about 30 minutes; earshot only reads)

Starts with: library on the archive; name Alex, default context Business;
microphone Automatic; no recording made yet; earmark up.

- [ ] **17.** Quit earshot and open it. → within about a second every CLI
      meeting is listed newest first with title, date and length; the sidebar
      shows All meetings, Business, Personal (Other only if the archive has
      meetings directly in it) and Pending, with counts; its meetings are the
      folders in `~/earshot-list.txt`.
      Covers: L1, step 06.
- [ ] **18.** Open item 2's old call. → its length shows; transcript lines
      show `REMOTE-1`, `REMOTE-2` and `YOU` as written; Notes shows Markdown
      source.
      Covers: L2.
- [ ] **19.** Select Business, search item 2's word. → the personal meeting is
      found; clicking it opens it. Clear the search.
      Covers: L3.
- [ ] **20.** Click Pending. → the meetings of `~/earshot-pending.txt` not
      marked ignored, each with a length (earshot's `H:MM:SS` or `M:SS` form),
      a size in MB (the channel audio's bytes from `ls -l`, divided by
      1,000,000), Call or In person; when that file marks some ignored, "N ignored recordings
      hidden." (or "1 ignored recording hidden.").
      Covers: B1.
- [ ] **21.** Leave earshot open 5 minutes without clicking Transcribe. → no
      pending meeting gains `.earmark.json` or a transcript; earmark's log
      shows no request in those minutes. Then:
      ```
      cd ~/Notes/meetings && find . -type f ! -name .DS_Store -print0 | sort -z | xargs -0 shasum -a 256 > ~/earshot-archive-open.txt; diff ~/earshot-archive-before.txt ~/earshot-archive-open.txt && echo unchanged
      ```
      → `unchanged`.
      Covers: T8, brief (archive opens unchanged).

### D. Recording (about 75 minutes)

Starts with: earshot freshly opened (title empty, mode Call, Save to
Business); no microphone, system audio or notification permission asked yet;
earmark up; speakers, not headphones.

- [ ] **22.** Click the menu-bar item. → a small window: Title, Call / In
      person with Call selected, Save to Business, "Microphone: Automatic (the
      call's microphone)", Record, Open earshot, Settings… and Quit earshot.
      Covers: M1.
- [ ] **23.** Title "Weekly sync", Call, Business, Record. → "Starting. macOS
      may ask for permission; answer within a minute."; allow the microphone
      prompt (it comes first), then the system audio recording prompt (it
      comes after "Starting…" shows). The menu window may close when a prompt
      appears; click the menu-bar item again to see it. If macOS asks to quit
      and reopen earshot, do so, type the title again (it is empty after a
      relaunch) and press Record. → the menu-bar item shows a filled record
      symbol and a counting time; the menu shows "No call microphone found;
      recording <your input>." under the time (no call is running). Click elsewhere, switch to another app, wait
      a minute. → still counting. Play a Safari video with speech for 20 s
      through speakers, then talk for 30 s. Open the menu, Stop. → "Saving",
      then the idle form with an empty title and Save to Business; a
      notification permission prompt: Allow. (Neither `tccutil` nor removing
      the container resets notification permission: if it was answered in an
      earlier run, no prompt appears; record "already answered" in the
      report.) `~/Notes/meetings/business/<date>_weekly-sync/` has
      `near_me.flac`, `far_remote.flac`, `meeting.json`; there `afinfo
      near_me.flac far_remote.flac` → both flac, 1 ch, 16000 Hz, lengths
      within a second; `afplay near_me.flac` has your voice; `afplay
      far_remote.flac` has the video and not your voice; `cat meeting.json` →
      mode "call", profile "mac", far_device "System audio", near_device your
      microphone, stop_reason "manual". Within a few minutes, without a click:
      a "Transcript ready" notification, "A recording has been transcribed.
      Open earshot to read it.", naming no meeting; the menu's Transcriptions
      section went Uploading, Waiting or Transcribing, Done; the folder gains
      `transcript.json` and `transcript.md`, your lines labelled Alex and the
      video's REMOTE; earmark's log shows one POST /v1/calls, then a DELETE of
      that job.
      Covers: M2, M3, T1.
- [ ] **24.** In person, title "Room test", Save to Personal, talk 30 s, Stop.
      → `personal/<date>_room-test/` has `far_remote.flac` and `meeting.json`
      (mode "in-person") and no `near_me.flac`; then Done, every speaker in
      `transcript.md` is ROOM, earmark's log shows POST /v1/transcriptions.
      The mode stays In person for the next recording, and Save to stays on
      Personal.
      Covers: M4, T2.
- [ ] **25.** A real call. Choose Call (it was In person) and Save to Business (it was
      Personal), title "Real call",
      Record, and hold a 5-minute call in your usual calling app with the
      other person, through speakers, both talking. Stop. → Done;
      `transcript.json` has a `channels` block and a `channel` on each
      segment, your lines Alex, theirs REMOTE; earmark's log one POST
      /v1/calls.
      Covers: step 08, brief (a real call with both channels).
- [ ] **26.** Mute the microphone for the whole recording (a mute switch, or
      System Settings > Sound > Input with the input volume all the way down)
      and stay quiet. Call, title "Muted test", play a video 45 s; after
      about 30 s the menu window shows "<your input> has sent no sound for 30
      seconds, so your side of the call is not being heard. ..." and the time
      keeps counting. Stop. →
      Done, with "Your microphone was silent." under its row in the menu and
      in its detail. Restore the input volume. Call, title "Quiet call test",
      talk 30 s with nothing playing, Stop. → "The call channel was silent." (no
      silence warning while it records)
      Covers: T5, step 08.
- [ ] **27.** Call, title "Quit test", Record, play audio 30 s, menu > Quit
      earshot. → it quits within a few seconds; the new folder has both FLACs
      and stop_reason "interrupted". Open earshot. → the library; "Quit test"
      reaches Done.
      Covers: M5.
- [ ] **28.** Stop earmark on the Spark (the Mac's network stays up). Call,
      title "Crash test", Record, play audio 30 s, force quit earshot
      (Option-Command-Esc). → nothing new in `~/Notes/meetings/business`. Open
      earshot. → within a few seconds the folder appears with both FLACs
      (`afinfo`: about 30 s), stop_reason "interrupted"; the menu says "A
      recording that was cut short when earshot closed has been saved."; its
      row reads "Waiting for earmark. earshot tries again every few minutes.".
      Covers: M6.
- [ ] **29.** Title "Offline test", record 30 s, Stop. → its row reads
      "Waiting for earmark. earshot tries again every few minutes."
      Covers: T4.
- [ ] **30.** iPhone (earmark still stopped): record 30 s titled "Phone
      offline", Stop (it waits for earmark). Share > Send to earshot on a Mac,
      Include audio on, AirDrop to this Mac. → earshot comes forward with
      "Import “Phone offline”", its date, "No transcript yet", "With audio",
      Save to Business (the context the iPhone recorded it under; record
      these with Business chosen on the iPhone). (If the file only lands in Downloads, double-click it
      and report.) Import. → the library shows it selected; Pending lists it
      as In person.
      Covers: I2.
- [ ] **31.** Start earmark. Do not click earshot or its menu. → "Crash test"
      and "Offline test" reach Done within about 5 minutes plus transcription
      time (the retry timer runs every 300 s from launch, so the wait is up to
      one interval); earmark's log shows their POSTs and none for "Phone
      offline", which stays in Pending with no transcript. Click Transcribe on
      "Phone offline". → Done; its speaker is ROOM.
      Covers: T4, I2.
- [ ] **32.** Cmd-, → a Recording section with a Microphone picker set to
      "Automatic (the call's microphone)", then "System default (<your
      input>)" and your inputs. Plug in the USB
      microphone. → it appears while Settings is open. Choose it, quit and
      reopen earshot. → still chosen; the menu says "Microphone: <its name>".
      Unplug it, title "Unplugged test", Record. → "The microphone "<its
      name>" is not connected. Connect it, or choose another one in earshot's
      Settings. Nothing was recorded." and no new folder; the title field
      still says "Unplugged test".
      Covers: M8.
- [ ] **33.** Plug the USB microphone in. Call, title "Mic unplug test"
      (replace the old title), Record, talk 20 s, unplug it. → within about 5
      s the menu-bar item is idle and the menu says "The recording stopped
      because the microphone stopped sending audio. It may have been
      disconnected. What was recorded is saved."; the folder holds about 20 s
      with stop_reason "recorder-exited". Choose AirPods as the microphone in
      Settings, title "AirPods test", record, talk 20 s, put the AirPods in
      their case. → the same. Set the Microphone back to Automatic.
      Covers: M11.
- [ ] **34.** Title "Sleep test", Record, Apple menu > Sleep; wake after 30 s.
      → the menu says "The recording stopped because the Mac went to sleep.
      What was recorded is saved."; `meeting.json` has stop_reason
      "interrupted"; it reaches Done.
      Covers: M13.
- [ ] **35.** System Settings > Notifications > earshot: Allow notifications
      off. Title "Silent test", record 30 s, Stop. → no notification; the row
      reaches Done. Turn notifications back on.
      Covers: T7.

### E. Long jobs and the library (about 60 minutes)

Starts with: library on the archive; mode as last used; microphone
Automatic; notifications allowed; every row Done; earmark up.

- [ ] **36.** Pending: Transcribe item 2's largest WAV meeting. → Uploading
      while it converts and uploads; scrolling and opening other meetings stay
      responsive; earmark's log shows a POST answered 202 (not 413). When it
      shows Waiting or Transcribing, quit earshot and open it. → it continues
      to Done with no second POST for it; its folder has `transcript.json` and
      `transcript.md`.
      Covers: B9, B4.
- [ ] **37.** Call, title "Long call", play a podcast 10 minutes, Stop. When
      its row shows Waiting or Transcribing: its library row and its detail
      show that status; Rename… to "Long call renamed" (→ the new title
      shows); Delete… (→ refused: "This meeting is being transcribed. Try
      again when it is finished."); Pending (→ its row shows the status and no
      Ignore button). Quit earshot and open it. → it continues to Done;
      earmark's log has one POST /v1/calls for it; `meeting.json` title "Long
      call renamed". If it reaches Done before you finish, repeat with a
      20-minute recording titled "Long call 2".
      Covers: T3, L6, L7, B7, T9.
- [ ] **38.** Open "Weekly sync", Summarize. → the row shows "Sending for a
      summary", then "Summary waiting" or "Summarizing", then "Summarized";
      the notes appear without a relaunch. Summarize "Real call"; while it
      says Summary waiting or Summarizing, quit earshot and open it. → its
      notes arrive; earmark's log has one POST /v1/summaries for it, or a
      second that returned the same job.
      Covers: L4.
- [ ] **39.** In Terminal `cd ~/Notes/meetings` and `shasum
      personal/<date>_room-test/transcript.md`. Rename "Room test" to "Room
      test renamed". → the list and `meeting.json` show the new title; the
      folder is still `<date>_room-test`; the `shasum` is unchanged.
      Covers: L5.
- [ ] **40.** On "Weekly sync": Reveal in Finder → Finder with its folder
      selected. Copy Recording Pointer, paste into TextEdit (Format > Make
      Plain Text). → `**Recording**:
      /Users/<you>/Notes/meetings/business/<date>_weekly-sync/` and no extra
      line.
      Covers: L10, L11.
- [ ] **41.** With the library open, pick a small meeting with notes from item
      2, in any context, and use its path as `<context>/<meeting>` below. In
      Terminal:
      ```
      cp -R ~/Notes/meetings/<context>/<meeting> /tmp/earshot-watch
      python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["title"]="Watch test"; json.dump(d, open(p, "w"), indent=2)' /tmp/earshot-watch/meeting.json
      mv /tmp/earshot-watch ~/Notes/meetings/<context>/<date>_watch-test
      ```
      → "Watch test" appears within a few seconds without a click. Open it,
      Notes, then `printf '\nSee https://example.com/notes and <b>bold</b>.\n'
      >> ~/Notes/meetings/<context>/<date>_watch-test/notes.md` → the notes
      update in place; the line shows as typed, with no link styling, and
      clicking the address does nothing. Move the folder to the Trash in
      Finder. → it leaves the list within a few seconds. If nothing updates
      until you click away and back, report it. (Use the original meeting's
      `<date>` (the part of its folder name before the title) so the folder
      name parses; if `/tmp` is on another volume, `mv` copies, which is
      fine.)
      Covers: L12, L14.

### F. Moving the meetings folder (about 30 minutes; a scratch folder)

Starts with: library on the archive; every row Done; earmark up.

- [ ] **42.** Settings > Meetings folder > Choose…, Shift-Command-H, New
      Folder `earshot-scratch`, Choose. Quit earshot and open it. → the
      library, empty ("No meetings here."); Settings shows
      `~/earshot-scratch`. Title "Scratch test", record 20 s, Stop; wait for
      Done. → it is listed and in `~/earshot-scratch/business/`.
      Covers: L13 (setup).
- [ ] **43.** In Finder rename `earshot-scratch` to `earshot-scratch-2` while
      earshot runs. → the library still lists "Scratch test"; reopened
      Settings shows `~/earshot-scratch-2`.
      Covers: L13.
- [ ] **44.** `mkdir ~/earshot-moved`. Title "Move test", Record; during it
      move `~/earshot-scratch-2` into `~/earshot-moved` in Finder; Stop. →
      "Move test" is in `~/earshot-moved/earshot-scratch-2/business/`;
      Settings shows `~/earshot-moved/earshot-scratch-2`. Wait for Done. (Not
      the Desktop: with iCloud Desktop sync on, it would leave the Mac.)
      Covers: M9.
- [ ] **45.** Title "Trash test", Record; during it move
      `~/earshot-moved/earshot-scratch-2` to the Trash; Stop. → the menu says
      "earshot cannot find the meetings folder. Your recording is kept in
      earshot until you choose the folder again." with "Choose Meetings
      Folder…"; the library window shows "earshot can no longer open the
      meetings folder. It may have been moved or deleted. Choose it again."
      with Choose…. Choose…, New Folder `earshot-scratch-3` in your home,
      Choose. → "Trash test" is in `~/earshot-scratch-3/business/` and the
      menu notice is gone. Wait for Done.
      Covers: M10.
- [ ] **46.** Quit earshot. Move `~/earshot-scratch-3` to the Trash. Open
      earshot. → "earshot can no longer open the meetings folder. It may have
      been moved or deleted. Choose it again." with Choose…. Choose
      `~/Notes/meetings`. → the library of the archive.
      Covers: D8.

### G. Pending (about 30 minutes)

Starts with: library on the archive; earshot running since item 46; earmark
up.

- [ ] **47.** `shasum near_me.wav far_remote.wav; ls -l` in item 2's pending
      call. Transcribe it. → Uploading, Waiting, Transcribing, then it leaves
      Pending and the library shows its transcript with Alex and REMOTE; the
      same `shasum` and `ls -l` for both WAVs; the folder has
      `transcript.json` and `transcript.md` and no `.earmark.json`; `ls -A
      ~/Library/Containers/<prefix>.earshot.mac/Data/Library/Application\
      Support/Transcription/Uploads` prints nothing (allow Terminal if macOS
      asks).
      Covers: B2.
- [ ] **48.** Transcribe item 2's in-person pending meeting. → its speakers
      are ROOM.
      Covers: B3.
- [ ] **49.** Ignore item 2's meeting to ignore. → it leaves the list; `ls -a`
      in it shows `.earshot-ignore`.
      Turn on Show Ignored, Stop Ignoring. → it is back and `.earshot-ignore`
      is gone.
      Covers: B5.
- [ ] **50.** Retired in step 25: it checked the command-line tool, which is
      gone.
      Covers: B8, L9, B6 (retired). Not covered elsewhere.
- [ ] **51.** A broken copy (item 2's in-person meeting):
      ```
      cp -R ~/Notes/meetings/personal/<meeting> /tmp/earshot-broken
      python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["title"]="Broken copy"; json.dump(d, open(p, "w"), indent=2)' /tmp/earshot-broken/meeting.json
      head -c 4096 /dev/urandom > /tmp/earshot-broken/far_remote.wav
      mv /tmp/earshot-broken ~/Notes/meetings/personal/<date>_broken-copy
      ```
      → "Broken copy" appears in Pending. Transcribe. → its row and detail
      read "Failed: The recording's audio could not be read." and the detail
      has Retry; Retry fails the same way.
      Covers: T9.

### H. Import (about 30 minutes)

Starts with: library on the archive; earmark up; the iPhone on the same
network.

- [ ] **52.** iPhone: record 30 s titled "Phone import", wait for Done, Share
      > Send to earshot on a Mac, Include audio on, AirDrop to this Mac. →
      earshot comes forward with "Import “Phone import”", the date, "With
      transcript", "With audio", Save to Business (the context the iPhone recorded it under;
      record these with Business chosen on the iPhone) (if only Downloads gets it,
      double-click it and report). Import. → All meetings with it selected and
      its transcript; Finder shows its folder under business with
      `meeting.json`, `transcript.json`, `transcript.md` and
      `far_remote.flac`; the `.earshotmeeting` stays in Downloads.
      Covers: I1.
- [ ] **53.** Double-click that file in Downloads, Import. → "A meeting named
      <its folder> is already in the library." Import as Copy → a `<folder>-2`
      folder. Repeat, Cancel. → nothing new in Finder.
      Covers: I3.
- [ ] **54.** Close the library window (earshot stays in the menu bar),
      double-click the file. → the library window opens with the Import sheet;
      Cancel. Quit earshot, double-click it again. → earshot launches and
      shows the sheet; Cancel.
      Covers: I4.
- [ ] **55.** Drag the file onto the library window, then onto earshot's Dock
      icon. → the Import sheet each time; Cancel. Drag any `.txt` file onto
      the window. → nothing happens.
      Covers: I5.
- [ ] **56.** A damaged file:
      ```
      cd ~/Downloads && cp "<file>.earshotmeeting" earshot-damaged.earshotmeeting
      printf X | dd of=earshot-damaged.earshotmeeting bs=1 seek=$(( $(stat -f%z earshot-damaged.earshotmeeting) / 2 )) conv=notrunc
      open earshot-damaged.earshotmeeting
      ```
      → "earshot could not import this file: <reason>. Nothing was added to
      the library."; OK. `ls -a ~/Notes/meetings ~/Notes/meetings/business
      ~/Notes/meetings/personal` → no new folder and no `.import-*`. Then
      `printf hello > ~/Downloads/x.earshotmeeting; open
      ~/Downloads/x.earshotmeeting` → the same kind of message, nothing added.
      Covers: I6.
- [ ] **57.** Finder > Get Info on the `.earshotmeeting`. → Kind "SoundMargin
      meeting"; Open with shows SoundMargin as the default.
      Covers: I7.

### I. The long recording (about 2.5 hours)

Starts with: library on the archive; earmark up; the Mac on power, lid open;
nothing else will play sound.

- [ ] **58.** Call, title "Long test". Start a 2-hour podcast or video through
      the speakers, Record, close the library window. → the menu-bar item
      keeps counting with no window open. After about 10 minutes run `pmset -g
      assertions | grep -iE 'audio|PreventUserIdleSystemSleep'` and keep the
      output for the report. Leave the Mac untouched, screen on. After 2
      hours: menu → about 2:00:00; Stop. → "Saving" (it may take a minute),
      then idle. Leave the Mac idle with every earshot window closed. → a
      "Transcript ready" notification without touching the Mac; note the
      minutes from Stop. `afinfo` of both FLACs: about 7200 s each, within a
      second; stop_reason "manual"; earmark's log one POST /v1/calls for it.
      If the Mac slept and the recording stopped, report it with the `pmset`
      output.
      Covers: M7, T10, brief (2-hour recording).

### J. A revoked token (about 15 minutes)

Starts with: every row Done (revoking deletes the token's jobs on earmark);
`alex-mac` stored; earmark up.

- [ ] **59.** On the Spark `earmark token revoke alex-mac`. Title "Revoke
      test", record 30 s, Stop; open earshot from the menu. → the token screen
      with "earmark no longer accepts the stored token. Enter a new one from
      the operator."; the row reads "Waiting for earmark. It did not accept
      the token." With the token screen showing, double-click the "Phone
      import" file in Downloads. → no sheet. Enter the revoked token, Check. →
      "earmark did not accept this token. Check it, or ask the operator for a
      new one." On the Spark `earmark token add alex-mac-2`; enter it, Check,
      Save. → the library with the Import sheet (Cancel); "Revoke test"
      reaches Done.
      Covers: T6, I8, step 09.

### K. Evidence and clean-up (about 30 minutes)

Starts with: `alex-mac-2` stored; nettop still logging.

- [ ] **60.** Stop `nettop` with Ctrl-C. Run:
      ```
      python3 -I -c 'import re,sys
      cur, seen, procs = None, set(), set()
      for line in open(sys.argv[1], errors="replace"):
          f = line.rstrip("\n").split(",")
          if len(f) < 2 or not f[1]: continue
          if re.match(r"(tcp|udp)[46] ", f[1]):
              if cur and cur.startswith("SoundMargin."):
                  peer = f[1].split("<->")[-1]
                  if "*" not in peer: seen.add(peer)
          else:
              cur = f[1]; procs.add(cur)
      print("launches:", len([p for p in procs if p.startswith("SoundMargin.")]))
      print("\n".join(sorted(seen)) or "no connections recorded")' ~/earshot-nettop.csv
      dscacheutil -q host -a name <earmark-host>
      ```
      → "launches:" at least 10 (one per opening of earshot since item 15);
      every other line is earmark's address (from `dscacheutil`) with its
      port. Any other address fails the item; "no connections recorded" or a
      launch count of 1 means nettop did not follow relaunches: report it. If
      you have Little Snitch, its Network Monitor for earshot may be added to
      the report.
      Covers: L15, B9, brief (no host but earmark).
- [ ] **61.** Delete "Weekly sync" in the library: Delete… → "Delete “Weekly
      sync”?" with "The meeting folder, with its audio, transcript and notes,
      is removed. This cannot be undone."; Delete → gone from the list and
      from Finder. Delete the sitting's other meetings, in the app or by
      moving their folders to the Trash: Room test renamed, Real call, Muted
      test, Quiet call test, Quit test, Crash test, Offline test, Phone
      offline, Mic unplug test, AirPods test, Sleep test, Silent test, Long
      call renamed (and Long call 2), Phone import and its `-2` copy, Long
      test, Revoke test, Broken copy. Then run item 21's command with
      `~/earshot-archive-after.txt` and `diff ~/earshot-archive-before.txt
      ~/earshot-archive-after.txt`. → only added lines (`>`), each a
      `transcript.json` or `transcript.md` in a meeting transcribed in items
      36, 47 and 48 (if item 2's pending meetings held a stale
      `.earmark.json`, the diff also shows it removed, a `<` line: expected,
      since the app deletes it when it transcribes the meeting). Leave
      Settings as they are; `alex-mac-2` stays the Mac's token.
      Covers: L8, brief (archive).

### Report back

For each item pass or fail and what you saw, with a screenshot of any
unexpected message. Also: item 5's validation result and any ITMS code; item
15's icon and Debug menu result (A2); item 6's Provisioning Profile line; item
7's `codesign` output with the team ID and prefix replaced by `<team>` and
`<prefix>`; item 13's version, build and path; item 30's and 52's AirDrop
behaviour; item 57's name; item 58's `pmset` output and minutes; item 60's
output with the address replaced by `<earmark>`; any item not run because the
archive had no such meeting. Replace personal names in device names or labels
with "Alex".

### Passing G5

Every item passes. Items 30 and 52 pass if the sheet appears after a
double-click in Downloads. Item 37 passes on "Long call 2" if needed. If item 5
is refused, G5 cannot pass until the cause (an icon error, or the profile) is
fixed. Then G5 is done; the operator (or the main session) flips it in
`apps/PLAN.md`. Step 25 retired the command-line tool before G5, on the
operator's word of 2026-12-10; these checks are still owed.

Gate G5 is yours.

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

## Step 24: Family onboarding

Needs the iPhone and the Mac with the TestFlight builds, the Spark, and
`FAMILY-SETUP.md` open. Use `alex-phone` and `alex-mac` as the labels. The
fresh-install items (F1, F2, F5) need a device or container that has never
been set up, so delete the app (and on the Mac its container) first. Each
item says what you do and what you should see.

- [ ] **F1.** Fresh iPhone install, setup screen showing. Make a QR code of
      `earshot://setup?url=https%3A%2F%2F<earmark-host>` as in
      `FAMILY-SETUP.md` section 6. Scan it with the Camera app and tap the
      banner. → earshot opens on setup with the address filled, the notice
      "This address came from a setup link. Check that it is the address the
      operator gave you, then enter your token.", an empty token field, and
      no check run (no request in earmark's log).
- [ ] **F2.** Same, but with earshot not running (swiped away). → it launches
      and the address is filled once the setup screen shows.
- [ ] **F3.** On a set-up iPhone, scan the same code. → an alert "earshot is
      already set up. To use another earmark address, open Settings and
      change it there."; Settings still shows the old address.
- [ ] **F4.** Scan a code of a link that adds `&token=x`. → an alert "This
      setup link is not valid. Ask the operator for a new one, or type the
      address."; nothing is filled.
- [ ] **F5.** Mac, fresh container: paste the link into Safari's address bar
      and allow it to open earshot. → the library window opens on setup with
      the address filled. With earshot set up, repeat. → the alert of F3 in
      the library window. Then double-click a `.earshotmeeting` file. → the
      import sheet still opens.
- [ ] **F6.** Open Settings on the iPhone and on the Mac. → "The stored token
      belongs to alex-phone." (or `alex-mac`) under the token line. Turn
      Wi-Fi off and WireGuard off on the iPhone and open Settings again. →
      "Could not reach earmark to ask whose token this is."
- [ ] **F7.** Mac: tap Summarize on a meeting. While it shows Summarizing,
      run `earmark token rotate alex-mac` on the Spark (confirm the command
      with `earmark token --help` first). → the token screen appears. Enter
      the new token, Check, Save, without switching apps. → the summary
      finishes (Summarized) without another Summarize, and earmark's log
      shows no second `POST /v1/summaries`.
- [ ] **F8.** iPhone: start a recording. On the Spark, revoke the phone's
      token (`earmark token revoke alex-phone`). Bring a pass about by
      locking and unlocking the phone. → the token screen shows "A recording
      is running (...)" with Stop Recording. Tap it. → the recording stops.
      Issue a new token (`earmark token add alex-phone-2`) and enter it. →
      the recording appears in the list and uploads.
- [ ] **F9.** iPhone: a meeting waiting for its transcript. Run `earmark
      token rotate alex-phone` on the Spark, then enter the new token. → the
      row goes to Transcribing and Done without "Uploading", and earmark's
      log shows no second `POST /v1/transcriptions` for it.
- [ ] **F10.** A family device on its WireGuard peer (`FAMILY-SETUP.md`
      section 2). → `https://<earmark-host>/healthz` loads in Safari; another
      host on the network (for example the router's web page) does not.
- [ ] **F11.** App Store Connect: the family member's role lists them under
      Invite Testers, and they can install from TestFlight. On your Mac,
      Shortcuts' Generate QR Code makes a code that the iPhone Camera reads.

## Step 24a: Pre-sitting fixes

The device checks for this step are folded into the sittings above; run them
there, on a TestFlight build made after step 24a was merged.

- [ ] Mac items 5, 6, 7 and 10. → The upload is accepted with no ITMS-90889;
      Signing & Capabilities shows an Xcode Managed Profile and Keychain
      Sharing with one group; Cmd-U runs `storedItemUsesTheAppIDGroup` and the
      other Keychain tests (not skipped); Save from the Xcode build reaches the
      library with no -34018 error.
- [ ] iPhone items 19 and 21 to 24. → The title field is empty after each
      Stop, and a title typed during a recording ("Call test") is the row's
      title.

## Step 24b: `make check-apple` on Xcode 27 and with the wrong toolchain

Run on your Mac after step 24b is merged, before the G5 sitting.

- [ ] With Xcode 27 selected (`xcode-select -p` prints a path inside
      `Xcode.app`), run `make check-apple`. → It ends with `check-apple: OK`;
      the log shows "building EarshotMac (Release, ad-hoc signed, without the
      Keychain group)" and no "requires a provisioning profile"; afterwards
      `git status --porcelain` prints nothing.
- [ ] `sudo xcode-select -s /Library/Developer/CommandLineTools`, then
      `make check-apple`. → It stops at once, before any `swift --version`
      output, with a message naming the Command Line Tools and both fixes.
- [ ] With the Command Line Tools still selected, run
      `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple`.
      → It runs past the toolchain check (you can stop it with Ctrl-C).
- [ ] `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`. →
      `xcode-select -p` prints the Xcode path again.

If a later stage fails on Xcode 27 (privacy manifest, icons, Debug menu),
report it; those stages had never run on Xcode 27 before.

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

## Step 24d: iPhone record controls

Run on the iPhone with a TestFlight build made after step 24d was merged,
before or at the start of the G4 sitting.

- [ ] Text at the default size (Settings > Accessibility > Display & Text
      Size > Larger Text, slider in the middle, Larger Accessibility Sizes
      off). Open earshot. → The panel shows the title field, the Business /
      Personal selector, 0:00 and one
      red Record button; no Pause, no Stop, no level bar, no short line
      under 0:00. "Record" is on one line.
- [ ] Tap Record. → Pause and Stop side by side, each word on one line; the
      level bar moves when you talk; no Record button. Tap Pause. → Resume
      and Stop; elapsed stops. Tap Resume, then Stop. → for a moment a
      greyed Record button (Saving), then the red Record button; the level
      bar is gone.
- [ ] Larger Accessibility Sizes on, slider at the largest size. Open
      earshot and repeat the last two items (idle, recording, paused). →
      No word breaks across lines anywhere in the panel: the buttons stand
      one above the other with their words, or show only their icons. Each
      button still does what it did. Set the text size back.
- [ ] VoiceOver on (Settings > Accessibility > VoiceOver). Swipe through
      the panel idle, recording and paused. → It reads "Record, button",
      "Pause, button", "Resume, button" and "Stop, button" for the buttons
      shown, and nothing for buttons not shown. Turn VoiceOver off.
- [ ] iPhone items 10, 18, 21 and 28 of the G4 sitting. → They pass as
      written (title field, microphone-denied text and Open Settings,
      Pause and Resume, the meter while recording).

## Step 24e: Meeting rows and playback

Run with TestFlight builds made after step 24e was merged, before or at the
start of the G4 and G5 sittings. Use a meeting you can delete.

iPhone
- [ ] **E1.** Title "Row test", record 30 s, Stop, and watch the row without
      leaving the list. → When it shows Done, one tap opens the transcript
      (no relaunch, rename or new recording needed).
- [ ] **E2.** Long-press "Row test". → Open Transcript, Play Recording,
      Rename, Share, Delete Recording, Delete Meeting, in that order. Open
      Transcript opens it. Long-press a row while it says Uploading. → no
      Delete Recording. Start a recording and long-press its row. → no menu;
      long-press another row. → Play Recording is greyed. Stop.
- [ ] **E3.** Swipe a row. → Delete, Rename and Share, as before.
- [ ] **E4.** Long-press "Row test" > Play Recording. → a sheet with the
      title and the player, already playing what you said; Pause, Play,
      back and forward 15 s and dragging the bar each work; the times read
      M:SS. Done. → playback stops.
- [ ] **E5.** Open "Row test". → the player above Transcript / Summary with
      "Tap a time to play from there." Tap a line's [00:00:10]-style time.
      → playback starts there. Long-press the text. → a range selects and
      Copy works. Go back to the list. → playback stops.
- [ ] **E6.** Open "Row test", play, then press the side button to lock, and
      also try going to the Home screen. → playback stops; nothing shows on
      the lock screen.
- [ ] **E7.** Open "Row test", play, go back, tap Record. → no sound from the
      app while recording, the recording works (Stop, it uploads). While it
      records, open another meeting. → Play is greyed.
- [ ] **E8.** Long-press "Row test" > Delete Recording. → "Delete this
      recording?" with "The audio is removed from this iPhone. The
      transcript, the summary and the meeting's details are kept." Cancel
      keeps it. Delete Recording. → the row shows "Audio removed"; opening
      it shows the transcript and "Audio removed" in place of the player;
      its menu has no Play Recording or Delete Recording.
- [ ] **E9.** Long-press "Row test" > Delete Meeting. → the existing
      confirmation; Delete removes the row.

Mac
- [ ] **M1.** Select a call meeting with both channels. → the player under
      the title; play. → you hear both sides of the call together, in sync
      (your voice and the remote side, no echo-like offset).
- [ ] **M2.** Drag the bar, back and forward 15 s, pause and play. → each
      works; elapsed and total update.
- [ ] **M3.** Click a transcript line's time. → playback jumps there and
      plays. Drag-select some text starting on a time and Copy. → the
      selection and copy work.
- [ ] **M4.** While playing, select another meeting. → playback stops. Play,
      then press Record in the menu-bar window. → playback stops, the
      recording works; while it records, the player's Play is disabled.
- [ ] **M5.** Right-click a transcribed meeting. → Delete Recording… above
      Delete…. Choose it. → "Delete the recording of “<title>”?" with "The
      audio files are removed from the meeting folder. The transcript, the
      notes and meeting.json are kept. This cannot be undone."; Delete
      Recording. → Finder shows the folder without its .flac/.wav files and
      with transcript.json, transcript.md, notes.md and meeting.json; the
      detail shows "Audio removed". Right-click it again. → no Delete
      Recording….
- [ ] **M6.** Right-click a meeting while it is Uploading or Transcribing,
      and one with no transcript. → no Delete Recording…. Pending's Delete
      Recording… is unchanged (whole folder).

## Step 24f: Context selector

Run with TestFlight builds made after step 24f was merged, before or at the
start of the G4 and G5 sittings.

iPhone
- [ ] **F1.** Settings > Default context Business, Save, Done. → The panel
      shows the title field, then Business / Personal with Business selected,
      then 0:00 and Record.
- [ ] **F2.** Choose Personal, title "Context test", record 10 s, Stop. → The
      title field is empty, Personal is still selected, and the row reads
      "Personal" next to its date and length. Record 10 s untitled, Stop. →
      that row also reads "Personal".
- [ ] **F3.** Record, then try to tap Business while recording and while
      paused. → The selector is greyed and stays on Personal. Stop.
- [ ] **F4.** Settings > Default context Personal, Save, Done (the selector
      was chosen, so it stays). Swipe earshot away and reopen. → Personal is
      selected (from Settings). Set Default context back to Business, Done. →
      the selector moves to Business (nothing was chosen since launch).
- [ ] **F5.** A meeting recorded before this build. → Its row shows no
      context; it opens, plays and shares as before.

Mac
- [ ] **F6.** Settings > Default context Business. Open the menu. → Call / In
      person, then Save to Business; the Save to menu offers Business, Personal
      and Meetings folder.
- [ ] **F7.** iPhone: share "Context test" (Personal), Send to earshot on a Mac,
      AirDrop. → The Import sheet presets Save to Personal. Import. → It lands
      in `personal/`, and its `meeting.json` ends with `"context": "personal"`.
      Share an iPhone meeting recorded before this build. → The preset is
      Business (the default).
- [ ] **F8.** Choose Save to Personal, In person, title "Mac context", record
      10 s. While recording, the menu reads "In person, Personal" and shows no
      Save to. Stop. → `personal/<date>_mac-context/`; the idle form shows an
      empty title, In person and Save to Personal. Record again without
      choosing. → also `personal/`.
- [ ] **F9.** Choose Save to Meetings folder, title "Root test", record 10 s,
      Stop. → `~/Notes/meetings/<date>_root-test/` (directly in the meetings
      folder; the library lists it under Other); the idle form still shows
      Save to Meetings folder. Choose Save to Business.
- [ ] **F10.** Settings > Default context Meetings folder itself, then quit and
      reopen earshot. Open the menu. → Save to Meetings folder. Set Default
      context back to Business, then open the menu again. → Save to Business
      (nothing was chosen since launch).
- [ ] **F11.** Retired in step 25: it checked the command-line tool, which is
      gone.

## Step 24g: Fake mktemp on macOS 27

Run on your Mac (macOS 27) after step 24g is merged.

- [ ] In the repo, run `make check`. → It exits 0; the unittest summary ends
      with `OK`, with no `test_fake_ignores_tmpdir_without_a_template` failure.

## Step 24h: Token AutoFill

Run with TestFlight builds made after step 24h was merged. Have the earmark
token saved as an entry in Bitwarden (or your AutoFill provider), with
Bitwarden enabled under AutoFill & Passwords on each device.

iPhone
- [ ] **H1.** Settings > change server (or a fresh install) to reach the token
      field, tap it. → The keyboard's bar offers Passwords / a key. Tap it,
      choose Bitwarden, search for the earmark entry and pick it. → The field
      fills (dots).
- [ ] **H2.** Check, then Save. → "earmark accepted the address and the
      token.", and the app goes on as before. If iOS offers to save the
      password, note the wording and choose Not Now.
- [ ] **H3.** Swipe earshot away and reopen. → It opens ready (the token is in
      the Keychain); no new entry appeared in the Passwords app.

Mac
- [ ] **H4.** Reach the token field (Settings > change server, or first run)
      and click it. → A passwords pop-up or key icon is offered. Choose the
      earmark entry from Bitwarden (or note which providers are offered; if
      Bitwarden is not, paste the token as before).
- [ ] **H5.** Check, then Save. → Accepted, and the app goes on as before. If
      macOS offers to save the password, note it and decline.
- [ ] **H6.** Quit and reopen earshot. → It opens ready; no new entry appeared
      in the Passwords app.

## Step 24i: Mac library layout

Run with a TestFlight Mac build made after step 24i was merged. Have at least
ten meetings, including a two-channel call with a skipped-channel notice if
you have one.

- [ ] **L1.** Drag the library window to its smallest size. → The sidebar shows
      All meetings, Business, Personal (Other if you have any) and Pending, all
      below the window buttons; the list's first row is below the toolbar.
- [ ] **L2.** At that size, select a meeting. → Its title, date line and the
      player (bar, times, back 15, play, forward 15) are all visible below the
      toolbar, then Transcript / Notes and the text. A long title ends with "…";
      hover it to read it all.
- [ ] **L3.** Make the window large (full screen too), then small again. → At
      every size the same holds; nothing is under the toolbar.
- [ ] **L4.** Scroll the list partway down and click five meetings in turn,
      including the call with a notice and one with no audio. → The list does
      not move or re-sort, the clicked row stays highlighted where it was, and
      the title at the top of the right pane is the clicked row's title.
- [ ] **L5.** Switch to another app, then click a meeting in earshot's list. →
      Same as L4: nothing moves.
- [ ] **L6.** The toolbar of an open meeting. → Summarize (or Summarize again)
      and a "…" button, nothing hidden behind ">>" at the smallest width.
- [ ] **L7.** Click "…". → Rename…, Copy Recording Pointer, Reveal in Finder,
      a divider, Delete…. (Since step 24k there is also Move to after Rename…;
      see the Step 24k section.) Rename… renames; Copy Recording Pointer then
      paste in TextEdit gives the `**Recording**: …/` line; Reveal in Finder
      selects the folder; Delete… asks before deleting (Cancel). Right-click a
      row. → the same items as before this build, plus Move to after Rename…
      (see the Step 24k section).

## Step 24k: Move a meeting to another context

Run with a TestFlight Mac build made after step 24k was merged. Have at least
four meetings under Other (the meetings folder itself).

- [ ] **M1.** Select a meeting under Other. Click "…", then Move to. → Business,
      Personal and Other are listed; Other is greyed. Choose Business. → The row
      leaves Other, the detail stays on the meeting with "Business" in its date
      line, Business's count is one higher and Other's one lower (Other is gone
      at 0). In Finder the folder is in `business/`, and `meeting.json` has
      `"context": "business"` after `files`.
- [ ] **M2.** Command-click three meetings, then right-click one of them and
      choose Move to, Personal. → All three move; before the move the detail said
      "3 meetings selected." and the three stay selected afterwards. Right-click
      a row that is not selected. → The menu is that row's own (Summarize,
      Rename…, Move to, Copy Recording Pointer, Reveal in Finder, Delete…).
- [ ] **M3.** Move those three back to Other. → They return to the meetings
      folder itself, and `meeting.json` has no `context` field.
- [ ] **M4.** Start a transcription (Pending, Transcribe). While it shows
      Uploading or Transcribing, choose Move to, Business. → "This meeting is
      being transcribed. Try again when it is finished."; nothing moved. Do the
      same while a Summarize runs. → "This meeting is being summarized. …".
- [ ] **M5.** In Finder, make an empty folder `business/<the meeting's folder
      name>`, then move the meeting to Business. → "A folder with the same name
      is already there. Neither folder was changed."; both folders are as they
      were. Remove the empty folder.
- [ ] **M6.** Open a moved meeting. → It plays (both channels of a call), the
      transcript and notes show, and a click on a timestamp seeks.
- [ ] **M7.** Play a meeting, then move it. → Playback stops; the detail shows
      the meeting again, ready to play from 0.
- [ ] **M8.** Select three meetings and move them to Personal while one of them
      is being transcribed. → "Moved 2 of 3 meetings to Personal." and a line
      for the one that stayed, with its title and the reason.
- [ ] **M9.** Start importing a `.earshotmeeting` bundle (double-click one, then
      Import) and, while it is still writing, choose Move to on another meeting.
      → "earshot is importing a meeting. Try again when the import is finished."; nothing moved.
      After the import finishes, the same move works.

## Step 24l: iPhone title keyboard

Run on the iPhone with a TestFlight build made after step 24l was merged,
at the G4a sitting. Delete the meetings these make afterwards.

- [ ] **S1.** Tap the title field, type "Keyboard test". → The keyboard's
      Return key reads "Done". Tap Done. → The keyboard goes down; the field
      still says "Keyboard test".
- [ ] **S2.** Tap the title field so the keyboard is up, then tap Record. →
      The keyboard goes down at once and the recording starts; the
      recordings list is visible below the panel.
- [ ] **S3.** While it records, tap the title field and change the title to
      "Keyboard test two", then tap Pause. → The keyboard goes down. Tap the
      field again, then Resume. → It goes down again.
- [ ] **S4.** Tap the title field (keyboard up), then tap Stop. → The keyboard
      goes down, the title field is empty, and the row is titled "Keyboard
      test two".
- [ ] **S5.** Tap the title field, then drag the recordings list down (or
      up). → The keyboard goes down as soon as the list moves; the field
      keeps its text.
- [ ] **S6.** iPhone item 23's first part (type "Call test" while
      recording, then a call). → It passes as written; the row is "Call test".

## Step 24m: iPhone upload waiting status

M1 to M3 on the iPhone with a TestFlight build made after step 24m was
merged, at the G4a sitting; M4 with an Xcode Debug build. Delete the
meetings these make afterwards.

- [ ] **M1.** With earmark running, record 30 s and Stop. → Uploading with a
      percentage, then Waiting, Transcribing and Done, as before; the row
      never says "waiting for earmark's answer".
- [ ] **M2.** Item 25 as rewritten above. → it passes.
- [ ] **M3.** With earmark's API stopped as in item 25, record 30 s, Stop,
      and wait until the row says "Uploading, waiting for earmark's answer.
      Nothing is lost; earshot keeps trying." Lock the phone for 1 minute,
      unlock it and open earshot. → the row still says that, not "Uploading"
      or "Uploading 100%". Start earmark again; after a few minutes it
      reaches Done with one POST /v1/transcriptions.
- [ ] **M4.** Relaunch. Xcode Debug build, on Wi-Fi, earmark's API stopped
      as in item 25. In Xcode press Stop (Cmd-.) and open earshot from the
      Home screen (under the debugger iOS never ends the app). In Settings >
      Testing turn on "Quit 2 seconds after the next upload starts". Record
      30 s and Stop. → earshot closes about 2 s after the row shows
      Uploading. Wait 3 minutes without opening it, then open earshot from
      the Home screen. → the row says "Uploading, waiting for earmark's
      answer. Nothing is lost; earshot keeps trying." at once. (If it says
      only "Uploading", the upload had not reached 100% before earshot
      quit; report it and repeat once.) Start earmark again; after a few
      minutes it reaches Done, and earmark's log has one
      POST /v1/transcriptions for it.
- [ ] **M5.** After M3 or M4, while an upload is still waiting, download the
      app container (Xcode > Devices and Simulators > earshot > Download
      Container) and look at `Meetings/.earshot-upload-sent.json`. → it holds
      only upload ids and times, and like `.earmark-deletions.json` it is
      excluded from backup and has the meetings folder's file protection.

## Step 24n: Mac call microphone

Run with a TestFlight Mac build made after step 24n was merged. You need the
webcam with a microphone (or a USB microphone), a call app (FaceTime to the
iPhone, or a browser call), and Console open with a filter on subsystem
`earshot` (Action > Include Info Messages). Delete the meetings these make
afterwards.

- [ ] **N1.** If you never chose a microphone (or chose System default before
      this build without saving a device), open Settings. → The picker's first
      row is "Automatic (the call's microphone)" and it is selected. The next
      row is "System default (<your input>)", then your inputs. The menu says
      "Microphone: Automatic (the call's microphone)" with Call selected, and
      "Microphone: System default (<your input>)" with In person selected.
- [ ] **N2.** Microphone Automatic. Start a call and set the call app's
      microphone to the webcam. While it is connected, Call, title "Webcam
      call", Record. Talk 20 s with the remote side talking too, then Stop. →
      No microphone line under the time while recording. In `meeting.json`,
      `near_device` is the webcam's name. `near_me.flac` has your voice.
      Console shows "call microphone found".
      If instead the line "No call microphone found; recording <your input>."
      appears, the sandbox does not show other apps' input: report it with the
      Console line ("call microphone none-found").
- [ ] **N3.** Hang up and close the call app. Record (Call, title "Before
      call"). → "No call microphone found; recording <your input>." under the
      time. Now start the call on the webcam. → Within about 3 s the line
      becomes "The recording moved to <webcam>, ..." (step 24w);
      `near_device` is the webcam. If no line appeared at Record, report it:
      something on the Mac holds the default input all the time.
- [ ] **N4.** A call on the webcam, and QuickTime Player > File > New Audio
      Recording with its microphone set to the Mac's built-in microphone,
      recording. Record (Call, title "Two inputs") for 20 s, then Stop. →
      "More than one microphone is in use; recording <webcam name>." under
      the time, and `near_device` is the webcam. Stop QuickTime's recording
      without saving.
- [ ] **N5.** With the call still on the webcam, In person, title "Room
      automatic", Record 20 s, Stop. → No microphone line. `far_device` is
      your system default input, and the near fields are null.
- [ ] **N6.** In Settings choose the USB microphone or webcam by name. With a
      call on the other microphone (or none), Call, Record 20 s, Stop. → No
      microphone line, and `near_device` is the chosen device. Unplug it and
      press Record. → The step 19 refusal naming it, as in item 32. Choose
      System default, Record 20 s with the call on the webcam. → No line, and
      `near_device` is the system default. Set it back to Automatic.
- [ ] **N7.** Mid-call switch. Automatic, a call on the webcam, Record. After
      10 s, switch the call app to the built-in microphone, talk 10 s, Stop.
      → `near_device` is the webcam. The recording kept going (no stop
      notice).
- [ ] **N8.** In Console, look over the earshot lines from N2 to N7. → No app
      name, bundle ID or process number appears. The only microphone lines
      are "call microphone found", "none-found" or "several".
- [ ] **N10.** Silence warning with the lid closed. Connect an external
      display, keyboard and mouse (clamshell), and close the MacBook's lid. In
      Settings choose "MacBook Air Microphone" (or your MacBook's built-in
      microphone) by name. Start a call on any app, Call, title "Lid closed",
      Record, and talk. → About 30 s after Record, the menu window shows
      "MacBook Air Microphone has sent no sound for 30 seconds, so your side
      of the call is not being heard. earshot is still recording. ...". The
      time keeps counting. Open the lid and talk. → Within a second or two of
      your voice reaching the microphone, the warning is gone. Stop. → The
      meeting is saved as usual. Repeat with the lid open the whole time and
      talk from the start. → No warning at any time. Set the Microphone back
      to Automatic.
- [ ] **N11.** In person, title "Quiet room", lid closed (or input volume all
      the way down), Record 45 s, Stop. → No silence warning.
- [ ] **N9.** Look at System Settings > Privacy & Security after N2. →
      earshot appears only under Microphone and Screen & System Audio
      Recording, as before. No new prompt appeared at any point in N1 to N8.

## Step 24o: Call transcript from the mix

Run with a TestFlight Mac build made after step 24o was merged, against the
Spark. You need a call partner (FaceTime to the iPhone held by someone else,
or a browser call), headphones, and Console open with a filter on subsystem
`earshot` (Action > Include Info Messages). Delete the meetings these make
afterwards.

- [ ] **O1.** No headphones (the Mac's speakers). Call, title "Mix speakers",
      Record. Talk in turns with your partner for 3 minutes, with one
      moment where you both talk. Stop and wait for Done. → Each of your
      partner's sentences appears once, under REMOTE. Your sentences appear
      under your name. At most a word or two of theirs sits under your name
      at a change of speaker. In `transcript.json`, `channels` ends with
      `"near_audio": "mix"` and `harmonized_drops` is 0.
- [ ] **O2.** The same with headphones, title "Mix headphones". → Your words
      under your name, theirs under REMOTE, nothing twice.
- [ ] **O3.** Silent microphone: in earshot's Settings choose the MacBook's
      built-in microphone and close the lid (external display), or pick an
      input that sends nothing. Call, title "Mix silent mic", 1 minute with
      your partner talking. → After Done the row and the meeting say "Your
      microphone was silent." and every line is REMOTE.
- [ ] **O4.** Silent call: Call mode with no call and nothing playing, title
      "Mix silent call". Talk for 1 minute. → "The call channel was silent."
      and every line is under your name.
- [ ] **O5.** Relaunch: record a 5-minute call, title "Mix relaunch". When
      the row says Transcribing, quit earshot (Cmd-Q) and open it again. →
      The row does not show Uploading again. It reaches Done, the
      transcript reads as in O1, and one notification arrives.
- [ ] **O6.** An hour: transcribe a call of at least 60 minutes (a long
      call, or an older one from the pending view). In Console note the
      times of "call labels started" and "call labels finished". → Under
      60 seconds apart. While it runs, the library window and the menu stay
      responsive, and Activity Monitor shows earshot under 500 MB of memory.
      Write down the seconds in the sitting record.
- [ ] **O7.** A command-line call from the archive (48 kHz WAVs) via
      Transcribe in the pending view. → Done, and labels as in O1. The
      WAVs' modification dates in Finder are unchanged. No `convert-` folder
      is left in the container's `Application Support/Transcription/Uploads`.
- [ ] **O8.** An in-person recording, title "Room check". → Transcribed as
      before: every line ROOM, and `transcript.json` has no `near_audio`.
- [ ] **O9.** Release build (the TestFlight or archived Mac app): open the
      Debug menus' usual place. → There is no debug menu, as in step 22a;
      the DEBUG-only `mixForTesting` seam is not in the build.

## Step 24p: Transcribe a call again

Run with a TestFlight Mac build made after step 24p was merged, against the
Spark, on the Mac that holds calls transcribed before step 24o. Before you
start, copy one such meeting folder to the Desktop as a reference
(Finder, Option-drag). Console open with a filter on subsystem `earshot`.

- [ ] **P1.** Open an older call (before step 24o) in the library. → The
      meeting shows "This transcript was made before earshot transcribed
      calls from the mix, so some words may appear twice." with a
      Transcribe Again… button, and its row's context menu has Transcribe
      Again… after Summarize. A call recorded after step 24o, an in-person
      recording and an iPhone meeting show neither.
- [ ] **P2.** Click Transcribe Again… then Cancel. → Nothing in the folder
      changes (Reveal in Finder: no `earlier-transcript` files).
- [ ] **P3.** Click Transcribe Again… and read the dialog. → It names the
      meeting, says the current transcript.json and transcript.md are kept
      as earlier-transcript copies and replaced when the new one is ready,
      that nothing is deleted, and (when it has a summary) that the summary
      was written from the earlier transcript. Click Transcribe Again.
      → The row shows Uploading, then Waiting or Transcribing; the meeting
      still shows the old transcript and "Transcribing again from the mix.";
      Summarize is greyed out and the row menu has no Delete Recording.
- [ ] **P4.** Wait for Done. → The transcript reads once (no repeated
      sentences), your words under your name, the others under REMOTE.
      In Finder the folder has `earlier-transcript.json` and
      `earlier-transcript.md`; in Terminal `cmp` each against
      `transcript.json` / `transcript.md` of the Desktop reference → no
      output (identical). `notes.md` is unchanged (`cmp` again). No
      notification was shown.
- [ ] **P5.** The same meeting, Notes. → "This summary was written from
      the earlier transcript. Click Summarize again to update it." Click
      Summarize again and wait. → The line is gone.
- [ ] **P6.** The library ignores the copies: the sidebar counts and the
      Pending count are the same as before P3; a search for a word of the
      meeting finds it once, in that meeting.
- [ ] **P7.** Several: in All meetings select three older calls
      (Command-click) and one in-person meeting, right-click, Transcribe
      Again…. → The dialog says "Transcribe 3 meetings again?". After
      confirming, one row is Uploading or Transcribing and the other two say
      Waiting; they finish one after another. Activity Monitor shows earshot
      under 500 MB throughout.
- [ ] **P8.** Quit mid-way: start Transcribe Again on an older call of at
      least 10 minutes; when the row says Transcribing, quit (Cmd-Q) and
      open earshot again. → The old transcript is still shown, the row
      goes on to Done without Uploading again, and the folder has one
      `earlier-transcript.json` (no `-2`).
- [ ] **P9.** Failure: turn Wi-Fi off, then Transcribe Again an older call.
      → The row says "Waiting for earmark…"; the meeting still shows the
      old transcript and it can be read and searched. Turn Wi-Fi on and
      click the meeting (or wait five minutes). → It reaches Done.
- [ ] **P10.** Move while waiting: with two meetings queued (P7), move a
      Waiting one to Personal. → It moves; later it reaches Done in
      Personal, and its `earlier-transcript` files are in its new folder.
- [ ] **P11.** A command-line call from the archive (48 kHz WAVs). → Offered;
      Transcribe Again reaches Done; the WAVs' modification dates in Finder
      are unchanged.
- [ ] **P12.** Export a redone meeting as a bundle (or AirDrop it to the
      iPhone) and list it (`unzip -l`). → No `earlier-transcript` or
      `.earshot-` entries.
- [ ] **P13.** Console, over the whole sitting. → The new lines are only
      "meeting marked to transcribe again", "transcript replaced from the
      mix" and their fixed siblings; no title, name or transcript words.
- [ ] **P14.** Right-click one older call, then several selected rows that
      include an in-person recording. → "Transcribe Again…" comes right
      after Summarize for one row and after Move to for several. The dialog
      shows the title, the message, and the buttons Transcribe Again and
      Cancel. The in-person recording is left out of what is transcribed.

Afterwards you may delete the Desktop reference copy.

## Step 24q: Warm the summary model

Run with TestFlight builds of both apps made after step 24q was merged,
against the Spark (earmark 1.4). Console open on the Mac with a filter on
subsystem `earshot` and category `summary-warm` (for the iPhone, select the
phone in Console's sidebar). On the Spark, a terminal that lists the model
server's loaded models (for Ollama, `ollama ps`). "Cold" below means no
summary or warm call for 11 minutes, so the list shows no model.

- [ ] **Q1. iPhone, submit.** Cold. Record 1 minute on the iPhone and stop.
      → Within seconds of the row showing Uploading, Console shows one line
      `summary warm submit: accepted`, and the Spark's list shows the model
      within about 90 seconds. The row goes Uploading, Waiting or
      Transcribing, Done as before; no new text, no alert, only the usual
      "Transcript ready" notification.
- [ ] **Q2. iPhone, Summarize does not wait.** As soon as Q1's row is Done
      and at least 90 seconds after stopping, open it, Summary, tap
      Summarize. → The summary appears in about 10 seconds, not about 90.
- [ ] **Q3. iPhone, opened.** At least 2 minutes after the last
      `summary warm` line, open a meeting that has a transcript and no
      summary. → One line `summary warm opened: accepted`. Go back and open
      it again at once → no new line. Open a meeting that has a summary →
      no line.
- [ ] **Q4. iPhone, limit across a relaunch.** Within 2 minutes of Q3's
      line, swipe earshot away in the app switcher, open it again and open
      an unsummarized meeting → no new line. Once 2 minutes have passed
      since Q3's line, open it again → one `summary warm opened` line.
- [ ] **Q5. iPhone, a transcript that arrives later, and a failed call.**
      Turn on Airplane Mode. Record 30 seconds and stop. → The row shows
      the usual Uploading status, nothing else; Console shows one line
      `summary warm submit: ` followed by `no-response` or
      `version-unknown`. Keep earshot open for 3 minutes, then turn Airplane
      Mode off. → The upload finishes and the row turns Done as before, and
      at about that moment Console shows `summary warm transcript: accepted`.
- [ ] **Q6. Mac, submit and Summarize.** Cold. Record a 1-minute call on
      the Mac and stop. → One line `summary warm submit: accepted`. When the
      row is Done (and at least 90 seconds after stopping), select it and
      click Summarize → the summary appears in about 10 seconds.
- [ ] **Q7. Mac, opened and the limit.** At least 2 minutes after the last
      line, select a meeting with a transcript and no summary → one line
      `summary warm opened: accepted`. Select another such meeting at once
      → no line. Quit earshot from the menu bar, open it again within the
      2 minutes, select one → no line.
- [ ] **Q8. Mac, Transcribe Again.** At least 2 minutes after the last
      line, Transcribe Again… an older call (step 24p) → one line
      `summary warm submit: accepted` when its row shows Uploading.
- [ ] **Q9. Nothing about the meeting in the log.** Read every
      `summary-warm` line of Q1 to Q8. → Each is exactly
      `summary warm <submit|opened|transcript>: <word>`, with no title,
      folder name, length or earmark text.
- [ ] **Q10. A rejected token is only logged.** Set a device up with a
      spare token made for this check, then revoke that token on the Spark
      (`FAMILY-SETUP.md` section 9). At least 2 minutes after the last
      line, open a meeting with a transcript and no summary. → One line
      `summary warm opened: token-rejected`, and the token screen does not
      appear. Tap Summarize → the token screen appears, as it did before
      this step. Set the device up again with its own token afterwards.

## Step 24r: Context folders

Steps 24r and 24r2 together give Business and Personal a folder each, chosen
anywhere on the Mac. Run this section on a TestFlight Mac build made after
step 24r2 was merged, on the Mac's existing meetings folder, with an external
drive for R6 to R9.

- [ ] **R0. Nothing changed for an existing library.** Open the library,
      record a 30-second call to Business, import a bundle to Personal, and
      move one meeting from Business to Personal. → The library lists the
      same meetings as before the update, and the three results land in
      `business/` and `personal/` inside the meetings folder, as they did
      before. Settings shows Business folder `~/Notes/meetings/business` and
      Personal folder `~/Notes/meetings/personal`, each with Choose….

- [ ] **R1. An install that never chooses writes nothing.** On that upgraded
      install, open Settings, then in Terminal run
      `defaults read <bundle id> earshot.context-folders`. → The two rows show
      the standard folders, Terminal says the key does not exist, and the
      library's counts are as before.
- [ ] **R2. A new Business folder.** Choose a new empty `~/Work/Meetings` for
      Business, and record a 30-second Business call. → It lands in
      `~/Work/Meetings`, and it is listed under Business with the older
      Business meetings from `~/Notes/meetings/business`.
- [ ] **R3. Old meetings work in place.** On an old Business meeting: Play,
      click a timestamp, Summarize, Rename, Transcribe Again (on a pre-mix
      call), Delete Recording (on a transcribed one), and search a word in it.
      → Each works, and Finder shows the folder still in
      `~/Notes/meetings/business`.
- [ ] **R4. Move to the new folder.** Move an old Business meeting with Move
      to, Business. → It moves to `~/Work/Meetings` in one step, and Move to
      shows Business greyed for it afterwards.
- [ ] **R5. Same name in two folders.** Copy one meeting folder from
      `~/Notes/meetings/business` into `~/Work/Meetings` in Finder, then
      rename one of the two. → There are two rows, and only that one changes.
      Delete the copy. → The other remains.
- [ ] **R6. An external drive.** Choose a folder on an external drive for
      Personal, and import a bundle to Personal. → It lands on the drive. Then
      Move to Personal on a Business meeting from the boot disk. → "That folder
      is on another disk, so earshot cannot move the meeting there safely.
      Nothing was changed."
- [ ] **R7. Eject the drive.** Eject it. → Within a few seconds the library
      shows "The Personal folder (…) cannot be found. Reconnect its disk, or
      choose the folder again in Settings. Recording to Personal is off until
      then." The menu shows its line when Save to is Personal, and Record
      gives "The Personal folder cannot be found. …". Business and Meetings
      folder still record. Reconnect the drive. → Within a few seconds the
      line goes, and Personal records.
- [ ] **R8. A recording that waits.** Start a Personal recording, eject the
      drive, then Stop. → "A recording is kept in earshot because its folder
      cannot be found. …". Reconnect the drive. → Within a few seconds, or on
      clicking into earshot, it is delivered to the drive and the line goes.
- [ ] **R9. An earlier folder that is gone.** Choose another folder for
      Personal, then eject the old drive. → Settings shows "Earlier Personal
      folder … cannot be found." with Remove, and its help text on hover.
      Click Remove. → The line goes, and the drive's files are untouched when
      it is reconnected.
- [ ] **R10. An empty earlier folder is dropped.** Choose a new folder for
      Business, then move every meeting out of `~/Work/Meetings` one by one.
      → After the next rescan, `~/Work/Meetings` is no longer an earlier
      folder (`defaults read` shows no entry for it), and the empty folder is
      still in Finder.
- [ ] **R11. Refusals.** In Choose…, try the meetings folder, the Personal
      folder, a meeting folder, a folder inside `~/Notes/meetings`, `~/Notes`,
      and a folder inside the Business folder. → Each shows its message, and
      Settings is unchanged. Then choose `~/Notes/meetings/business`. →
      Business shows the standard folder again, and the previous folder stays
      in the library while it holds meetings.
- [ ] **R12. Relaunch.** Quit and relaunch. → Chosen folders are reachable
      without any question, and a file change in a chosen folder in Finder
      updates the library.
      - [ ] **R12b.** Rename a chosen folder in Finder. → After a moment, or on
        clicking into earshot, Settings shows the new name and its meetings are
        still listed.
- [ ] **R13.** Retired in step 25: it checked the command-line tool, which is
      gone.
- [ ] **R14. No folder in the log.** Stream earshot's log subsystem in Console
      during R2 to R11. → No folder path, folder name, id or meeting title
      appears in earshot's lines.
- [ ] **R15. The meetings folder overlap.** Change the meetings folder in
      Settings to `~/Work` (which holds the chosen `~/Work/Meetings`). → "This
      folder overlaps the folder for Business meetings. Choose another meetings
      folder.", and the meetings folder is unchanged.
- [ ] **R16. The app tests on the Mac.** On the Mac, in the repo, run
      `make check-apple`. → It passes, including `ContextFolderWiringTests`;
      its four folder-line tests compare paths shown with `~`, which is
      what a signed, sandboxed test host produces.

## Step 24w: Call microphone after Start

Run with a TestFlight Mac build made after step 24w was merged. You need a
MacBook with an external display, keyboard and mouse, a webcam or USB
microphone, a call app (FaceTime to the iPhone, or a browser call), and
Console open with a filter on subsystem `earshot` (Action > Include Info
Messages). Delete the meetings these make afterwards.

- [ ] **W1. Record before joining, lid closed.** Microphone Automatic. Close
      the lid (clamshell) and close every call app. Call, title "Before
      call", Record. → The line reads "No call microphone found; recording
      <built-in microphone>." Join the call with the call app's microphone
      set to the webcam. → Within about 3 s of the call app opening it, the
      line reads "The recording moved to <webcam>, the microphone the call is
      using." Console shows "call audio look, other process objects N" with
      N greater than 0, and "call microphone switched, rule appeared". Talk
      30 s with the remote side talking too, then Stop. → In `meeting.json`,
      `near_device` is the webcam, `near_device_at_start` is the built-in
      microphone, and `near_switch_sec` is about the seconds until you
      joined. The transcript has your words after the switch, labelled as
      you, and the remote side's as REMOTE. `afinfo near_me.flac` and
      `afinfo far_remote.flac` give durations within 0.1 s of each other.
      If no move happens and N is 0, the sandbox hides other apps from
      earshot: report it. Everything else here then shows only the warning.
- [ ] **W2. No back and forth.** Continue W1, or repeat it. After the move,
      set the call app's microphone to the built-in one, talk 20 s, Stop. →
      `near_device` is still the webcam, and no second "moved" line appeared.
- [ ] **W3. Automatic, silent microphone.** Lid closed, Automatic. In
      QuickTime Player, File > New Audio Recording, microphone set to the
      built-in one, recording. Call, title "Silent automatic", Record. → No
      "No call microphone found" line (QuickTime holds the built-in
      microphone). Join the call on the webcam and talk. → About 30 to 32 s
      after Record the line reads "The recording moved to <webcam>, ..."
      (rule silent in Console), and no notification appeared. Stop
      QuickTime without saving.
- [ ] **W4. Explicit choice, silent.** In Settings choose the built-in
      microphone by name. Lid closed, a call on the webcam. Call, Record,
      talk. → About 30 s after Record the menu window shows "<built-in> has
      sent no sound for 30 seconds, so your side of the call is not being
      heard. Another app is using <webcam>. earshot is still recording."
      with a "Switch to <webcam>" button. With notifications allowed, one
      notification "Your side of the call is not being heard" says the same.
      Click Switch. → The line reads "The recording moved to <webcam>, ...",
      the warning is gone, and Settings still shows the built-in microphone
      chosen. Stop. → `near_device` is the webcam, and only one notification
      appeared in the whole recording. Set the Microphone back to Automatic.
- [ ] **W5. Notifications off.** In System Settings > Notifications, turn off
      earshot. Repeat W4 to the warning. → The line and the button show, and
      no notification appears. Turn notifications back on.
- [ ] **W6. Explicit choice, nothing else in use.** Choose the built-in
      microphone, lid closed, no call app. Call, Record 40 s. → The step 24n
      warning text, with no button. One notification, if allowed.
- [ ] **W7. The new microphone disappears.** Do W1 with a USB microphone in
      place of the webcam. After the move, unplug it. → The recording stops
      with "The recording stopped because the microphone stopped sending
      audio. ...", as before step 24w, and what was recorded is saved.
- [ ] **W8. Console.** Over W1 to W7, look at the earshot lines. → No app
      name, bundle ID or process number appears. Microphone lines are only
      of these forms: "call microphone found", "none-found" or "several";
      "call audio look, other process objects <n>"; "call microphone
      switched, rule <appeared|silent|offered>"; "call microphone switch
      failed, rule ..."; "microphone switched"; "microphone switch failed to
      start"; "microphone switch timed out"; "record write failed after
      switch".
- [ ] **W9. Cost.** Do W1 up to Record but do not join for 2 minutes, with
      Activity Monitor open on earshot. → earshot's CPU while waiting is
      within about 1 percentage point of an In person recording of the same
      length.
- [ ] **W10. In person unchanged.** Lid closed, a call on the webcam, In
      person, Record 45 s. → No line, no warning, no switch, and the near
      fields are null.

## Step 24s: Move a context's earlier meetings

Run with a TestFlight Mac build made after step 24s was merged, on the
existing library. Console open with a filter on subsystem `earshot`.

- [ ] **S1. The sheet after a choice.** Business holds meetings in
      `~/Notes/meetings/business`. In Settings choose a new empty folder
      `~/Work/Meetings` for Business. → A sheet: "Move N existing Business
      meetings to Meetings?" with Move and Not Now, saying meetings not
      moved stay in the library where they are. Click Not Now. → Nothing
      moves, and the Business row shows "N meetings in earlier folders" and
      Move Meetings Here….
- [ ] **S2. Move.** Click Move Meetings Here…, then Move. → The row shows
      "Moving k of N meetings…", and Choose… and Remove are disabled. Then a
      sheet: "Moved N of N meetings to Meetings." Finder shows the folders in
      `~/Work/Meetings`, and `~/Notes/meetings/business` exists and is
      empty. The line and button are gone, the library lists every meeting
      once under Business, and an open meeting stays open.
- [ ] **S3. A large library, and quit.** With at least 200 meetings in an
      earlier folder, start Move. While it runs, scroll and search the
      library window. → The window keeps responding. Press Command-Q part
      way. → earshot quits. Relaunch. → The old and new folders together hold
      every meeting folder exactly once, the library lists each once, and the
      button shows what is left. Move again. → "Moved r of r meetings to …".
- [ ] **S4. A clash.** Copy one meeting folder from the earlier folder into
      the current one in Finder, then Move. → The result names that
      meeting's title with "A folder with the same name is already there.
      Neither folder was changed.", and both copies are untouched.
- [ ] **S5. Another disk.** Choose a Personal folder on an external drive, so
      `~/Notes/meetings/personal` becomes earlier. Move. → One line:
      "Earlier Personal folder ~/Notes/meetings/personal is on another disk,
      so earshot cannot move its meetings. Move them in Finder." There is no
      line per meeting, and nothing moved.
- [ ] **S6. Import.** Start importing a large bundle, and while it is writing
      click Move. → "earshot is importing a meeting. Try again when the
      import is finished." Nothing moved.
- [ ] **S7. A busy meeting.** Start a Transcribe Again or a Summarize on an
      earlier meeting, then Move. → It is listed as being transcribed or
      summarized and stays. Move again after it finishes. → It moves.
- [ ] **S8. An emptied chosen earlier folder.** After S2 with a chosen folder
      as the earlier one, Settings no longer counts it, and Finder shows it
      is still there.
- [ ] **S9. Logs.** In Console, over S2 to S5. → Only "earlier meetings moved
      M of N, refused R, other disk F" lines. No path, folder name or title.
      - [ ] **S9b.** Read S9 as being about this step's own lines: earshot's
            other lines (library scans, the recorder) may also appear and
            are not a failure. What must not appear anywhere is a path, a
            folder name or a meeting title.
- [ ] **S10. A result while another sheet is open.** Start a move of
      several meetings, and while it runs open the Setup sheet from
      Settings. → When the move ends, its result is still shown, at the
      latest when the Setup sheet is closed, and the Folders buttons are
      enabled again.

## Step 24u: Links

Run with a TestFlight iPhone build made after step 24u was merged, against
the Spark at contract 1.5. Console open with a filter on subsystem
`earshot`.

- [ ] **U1. A YouTube video.** Library > Add Link…, type a YouTube video
      link, Add. → The sheet closes; a row with the host shows "Sending to
      earmark", then "Waiting", then "Transcribing". When done, the row is
      replaced by a meeting row with the video's title on one line, "Link",
      the duration and "Business" (the default context). Tap it. → The
      transcript shows, with "Link: <the link>" on one line where the
      player would be; no player, no "Audio removed". The link is not
      tappable; long-press selects and copies it.
- [ ] **U2. An Apple Podcasts episode.** Copy an episode's link in the
      Podcasts app (Share > Copy Link), then U1 with the Paste button. →
      As U1, with the episode's title.
- [ ] **U3. The clipboard.** Copy a link in Safari. Open earshot and Add
      Link…. → No "Allow Paste" alert and no pasted text until you tap the
      Paste button; then the field holds the link. Long-press the empty
      field > Paste also works with no alert. If the Paste button does
      nothing for a link copied in Safari, note it: the sheet then needs
      the URL form of the button (see the step plan, section 5.8).
- [ ] **U4. A refusal.** Add a YouTube channel link. → The row says "This
      YouTube link is not a single video. Share a video, not a channel,
      playlist or search." in red, with Retry. Swipe > Remove > confirm. →
      The row is gone.
- [ ] **U5. Not a web link.** Type `youtu.be/abc` → "earshot sends links
      that start with https:// or http://." under the field; Add is
      disabled; nothing is added.
- [ ] **U6. The same link twice.** Add the U1 link again while it is
      transcribing. → "This link is already in the list." in the sheet.
- [ ] **U7. Relaunch.** Add a long podcast episode; while it is
      Transcribing, swipe earshot away in the app switcher and open it
      again. → The row comes back with its status and the meeting appears
      when earmark is done.
- [ ] **U8. No connection.** Turn on Airplane Mode, Add a link. → After a
      short while "Waiting for earmark. earshot tries again when you open
      it." Turn Airplane Mode off and open earshot again. → It goes on.
- [ ] **U9. Summarize and search.** Summarize the U1 item. → A summary.
      Search for a word from its transcript. → The item is a result, its
      title on one line.
- [ ] **U10. No audio actions.** Long-press the U1 item. → Open Transcript,
      Rename, Share, Delete Meeting; no Play Recording, no Delete
      Recording. Settings > audio retention changes nothing about it.
- [ ] **U11. Share.** Share the U1 item: "Send to earshot on a Mac" shows no
      Include audio switch and no "Audio removed". AirDrop it to the Mac and
      import. → The Mac library lists it; its detail shows "Link: <the
      link>" and no player or "Audio removed". It is not under
      Pending.
- [ ] **U12. Warm and notify.** With notifications allowed, add a link
      and stay in earshot. → Console shows `summary warm submit:` once
      after the row leaves "Sending to earmark", and `summary warm
      transcript:` once when the meeting appears, with a "Transcript
      ready" banner "A link has been transcribed. Open earshot to read it."
- [ ] **U13. Logs.** In Console over U1 to U8: no link, host or title in
      any earshot line; only fixed lines such as `link added`, `link sent`,
      `link meeting made`.
- [ ] **U14. Old earmark (only if a server at 1.4 is at hand).** Point a
      test install at it and add a link. → "This earmark cannot transcribe
      links yet. Update earmark, then tap Retry."; earmark's log shows no
      `POST /v1/links`.

## Step 24t: End-of-call prompt

Run with a TestFlight Mac build made after step 24t was merged. Zoom and
Microsoft Teams installed, a second person or device to join calls,
notifications for earshot allowed with style Alerts (System Settings >
Notifications > earshot), Console filtered on subsystem `earshot` with Info
messages. Delete the meetings afterwards.

- [ ] **T1. Zoom, Record before joining, muted.** Call, title "Zoom end",
      Record, then join a Zoom meeting. → Console shows "call audio look,
      other process objects N" with N greater than 0. Mute in Zoom and stay
      muted for a minute while the other side talks, then stays silent for
      30 s. → No question. Note whether the menu bar's microphone indicator
      stayed on while muted, and report it. Unmute, talk, leave the
      meeting (Zoom stays open). → Within about 10 to 14 s the menu window
      shows "The call seems to have ended. Stop the recording?" with Stop
      and Keep Recording, and a notification "The call seems to have
      ended" appears with the same two actions. Console: "call end asked,
      call apps seen <n>". Click Stop in the notification. → The recording
      saves as with the Stop button; `meeting.json` `stop_reason` is
      `manual`; the notification is gone from Notification Center.
- [ ] **T2. Teams, the same.** Repeat all of T1 with Microsoft Teams:
      Record before joining, muted for a minute with the other side
      talking and then silent for 30 s (no question), then unmute, talk
      and leave the meeting (the question within about 10 to 14 s), then
      Stop in the notification. Report whether a question came while
      muted.
- [ ] **T3. Keep Recording, once with Zoom and once with Teams.** In a
      call recording with Zoom, leave the meeting, wait for the question,
      click Keep Recording in the menu window. → The line and the
      notification go; the recording runs. Wait a minute. → No question.
      Join a meeting again, then leave. → The question comes again 10 to
      14 s later. Stop with the menu window's Stop under the question. →
      Saved, `stop_reason` `manual`. Then the same with Microsoft Teams.
- [ ] **T4. Answer from Notification Center.** Get the question, let the
      banner go, open Notification Center and choose Keep Recording (under
      Options if shown as a banner). → The menu window's line goes, the
      recording runs. Report how the actions were shown.
- [ ] **T5. Rejoin before answering.** Leave, wait for the question, join
      again without answering. → Within about 2 s of the call app taking
      the microphone the line goes from the menu window and the
      notification from Notification Center. Console: "call end question
      withdrawn".
- [ ] **T6. Notifications off.** Turn off earshot's notifications, repeat
      leaving a call. → The menu window asks; no notification. Turn them
      back on.
- [ ] **T7. Stop or quit with a question open.** Get the question; press
      the main Stop (or Quit earshot). → The notification is gone from
      Notification Center.
- [ ] **T8. Browser call and no call.** Record a call held in a browser tab
      while another tab plays music; end the call. → A question either
      comes after the music stops for 10 s or not at all; report which.
      Record 2 minutes in Call mode with no call app open, and a recording
      in person during a call. → No question in either. In Console over
      T1 to T8: no app name, bundle ID or process number; the only call-end
      lines are "call end asked, call apps seen <n>", "call end question
      withdrawn", "call end watch rearmed", "call end answer
      <stop|keep|ignored>".
- [ ] **T9. Cost.** During a 10-minute call recording, Activity Monitor's
      CPU for earshot. → Under 2 % on average, about what it was before
      this step.
- [ ] **T10. Step 24w unchanged.** Repeat 24w's W1. → The same result as
      before this step.

## Step 24v: Share extension (iPhone)

Run with TestFlight iPhone builds against the Spark at contract 1.5, Console
open with a filter on subsystem `earshot`. Start from an iPhone with a
set-up earshot from a build before step 24v. `APPLE-SETUP.md` section 10
(gate G8) must be done first.

- [ ] **V1. Update without retyping the token.** Install the step 24v build
      over the old one, and do not open earshot. In Safari open a YouTube
      video page, tap Share. → earshot is offered (under More the first
      time: turn it on). Tap it. → "Open earshot first, then share the
      link again." Tap Done. Open earshot. → The library, no setup or token
      screen. Share the same page again. → "Sent to earmark. Open earshot
      to see the transcript when it is ready."
- [ ] **V2. The transcript arrives.** After V1, wait a few minutes and open
      earshot. → Within a few seconds the link's row is replaced by a
      meeting with the video's title, "Link" and the duration, as in 24u's
      U1. No second item.
- [ ] **V3. The YouTube app.** In the YouTube app, Share a video. → earshot
      is in the share sheet (scroll the row or More). Send it. → "Sent to
      earmark…", and the meeting appears as in V2. Report whether earshot
      was offered, and nothing more (the link is never logged). Change
      nothing if it was not.
- [ ] **V4. Apple Podcasts.** In Podcasts, an episode > Share. → earshot is
      offered; sending gives the episode as a meeting. Report whether
      earshot was offered, and nothing more.
- [ ] **V5. Not offered elsewhere.** Share a photo from Photos, a PDF from
      Files, and selected text from Notes. → earshot is not in any of the
      three share sheets.
- [ ] **V6. Unreachable.** Airplane Mode on. Share a Safari link to earshot.
      → Within about 10 seconds "earmark could not be reached. earshot will
      send the link when you next open it." Airplane Mode off, open
      earshot. → A row "Sending to earmark", then the meeting.
- [ ] **V7. A refusal.** Share a YouTube channel page from Safari. → "This
      YouTube link is not a single video. Share a video, not a channel,
      playlist or search." Open earshot. → No row for it.
- [ ] **V8. Shared twice.** Share one Safari link twice in a row. → Both
      say "Sent to earmark…". Open earshot. → One row, then one meeting.
      While it is still a row, Add Link… with the same link. → "This link
      is already in the list." After it is a meeting, share it once more
      and open earshot. → Still one item.
- [ ] **V9. Not set up.** Delete earshot, install it again from TestFlight,
      do not open it. Share a Safari link to earshot. → "Open earshot
      first, then share the link again." Open earshot. → The setup screen
      (the token may be filled in from before, per `RELEASE.md` section 5).
      Finish setup and share again. → "Sent to earmark…".
- [ ] **V10. Backup.** Before and after sharing three links with Airplane
      Mode on (so they wait), Settings > [your name] > iCloud > Manage
      Account Storage > Backups > this iPhone. → earshot's size does not
      change. Then open earshot with the network on. → All three are sent.
- [ ] **V11. Logs.** In Console over V1 to V9. → No link, host, title or
      earmark address in any earshot line. The share lines are only
      `shared link sent`, `shared link saved for later <reason>`, `shared
      link refused`, `share without setup`; the app adds `shared links
      imported <n>` and `shared links merged <n>`.
- [ ] **V12. The token is untouched.** After V1 to V11, Settings in earshot
      shows the same earmark connection, and an ordinary recording still
      uploads (24u's and earlier checks unchanged).
- [ ] **V13. YouTube twice, ten minutes apart.** In the YouTube app share
      one video to earshot. Wait more than ten minutes (past earmark's
      dedupe window), share the same video again from the YouTube app, then
      open earshot and wait until it is done. → One item for the video,
      not two. Open earshot between the two shares on a second try (so the
      first is already a meeting). → Still one item.

## Step 24x: SoundMargin name and icon

Run with TestFlight builds from the step 24x commit, installed over builds
from before it, against the Spark. Console filter: subsystem `earshot`
(unchanged). Do `RELEASE.md` section 3a first (it renames the App Store
Connect records).

iPhone:

- [ ] **X-I1. Update in place.** Install the 24x build over the old one from
  TestFlight. → The Home screen shows the new icon (green bars and three
  light lines on dark blue-green, rounded by the system) labelled
  "SoundMargin". Open it. → The library with every meeting, no setup screen;
  Settings shows the same earmark address and "A token is stored on this
  device." Record ten seconds, stop. → No microphone prompt; it uploads and
  transcribes.
- [ ] **X-I2. Settings app.** Settings > Privacy & Security > Microphone. →
  "SoundMargin", on. Settings > Notifications. → "SoundMargin" with the new
  icon. Report any place that shows "earshot" or "EarshotiOS".
- [ ] **X-I3. Share sheet.** In Safari share a YouTube video. → The share
  sheet offers "SoundMargin" with the new icon. Send. → "Sent to earmark.
  Open SoundMargin to see the transcript when it is ready."
- [ ] **X-I4. Notification.** Lock the phone while that link transcribes. →
  The notification shows the new icon and "A link has been transcribed.
  Open SoundMargin to read it."
- [ ] **X-I5. TestFlight.** After RELEASE section 3a. → TestFlight lists the
  app as "SoundMargin" (or the name you had to use).

Mac:

- [ ] **X-M1. Update in place.** Quit the running app. TestFlight > the Mac
  app > Update. → In Finder > Applications there is "SoundMargin" and no
  "EarshotMac" or "earshot". Report what you saw. If the old one is still
  there, quit both, move the old `EarshotMac` app to the Trash, then continue. If
  you ever ran an Xcode build, Product > Clean Build Folder once. Open
  SoundMargin. → The menu-bar waveform; the library window titled
  "SoundMargin" with every meeting; Cmd-, shows the same meetings folder and
  "A token is stored on this device."
- [ ] **X-M2. Names.** → The bold app menu says "SoundMargin"; it has "About
  SoundMargin" and "Quit SoundMargin"; About shows the new icon and version
  0.1.0. The menu-bar window's buttons say "Open SoundMargin" and "Quit
  SoundMargin". Cmd-Tab and Activity Monitor show "SoundMargin" (Activity
  Monitor's Sandbox column Yes).
- [ ] **X-M3. The icon's look.** Look at the Dock (while it runs), Finder >
  Applications in icon view and in list view, Launchpad or Apps, Cmd-Tab and
  Get Info. → The picture fills Apple's rounded shape like Apple's own
  apps, with no grey plate behind a smaller picture and no hard square
  corners. In list view (16 points) report whether the bars and lines can be
  told apart. Report the display (Retina or not).
- [ ] **X-M4. Permissions kept.** Start a Call recording with a call playing,
  speak, stop after 30 s. → No microphone or system audio prompt; both
  channels recorded; the transcript arrives and its notification shows the
  new icon and "SoundMargin". System Settings > Privacy & Security >
  Microphone, and Screen & System Audio Recording. → "SoundMargin" listed
  and on. System Settings > Notifications. → "SoundMargin".
- [ ] **X-M5. The meeting file type.** Finder > Get Info on a
  `.earshotmeeting` file. → Kind "SoundMargin meeting"; Open with
  "SoundMargin (default)". Double-click it. → The Import sheet in
  SoundMargin; Cancel.
- [ ] **X-M6. The menu bar item** is the waveform symbol as before (not the
  new picture). With VoiceOver on (Cmd-F5), move to it. → It reads
  "SoundMargin". Cmd-F5 off.
- [ ] **X-M7. The prompts' new words (last; resets permissions).**
  `tccutil reset All <prefix>.earshot.mac`. Start a Call recording. → The
  microphone prompt reads "SoundMargin records your microphone so what you
  say in a meeting can be transcribed." and the system audio prompt reads
  "SoundMargin records the call audio playing on this Mac so the other side
  of a meeting can be transcribed." Allow both; stop.

## Step 24y: Share extension with a link and other items

Run with a TestFlight iPhone build from the step 24y commit, installed over
0.1.0 (7), against the Spark, Console filtered on subsystem `earshot`.
Report for each check whether SoundMargin was offered, and nothing more: the
link is never written down or logged.

- [ ] **P0. Recorded result (2026-12-09, build 0.1.0 (7)).** V4 of step 24v
  failed: SoundMargin was offered in Safari and the YouTube app, and not in
  Apple Podcasts, not even under More. Step 24y changes the activation rule
  for this.
- [ ] **P1. Apple Podcasts (V4 restated).** In Podcasts open an episode >
  Share (also try More). → SoundMargin is offered. Send it. → "Sent to
  earmark. Open SoundMargin to see the transcript when it is ready.", and the
  episode becomes a meeting as in 24v's V2. If SoundMargin is still not
  offered, report "Podcasts: not offered" and nothing else; change nothing
  and do not try other settings. That goes to the operator as its own
  question.
- [ ] **P2. Still offered where it was.** Safari, a YouTube video page >
  Share; the YouTube app, a video > Share. → SoundMargin offered in both;
  sending gives "Sent to earmark…".
- [ ] **P3. A link with an image from another app.** In the App Store app, an
  app's page > Share, and in Apple Music, a song > Share. → Report for each
  whether SoundMargin was offered. Neither result fails the step: what these
  apps hand over is not known. If offered and sent, earmark's answer is shown
  verbatim (it may refuse a link it does not handle; open SoundMargin > no
  row for a refused link).
- [ ] **P4. Not offered elsewhere (V5 extended).** Share each of: a photo
  from Photos; a photo with a caption (Photos > a photo > swipe up > Add a
  Caption, then Share); a PDF from Files; another file from Files (a `.txt`
  or an image file); selected text from Notes. → SoundMargin is in none of
  the five share sheets (check More too).
- [ ] **P5. Logs.** Over P1 to P4 in Console. → Share lines only as in 24v's
  V11; no link, host, title or earmark address.

Two web links in one share cannot be produced on demand on a phone; that case
is covered by the tests only.

## Step 24z: the share extension takes the link every host app hands over

TestFlight iPhone build from the step 24z commit, installed over the 24y
build. Report only whether each share was sent; never write down a link.

- [ ] **Z0. Recorded (2026-12-10, build with step 24y).** Apple Podcasts:
  offered, sent. The YouTube app: offered, then "SoundMargin takes a web link
  only."; with step 24v's build the same share was sent. The link copied from
  that share sheet and pasted into Add Link transcribed. A Shortcut that
  receives a share and reports its input's type said "Text", one item, for
  the YouTube app, and "URL" for Apple Podcasts.
- [ ] **Z1. The YouTube app.** A video > Share > SoundMargin. Expected: "Sent
  to earmark. Open SoundMargin to see the transcript when it is ready." If it
  shows the "no link" text instead, long-press the report, Copy, and give the
  copied report to the main session (it holds no link); the step fails.
- [ ] **Z2. Apple Podcasts.** An episode > Share > SoundMargin. Expected: sent,
  as Z1.
- [ ] **Z3. Safari.** A YouTube video page > Share > SoundMargin. Expected:
  sent.
- [ ] **Z4. The report.** In Shortcuts make a shortcut: action "URL" with
  `mailto:someone@example.com`, then action "Share". Run it and pick
  SoundMargin. Expected: in red "SoundMargin takes a web link only.", under it
  text starting `Received 1 item, 1 attachment.` with a line ending
  `URL mailto, not http` (type identifiers may differ); no "someone" and no
  "example.com" anywhere; long-press offers Copy. If SoundMargin is not
  offered there, write "Shortcuts: not offered"; that does not fail the step
  (the tests cover the report).
- [ ] **Z5. Still not offered.** A photo from Photos > Share. Expected:
  SoundMargin absent (check More).
- [ ] **Z6. Logs.** Over Z1 to Z5 in Console, filtered as in 24y. Expected:
  share lines as in 24v's V11 only; no link, host, report text or earmark
  address.

## Step 24aa: Record closes the menu window

Run with a TestFlight Mac build made after step 24aa was merged, Console
filtered on the app's subsystem with Info messages.

- [ ] **AA1. Call.** Click the menu-bar item, title "Close test", Call, click
  Record. Expected: the window closes at once; the menu-bar item shows
  Starting, then a counting time. Click the item. Expected: the window opens
  on the recording state with "Close test". Click Stop. Expected: the window
  stays open and shows Saving, then the idle form. If the window did not close
  on Record, report it: the step plan's fallback (2.1) is then used.
- [ ] **AA2. In person, with Return.** Open the window, type a title, choose
  In person, press Return in the Title field. Expected: the window closes; the
  recording runs; Stop as in AA1.
- [ ] **AA3. Nothing else closes it.** During a Call recording, open the
  window. Click the window's empty area and, if shown, Keep Recording or
  Switch to. Expected: the window stays open. Stop. Expected: it stays open.
  On the idle form, change Mode and Save to and type in Title. Expected: it
  stays open.
- [ ] **AA4. Microphone refused.** System Settings > Privacy & Security >
  Microphone: turn SoundMargin off. Record. Expected: the window closes, then
  an alert "Recording did not start" with "SoundMargin is not allowed to use
  the microphone. Allow it in System Settings, Privacy and Security,
  Microphone." Click OK. Expected: the menu-bar item shows the waveform. Open
  the window. Expected: the same text in red. Turn the permission back on.
- [ ] **AA5. Microphone not asked yet.** `tccutil reset Microphone
  <prefix>.earshot.mac`. Record. Expected: the window closes and the
  microphone prompt appears; click Don't Allow. Expected: the alert of AA4.
  Reset again, Record, Allow, then answer the system audio prompt if it comes.
  Expected: the recording runs; stop it.
- [ ] **AA6. System audio not granted yet.** `tccutil reset AudioCapture
  <prefix>.earshot.mac` (if it refuses the service name, remove SoundMargin
  from Privacy & Security > Screen & System Audio Recording instead, and
  report). Record a Call. Expected: the window closes; the system audio prompt
  appears and can be answered. Don't Allow. Expected: an alert "Recording did
  not start" with "SoundMargin is not allowed to record system audio. Allow
  it in System Settings, Privacy and Security, Screen and System Audio
  Recording, then try again." Reset again, Record a Call and leave the prompt
  unanswered for over a minute. Expected: an alert; report its text. Report
  whether each alert came in front of other apps' windows.
- [ ] **AA8. The app keeps working behind the alert.** Make a short recording
  and stop it so it starts transcribing, then cause a start failure as in AA4
  and leave the alert on screen. Expected: the earlier recording's row keeps
  updating and finishes before OK is clicked.
- [ ] **AA7. Logs.** Over AA1 to AA6 and AA8: no title and no earmark text in
  Console.

## Step 25: the command-line tool is retired

Mac build from the step 25 commit or later. None of these needs the
command-line tool.

- [ ] **C1. The folder panel's text.** In SoundMargin on the Mac, Settings >
  meetings folder > Change (or run setup without a folder). Expected: the
  panel reads "Choose the folder where SoundMargin keeps your meetings. The
  usual place is ~/Notes/meetings."
- [ ] **C2. The meeting-narrative skill.** In Claude Code on the Mac, update
  the plugin (`/plugin`), then run `/meeting-narrative` on a call recorded by
  the Mac app. Expected: the narrative treats the user's label and `REMOTE`
  correctly and does not mention a command-line tool.
- [ ] **C3. Removing an installed copy (optional).** Run the three lines in
  the README's note on moving from the command-line tool. Expected:
  `command -v earshot` prints nothing, and SoundMargin still lists every
  meeting in the archive.
- [ ] **C4. A release tag (when one is next pushed).** After the workflow
  files are synced, push a `v*` tag. Expected: the release workflow runs
  `lint` and `EarshotCore`, then creates the GitHub release; no job looks
  for the removed test scripts.
