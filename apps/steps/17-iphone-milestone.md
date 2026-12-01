# Step 17: iPhone milestone: release runbook and device checklist

No operator decision blocks this step, and no section 2 decision changes. The
operator is away, so open questions took the recommended option; they are
listed under "Orchestrator decisions (dark mode, 2026-12-01)" at the end.

This is a revision. The first version (2026-11-30) raised two questions that
step 16a has since resolved. They are not open any more:

- **Settings in backups (was decision 1's gap): resolved by 16a.** The
  iPhone's settings now live in `<Application Support>/Settings/preferences.json`,
  in a folder excluded from backup and protected until first unlock, and a
  first launch after updating moves any old values out of `UserDefaults`
  (DESIGN 4.5, "Pinned by step 16a"). The checklist's iCloud item now expects
  earshot to be absent or near zero in the backup list, and covers the
  settings file as well as the meetings.
- **U9 had no faithful method: resolved by 16a.** A Debug-only Settings
  switch, "Quit 2 seconds after the next upload starts", makes earshot call
  `exit(0)`, which Apple's DTS guidance names as the way to imitate the
  system ending the app. U9 is now run with it, from the Home screen.

What the operator should know:

- **16a added three device checks (P1 to P3).** They are folded into the
  sitting. P2 (an update over a build from before 16a keeps the settings and
  moves them out of `UserDefaults`) needs such a build on the phone. If the
  phone has none, P2 is recorded as "first install" and only its container
  half runs (section 5.7).
- **Apple's current Xcode documentation has no "Devices and Simulators"
  window.** It describes **Device Hub**, opened from the run destination
  menu's **Manage Devices…** or **Xcode > Open Developer Tool > Device Hub**.
  The operator's macOS 27 Mac matches that. The runbook gives those paths
  first and keeps the brief's Shift-Command-2 and Product > Destination >
  Manage Run Destinations… for Xcode 26.
- **Gate G4 is the operator's.** The step ends by saying so.

`apps/DESIGN.md` changes are listed in section 8.

## 1. Outcome

When this step is done:

- `apps/RELEASE.md` (new) gives the exact steps to archive the iPhone app,
  upload it to App Store Connect, and install it through TestFlight as an
  internal tester. It states the version and build number rules and says
  plainly what Apple receives and what it never receives.
- The iPhone section of `apps/LIVE-CHECKLIST.md` is one sitting of numbered
  items in run order, each an action and an expected result, each tagged with
  the earlier check IDs it covers. It holds every device check from steps 11
  to 16a that applies to the iPhone (P1 to P3 and the rewritten U9
  included), the iPhone halves of the step 02 to 10 items, a check that
  earshot contacts no host but earmark (App Privacy Report) and a check that
  meeting files and the settings file are absent from an iCloud backup.
  Items that are no longer true are removed or corrected. The Mac items move
  to a Mac section unchanged, for step 23. The G3 and G1/G2 sections stay as
  they are.
- `apps/APPLE-SETUP.md` no longer sends the operator to a Window menu item
  that does not exist, treats TestFlight as the way earshot is installed
  (decision 6), and describes the share sheet as step 16 built it.
- `README.md` describes the iPhone app and links the apps runbooks.
- The operator is told that gate G4 is theirs.

No source code, test, script or workflow changes.

## 2. Findings

### 2.1 Apple's documentation (fetched 2026-12-01)

DocC pages were read as JSON from
`https://developer.apple.com/tutorials/data/documentation/<path>.json`, and
App Store Connect Help and Apple Support pages as HTML.

- **Archive and upload** (`xcode/distributing-your-app-for-beta-testing-and-releases`):
  choose a scheme and a run destination, then **Product > Archive**; the
  archive appears in the Archives organizer, also opened with
  **Window > Organizer**. **Validate App** is optional. **Distribute App**
  offers recommended presets (**TestFlight & App Store**, **TestFlight
  Internal Only**, Release Testing, Enterprise, Direct Distribution,
  Debugging) and **Custom**. Custom offers **App Store Connect** (then a
  destination: **Upload**, or Export), and then these options, quoted:
  "Strip Swift symbols", "Upload your app's symbols: Allows Apple to provide
  you with symbolicated crash logs ...", "Manage version and build number:
  Allows Xcode to update the build number of all the content in your
  archive", "TestFlight internal testing only: ... restricts access to your
  team. Use this option to prevent a development build of your app from
  being submitted to the App Store." Then signing ("Automatically manage
  signing"). Xcode creates the app record if it is missing. Xcode signs with
  cloud-managed certificates.
- **Upload requirements** (App Store Connect Help, "Upload builds"): the
  bundle ID and version associate a build with the app; the build string
  identifies it; processing ends with an email. iOS apps must be built with
  Xcode 26 or later.
- **Version and build rules.** `CFBundleShortVersionString`: "three
  period-separated integers, such as 10.14.1", digits and periods only.
  `CFBundleVersion`: one to three period-separated integers, digits and
  periods only, required by the App Store; "For macOS apps, increment the
  build version before you distribute a build." From
  `xcode/setting-the-next-build-number-for-xcode-cloud-builds`: "App Store
  Connect requires each app version to use a unique combination of
  CFBundleShortVersionString and CFBundleVersion" for iOS, while for a Mac app
  "its build number must continuously increase, even across app versions."
  So one rule serves both apps: the build number only ever goes up.
- **App record** (Help, "Add a new app"): Apps > + > New App; platform, name,
  primary language, bundle ID, SKU, user access; the Account Holder must have
  signed the latest agreement (Business). "You can use an app name for one
  app per localization", so the Mac record (step 23) needs a different name
  in the same account; a name another developer uses may be refused.
- **Internal testers** (Help, "Add internal testers"): Apps > the app >
  TestFlight > + next to Internal Testing, name the group, optionally
  **Enable automatic distribution**, Create; Invite Testers; up to 100 App
  Store Connect users with a role of Account Holder, Admin, App Manager,
  Developer or Marketing. "Internal testers can download and test all builds
  for 90 days." Builds marked internal can go only to internal groups. No
  review is mentioned for internal testing; external testing needs Beta App
  Review for the first build ("Overview of TestFlight").
- **What TestFlight shows the developer** (Help, "View tester information"):
  per tester "name, email, enrollment, status, group, app version, device,
  platform, time range, sessions, crashes, and feedback." Testers can send
  feedback, including a screenshot taken in the beta app ("Overview of
  TestFlight").
- **Export compliance**
  (`bundleresources/information-property-list/itsappusesnonexemptencryption`):
  with `ITSAppUsesNonExemptEncryption` set to NO, App Store Connect does not
  ask the compliance questions; HTTPS through URLSession is the exempt kind.
  `apps/iOS/Support/Info.plist` already has it set to `false`.
- **Device Hub** (`xcode/device-hub`,
  `xcode/managing-your-simulated-and-physical-devices-in-device-hub`,
  `xcode/running-your-app-on-simulated-or-physical-devices`): "To open Device
  Hub from Xcode without running your app, choose Manage Devices… from the
  run destination pop-up menu or choose Xcode > Open Developer Tool > Device
  Hub." Pairing by cable: connect, tap Trust, select the device in Device Hub,
  click Pair if shown, enable Developer Mode if needed. Wireless pairing needs
  iOS 27 or later. Accounts are under "Xcode > Settings > Apple Accounts".
  The Window menu path `Window > Devices and Simulators` is not in the
  current pages. The brief's Shift-Command-2 and Product > Destination >
  Manage Run Destinations… are Xcode 26 paths; a forum report confirms the
  second for Xcode 26, and neither could be checked here.
- **Reading an app's container** (`xcode/interacting-with-devices-using-the-command-line`):
  `devicectl device info files --device <name> --domain-type appDataContainer --domain-identifier <bundle ID>`
  lists files, and `devicectl device copy from` copies them. Run it as
  `xcrun devicectl` so it works whether or not `devicectl` is on the PATH.
  The page's copy form, fetched again 2026-12-01, is
  `devicectl device copy from --device <uuid|ecid|udid|name> --source <filename> --destination <filename> --domain-type <domain> --domain-identifier <identifier>`
  ("you may need to pass credentials using the `--user` option"). P2's
  container half uses it in place of 16a's "Download Container". Not checked
  here: whether it lists subfolders without an extra option, whether
  `--source` takes a path relative to the container's root (the plan assumes
  so, with `xcrun devicectl help device copy from` as the fallback), and
  whether a TestFlight (distribution-signed) app's container can be read.
  The plan assumes it cannot, and uses it only on the Xcode build.
- **App Privacy Report** (`network/inspecting-app-activity-data`): Settings >
  Privacy & Security > App Privacy Report > Turn On; the device keeps seven
  days of activity; the Share button exports NDJSON, which "you can use
  AirDrop to send ... to a nearby Mac". Lines with `"type":"networkActivity"`
  carry `domain`, `hits`, `initiatedType` and `bundleID`; lines with
  `"type":"access"` carry `accessor.identifier` and `category`
  (`microphone` among them). "The system considers any connection that your
  app makes with the URL Loading System ... as app-initiated." Not
  documented: whether uploads the system's background transfer service makes
  for the app are attributed to it. The checklist treats earmark as the only
  allowed domain and does not require a hit count.
- **iCloud Backup** (`foundation/optimizing-your-app-s-data-for-icloud-backup`):
  a backup includes the app's data except `tmp`, `Library/Caches` and items
  marked `isExcludedFromBackup`, and the value "exists only to provide
  guidance to the system", not as a guarantee (quoted in step 16a's plan).
  `Library/Preferences` is not excluded, which is why 16a moved the settings
  out of it. Apple Support 108922: "Settings, tap your name, then
  tap iCloud. Tap Storage or tap Manage Account Storage. Tap Backups, then tap
  the name of the device that you're using." That screen lists apps with a
  switch each. Per-app sizes are not stated on the page; the checklist
  compares earshot's entry with its on-device size and does not depend on an
  exact figure. The list shows sizes only, never files, so it cannot show
  whether a file of a few hundred bytes (`preferences.json`) is in the
  backup; section 5.8 says how the item covers it.
- **Back Up Now** (Apple Support 108366, fetched 2026-12-01): "Open the
  Settings app, tap your name, then tap iCloud. Tap iCloud Backup. Tap Back
  Up Now. Stay connected to your Wi-Fi network until the process ends."
  Automatic backups need power, Wi-Fi and a locked screen, with no stated
  schedule. So the backup list may predate the sitting; the iCloud item taps
  Back Up Now first when iCloud Backup is already on. This is a gap in the
  first version of this plan, fixed here.
- **Background session testing** (Apple DTS, forums threads 14855 and
  796528, quoted in step 16a's plan): force quit (the app switcher) cancels
  background tasks and stops background relaunch; "the best way ... is to
  have your app terminate itself by calling `exit`"; the debugger "prevents
  your app from suspending, and hence from terminating"; run the app from
  the Home screen when testing. Step 16a's Debug-only switch does exactly
  this, so U9 (item 13) runs faithfully with the app opened from the Home
  screen, not under Xcode.

### 2.2 Other sources

- **WireGuard** (wireguard.com/protocol): each handshake carries a TAI64N
  timestamp, and the responder "keeps track of the greatest timestamp
  received per client" and discards older ones. A phone that hands the
  server a handshake while its clock is set ahead cannot connect after the
  clock is restored, until the server's interface restarts. The retention
  checks therefore move the clock only with the tunnel off and Airplane Mode
  on (section 5.5).
- **earmark contract 1.3**, section 17: a revoked token's jobs are deleted
  or failed. Token revocation therefore runs last in the sitting. A person's
  token cannot list `/jobs` (403), and another holder's job answers 404, so
  "earmark has no job left" is read from earmark's request log, not by a
  query.
- **Brief vs fact on Apple's receipts.** DESIGN decision 1 says Apple
  receives "the app binary through TestFlight and nothing else". In practice
  Apple also holds the Apple Account, the team, the registered device's
  identifiers and TestFlight's tester data. None is meeting data. The brief
  asks the runbook to say so; RELEASE.md does, without editing section 2.

### 2.3 The repository as it is

- `apps/project.yml`: `MARKETING_VERSION: "0.1.0"`, `CURRENT_PROJECT_VERSION: "1"`,
  `INFOPLIST_KEY_CFBundleDisplayName: earshot`, iOS bundle id
  `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios`. Project-level settings in
  `project.yml` override the xcconfig, so `local.xcconfig` cannot change the
  build number; Xcode's "Manage version and build number" at upload is the
  way to set it without a commit.
- `apps/iOS/Support/Info.plist`: `ITSAppUsesNonExemptEncryption` false,
  `NSMicrophoneUsageDescription`, `UIBackgroundModes` `audio`, the
  `.earshotmeeting` exported type. `EarshotiOS.entitlements` is empty.
- The iPhone main screen is `PhoneHomeView` (title field, Record, a
  "Recordings" section showing "No recordings yet." when empty, search
  "Search transcripts and notes") with a Settings gear. "earshot is set up."
  now appears only on the Mac (`PlaceholderView`).
- Strings the checklist quotes, checked in EarshotCore:
  `SetupForm.acceptedMessage` "earmark accepted the address and the token.";
  `ConnectionFailure` "Could not reach earmark at this address. Check the
  address, and that WireGuard or the home network is connected.", "The
  secure connection failed. Check that the certificate profile from the
  operator is installed and trusted on this device.", "earmark did not
  accept this token. Check it, or ask the operator for a new one.";
  `AppRouting` "earmark no longer accepts the stored token. Enter a new one
  from the operator."; `TranscriptionStatus` "Waiting for earmark. earshot
  tries again when you open it."; `MeetingListRow.audioRemovedText` "Audio
  removed"; `MeetingShare.destinationNotice` "Choose AirDrop or Save to
  Files. Other apps can send it off this iPhone."; `SummaryFailure`
  "Summaries are not set up on earmark."
- Step 16a (merged as `bff0121`), checked in the code:
  `apps/iOS/App/Transcription/DebugExitSwitch.swift` shows the Settings
  section "Testing (Debug build)" with the toggle "Quit 2 seconds after the
  next upload starts" and the footnote "For device check U9. Open earshot
  from the Home screen, not from Xcode.", all under `#if DEBUG`.
  `PhoneAppDelegate` logs "background upload events arrived" (category
  `transcription`), and the switch logs "debug exit: quitting after an
  upload started" (category `debug`). `OSLogSink` uses subsystem `earshot`
  and marks messages public, so Console shows the text; both lines are
  `info`, so Console needs Include Info Messages.
  `apps/iOS/Tests/PhonePreferencesTests.swift` has
  `migratesSuiteIntoExcludedFile` (reads `isExcludedFromBackup` on the
  `Settings` folder it made, on the device), `folderIsProtectedUntilFirstUnlock`
  (skipped in the simulator; P1) and `appDefaultsHoldNoEarshotKeys`.
  `preferences.json` is `{"schema":1,"values":{"<key>":...}}` (DESIGN 4.5);
  after setup's Save it holds only `earshot.server-url` (SetupService writes
  nothing else); `earshot.settings` appears when a Settings save is made
  (SettingsEditor), and `earshot.debug.exit-after-next-upload` only while
  the switch is armed.
  The token is never in it.
- Meeting deletion (step 15, 5.7) queues only job ids still recorded in the
  folder (`.earmark.json`, `.earmark-summary.json`). A meeting that is Done
  and summarized has none, so L6's "earmark's log shows the DELETE of its
  jobs" is not true for it (section 5.3).
- The bundle (DESIGN 4.4) carries `meeting.json`, transcripts, notes and the
  audio chosen as `find_audio` does, and Share is refused while a recording
  is unfinished. So an AirDropped bundle on the Mac can replace most
  container downloads for audio and `meeting.json` checks on the TestFlight
  build.
- `apps/ci/apple_config.py` scans only config files under `apps/` and Swift
  sources, not Markdown, so docs may name iCloud. No script checks
  `LIVE-CHECKLIST.md` headings. No check enforces the em-dash rule; the
  verifier greps.
- `apps/README.md` says "To run on a device or ship to TestFlight, follow
  `APPLE-SETUP.md`". It gains a link to `RELEASE.md` (section 8).

### 2.4 Methods weighed for "no traffic to any host but earmark"

- **App Privacy Report (chosen).** Built into iOS. It records per app (by
  bundle id) every domain reached over seven days, so it covers the whole
  sitting, both builds (same bundle id) and background moments. It needs no
  extra software, no extra certificate authority on the phone and no cable.
  It exports to NDJSON that a stdlib Python line on the Mac can filter.
  Limit: it reports domains, not packets, and Apple does not say whether
  background-session uploads are attributed to the app. Any domain other
  than earmark's fails the item; earmark's hit count is not judged.
- **rvictl packet capture through the Mac.** Captures the whole phone, not
  one app, so iOS's own traffic to Apple has to be told apart by hand. With
  WireGuard on demand, the app's traffic is inside the tunnel and shows only
  as the WireGuard endpoint. Needs the cable and Xcode's tools for the whole
  sitting. Rejected.
- **A local proxy (an iPhone profile pointing at a proxy on the Mac).**
  Needs third-party software on the Mac and, to see HTTPS, another trusted
  certificate authority on the phone, which `APPLE-SETUP.md` tells the
  operator not to install. A proxy also changes the path the app's traffic
  takes. Rejected.

### 2.5 Not checkable here

Everything on a device, in Xcode, in App Store Connect or in TestFlight. The
runbook and checklist are planned from Apple's documentation fetched today
(2.1); exact button labels in Xcode 27, App Store Connect and the TestFlight
app may differ slightly, and the runbook says to look for the nearest
equivalent, as `APPLE-SETUP.md` already does.

## 3. Files

| File | Change |
|---|---|
| `apps/RELEASE.md` | New. The TestFlight runbook for the iPhone app (section 4.1). |
| `apps/LIVE-CHECKLIST.md` | Rewritten top: new intro, the iPhone sitting (4.2), the Mac section (4.3). The "Step 18" and "Gates G1 and G2" sections are kept verbatim. The old per-step sections 02 to 16a are removed; every item moved (mapping in 4.4). |
| `apps/APPLE-SETUP.md` | Edited (4.5). |
| `README.md` | Edited (4.6). |
| `apps/README.md` | One sentence: the TestFlight route is `RELEASE.md` (4.6). |
| `apps/DESIGN.md` | One risk bullet in section 7 ("Backup exclusion is guidance, not a guarantee"), already made by the planner (section 8). The implementer does not edit it. |
| `apps/steps/17-iphone-milestone.md` | This plan. |
| `apps/PLAN.md` | A one-line wording fix in 16a's acceptance, approved by the orchestrator before this step began. The implementer does not edit it. |

Nothing else changes: no file under `apps/EarshotCore`, `apps/Shared`,
`apps/iOS`, `apps/macOS`, `apps/ci`, `bin`, `python`, `tests`, `etc`,
`.github`, and not `apps/PLAN.md` beyond the one line above (the orchestrator marks the step done; G4
stays `waiting`).

## 4. Interfaces

These are documents. This section fixes their structure and the content the
verifier will look for. Wording may be improved; facts, commands, order and
expected results may not change. Prose rules: plain and direct, no
em-dashes, no real hostname, address, token or person's name (use
`<earmark-host>`, `earmark.example.invalid`, `Alex`, `alex-phone`).

### 4.1 `apps/RELEASE.md`

Title `# Release runbook`. Sections, in order:

1. **Intro.** earshot is installed through TestFlight (decision 6). This file
   covers the iPhone app; step 23 adds the Mac app. Prerequisites:
   `APPLE-SETUP.md` sections 1 to 4 and `apps/README.md`'s one-time config.
2. **What Apple receives.** A table or list, exactly these facts:
   - Your Apple Account and developer team (enrollment: legal name, contact
     details, payment).
   - The iPhone's identifiers when Xcode registers it for development
     (device ID/UDID, model, the name you gave the phone; Xcode's automatic
     signing does this on the first run from Xcode). Rename the phone first
     if its name has a family member's name you would rather not share.
   - The app record: the name, bundle ID, SKU and primary language you
     enter.
   - The uploaded build: the app binary, its `Info.plist` (bundle ID,
     version, the microphone usage text), entitlements and privacy manifest.
     Symbols are not uploaded (the box is unticked, 4.1 step 5). The binary
     holds no earmark address and no token: both are typed in on the phone.
   - TestFlight's tester data: each tester's name and email, which builds
     they installed, device model and OS, session and crash counts, and any
     feedback they choose to send. A TestFlight feedback screenshot sends
     whatever is on screen; do not send one of a meeting.
   - **Never**: audio, transcripts, notes, summaries, titles, the glossary,
     the earmark address or the token. earshot contacts no host but earmark;
     checklist item 47 proves it on your phone.
   - One line on backups: earshot keeps its meetings and settings out of
     iCloud and Finder backups and the token in a device-only Keychain item
     (checklist item 41); see `APPLE-SETUP.md` section 7.
3. **Version and build numbers.**
   - Version: `MARKETING_VERSION` in `apps/project.yml`
     (`CFBundleShortVersionString`), three integers `major.minor.patch`,
     digits and periods only. Both apps share it. It changes only by a pull
     request to `apps`, when the operator decides; `0.1.0` until then.
   - Build number: `CFBundleVersion`. earshot uses one integer. App Store
     Connect refuses a version and build pair it has seen (iOS), and a Mac
     build number must keep increasing even across versions. earshot's
     rule for both apps: the build number only goes up and is never reused.
   - Xcode sets it at upload: leave **Manage version and build number**
     ticked and Xcode takes the next free number. The repo's
     `CURRENT_PROJECT_VERSION` stays `1` and is never edited for a release.
     TestFlight then shows `0.1.0 (N)`.
   - If an upload is refused for a build number already used, the box was
     unticked: archive again and leave it ticked.
4. **Once: the app record and your tester group.**
   1. App Store Connect (appstoreconnect.apple.com) > Business: sign the
      latest agreement if one is waiting (the Account Holder must).
   2. Run the iPhone app once from Xcode on your phone (APPLE-SETUP 4), so
      the bundle ID `<prefix>.earshot.ios` is registered. Skip this if it is
      already registered; in the checklist sitting, do it after item 5, since
      it installs the current build over any old one.
   3. Apps > + > New App: platform iOS; name `earshot` (names are unique per
      account and across the store; if refused, use e.g. `earshot (Alex)`;
      the name under the icon comes from the app, not from this record);
      primary language; bundle ID `<prefix>.earshot.ios`; SKU `earshot-ios`;
      user access Full. Create. Creating a record publishes nothing.
   4. Apps > earshot > TestFlight > + next to Internal Testing; name the
      group (e.g. `Me`); tick Enable automatic distribution; Create; Invite
      Testers; tick yourself; Add.
5. **Each release: archive and upload.**
   1. On the Mac, on the commit to release (the `apps` branch), run
      `make check` and `make check-apple`; both must pass.
   2. `make apple-project`, open `apps/Earshot.xcodeproj`.
   3. Scheme `EarshotiOS`, run destination **Any iOS Device (arm64)**.
   4. **Product > Archive**. The Organizer opens on the new archive (or
      **Window > Organizer** > Archives).
   5. Select it, **Distribute App** > **Custom** > **App Store Connect** >
      **Upload**. Options: **Upload your app's symbols** off; **Manage
      version and build number** on; **TestFlight internal testing only**
      on; Strip Swift symbols as offered. Signing: **Automatically manage
      signing**. Review, **Upload**. (The preset **TestFlight Internal Only**
      is an alternative, but Custom shows each box, so symbols can be left
      out.)
   6. Wait for the email that processing is complete (minutes to an hour).
      App Store Connect > earshot > TestFlight lists the build. No
      export compliance question appears, because `Info.plist` declares
      `ITSAppUsesNonExemptEncryption` NO (earshot uses only HTTPS from the
      system).
   7. With automatic distribution, the build goes to your group. Otherwise
      add it to the group by hand.
   Note: the TestFlight build is a Release build. The DEBUG-only parts used
   by some checks (launch arguments, the "Testing (Debug build)" switch,
   test fakes) are not in it, which is why part A of the checklist uses the
   Xcode build.
6. **Install as an internal tester.**
   1. On the iPhone install **TestFlight** from the App Store and sign in
      with the same Apple Account.
   2. Open TestFlight (or the invitation email's View in TestFlight). Accept
      earshot, then **Install**. A later build shows **Update**; meetings and
      settings are kept across updates.
   3. A build stops opening 90 days after upload. TestFlight shows the days
      left. Upload a new build before then.
   4. Deleting the app and installing again starts fresh (setup screen,
      permission prompts). The token may survive in the Keychain; setup asks
      for it anyway.
7. **Troubleshooting**, short: Archive greyed out (pick Any iOS Device, not a
   simulator); no team or "no accounts" (Xcode > Settings > Apple Accounts);
   build number refused (3); app name refused (4.3); build stuck in
   processing (wait for the email; check the account's agreements).
8. **The Mac app.** One line: step 23 adds it here; its record needs a
   different name in the same account.
9. **Gate G4.** "Gate G4 is yours: run the iPhone sitting in `LIVE-CHECKLIST.md`,
   which installs the builds it needs, and report back as it asks." Link to
   `LIVE-CHECKLIST.md#iphone-gate-g4`.

### 4.2 `apps/LIVE-CHECKLIST.md`: intro and the iPhone sitting

New intro (replaces the current one): what the file is; the operator runs a
section at its gate (G3, G4, G5 in `apps/PLAN.md`); each item is an action
and the expected result (`→`); "Covers:" names the earlier check IDs (D, R,
U, L, S from steps 11 to 16, P from step 16a; "step NN" for older items),
so each can be traced to its plan in `apps/steps/`. Sub-bullets and code
blocks inside an item are indented under its `- [ ]` line (item 5 has
both), so only item lines start at the left margin.

Then `## iPhone (gate G4)` with this structure and these items, in this
order. Items are numbered 1 to 47 across parts. Each item is a `- [ ]` line
with the number in bold, the action, `→`, the expected result, and a
`Covers:` tag. Quoted app texts must be exact (from 2.3 or the earlier
plans).

**Header paragraph.** About 8.5 hours on one day, including a 2-hour
recording (part D) during which the phone is not used; parts must run in
order. Needs: the Mac with Xcode and the repo, the iPhone with a cable, the
Spark, a second phone that can call this one, wired headphones and AirPods,
a podcast or video on another device for talk, and this sentence to read
aloud where asked: "The notes are at www.example.com and
example.com/notes." Watch earmark's request log on the Spark throughout
(POST, GET and DELETE lines are how several items are judged). Part A uses
the Xcode (Debug) build because it needs device test runs, DEBUG-only hooks
or the container; parts B to I use the TestFlight build. Meeting titles
named below ("Address test" and so on) are used by later items.

`### Before the sitting (about 30 minutes)`

1. Mac: `apps/local.xcconfig` set (bundle id prefix, team),
   `make apple-project`, `make check-apple`. → ends with `check-apple: OK`.
   Covers: step 10.
2. `RELEASE.md` section 3 (the app record and tester group) must be done before item 15, which needs the group. Do its step 1 now. Its step 2 (run once from Xcode) must wait until after item 5, because it installs the current build; item 7 does it, so skip it unless the bundle ID is still unregistered after item 7. Do steps 3 and 4 after item 7 if not done (an upload also creates the app record if it is missing). Upload a build as `RELEASE.md` section 5 says, now, so Apple processes it
   during part A. → the upload completes; the processing email may come
   later.
3. Spark: earmark 1.3 running with summaries on. `earmark token add
   alex-phone` (any label); keep the token for items 5, 8, 16 and 17 (items 9 and 10 reuse what item 8 entered). Then on the
   Mac `curl -s -H "Authorization: Bearer <token>" https://<earmark-host>/v1/whoami`.
   → a JSON answer with the label `alex-phone` and `api_version` 1.3. Covers: step 09.
4. iPhone: `APPLE-SETUP.md` sections 3 and 6 done (paired, Developer Mode,
   WireGuard On-Demand, your CA trusted). Do not delete earshot yet if it is
   on the phone (item 5 decides). Settings > Privacy & Security > App
   Privacy Report > Turn On App Privacy Report (if it is already on, leave
   it). Install TestFlight. → App Privacy Report shows it is recording.

`### A. The Xcode build (about 1.5 hours, cable connected)`

5. **Update over a build from before step 16a.** Decide which case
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
   (if `--source` needs another form, `xcrun devicectl help device copy
   from` says). → the first copy reports that the file does not exist, or
   `grep` prints nothing (no key starting `earshot.` is left in the
   preferences plist); the last line prints
   `['earshot.server-url', 'earshot.settings']` (so no token is in the
   file). Then delete earshot from the phone, so item 7 starts at setup.
   Covers: P2.
6. In Xcode pick scheme EarshotiOS and your iPhone, press Cmd-U. → all tests
   pass; none of these is skipped: `KeychainItemTests`, the three
   `DeviceFileProtectionTests` (including
   `protectFolderSetsUntilFirstUnlock` and
   `newFileTakesFolderProtectionClass`),
   `recordingFolderIsProtectedUntilFirstUnlock`, the six
   `SharingWiringTests`, and `PhonePreferencesTests`
   (`migratesSuiteIntoExcludedFile`, `folderIsProtectedUntilFirstUnlock`,
   `appDefaultsHoldNoEarshotKeys`). Covers: D1, R6, S5 (tests), U10, P1,
   step 05.
7. Press Cmd-R. → earshot installs under your team, is labelled "earshot"
   under the icon, and opens on the setup screen. Covers: step 10.
8. Turn on Airplane Mode. Enter the earmark URL and the item 3 token, tap
   Check. → "Could not reach earmark at this address. Check the address, and
   that WireGuard or the home network is connected." Turn Airplane Mode off.
   Covers: step 09.
9. Settings > General > About > Certificate Trust Settings: turn off full
   trust for your CA. In earshot tap Check. → "The secure connection
   failed. Check that the certificate profile from the operator is installed
   and trusted on this device." Turn full trust back on. Covers: step 09.
10. Tap Check, then Save. → "earmark accepted the address and the token.",
    then the main screen: a title field, Record, "No recordings yet." and a
    Settings button. Open Settings, set your name to Alex, Save (setup's Save
    writes only the earmark address; a Settings save writes the rest, so item
    12 can see both). → Settings shows Alex. Covers: D3, P2 (container).
11. Low storage. Product > Scheme > Edit Scheme > Run > Arguments: add
    `-earshot.debug.free-bytes 150000000`, Cmd-R, tap Record (allow the
    microphone). → "There is not enough free space to record. Free at least
    200 MB and try again." and no new row. Replace the argument with
    `-earshot.debug.free-bytes-after-start 40000000`, Cmd-R, Record and
    talk. → within about 10 s: "The recording stopped because storage is
    almost full. What was recorded is saved." and the meeting is listed with
    its audio. The Stop brings up the notification permission prompt: tap Allow, so items 12 and 13 are not interrupted (item 14 deletes this build, so the answer does not carry over). Remove the argument and press Cmd-R, because the override is read once at launch and would stop item 12's recording after about 10 s. Covers: R5.
12. Files, settings file and outgoing shares. Record 30 s, Stop, wait for
    Done. On the Mac:
    `xcrun devicectl device info files --device <iPhone name> --domain-type appDataContainer --domain-identifier <prefix>.earshot.ios`
    (if it lists only the top level, `xcrun devicectl help device info files`
    names the option for a subfolder). → the meeting's folder under
    `Library/Application Support/Meetings/` holds `far_remote.flac`,
    `meeting.json`, `transcript.json` and `transcript.md`, and no
    `far_remote.wav` or `.earshot-recording`;
    `Library/Application Support/Settings/preferences.json` is listed. Run
    item 5's four commands. → the same results as item 5 expects. Then
    Share > Send to earshot on a Mac, and with the sheet open list again. →
    `tmp/Outgoing/<UUID>/` holds the `.earshotmeeting` file. Cancel and
    list. → `tmp/Outgoing` is empty. Share again, AirDrop to your Mac, wait
    for Sent, list. → empty. Covers: S5, R2 (files), P2 (container).
13. Relaunch after earshot quits during an upload. In Xcode press Stop
    (Cmd-.), then open earshot from the Home screen (under Xcode's debugger
    iOS never suspends or ends the app, so this item must not run from
    Xcode). In earshot's Settings > Testing (Debug build) turn on "Quit 2
    seconds after the next upload starts". Turn Wi-Fi off so the upload goes
    over cellular and is slow. On the Mac open Console, select the iPhone,
    search for subsystem `earshot`, choose Action > Include Info Messages,
    and start streaming. Record 30 minutes (check for item 2's email
    meanwhile) and Stop. → about 2 s after the row shows Uploading, earshot
    closes, and Console shows "debug exit: quitting after an upload
    started". Do not open earshot. Wait until earmark's log shows that
    upload's POST finished, then 1 more minute. → Console shows "background
    upload events arrived" from earshot (iOS relaunched it in the
    background). Open earshot from the Home screen. → the row is Waiting,
    Transcribing or Done, never Uploading from 0%; earmark's log has one
    POST /v1/transcriptions for it; Settings shows the switch off. Turn
    Wi-Fi on. Covers: U9.
14. Delete earshot from the phone. → gone (this also resets its microphone
    and notification permissions for part B).

`### B. The TestFlight build, first run (about 20 minutes)`

15. When item 2's build has processed: TestFlight > earshot > Install. →
    TestFlight shows version 0.1.0 and the build number Xcode assigned; the
    Home screen label is "earshot". If the build is not offered, add it to the tester group by hand (`RELEASE.md` section 5 step 7). Covers: RELEASE.
16. Open earshot. → the setup screen. Enter the URL and the item 3 token,
    tap Check. → "earmark accepted the address and the token." No "Save
    Password" prompt and no password AutoFill on the token field at any
    point. Save. → the main screen with Settings. Swipe earshot away and
    reopen. → the main screen, not setup. Covers: D4, D3.
17. Settings. → "A token is stored on this device." and no token text, and
    no "Testing (Debug build)" section anywhere in Settings. Replace with a
    wrong token, Check. → "earmark did not accept this token. Check it, or
    ask the operator for a new one." and Save stays off. Enter the right
    token, Check, Save. Set your name, set the language you will speak,
    leave retention at 14, Save, swipe earshot away, reopen Settings. → the
    values are kept. Covers: D5, P3.

`### C. Recording and transcription (about 1.5 hours)`

18. Title "Address test", tap Record. → the microphone prompt shows
    "earshot records the room through the microphone so your meeting can be
    transcribed." Tap Don't Allow. → "earshot is not allowed to use the
    microphone. Tap Open Settings and turn on Microphone." with Open
    Settings, which opens earshot's page in Settings. Turn Microphone on.
    iOS restarts earshot when a privacy permission changes, so on return the
    title field is empty: type "Address test" again, tap Record. → recording starts. Turn Wi-Fi off. Read the
    address sentence and talk for a minute, Stop. → a notification prompt;
    tap Allow. The row shows Uploading with a rising percentage, then
    Waiting or Transcribing, then Done, with no tap. earmark's log shows one
    POST /v1/transcriptions answered 202, GETs of the job, the transcript
    GET and a DELETE. Turn Wi-Fi on. Covers: R1, U1, U6 (allow), step 02.
19. Title "Banner test", record 30 s, Stop, and stay in earshot. → a banner "Transcript ready", "A
    recording has been transcribed. Open earshot to read it.", no title.
    The title field keeps the last title until earshot is swiped away, so
    type a new one each time: title it "Lock test", record 30 s, Stop, lock
    at once. → the same notification on the lock
    screen if the transcript finished within iOS's grace time, otherwise
    when earshot is next opened. Settings > Notifications > earshot off,
    title it "Silent test", record 30 s, Stop. → no notification; the row reaches Done. Turn
    notifications back on. Covers: U6.
20. Open "Address test". → each transcript line shows `[HH:MM:SS]` and the
    text, which matches what you said; long-press selects a range and Copy
    works; the web address is plain text, not a link. Covers: U7, step 02.
21. Title "Pause test". Record 30 s, Pause for 30 s (elapsed stops), Resume
    for 30 s, Stop. → one meeting of about 1:00. Covers: R8 (its audio is
    checked in item 39).
22. Clear the title field (it keeps the last title, "Pause test"), so the meeting is untitled. Record, and during it plug in and remove wired
    headphones, then connect and disconnect AirPods, talking near the phone.
    Stop after 2 minutes. → the recording kept going (at most a short gap);
    the transcript has your words, so the phone's mic was used. Covers: R7.
23. Interrupting calls. Title it "Call test". With earshot on screen recording, call the phone
    from the other phone, answer, talk 30 s, hang up. → recording resumes on
    its own. Then record, lock, call, answer, talk 30 s, hang up, wait 30 s,
    unlock, open earshot. → one meeting; note whether elapsed grew while
    locked (resumed by itself) or only once opened (iOS refused a background
    restart): either passes, report which. Set Settings > Apps > Phone >
    Incoming Calls to Banner, record, call, decline. → the recording does
    not pause. Covers: R3.
24. Title "Kill test". Record 1 minute, swipe earshot away, reopen. → "A
    recording that was cut short when earshot closed has been saved." and
    the meeting listed with about 1:00. Covers: R4 (its files are checked in
    item 39).
25. Stop earmark on the Spark, with the phone's network up (a background
    upload waits for a network that is down, so Airplane Mode would leave
    the row at Uploading). First wait until every earlier row is Done. Record 30 s, Stop. → "Waiting for earmark. earshot
    tries again when you open it." Start earmark again, leave earshot, open
    it. → it uploads and reaches Done, and the row's duration matches what was recorded (about 0:30). Covers: U3.
26. Record 20 minutes, Stop; while the row says Uploading, swipe earshot
    away and reopen. → Uploading again from 0%. When it says Transcribing,
    swipe it away again, wait 2 minutes, reopen. → Done, with no new upload.
    earmark's log shows one POST /v1/transcriptions answered 202 for it
    (the cut-off first transfer never completes), GETs for the same job id
    after the second reopen, and a DELETE. If Transcribing was too short to
    catch, repeat the second half with a longer recording. Covers: U4, U5.
27. Record 5 minutes, Stop, and delete the meeting (swipe, Delete, confirm)
    while it says Uploading or Transcribing. → it disappears at once. When
    earmark has finished the job, open earshot again. → earmark's log shows
    a DELETE answered 409 while the job ran, then one answered 200; no job
    is left. Covers: L7.

`### D. The long recording (about 2.5 hours)`

28. Title "Long test", Record, lock the phone, leave it 2 hours where it
    hears talk. Unlock, open earshot. → still recording, about 2:00:00, the
    meter moves. Stop. → "Saving" briefly, then the row with the title, the
    date and about 2:00:00. Lock the phone at once, wait 5 minutes, unlock,
    open earshot. → Transcribing or Done, without a second upload (one POST
    for it). Covers: R2, U2.
29. When "Long test" is Done: Summary, Summarize; while it says Summarizing,
    swipe earshot away, wait a minute, reopen. → the summary arrives;
    earmark's log has one POST /v1/summaries for it, or a second that
    returned the same job (deduplicated within 10 minutes). Covers: L8.
30. Share "Long test", Send to earshot on a Mac with Include audio on,
    AirDrop to your Mac. → a progress state while it prepares, then Sent. On
    the Mac:
    `cd ~/Downloads && unzip -t <folder>.earshotmeeting && unzip -o -d /tmp/earshot-check <folder>.earshotmeeting`,
    then `afinfo /tmp/earshot-check/<folder>/far_remote.flac` and
    `grep -E '"(mode|stop_reason)"' /tmp/earshot-check/<folder>/meeting.json`.
    → no errors; flac, 1 ch, 16000 Hz, about 7200 s; mode `in-person`,
    stop_reason `manual`; no `far_remote.wav` in the archive. (That `tmp/Outgoing` is empty
    afterwards is read in item 12 on the Xcode build; a TestFlight build's
    container cannot be read, so it is not repeated here.) Covers: S9, R2
    (audio).

`### E. Library and summaries (about 30 minutes)`

31. Open earshot from the app switcher closed. → within about a second, the
    list shows every meeting newest first, each with title, date, duration
    and status; the untitled meetings (item 22 and the ones recorded after item 24) show their folder names. Covers:
    L1, step 06.
32. Open "Address test", Summary, Summarize, go back to the list. → the row
    shows "Sending for a summary", then "Summary waiting" or "Summarizing",
    then "Summarized"; Summary shows the notes with the "generated by
    earshot" line; the web address and any `[text](url)` are plain text,
    tapping does nothing, long-press selects and Copy works; earmark's log
    shows the summary job's DELETE. Covers: L3, L4, step 03.
33. Search a word said only in one meeting, then a word only in "Long
    test"'s summary. → each time that meeting with the matching line;
    clearing the field brings the list back. Covers: L2.
34. On the Spark set `EARMARK_LLM_BACKEND=none` and restart earmark. Summarize
    a transcribed meeting with no summary. → "Summary failed: Summaries are
    not set up on earmark.", "earmark said: " with earmark's text, and the
    hint; no retry loop. Swipe earshot away, reopen. → the same failure;
    earmark's log shows nothing new until Summarize is tapped again. Restore
    the backend and restart earmark. Covers: L5, step 03.
35. Swipe the "Banner test" meeting (item 19; the only one with that title), Rename, new title, Save. → the row shows it.
    Swipe it, Delete. → a confirmation; Cancel keeps it. Delete. → removed.
    Its jobs were already deleted when its transcript arrived, so earmark's
    log shows no request for it, or a DELETE answered 200 or 404 if one was
    still recorded. Covers: L6.

`### F. Sharing and the backup check (about 45 minutes)`

36. Open both share choices on "Address test". → AirDrop and Save to Files
    are offered; Mail, Messages, Copy, Print, Markup, Books, SharePlay,
    Reading List, Save Image and any social service are not; no row of
    suggested people; the notice "Choose AirDrop or Save to Files. Other
    apps can send it off this iPhone." is shown. Third-party apps or Notes
    may appear in the app row (the documented limit). Covers: S4.
37. Share "Address test", Send to earshot on a Mac, Include audio on,
    AirDrop to your Mac. → `unzip -t` reports no errors and lists
    `meeting.json`, `transcript.json`, `transcript.md`, `notes.md` and
    `far_remote.flac` under one folder. Covers: S1.
38. The same with Include audio off. → no audio file, a few KB to a few
    hundred KB. Covers: S2.
39. AirDrop "Pause test" and "Kill test" with audio and extract both as in
    item 30. → `afplay` of Pause test's `far_remote.flac` lasts about 1:00
    with no paused part; `afinfo` reads Kill test's `far_remote.flac`, and
    its `meeting.json` has stop_reason `interrupted`. Covers: R8, R4.
40. Share "Address test" > Share as text > Save to Files > On My iPhone >
    Save; then Send to earshot on a Mac > Save to Files > On My iPhone. →
    Files shows `<folder>-transcript.md`, `<folder>-notes.md` and the
    bundle; the Markdown opens with the same text as the meeting screen; the
    bundle's size matches item 37's. Covers: S3.

41. **Meetings and settings absent from an iCloud backup.** If this iPhone
    uses iCloud Backup: on Wi-Fi, Settings > [your name] > iCloud > iCloud
    Backup > Back Up Now, and wait until it ends, so the backup includes
    this sitting. Then Settings > [your name] > iCloud > Storage (or Manage
    Account Storage) > Backups > this iPhone. → earshot is absent from the
    list, or its entry is well under 1 MB, while Settings > General >
    iPhone Storage > earshot shows Documents & Data well over 50 MB. The
    list shows sizes only, and `preferences.json` is a few hundred bytes, so
    its absence rests on this figure together with item 6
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

`### G. Audio retention, with the clock moved (about 20 minutes)`

42. Turn the WireGuard tunnel off and its On-Demand off, then Airplane Mode
    on. Keep them so until item 45. Reason, in one sentence: WireGuard's
    server refuses handshakes older than one it has seen, so a handshake
    made with the clock ahead would lock the phone out after the clock is
    restored.
43. earshot Settings: retention 0, Save. Settings > General > Date & Time:
    Set Automatically off, date 2 days ahead. Open earshot. → no row shows
    "Audio removed". Covers: S8.
44. Record 30 s, Stop. → "Uploading" with no percentage, or "Waiting for earmark. earshot tries again when you open it." (offline, a background upload waits). Settings: retention 1,
    Save. Date 30 days ahead. Leave earshot and open it. → every transcribed
    meeting shows "Audio removed" and the new one does not; transcripts and
    summaries open unchanged; Share on an "Audio removed" meeting shows
    "Audio removed" instead of the Include audio switch. Covers: S6, S7.
45. Set the date back to today by hand, then Set Automatically on, Airplane
    Mode off, WireGuard On-Demand on. Open earshot, so the waiting meeting retries ("Waiting for earmark" retries when the app is opened). → it uploads and
    reaches Done. AirDrop one "Audio removed" meeting's bundle; `unzip -l`
    lists no audio file. Set retention back to 14. If WireGuard will not
    connect, restart the tunnel on the server. Covers: S7, S6.

`### H. A revoked token (about 10 minutes)`

46. On the Spark `earmark token revoke alex-phone` (this also deletes that
    token's jobs, which is why it comes last). Record 30 s, Stop. → earshot
    shows the token screen: "earmark no longer accepts the stored token.
    Enter a new one from the operator." Enter the revoked token, Check. →
    "earmark did not accept this token. Check it, or ask the operator for a
    new one." `earmark token add alex-phone-2`, enter it, Check, Save. → the
    meeting uploads and reaches Done. Covers: U8, step 09, step 12 (401).

`### I. Privacy evidence (about 30 minutes)`

47. **No host but earmark.** Settings > Privacy & Security > App Privacy
    Report > earshot. → under network activity only `<earmark-host>`;
    under data and sensor access only Microphone. Then Share the report,
    AirDrop it to the Mac, and run:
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
    not be counted under earshot; that is expected.) Covers: brief.
`### Report back` (after item 47): for each item, pass or fail and what you
saw, with a screenshot of any unexpected message; item 5's case ("first
install" or the update was run); item 23's resume case; item 15's version
and build; item 47's output; item 41's figure or "iCloud Backup off".
Replace any personal name in device names or labels with "Alex".

`### Passing G4`: every item passes. Item 5 passes as "first install" when
no build from before step 16a was on the phone; item 23 passes with either
resume case. Then G4 is done; the operator (or the main session) flips it
in `apps/PLAN.md`. Final sentence: "Gate G4 is yours."

### 4.3 `apps/LIVE-CHECKLIST.md`: the Mac section

`## Mac (gate G5)` after the iPhone section, with the sentence "Collected as
steps merge; step 23 orders them into one sitting." Then these items moved
verbatim from the current file except where noted:

- step 06 item 1 (Mac library on `~/Notes/meetings`, "(At step 21.)").
- step 08 items 1 and 2.
- step 09: "With WireGuard off and away from home, tap Check" and the
  revoked-token half of item 3, reworded for the Mac setup check (drop "with
  that person's label and API version 1.3", which no screen shows until
  step 24).
- step 10 items 1 and 2, and item 4 changed to "(Done in the iPhone sitting's
  item 1; repeat if the code changed.)".
- step 11 D2.
- step 12 D6, D7, D8.
- D3's Mac half: "the setup check is accepted on the Mac" is D6; no separate
  line.

Then the existing `## Step 18: Mac capture spike (gate G3)` section and the
`## Gates G1 and G2: earmark 1.2 and 1.3 on the Spark` section, byte for
byte unchanged.

### 4.4 Where every earlier item went

| Earlier item | Now | Change |
|---|---|---|
| step 02 #1 | 18, 20 | Merged into the first real upload and the transcript screen. |
| step 03 #1, #2 | 32, 34 | Merged into L3 and L5. |
| step 05 #1 | 6 | Merged into D1. |
| step 06 #1 | Mac | Unchanged. |
| step 06 #2 (iPhone speed "through the chosen folder's bookmark") | 31 | The iPhone has no chosen folder or bookmark (step 13 keeps meetings in Application Support); speed kept, bookmark removed. |
| step 08 #1, #2 | Mac | Unchanged. |
| step 09 #1 (TLS without the CA) | 9 | Trust switched off instead of removing the profile. |
| step 09 #2 (could not reach) | 8; Mac | Airplane Mode instead of "WireGuard off and away from home". |
| step 09 #3 (accepted with label and 1.3; revoked) | 3, 46; Mac | No screen shows the label or version (step 12 decision 8, step 24), so that part moves to the `whoami` call in item 3. |
| step 10 #1, #2 | Mac | Unchanged. |
| step 10 #3 | 7, 15 | Unchanged in substance. |
| step 10 #4 | 1 | Moved to the start. |
| D1 | 6 | Test names updated. |
| D2 | Mac | Unchanged. |
| D3 | 10, 16; Mac (D6) | Merged. |
| D4, D5 | 16, 17 | "earshot is set up." is gone from the iPhone; the main screen is described as it is now. |
| D6, D7, D8 | Mac | Unchanged. |
| R1 | 18 | Merged with U1. |
| R2 | 28, 12, 30 | "Window > Devices and Simulators > Download Container" removed (no such menu, and a TestFlight app's container cannot be read): files checked on the Xcode build (12), audio and `meeting.json` through the AirDropped bundle (30). |
| R3 | 23 | Settings path written out. |
| R4 | 24, 39 | Container download replaced by the bundle. |
| R5 | 11 | Scheme path written out. |
| R6 | 6 | Merged into one Cmd-U run. |
| R7 | 22 | Unchanged. |
| R8 | 21, 39 | `afplay` through the bundle. |
| U1 | 18 | Merged with R1. |
| U2 | 28 | Merged into the long recording. |
| U3 | 25 | Earmark stopped on the Spark (not Airplane Mode: a background upload waits for connectivity). |
| U4, U5 | 26 | One 20-minute recording for both. |
| U6 | 18, 19 | Unchanged in substance. |
| U7 | 20 | Unchanged. |
| U8 | 46 | Merged with step 09's revoked token. |
| U9 (16a's text) | 13 | Unchanged in substance. Placed after item 12 on the same Xcode build, so "run a Debug build from Xcode once" is already done; Console search and the debug exit log line written out. |
| U10 | 6, 41 | The method "Files via Xcode container download" cannot show a data protection class (a copy on the Mac has none). Covered by the device tests of the same helper and by the backup check. |
| L1 | 31 | With step 06's speed. |
| L2 | 33 | Unchanged. |
| L3, L4 | 32 | Merged. |
| L5 | 34 | Unchanged. |
| L6 | 35 | "earmark's log shows the DELETE of its jobs" corrected: a Done meeting has no job left to delete. |
| L7 | 27 | Unchanged. |
| L8 | 29 | On the long recording. |
| S1 | 37 | Unchanged. |
| S2 | 38 | Unchanged. |
| S3 | 40 | Unchanged. |
| S4 | 36 | Unchanged. |
| S5 | 6, 12 | "Xcode, Devices, the app, Download Container" replaced by `xcrun devicectl`. |
| S6, S7 | 44, 45 | Merged; clock moved only offline with WireGuard off. |
| S8 | 43 | Runs first, while audio is still there. |
| S9 | 30 | On the long recording. |
| P1 | 6 | Merged into the one Cmd-U run, with the other `PhonePreferencesTests`. |
| P2 | 5, 12, 41 | "Download Container" replaced by `xcrun devicectl device copy from`. The update half runs only when a build from before 16a is on the phone; otherwise "first install" (5.7). The container half also runs on every fresh Xcode install (12). |
| P3 | 17 | Merged into the TestFlight build's Settings check; the section's full title "Testing (Debug build)" is used. |
| step 12 "401 during use" | 46 | Merged with U8. |

### 4.5 `apps/APPLE-SETUP.md`

- **Intro.** Replace the sentence about what Apple sees with: Apple sees your
  Apple Account, your devices' identifiers when you register them, and the
  app binary you upload to TestFlight; never audio, transcripts or notes;
  details in `RELEASE.md`, "What Apple receives".
- **2.2** "Xcode > Settings > Accounts" becomes "Xcode > Settings > Apple
  Accounts (Accounts in older Xcode)".
- **3.2** Replace "In Xcode: Window > Devices and Simulators" with: open
  Device Hub: the run destination menu > **Manage Devices…**, or **Xcode >
  Open Developer Tool > Device Hub**. In Xcode 26: **Shift-Command-2**, or
  **Product > Destination > Manage Run Destinations…**. Select the phone and
  click **Pair** if shown. The words "Window > Devices and Simulators" do not
  appear anywhere in the file.
- **3.4** Replace "tick Connect via network" with: after pairing by cable,
  Xcode can run on the phone over Wi-Fi on the same network; wireless
  pairing without a cable needs iOS 27 or later (Device Hub > + > Pair
  Nearby Device…).
- **4.4** Unchanged, plus one sentence: the first run from Xcode registers
  the phone with Apple (its identifiers; see `RELEASE.md`).
- **5** Retitle "TestFlight". earshot is installed through TestFlight
  (decision 6); `RELEASE.md` has the steps. Running from Xcode is for
  development and for the checks in part A of the checklist. Builds expire
  after 90 days. Remove "Not needed for one person" and "start there".
- **6** Unchanged, except point 2 says the trust switch is the one the
  checklist's item 9 turns off and on.
- **7** Replace the share sheet sentence ("The share sheet also offers Mail,
  Messages and iCloud Drive...") with: the share sheet offers AirDrop and
  Save to Files only (earshot hides the rest it can); in Save to Files choose
  On My iPhone, not iCloud Drive; other apps' share extensions may still
  appear and can send a file off the phone. Add: earshot keeps its meetings
  and its settings (the earmark address, your name, the glossary) in folders
  marked to stay out of iCloud and Finder backups, and the token in a
  device-only Keychain item; checklist item 41 checks the backup. A file
  saved to Files or another app is that app's to back up.

### 4.6 `README.md` and `apps/README.md`

`README.md`:

- After the opening paragraphs and before "## How it works", a section
  `## The iPhone app` (a few short paragraphs): it records a room on the
  iPhone's microphone (it keeps recording locked, through calls and app
  switches), uploads automatically to your earmark over WireGuard when
  recording stops, shows the transcript, makes a summary when you tap
  Summarize, searches, renames and deletes meetings, and sends a meeting to
  a Mac by AirDrop or Save to Files (a `.earshotmeeting` bundle or
  Markdown). Audio is deleted from the phone after a set number of days (14
  by default); transcripts and notes stay. Each person has their own earmark
  token. It contacts no host but earmark: no iCloud, analytics or crash
  reporting. It is installed through TestFlight; iOS 26 or later. The Mac
  app is being built and will replace the command-line tool (which keeps
  working until then).
- Links, as a short list: `apps/README.md` (building the apps),
  `apps/APPLE-SETUP.md` (one-time Apple and iPhone setup),
  `apps/RELEASE.md` (TestFlight), `apps/LIVE-CHECKLIST.md` (device checks),
  `apps/DESIGN.md` (design and privacy rules).
- Roadmap: replace "iPhone capture (record on the phone, ingest on the
  Mac)." with "The Mac app (menu-bar recorder and library), which imports
  meetings sent from the iPhone."
- Nothing else in README changes.

`apps/README.md`: "To run on a device or ship to TestFlight, follow
`APPLE-SETUP.md`." becomes "To run on a device, follow `APPLE-SETUP.md`; to
ship through TestFlight, `RELEASE.md`."

## 5. Behaviour and edge cases

### 5.1 Order is load-bearing

- App Privacy Report is turned on before earshot is installed or updated
  (item 4), so the report covers every build and moment.
- Item 5 (the update over a build from before 16a) comes before every other
  Xcode action: Cmd-U (item 6) installs and launches the current app as the
  test host, which would run the migration first and leave nothing for item
  5 to observe as an update.
- Item 5 ends by deleting earshot, so item 7 opens on setup and items 8 to 10
  run on a fresh install.
- Part A runs while Apple processes the upload (item 2), so waiting overlaps.
- Item 13 (U9) runs after item 12 on the same Xcode build, from the Home
  screen, and before item 14 deletes that build: deleting an app is one of
  the things that stop iOS relaunching it in the background (2.1).
- The Xcode build is deleted before the TestFlight install (item 14), so
  permission prompts (R1, U6) and setup (D4) are fresh.
- S8 (retention 0) runs before S6/S7, while audio still exists.
- Audio checks before audio deletion: the iCloud figure (41) and every
  bundle check (30, 37 to 40) come before retention removes audio (44).
- Token revocation (46) is last among earmark checks, because revocation
  deletes that token's jobs on earmark.
- Item 41's figure is only meaningful after the meetings exist and after a
  backup made since (Back Up Now, 2.1).

### 5.2 Meeting names used across items

"Address test" (18; used by 20, 32, 36, 37, 38, 40), "Pause test" (21; 39),
"Kill test" (24; 39), the untitled meeting (22; 31), "Long test" (28; 29,
30, 33). The "Banner test" meeting (19) is the one renamed and deleted (35). The item
3 token is used in items 5, 8, 16 and 17. Keep these cross-references
correct if items are renumbered.

### 5.3 Expected results that changed

- L6 no longer expects a DELETE for a Done meeting (2.3).
- D4's main screen is the recordings screen, not "earshot is set up.".
- Step 09's accepted check no longer expects a label or version on screen.
- No item asks for "Window > Devices and Simulators" or "Download Container"
  (16a's P2 asked for the second; item 5 uses `devicectl device copy from`).
- The iCloud item expects earshot absent or well under 1 MB, not "a few KB
  (its settings)", since 16a moved the settings out of backups.

### 5.4 Things easy to get wrong

- `xcrun devicectl ... --domain-identifier` takes the full bundle id with
  the operator's prefix, `<prefix>.earshot.ios`, and the preferences plist is
  named after it: `Library/Preferences/<prefix>.earshot.ios.plist`.
- `--source "Library/Application Support/Settings/preferences.json"` has a
  space and must be quoted.
- The App Privacy Report snippet matches the bundle id by suffix
  `.earshot.ios` so it works with any prefix; `access` lines identify the app
  under `accessor.identifier`, not `bundleID`.
- `unzip` reads the stored ZIP; extract into `/tmp/earshot-check` on the Mac,
  not into `~/Downloads`, to avoid a second meeting folder appearing there.
- The release must not edit `CURRENT_PROJECT_VERSION` in `project.yml`;
  Xcode sets the build number at upload.
- No item, runbook step or example contains a real hostname, address, token
  or name. `<earmark-host>` and `alex-phone` are placeholders. Item 5's
  token check reads the file's key names, so the token is never typed on a
  command line.
- The Settings section's title is "Testing (Debug build)" exactly (2.3);
  16a's P3 says "Testing", which is the same section.

### 5.5 The clock

Items 42 to 45 change the date only with Airplane Mode on and WireGuard's
tunnel and On-Demand off, and set the date back by hand before turning the
network on. This avoids a WireGuard handshake stamped with a future time
(2.2). TLS is not touched because nothing connects while the clock is moved.
The retention sweep runs on becoming active when a day has passed since this
process's last sweep (DESIGN 4.10), which both date changes satisfy.

### 5.6 U9

Item 13 is 16a's U9 with nothing weakened. It needs the Debug build (the
switch is absent from Release, which item 17 checks as P3) opened from the
Home screen after Xcode's Stop, so it lives in part A. The switch is
one-shot: it is disarmed before the 2-second wait, so the operator sees it
off afterwards, and no later upload in the sitting quits. If item 13 is
repeated, arm the switch again. Item 13's 30-minute recording runs while
Apple processes the item 2 upload, which is why part A is now about 1.5
hours.

### 5.7 P2 and a first install

P2 tests a real update: values written by a build from before step 16a into
`UserDefaults` must survive the update and leave `UserDefaults`. That can
only be seen on a phone that has such a build. Item 5 therefore has three
cases:

- **A build from before 16a is on the phone**: the full item runs, and it
  ends by deleting earshot.
- **A build from 16a or later is on the phone**: it is deleted unread. Its
  `UserDefaults` were already migrated, so there is nothing for P2 to see.
- **No earshot on the phone**: nothing to update.

In the last two cases item 5 is recorded "first install" and passes. The
migration then has nothing to move on this phone, and every later install
(including family phones, step 24) starts from a 16a build, so no phone the
operator manages holds old values. The migration's logic is covered by
16a's EarshotCore tests and by item 6's `migratesSuiteIntoExcludedFile` and
`appDefaultsHoldNoEarshotKeys` on the phone. Item 12 runs P2's container
half (no `earshot.` key in the preferences plist, `preferences.json` holding
exactly the two keys) on every fresh Xcode install, in all three cases.

How to tell a build's age: a Debug build from 16a or later shows a "Testing
(Debug build)" section in Settings; a TestFlight build shows its upload date
in the TestFlight app, and 16a merged on 2026-12-01. Rejected: building the
step 16 commit in a separate worktree just to install it and update over it
(section "Orchestrator decisions", 17).

### 5.8 The settings file and the iCloud backup

The iCloud backup list shows one size per app, not files. Meetings are
well over 50 MB, so their absence shows in the figure; `preferences.json` is
a few hundred bytes and cannot. Item 41 therefore covers the settings file
through three facts the sitting establishes on the same phone:

1. The settings are in `Settings/preferences.json` and none is in the
   preferences plist, which iOS always backs up (items 5 and 12).
2. The code that creates that folder marks it excluded from backup, read
   back on this phone (item 6, `migratesSuiteIntoExcludedFile`).
3. earshot's backup entry, taken after Back Up Now, is absent or well under
   1 MB (item 41).

Apple calls the exclusion guidance, not a guarantee (2.1). That limit
applies equally to the meeting folders and is recorded as a risk in DESIGN
section 7. Rejected: reading a Finder backup's `Manifest.db` file list on
the Mac (decision 18).

## 6. Tests

This step changes documents only. `make check` must still pass unchanged.
Acceptance criteria and how the verifier checks each:

| # | Criterion | Check |
|---|---|---|
| 1 | `apps/RELEASE.md` gives archive, upload and internal-tester install steps using Apple's documented names: Product > Archive, Window > Organizer, Distribute App, Custom, App Store Connect, Upload, "Manage version and build number" (on), "Upload your app's symbols" (off), "TestFlight internal testing only" (on), Automatically manage signing, the internal group with automatic distribution, and the TestFlight app's Install. | Read; `grep -n` for each quoted name. |
| 2 | RELEASE.md states the version rule (three integers, `MARKETING_VERSION`, changed only by pull request), the build rule (one integer, only ever increases, never reused, set by Xcode at upload, `CURRENT_PROJECT_VERSION` not edited), and the 90-day expiry. | Read. |
| 3 | RELEASE.md's "What Apple receives" lists the Apple Account, device identifiers, app record fields, the binary with Info.plist/entitlements/privacy manifest, TestFlight tester data, and says Apple never receives audio, transcripts, notes, summaries, titles, glossary, earmark address or token. | Read. |
| 4 | The iPhone section is one ordered sitting of 47 numbered `- [ ]` items in parts "Before the sitting" and A to I, each with `→` and a `Covers:` tag. | `grep -c` of numbered items in the section; read. |
| 5 | Every ID D1, D3, D4, D5, R1 to R8, U1 to U10, L1 to L8, S1 to S9, P1 to P3 appears in a `Covers:` tag of the iPhone section, and D2, D6, D7, D8 appear in the Mac section. | The loop in section 7. |
| 6 | The items changed per 4.4 are changed: no "Window > Devices and Simulators", no "Download Container", no "through the chosen folder's bookmark" in the iPhone section, no on-screen label/version expectation, L6 without a mandatory DELETE, D4 without "earshot is set up.". | `grep` in section 7; read. |
| 7 | The sitting includes the App Privacy Report check (with the export and the Python filter) and the iCloud backup check, which taps Back Up Now first, expects earshot absent or well under 1 MB, states how `preferences.json` is covered (items 5, 6 and 12), and has the "iCloud Backup off" case. | Read items 41 and 47. |
| 8 | The Mac section holds the Mac items of 4.3, and the Step 18 and Gates G1/G2 sections are unchanged. | `diff` of those sections against `apps` (section 7). |
| 9 | APPLE-SETUP.md never says "Window > Devices and Simulators", gives Manage Devices… / Xcode > Open Developer Tool > Device Hub and Shift-Command-2 / Product > Destination > Manage Run Destinations…, treats TestFlight as the install route with a link to RELEASE.md, describes the share sheet as AirDrop and Save to Files, and says meetings and settings are kept out of backups (not that settings are in them). | `grep`; read. |
| 10 | README.md has "## The iPhone app" describing it and links `apps/README.md`, `apps/APPLE-SETUP.md`, `apps/RELEASE.md`, `apps/LIVE-CHECKLIST.md`; the roadmap line is replaced. | `grep`; read. |
| 11 | RELEASE.md and the checklist both end the iPhone material by telling the operator that gate G4 is theirs. | `grep -n "G4"`. |
| 12 | `make check` passes; the changed docs have no em-dash; every relative link in them resolves; only the files of section 3 changed. | Section 7 commands. |
| 13 | (Added.) No live identifier: the changed docs use only placeholders (`<earmark-host>`, `earmark.example.invalid`, `alex-phone`, `Alex`, `<prefix>`) for hosts, tokens and people. | `grep` in section 7; read. |
| 14 | (Added.) Item 5 gives the three cases of 5.7, with "first install" as the pass for the last two; item 13 is run from the Home screen with the "Quit 2 seconds after the next upload starts" switch and expects "background upload events arrived" in Console; item 17 expects no "Testing (Debug build)" section. No document says settings are in a backup. | Read items 5, 13, 17; `grep` in section 7. |

No fakes: nothing is compiled.

## 7. Verification

In the sandbox, from the repo root:

```sh
make check
git diff --name-only apps...HEAD
#   expect exactly: README.md apps/APPLE-SETUP.md apps/DESIGN.md apps/LIVE-CHECKLIST.md
#                   apps/README.md apps/RELEASE.md apps/steps/17-iphone-milestone.md
grep -nP '\x{2014}' README.md apps/README.md apps/RELEASE.md apps/LIVE-CHECKLIST.md apps/APPLE-SETUP.md   # expect nothing
grep -rn 'Devices and Simulators\|Download Container' apps/*.md README.md                          # expect nothing
python3 -I - <<'EOF'
import re, pathlib, sys
bad = []
for f in ["README.md", "apps/README.md", "apps/RELEASE.md", "apps/LIVE-CHECKLIST.md", "apps/APPLE-SETUP.md"]:
    p = pathlib.Path(f)
    for m in re.finditer(r"\]\(([^)\s]+)\)", p.read_text()):
        t = m.group(1).split("#")[0]
        if not t or "://" in t or t.startswith("mailto:"):
            continue
        if not (p.parent / t).exists():
            bad.append(f"{f}: {t}")
print("\n".join(bad) or "links OK"); sys.exit(1 if bad else 0)
EOF
sec=$(awk '/^## iPhone \(gate G4\)/{f=1} /^## Mac \(gate G5\)/{f=0} f' apps/LIVE-CHECKLIST.md)
for id in D1 D3 D4 D5 R1 R2 R3 R4 R5 R6 R7 R8 U1 U2 U3 U4 U5 U6 U7 U8 U9 U10 L1 L2 L3 L4 L5 L6 L7 L8 S1 S2 S3 S4 S5 S6 S7 S8 S9 P1 P2 P3; do
  printf '%s\n' "$sec" | grep -Eq "Covers:.*\b$id\b" || echo "missing $id"
done                                                                                                # expect nothing
printf '%s\n' "$sec" | grep -cE '^- \[ \] \*\*[0-9]+\.?\*\*'                                       # expect 47
printf '%s\n' "$sec" | grep -c 'Quit 2 seconds after the next upload starts\|background upload events arrived\|Testing (Debug build)\|first install\|Back Up Now\|preferences.json'   # expect at least 6 lines
mac=$(awk '/^## Mac \(gate G5\)/{f=1} /^## Step 18/{f=0} f' apps/LIVE-CHECKLIST.md)
for id in D2 D6 D7 D8; do printf '%s\n' "$mac" | grep -q "$id" || echo "missing $id"; done         # expect nothing
grep -n '^## Step 1[0-6]a\?:' apps/LIVE-CHECKLIST.md                                               # expect nothing (old per-step sections gone)
diff <(git show apps:apps/LIVE-CHECKLIST.md | awk '/^## Step 18/{f=1} f') <(awk '/^## Step 18/{f=1} f' apps/LIVE-CHECKLIST.md)   # expect nothing
grep -niE "settings[^.]*(are|is) (in|included in) (a|the|every) backup|includes in a backup" apps/*.md README.md   # expect nothing
grep -n 'G4' apps/RELEASE.md apps/LIVE-CHECKLIST.md
grep -nE 'Manage version and build number|Upload your app.s symbols|TestFlight internal testing only|Product > Archive|Window > Organizer|Distribute App' apps/RELEASE.md
grep -nE 'Manage Devices|Open Developer Tool > Device Hub|Shift-Command-2|Manage Run Destinations' apps/APPLE-SETUP.md
grep -nE 'apps/(README|APPLE-SETUP|RELEASE|LIVE-CHECKLIST)\.md' README.md
grep -nE '[a-z0-9-]+\.(lan|local|home|internal)\b|Bearer [A-Za-z0-9]{8,}' README.md apps/RELEASE.md apps/LIVE-CHECKLIST.md apps/APPLE-SETUP.md   # expect nothing
```

The checklist's numbered items are written `- [ ] **N.** ...`; if the
implementer uses another consistent form, adjust the count pattern, and the
count must still be 47. The "settings in a backup" grep is a guard against
the old wording; read any hit in context before failing on it.

**CI's macOS job** runs `make check-apple` unchanged; this step changes
nothing it builds. It proves only that the apps still compile.

**The operator (gate G4):** run the iPhone sitting in
`apps/LIVE-CHECKLIST.md` from item 1 to item 47 with a TestFlight build made
by `apps/RELEASE.md`, and report back as its "Report back" part asks. The
first things to try, as action and expected result:

- Follow `RELEASE.md` sections 4 and 5. → the build appears in App Store
  Connect > earshot > TestFlight with no export compliance question, and in
  the TestFlight app on the phone.
- Open Device Hub as `APPLE-SETUP.md` 3.2 says. → the phone is listed; if
  neither path exists in your Xcode, report the menu you found.
- Item 12's `xcrun devicectl device info files` command, and item 5's
  `devicectl device copy from`. → they list and copy from the container; if
  either needs a different option or path form, report it so the checklist
  can be corrected.

The verifier lists every checklist item as UNVERIFIED, since none can be run
in the sandbox.

## 8. Deviations

- **Device window paths.** The brief asks for Shift-Command-2 or Product >
  Destination > Manage Run Destinations…. Apple's current documentation
  describes Device Hub (run destination menu > Manage Devices…, or Xcode >
  Open Developer Tool > Device Hub). The runbook gives both, Device Hub
  first.
- **Container checks use `xcrun devicectl`** on the Xcode build and AirDropped
  bundles on the TestFlight build, instead of Xcode's Download Container
  (also in place of 16a's P2 wording).
- **U10's method is replaced** (4.4): a container copied to the Mac carries
  no data protection class. The device tests and the backup check cover it.
- **P2 may pass as "first install"** when no build from before 16a is on the
  phone (5.7). 16a's text assumes such a build exists.
- **The iCloud item taps Back Up Now** before reading the list, when iCloud
  Backup is already on, so the figure reflects the sitting (2.1).
- **L6's expectation is corrected** (no DELETE for a Done meeting), and step
  09's on-screen label/version and step 06's iPhone bookmark are dropped as
  no longer true.
- **`apps/README.md`** gains one link sentence to `RELEASE.md`, outside the
  brief's file list, so the apps README does not send readers to the wrong
  file for TestFlight.
- **The iCloud check's "iCloud Backup off" case** passes on the device tests
  rather than turning iCloud Backup on, which would itself send the phone's
  data to iCloud.
- **`apps/DESIGN.md`** (agent contract only; section 2 untouched): section 7
  gains the bullet "Backup exclusion is guidance, not a guarantee": meeting
  folders, uploads and the settings file stay out of backups only through
  `isExcludedFromBackup`, which Apple calls guidance; outgoing shares are in
  `tmp` and the token is device-only; G4 checks the iCloud figure and the
  device tests check the marking. It replaces the first version's "Settings
  in device backups" bullet, which described a gap 16a has closed. The
  planner made this edit; the implementer does not touch `DESIGN.md`.

## 9. Out of scope

- The Mac release runbook, the Mac sitting and gate G5: step 23.
- Family members as testers. Internal testers must be App Store Connect
  users on the operator's team; others are external testers, whose first
  build needs Beta App Review, and a "TestFlight internal testing only"
  build cannot go to them. Step 24 decides.
- Any script to parse the App Privacy Report; the one-line filter in the
  checklist is enough.
- A file-by-file check of a device backup (5.8).
- Changing `apps/PLAN.md` (statuses and gates are the orchestrator's).
- Any code change. Settings out of backups and the U9 exit switch were done
  by step 16a.

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option.
Decisions 1 to 15 were first made on 2026-11-30 and are kept, with 3 and 12
updated after step 16a; 16 to 19 are new in this revision.

1. **"No host but earmark" is checked with App Privacy Report**, exported
   and filtered on the Mac (2.4): per-app, on-device, covers the whole
   sitting, needs no extra software or certificate. rvictl and a proxy were
   rejected.
2. **The iCloud check reads Settings' backup list**; a phone without iCloud
   Backup records "iCloud Backup off" and relies on the device tests. The
   check never turns iCloud Backup on.
3. **Settings in backups: resolved by step 16a.** The first version flagged
   it for the operator; the orchestrator added step 16a, which moved the
   iPhone's settings to `<Application Support>/Settings/preferences.json`,
   excluded from backup. The checklist now checks that (items 5, 6, 12, 41).
4. **Device Hub paths first, Xcode 26 paths second** in APPLE-SETUP.
5. **Distribute through Custom > App Store Connect > Upload** with symbols
   off, Xcode managing the build number, and internal testing only.
6. **Build numbers are assigned by Xcode at upload**; `project.yml`'s build
   number is never edited; the version stays 0.1.0 until the operator
   changes it by pull request.
7. **The sitting has two builds**: part A on the Xcode build (the update
   check, device tests, DEBUG launch arguments, container listing, U9 with
   the exit switch), parts B to I on a fresh TestFlight install. Part A runs
   while Apple processes the upload.
8. **The phone uses a person's token** (`alex-phone`), revoked at the end
   and replaced, so U8 and step 09's revoked check run once and the
   operator's own token is untouched.
9. **Unreachable for the Check button means Airplane Mode**, not
   "WireGuard off and away from home", so the items run at home. **For a
   background upload (U3, item 25) it means earmark stopped on the Spark with
   the network up**, because a background URLSession always waits for
   connectivity and shows Uploading, not "Waiting for earmark", when the
   network is down. Item 44 must stay offline (the clock moves), so it
   accepts "Uploading" with no percentage or "Waiting for earmark".
10. **The clock moves only offline**, with WireGuard off, and is set back by
    hand before reconnecting (5.5).
11. **Audio and `meeting.json` on the TestFlight build are checked through
    AirDropped bundles** on the Mac.
12. **U9: resolved by step 16a.** The first version kept U9 with Xcode's
    Stop and a stated limit; 16a added the Debug-only exit switch, and item
    13 runs 16a's U9 as written. U10 is still folded into the device tests
    and the backup check.
13. **Mac items move, unchanged, to a Mac section** for step 23; the G3 and
    G1/G2 sections stay verbatim.
14. **No check script is added.** The verifier's commands in section 7
    cover links, em-dashes and the item mapping.
15. **The step ends by telling the operator gate G4 is theirs**, in
    RELEASE.md, at the end of the iPhone sitting, and in the step's report.
16. **P1 joins the one Cmd-U run (item 6), P3 joins the TestFlight Settings
    check (item 17), U9 stays in part A (item 13)**, so no extra install or
    test run is added. Rejected: a separate "Step 16a" block in the sitting,
    which would repeat Cmd-U and a Settings visit.
17. **P2 on a first install** is recorded "first install" and passes; its
    container half still runs in item 12 (5.7). Rejected: checking out the
    step 16 commit (`9e48e90`) in a second worktree, building and installing
    it only to update over it. That costs a second project setup and about
    half an hour, and it would test a migration no phone of the operator's
    needs, since every install from now on starts at 16a or later. 16a's
    EarshotCore and device tests cover the migration's logic.
18. **The iCloud item covers `preferences.json` by inference** (5.8): the
    settings are in the excluded folder and not in the plist, the folder's
    exclusion is read back on the phone, and earshot's backup entry is near
    zero. Rejected: an unencrypted Finder backup and a query of its
    `Manifest.db`. It would write the whole phone's data unencrypted to the
    Mac (or require turning backup encryption off), a larger exposure than
    what it checks, and an encrypted backup's file list cannot be read with
    the Mac's own tools.
19. **Back Up Now before reading the iCloud list**, when iCloud Backup is
    already on, because automatic backups run only on power, Wi-Fi and a
    locked screen, so the last backup may predate the sitting. This sends
    only what iOS would send that night anyway.

## Orchestrator decisions after verification (dark mode, 2026-12-01)

- The step reached the four-round limit. Every finding was a checklist
  item whose expected result could not occur in the state earlier items
  leave behind (settings keys, Airplane Mode with a background upload,
  title carry-over, the relaunch after a permission change, a launch
  argument outliving its item, and an audio player the app does not have).
  The orchestrator allowed a fifth round, then applied round 5's single
  wording fix and three clarifications and accepted the step after a
  focused check, rather than a sixth full round.
- Known, not fixed here: this plan's outline numbers `RELEASE.md` one
  section higher than the file (for example "section 5 step 7" here is
  `RELEASE.md` section 4 step 7). The checklist the operator follows uses
  the file's numbering.
- Follow-up for a later step (app behaviour, not docs): the iPhone's title
  field keeps the last title after a recording.

