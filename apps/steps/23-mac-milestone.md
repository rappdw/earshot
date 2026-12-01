# Step 23: Mac milestone: release runbook and device checklist

No section 2 decision changes. The operator is away, so open questions took
the recommended option; they are listed under "Orchestrator decisions (dark
mode, 2026-12-01)" at the end. Step 22a landed after this plan was written;
see "Operator answers / orchestrator update" at the end, which supersedes
the parts below that say otherwise. Two findings needed attention before the
operator could pass G5, and the first also blocked G4:

- **Resolved by step 22a (was: neither app had an app icon).** When this
  plan was written `apps/` had no asset catalog, no `AppIcon` and no `.icns`
  (checked with `find`); step 22a added both icons and put the Mac's Debug
  menu and Capture Spike window under `#if DEBUG`. What the planner found,
  kept for the record: Apple's "Configuring your app icon" says "If you
  distribute your app through the App Store, you must provide app icon
  imagery", and App Store Connect refuses such uploads (iOS ITMS-90022 and
  ITMS-90704; macOS ITMS-90236, "The application bundle does not contain an
  icon in ICNS format, containing both a 512x512 and a 512x512@2x image").
  This step is documents only and could not add one; the orchestrator
  inserted step 22a. The runbook below is written for the repo after 22a, and
  its troubleshooting still names the refusal, in case the build on the
  operator's Mac is not the one that has the icons.
- **Likely operator decision: `keychain-access-groups` on the Mac.** Apple's
  DTS (forums thread 733942) says a TestFlight Mac build must carry a
  provisioning profile (ITMS-90889 otherwise), that "many Mac App Store apps
  ship without a provisioning profile", and that the fix for an Xcode build is
  to "sign your app with a restricted entitlement", naming Keychain Sharing
  (`keychain-access-groups`). A July 2024 thread (758859) shows exactly this:
  "Provisioning Profile None Required", then ITMS-90889. Every earshot Mac
  entitlement is unrestricted, so the Mac upload may be refused and the Xcode
  build may be unable to store the token (D7). Adding the entitlement is the
  operator's call (step 12, decision 1). The sitting finds out early (items 5,
  6, 7 and 10) and stops with a report if the upload is refused. Options: (a)
  add Keychain Sharing with only the app's own group
  `$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`, plus the
  allowlist entry in `apps/ci/apple_config.py`, as a small step (recommended
  if item 5 or item 10 fails: it shares nothing with any other app, and the
  token item already uses the app ID as its group); (b) do nothing and
  distribute the Mac app only from Xcode, which breaks decision 6. The
  orchestrator does not decide it.

**Gate G5 is the operator's.** The step ends by telling them so.

`apps/DESIGN.md` changed (4.5, "The Keychain item", and section 7).

## 1. Outcome

When this step is done:

- `apps/RELEASE.md` covers both apps. Its new section 7 gives the Mac app
  record and tester group, archiving with Validate App, uploading, and
  installing through TestFlight on the Mac (macOS 13 or later for TestFlight;
  the build replaces any installed copy). "What Apple receives" covers the
  Mac. Troubleshooting names the icon, provisioning profile and sandbox
  refusals. Section 9 says gate G5 is the operator's. Sections 2 to 6 and 8
  keep their numbers, because the iPhone sitting refers to them.
- The Mac section of `apps/LIVE-CHECKLIST.md` is one sitting of 61 numbered
  items in run order, in parts "Before the sitting" and A to K. Parts A to K
  open with a "Starts with:" line, the app state the earlier items left
  behind (section 5.1). Each item is an action and an expected result with a
  `Covers:` tag. The sitting holds every UNVERIFIED item from steps 18 to 22
  (M1 to M13, T1 to T10, L1 to L15, B1 to B9, I1 to I8), the Mac items D2,
  D3 (Mac half), D6, D7 and D8, the step 06, 08, 09 and 10 Mac items, a real
  call with both channels, a 2-hour recording, a `nettop` record showing no
  host but earmark, and a checksum check that opening the existing archive
  changes nothing. Step 22a's Mac items A1 to A3 (upload accepted with no
  icon error, the icon and no Debug menu in the TestFlight build, the Debug
  menu in the Xcode build) are folded into items 5, 8, 11 and 15, with no
  extra items. It ends with "Report back", "Passing G5" and "Gate G5 is
  yours." The iPhone section, the step 18 G3 section and the G1/G2 section
  stay byte for byte.
- `apps/APPLE-SETUP.md` gains the Mac's network path to earmark (including
  trusting the private CA in Keychain Access) and where a Mac meetings folder
  may live (not in a synced place).
- `README.md` presents the Mac app first as the way to use earshot, then the
  iPhone app, and marks the command-line tool as being retired after G5
  (step 25).

No source code, test, script or workflow changes.

## 2. Findings

### 2.1 Apple documentation (fetched 2026-12-01)

DocC pages were read as JSON from
`https://developer.apple.com/tutorials/data/documentation/<path>.json`;
App Store Connect Help and TestFlight pages as HTML.

- **`xcode/preparing-your-app-for-distribution`**: "Build strings for Mac
  apps must increment across all versions of your app." "If you distribute
  your macOS app through the App Store, you must" enable App Sandbox. It also
  asks Mac apps to set `NSHumanReadableCopyright` before uploading. earshot
  has none; the page does not say an upload is refused without it, so this
  plan leaves it (it shows only in the About window).
- **`xcode/distributing-your-app-for-beta-testing-and-releases`**: Product >
  Archive; "You can open the Archives organizer directly by choosing Window >
  Organizer"; "select your archive and then click Validate App. Xcode will
  perform a limited, automated initial validation"; Distribute App; the
  options "Upload your app's symbols" and "Manage version and build number"
  (as quoted in step 17, 2.1). The Mac flow is the same as the iPhone's,
  with a Mac run destination.
- **`xcode/configuring-your-app-icon`**: "If you distribute your app through
  the App Store, you must provide app icon imagery"; "For macOS and tvOS, you
  need to supply an asset for each size"; the macOS App Store icon goes in
  the "App Store - 2x image well". Before step 22a the repo had no `AppIcon`,
  so both uploads would have been refused; 22a added the sets.
- **`security/protecting-user-data-with-app-sandbox`** and
  **`xcode/configuring-the-macos-app-sandbox`**: App Sandbox is "a
  requirement for distributing your app on the App Store"; verify it in
  Activity Monitor, View > Columns > Sandbox, value "Yes"; the container is
  `~/Library/Containers/<bundle id>`.
- **App Store Connect Help, "TestFlight overview"**: "To use TestFlight for
  Mac, build your macOS apps with Xcode 13 or later." Internal testers and
  the 90-day limit as for iOS (step 17).
- **testflight.apple.com**: macOS apps need a "Mac running macOS 13 or
  later"; "Install TestFlight on the Mac that you'll use for testing"; open
  the invitation's "View in TestFlight", then "Accept" and "Install"
  (returning testers "Update" or "Open"); for Mac, "The build you choose
  will replace what's currently installed." Where the app is put is not
  documented, so item 13 reads the path with `mdfind` and reports it.
- **Sandbox at upload**: forum answers name ITMS-90296 for a build without
  App Sandbox. earshot's Mac app is sandboxed and `check-apple.sh` checks the
  signed entitlement, so this should not occur; troubleshooting names it.
- **Provisioning profile at upload** (DTS, forums 733942 and 758859): quoted
  at the top. Not checkable here; items 5, 6 and 10 find out.

### 2.2 Other sources

- **`nettop` (man page, read from keith.github.io/xcode-man-pages)**: `-p
  <process-name|pid>` "a process name may be given, in which case all
  processes with that name will be displayed"; `-L <samples>` logging mode in
  CSV, "0 is treated as infinity"; `-s <delay>` seconds between samples; `-n`
  "Disable address to name resolution"; by default it monitors TCP and UDP
  sockets. Not checked here: that a process launched after nettop started is
  picked up by name (item 60 reports whether rows from every launch are
  present), and the exact CSV layout (the filter in item 60 relies only on
  process rows being followed by their connection rows, written
  `tcp4 <local><-><remote>`).
- **earmark contract 1.3**: a revoked token's jobs are deleted, so the token
  revocation (item 59) comes after every other earmark check; a person's
  token cannot list jobs, so "no second upload" is read from earmark's request
  log.

### 2.3 The code as it is (read)

- **Bundle and build.** `PRODUCT_BUNDLE_IDENTIFIER`
  `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`; no `PRODUCT_NAME`, so the
  executable and bundle are `EarshotMac` (`nettop -p EarshotMac`; Finder may
  show the app as "EarshotMac", item 57 reports it); `CFBundleDisplayName`
  earshot; `LSApplicationCategoryType` productivity;
  `ITSAppUsesNonExemptEncryption` false; usage texts for the microphone and
  `NSAudioCaptureUsageDescription`; the `.earshotmeeting` type with
  description "earshot meeting", role Viewer, rank Owner. Entitlements:
  sandbox, network client, audio input, microphone, user-selected read-write.
  The Xcode build and the TestFlight build share the bundle ID, so they share
  the container, `UserDefaults`, the staging folder, notification settings
  and (when both can use it) the Keychain item. Hence item 12 resets them.
- **No Mac launch arguments.** The Mac DEBUG files (`RecorderDebugSupport`,
  `TranscriptionDebugSupport`, `LibraryDebugSupport`, `DebugSupport`) hold
  test fakes only. Since step 22a the Debug menu (`CommandMenu("Debug")` with
  "Capture Spike…", Option-Command-R) and the `Window("Capture Spike")` are
  under `#if DEBUG` in `EarshotMacApp.swift`, so only an Xcode Debug build
  has them; the TestFlight build (Release) has neither, and
  `check-apple.sh` checks the built binaries. Both apps carry an `AppIcon`
  (a dot and three arcs, light on dark blue-green); `check-apple.sh` checks
  the built bundles.
- **Launch and routes** (`AppRouting`, `AppModel`): no server URL is
  first-run setup; no token or an unreadable one is the token screen; a
  missing or lost folder is the chooser; else the library. A 401 sends any
  non-setup route to the token screen with "earmark no longer accepts the
  stored token. Enter a new one from the operator." A lost folder during a
  delivery routes to the chooser with "earshot can no longer open the
  meetings folder. It may have been moved or deleted. Choose it again."
- **Setup** (`SetupView`): sections "earmark address", "Token", on the
  Mac's first run a "Meetings folder" row reading "Not chosen" with
  "Choose…"; Check; "earmark accepted the address and the token."; Save.
  The panel starts at `~/Notes/meetings` when it exists, with New Folder,
  prompt "Choose", message "Choose the folder where earshot keeps your
  meetings. The command-line tool uses ~/Notes/meetings."
- **Keychain failure text**: "earshot could not save the token in the
  Keychain (error -34018). This copy of earshot is not allowed to use the
  Keychain. Install earshot through TestFlight." (`TokenStoreError.message`
  plus `hint`).
- **Settings** (Mac): earmark (Address, Change…, "A token is stored on this
  device.", Replace…), You (Your name, Glossary, Language, Default context:
  Business, Personal, Meetings folder itself), no Audio section, Recording
  (Microphone picker, "System default (<name>)", saved at once), Meetings
  folder row, Revert and Save. Default context defaults to Business. Choosing
  a folder in Settings stores the bookmark at once but the library rescans
  only on app activation, so the sitting relaunches after a Settings folder
  change.
- **Menu** (`RecorderMenuView`): idle form Title field, Call / In person,
  "Save to" (Business, Personal, Meetings folder), "Microphone: <summary>",
  "Finishing earlier recordings." while recovering, Record; while starting
  "Starting. macOS may ask for permission; answer within a minute."; while
  recording the mode, the title (or "Untitled"), the elapsed time and Stop;
  "Saving"; red start errors; notices; "Choose Meetings Folder…" when a
  recording waits for a folder; the Transcriptions section (three newest
  rows); Open earshot, Settings…, Quit earshot. Menu-bar label: `waveform`
  idle, `record.circle.fill` and the time while recording, "Saving".
- **Form state** (`RecorderForm`): at launch title "", mode Call, Save to the
  default context. After every stop: title "", Save to the default context,
  mode kept. A refused start changes nothing (the typed title stays). An
  unedited Save to follows Settings when the menu opens.
- **Recorder texts** (`MacRecorderText.swift`): the microphone-denied,
  not-connected, system-audio-denied messages and the notices
  `microphoneStopped`, `macWentToSleep`, `waitingForMeetingsFolder`,
  `recoveredAfterClose`, quoted in section 4.2 exactly.
- **Quit and sleep**: Quit while recording stops, finishes and delivers with
  `stop_reason` `interrupted` before quitting; the last window closing does
  not quit; `NSWorkspace.willSleepNotification` stops with `interrupted` and
  the sleep notice. Nothing in the recorder holds a sleep assertion; system
  audio playing (coreaudiod) normally prevents idle sleep, so the 2-hour item
  plays audio throughout and records `pmset -g assertions` for the report.
- **Transcription** (`MacTranscriptionModel`, `MacTranscriber`): runs only
  while the route is ready; passes on delivery, activation, wake and every
  300 s while a row waits for an unreachable earmark; foreground
  `URLSession` with `waitsForConnectivity` false; 502, 503 and 504 count as
  unreachable. Mac texts "Waiting for earmark. earshot tries again every few
  minutes." and "Waiting for earmark. It did not accept the token.";
  "Uploading" (no percentage on the Mac), "Waiting", "Transcribing",
  "Done", "Failed: " plus the problem. The notification "Transcript ready" /
  "A recording has been transcribed. Open earshot to read it." is asked for
  after the first saved recording. Skip notices "Your microphone was silent."
  and "The call channel was silent." Uploads staged in
  `<container>/Data/Library/Application Support/Transcription/Uploads`.
- **Library** (`MacLibraryView`, `MeetingDetailView`): sidebar "All
  meetings", "Business", "Personal", "Other" only when it has meetings,
  "Pending" with counts; "No meetings here."; row context menu Summarize (or
  "Summarize again"), Rename…, Copy Recording Pointer, Reveal in Finder,
  Delete…; delete confirmation "Delete “<title>”?" with "The meeting folder,
  with its audio, transcript and notes, is removed. This cannot be undone.";
  refusals in an alert titled "earshot": "This meeting is being transcribed.
  Try again when it is finished.", "This meeting is still being recorded.
  Try again when the recording has stopped."; Retry only for a failed
  transcription. Summary statuses "Sending for a summary", "Summary
  waiting", "Summarizing"; a summarized row shows "Summarized". Pointer
  `**Recording**: <path>/`, no newline.
- **Pending** (`MacPendingView`, `MacPending`): rows with title, date,
  length, size "N MB", "Call" or "In person", context; Transcribe, Ignore,
  Stop Ignoring, "Delete Recording…"; "Show Ignored"; "1 ignored recording
  hidden." / "N ignored recordings hidden."; a meeting needs channel audio of
  at least 1024 bytes and no transcript; an unfinished one modified in the
  last 600 s is still recording and hidden. A conversion that cannot read the
  source fails with "The recording's audio could not be read."
- **Import** (`BundleImportSheet`, `MacBundleImport`): "Import “<title>”",
  date, "With transcript" / "No transcript yet", "With audio" / "Without
  audio", the file name, Save to preset to the default context, Cancel,
  Import; "A meeting named <name> is already in the library." with Import as
  Copy; "earshot could not import this file: <reason>. Nothing was added to
  the library."
- **Capture Spike** (Debug builds only): "Play test tone" only in Call mode;
  no Clocking picker.
- **CLI** (`bin/earshot`): `earshot rec -c <context> -t <title>
  --in-person --then none` records only the mic and runs no follow-up
  (`--then none` disables a conf-set `EARSHOT_AFTER_REC`); the meetings
  root is `EARSHOT_OUT_ROOT`, default `~/Notes/meetings`.

### 2.4 Methods weighed for "no host but earmark" on the Mac

- **`nettop` in logging mode (chosen).** Built into macOS, per process by
  name, records every socket of `EarshotMac` (foreground `URLSession`
  connects in the app's own process; DNS goes through mDNSResponder, not the
  app) for the whole TestFlight part, relaunches included, into a CSV a
  stdlib Python filter reads. Limit: it sees sockets, not what other system
  processes do for the app.
- **Little Snitch.** Clear per-app view, but third-party, not every operator
  has it, and its rules can block what they observe. Offered as an optional
  second look only.
- **`lsof -i` snapshots.** Miss short connections between snapshots.
  Rejected.
- **A packet capture (`tcpdump`).** Whole-machine traffic, needs root and
  hand attribution. Rejected.

### 2.5 Not checkable here

Everything on the Mac, in Xcode, App Store Connect or TestFlight: whether
Xcode embeds a profile (top), Finder's display name for `EarshotMac.app`,
whether AirDrop opens the bundle in earshot by itself, `tccutil reset All
<bundle id>` on macOS 27, the `nettop` CSV layout, whether earmark runs one
job at a time. Each item states the expected result from the code and, where
the platform's behaviour is unknown, asks the operator to report what
happened instead of guessing.

## 3. Files

| File | Change |
|---|---|
| `apps/RELEASE.md` | Intro, section 1 and section 6 extended for the Mac; section 7 written; section 9 "Gate G5" added (4.1). |
| `apps/LIVE-CHECKLIST.md` | Intro sentence on check IDs extended; the "## Mac (gate G5)" section replaced by the sitting of 4.2. The iPhone section, "## Step 18: Mac capture spike (gate G3)" and "## Gates G1 and G2" unchanged byte for byte. |
| `apps/APPLE-SETUP.md` | Sections 8 and 9 added; sections 4 and 5 name the Mac (4.3). |
| `README.md` | Mac app section, CLI marked as being retired (4.4). |
| `apps/DESIGN.md` | Already edited by the planner (4.5 and section 7). The implementer does not touch it. |
| `apps/steps/23-mac-milestone.md` | This plan. |

Nothing else changes: no file under `apps/EarshotCore`, `apps/Shared`,
`apps/iOS`, `apps/macOS`, `apps/ci`, `apps/project.yml`, `bin`, `python`,
`tests`, `etc`, `.github`, and not `apps/PLAN.md` (the orchestrator marks the
step done; G5 stays `waiting`).

## 4. Interfaces

These are documents. Wording may be improved; facts, commands, order,
quoted strings and expected results may not. Prose is plain, with no
em-dashes, and uses only placeholders: `<earmark-host>`, `<prefix>`,
`Alex`, `alex-mac`, `alex-mac-2`, `alex-phone-2`, `/Users/<you>`.

### 4.1 `apps/RELEASE.md`

- **Intro**: "This file covers both apps." (replaces "This file covers the
  iPhone app; step 23 adds the Mac app.").
- **Section 1, What Apple receives**: add, keeping every iPhone bullet:
  - The Mac's identifiers (hardware UUID, model, the name you gave it) when
    Xcode registers it for development. Xcode does this only when it makes a
    development profile for the Mac app. Rename the Mac first if its name
    holds a family member's name.
  - The Mac app record (name, bundle ID `<prefix>.earshot.mac`, SKU, primary
    language) and the Mac build: binary, `Info.plist` (bundle ID, version,
    the microphone and system audio usage texts, the `.earshotmeeting`
    document type), entitlements and privacy manifest, symbols not uploaded.
  - TestFlight's tester data from the Mac, as for the phone.
  - The "Never" bullet adds "the meetings folder's path", and names the Mac
    proof: "the Mac sitting's item 60 (`nettop`) shows it on your Mac".
- **Section 6, Troubleshooting**, add:
  - Upload or Validate App refused for an icon (ITMS-90022, ITMS-90704,
    ITMS-90717 or ITMS-90236): step 22a gave both apps an icon, so the build
    in the archive should have one. Run `make check-apple`, which checks the
    icons in the built bundles, and report the message. Do not edit the icon
    files by hand (`apps/README.md`: they are drawn by `apps/ci/app_icon.py`).
  - Mac upload or Validate App refused with ITMS-90889 ("missing a
    provisioning profile"): the Mac app needs a restricted entitlement for
    Xcode to embed a profile. Adding Keychain Sharing
    (`keychain-access-groups`, the app's own group only) is your decision;
    report it and stop.
  - ITMS-90296 (App Sandbox not enabled): run `make check-apple`, which
    checks the signed entitlements, and report.
  - Mac Archive greyed out: pick the run destination Any Mac.
- **Section 7, The Mac app** (replaces the two-line placeholder):
  - **7.1 Once: the Mac app record and its tester group.** As section 3 with
    these values: platform macOS; name `earshot for Mac` (one name per app;
    `earshot` is the iPhone record's); bundle ID `<prefix>.earshot.mac`; SKU
    `earshot-mac`; user access Full. If the bundle ID is not in the New App
    list, either register it at developer.apple.com > Certificates,
    Identifiers & Profiles > Identifiers > + > App IDs > App, Explicit
    `<prefix>.earshot.mac`, no capabilities, or let the first upload create
    the record. Then the internal group with Enable automatic distribution,
    yourself as tester, as section 3 step 4.
  - **7.2 Each release: archive and upload.** 1. `make check` and `make
    check-apple` pass on the commit. 2. `make apple-project`, open the
    project. 3. Scheme `EarshotMac`, run destination **Any Mac** (Apple
    silicon and Intel). 4. **Product > Archive**; the Organizer opens (or
    **Window > Organizer**). 5. **Validate App** first: it reports a missing
    icon, a missing provisioning profile or a sandbox problem before
    anything is uploaded (section 6). 6. **Distribute App** > **Custom** >
    **App Store Connect** > **Upload**, with the same options as section 4
    step 5 (symbols off, Manage version and build number on, TestFlight
    internal testing only on where offered, Automatically manage signing).
    7. The processing email; the Mac record's TestFlight page lists the
    build; no export compliance question (`ITSAppUsesNonExemptEncryption`
    NO). 8. Automatic distribution sends it to the group. Note: the build is
    Release; test fakes, the Debug menu and the Capture Spike window are not
    in it (step 22a), which is why the checklist runs Capture Spike from the
    Xcode build.
  - **7.3 Install on the Mac.** TestFlight for Mac needs macOS 13 or later
    (earshot itself needs macOS 26). 1. Install **TestFlight** from the Mac
    App Store, sign in with the same Apple Account. 2. Open the invitation's
    **View in TestFlight**, or TestFlight > earshot for Mac; **Accept**,
    **Install**; later builds show **Update**. 3. Apple: "The build you choose
    will replace what's currently installed." The meetings folder, settings
    and token are kept across updates (same bundle ID). 4. 90-day expiry as
    section 5 step 3. 5. Do not run an Xcode build of earshot alongside the
    TestFlight one: they share the bundle ID, container, settings and
    permissions, and Finder may open `.earshotmeeting` files with the Xcode
    copy. After running from Xcode, quit it and use Product > Clean Build
    Folder. 6. Removing the app (drag it from Applications to the Trash)
    leaves its settings in `~/Library/Containers/<prefix>.earshot.mac`, the
    token in the Keychain, and your meetings folder untouched.
  - **7.4 What differs from the iPhone**: build numbers must increase across
    versions (section 2 already holds); the app record is separate; Validate
    App first; the Mac's permissions (microphone, System Audio Recording,
    notifications) are asked on the first recording.
- **Section 8, Gate G4**: unchanged.
- **Section 9, Gate G5** (new): "Gate G5 is yours: run the Mac sitting in
  [`LIVE-CHECKLIST.md`](LIVE-CHECKLIST.md#mac-gate-g5) and report back as it
  asks. The sitting uploads and installs the build it needs. When G5 passes,
  step 25 retires the command-line tool."

### 4.2 `apps/LIVE-CHECKLIST.md`: the Mac sitting

Intro (file top): extend the `Covers:` sentence: "... P from step 16a; in
the Mac section D from steps 11 and 12, M from step 19, T from step 20, L
from step 21 (not step 15's L), B and I from step 22; "step NN" for older
items ...". Nothing else in the intro or the iPhone section changes.

Replace everything from `## Mac (gate G5)` up to (not including) `## Step 18:
Mac capture spike (gate G3)` with the text below, in this order. Items are
written `- [ ] **N.** ...` as in the iPhone section, with `→` before each
expected result and a `Covers:` line. Parts are `### ` headings as in the
iPhone section ("### Before the sitting (about 45 minutes)", "### A. The
Xcode build (about 30 minutes)" and so on); each of parts A to K is followed
by a paragraph beginning "Starts with:" at the left margin, giving the state
in 5.1. The bold part names below stand for those headings.

**Section opening paragraph.** One sitting of about 9.5 hours, including a
2-hour recording (part I) during which the Mac is not used. Parts run in
order; you may pause between parts (each says the state it starts with) but
not inside one. You need: the Mac with Xcode, the repo and your meetings
archive; the Spark; the iPhone with earshot from TestFlight and its own token
(the iPhone sitting leaves `alex-phone-2`); a USB microphone or webcam (the
one from G3); AirPods; someone to call (a family member, or the second phone
from the iPhone sitting); a podcast or video of at least 2 hours. Watch
earmark's request log on the Spark throughout. Part A uses the Xcode (Debug)
build, the only one with the Debug menu and Capture Spike (the Capture Spike
items of the step 18 section need it too; the TestFlight build has neither);
parts B to K use the TestFlight build, never both at once. The archive is
your CLI meetings folder, `~/Notes/meetings` unless your earshot conf sets
`EARSHOT_OUT_ROOT` (then read that path wherever `~/Notes/meetings` is
written). Meetings the sitting records are titled as written below and are
deleted in item 61. Each new device gets its own earmark token; never use or
revoke the operator token.

**Before the sitting (about 45 minutes)**

1. Mac: `apps/local.xcconfig` set, `make apple-project`, `make
   check-apple`. → ends with `check-apple: OK`. Covers: step 10.
2. Archive baseline. Make sure a backup of the archive exists (Time Machine
   or a copy on your own disk). Then, with no `earshot rec` or `offload`
   running:
   ```
   cd ~/Notes/meetings && find . -type f ! -name .DS_Store -print0 | sort -z | xargs -0 shasum -a 256 > ~/earshot-archive-before.txt; wc -l < ~/earshot-archive-before.txt
   earshot list > ~/earshot-list.txt; earshot pending > ~/earshot-pending.txt
   ```
   → a file count (hashing a large archive takes minutes). Write down, from
   the archive and `~/earshot-pending.txt`: an old CLI call with `.wav`
   audio and `REMOTE-1` labels (item 18); a word said only in one old
   personal meeting (19); pending CLI meetings you are happy to have
   transcribed: a call with `near_me.wav` and `far_remote.wav` (47), an
   in-person one (48), the largest WAV meeting, ideally over an hour at 48
   kHz (36), one to ignore and restore (49), an in-person one to copy (51);
   a small transcribed meeting with `notes.md`, in any context (41). Prefer
   pending meetings with no `.earmark.json` (`ls -a` in the folder): the app
   removes a stale one from a meeting it transcribes, which item 61's diff
   would show. Covers: brief (archive
   unchanged).
3. Spark: earmark 1.3 running with summaries on. `earmark token add
   alex-mac`; on the Mac `curl -s -H "Authorization: Bearer <token>"
   https://<earmark-host>/v1/whoami`. → label `alex-mac`, `api_version`
   1.3. The iPhone keeps its own token (if the iPhone sitting has not been
   run, `earmark token add alex-phone` and set the phone up as `RELEASE.md`
   section 5 says). Covers: step 08, step 09.
4. Clean start. Quit any earshot (menu-bar item > Quit earshot). In Finder,
   Go > Go to Folder… `~/Library/Containers`, move the folder named earshot
   (Finder may show `EarshotMac` or `<prefix>.earshot.mac`) to the Trash,
   allowing it if macOS asks. In Terminal: `tccutil reset All
   <prefix>.earshot.mac`. Do `RELEASE.md` section 7.1 if not done. → no
   earshot container; `tccutil` reports the reset (if it refuses the form,
   remove earshot from System Settings > Privacy & Security > Microphone and
   Screen & System Audio Recording instead, and report). Reason: an earlier
   run's settings would skip first-run setup and its permissions would hide
   the prompts. Covers: RELEASE.
5. Archive, Validate App and upload as `RELEASE.md` section 7.2 says, now,
   so Apple processes it during part A. → validation passes and the upload is
   accepted with no icon error (such as ITMS-90236 or ITMS-90717). If
   validation or upload is refused (an icon error, ITMS-90889 "missing a
   provisioning profile", ITMS-90296), stop the sitting and report the
   message: the next step is a decision or a code change. Covers: RELEASE,
   A1.

**A. The Xcode build (about 30 minutes)**
Starts with: no container, no permissions, scheme EarshotMac with no run
arguments, earmark up.

6. EarshotMac target > Signing & Capabilities. → your team; App Sandbox with
   Outgoing Connections (Client), Audio Input and User Selected File
   Read/Write; no iCloud capability. Write down the Provisioning Profile line
   ("None Required" or a profile name). Covers: step 10, D7 (evidence).
7. Cmd-U on My Mac. → all tests pass; `roundTripSaveReadReplaceDelete` and
   `storedItemIsDeviceOnly` run and pass. If they are skipped: Product > Show
   Build Folder in Finder, then `codesign -d --entitlements - --xml
   <Products/Debug/EarshotMac.app>` and report whether
   `com.apple.application-identifier` is present. Covers: D2.
8. Cmd-R. → a waveform symbol in the menu bar; a window titled "earshot"
   with the setup screen: "earmark address", "Token", "Meetings folder" with
   "Not chosen" and "Choose…", Check and Save; the menu bar, with that window
   frontmost, has a Debug menu that lists "Capture Spike…" (this Debug build
   only); Activity Monitor (View > Columns > Sandbox) shows Yes for
   EarshotMac. Covers: step 10, M1, A3.
9. Turn Wi-Fi off (unplug Ethernet if used). Enter the earmark URL and the
   item 3 token, Check. → "Could not reach earmark at this address. Check
   the address, and that WireGuard or the home network is connected." Turn
   Wi-Fi back on. Covers: step 09.
10. Check. → "earmark accepted the address and the token." Choose…, press
    Shift-Command-H, New Folder `earshot-xcode`, Choose; Save. → either the
    library window (an empty list, "No meetings here.") or "earshot could
    not save the token in the Keychain (error -34018). This copy of earshot
    is not allowed to use the Keychain. Install earshot through TestFlight."
    with the setup screen still showing and no crash. Report which, with item
    6's Provisioning Profile line. Adding `keychain-access-groups` is your
    decision (`RELEASE.md` section 6). Covers: D7.
11. Press Option-Command-R. → the Capture Spike window opens (the Debug
    menu's "Capture Spike…" does the same). Mode Call, Start; allow the
    microphone and system audio prompts. When it records, close the Capture
    Spike window. → within a second the orange microphone dot goes away.
    Reopen it: no Clocking picker; in In-person mode no "Play test tone"
    switch. Covers: M12, A3.
12. Quit earshot (menu-bar item > Quit earshot). Xcode: Product > Clean Build
    Folder. Repeat item 4's container move and `tccutil` reset, and move
    `~/earshot-xcode` to the Trash. Do not run earshot from Xcode again in
    this sitting. → no earshot container; the Keychain may still hold the
    item 3 token (setup asks for it anyway). Covers: RELEASE (7.3 step 5).

**B. The TestFlight build, first run (about 20 minutes)**
Starts with: no container, no permissions, no Xcode copy, earmark up.

13. When item 5's build has processed: TestFlight for Mac > earshot for Mac >
    Accept, Install. → version 0.1.0 and Xcode's build number. Then
    `mdfind "kMDItemCFBundleIdentifier == '<prefix>.earshot.mac'"`. →
    exactly one path; report it (expected under `/Applications`). Ignore any
    path under `~/Library/Developer/Xcode/Archives`: that is the `.app` inside
    item 5's `.xcarchive`. Covers: RELEASE.
14. In a Terminal window you leave open until item 60: `nettop -L 0 -s 1 -n
    -p EarshotMac > ~/earshot-nettop.csv`. → it runs with no output. Covers:
    brief (no host but earmark), L15.
15. Open earshot. → the setup window as in item 8; menu-bar waveform;
    Activity Monitor Sandbox Yes; the Dock (while it runs), Finder
    (Applications) and Launchpad show the dot-and-arcs icon in the system's
    rounded shape, not a blank or generic one; with the earshot window
    frontmost the menu bar has no Debug menu, and Option-Command-R opens
    nothing. Choose… → the panel opens in
    `~/Notes/meetings` with New Folder; choose `~/Notes/meetings`. Enter the
    URL and the item 3 token (no password AutoFill offered on the token
    field), Check → "earmark accepted the address and the token.", Save →
    the library window. Quit earshot and open it again → straight to the
    library. Cmd-, → Meetings folder `~/Notes/meetings`, "A token is stored on
    this device.", Microphone "System default (<your input>)", no Audio
    (retention) section. Covers: D6, D3 (Mac), step 09, step 10, A2.
16. Settings: Your name Alex, Language the one you speak, Default context
    Business, Save. Close Settings, reopen. → the values kept. Covers: D6.

**C. The existing archive (about 30 minutes; earshot only reads)**
Starts with: library on the archive; name Alex, default context Business;
microphone System default; no recording made yet; earmark up.

17. Quit earshot and open it. → within about a second every CLI meeting is
    listed newest first with title, date and length; the sidebar shows All
    meetings, Business, Personal (Other only if the archive has meetings
    directly in it) and Pending, with counts; the list matches
    `~/earshot-list.txt`. Covers: L1, step 06.
18. Open item 2's old call. → its length shows; transcript lines show
    `REMOTE-1`, `REMOTE-2` and `YOU` as written; Notes shows Markdown
    source. Covers: L2.
19. Select Business, search item 2's word. → the personal meeting is found;
    clicking it opens it. Clear the search. Covers: L3.
20. Click Pending. → the meetings of `~/earshot-pending.txt`, each with a
    length (earshot's `H:MM:SS` or `M:SS` form), a size in MB matching the
    CLI's, Call or In person; when the CLI shows ignored ones, "N ignored
    recordings hidden." (or "1 ignored recording hidden."). Covers: B1.
21. Leave earshot open 5 minutes without clicking Transcribe. → no pending
    meeting gains `.earmark.json` or a transcript; earmark's log shows no
    request in those minutes. Then:
    ```
    cd ~/Notes/meetings && find . -type f ! -name .DS_Store -print0 | sort -z | xargs -0 shasum -a 256 > ~/earshot-archive-open.txt; diff ~/earshot-archive-before.txt ~/earshot-archive-open.txt && echo unchanged
    ```
    → `unchanged`. Covers: T8, brief (archive opens unchanged).

**D. Recording (about 75 minutes)**
Starts with: earshot freshly opened (title empty, mode Call, Save to
Business); no microphone, system audio or notification permission asked
yet; earmark up; speakers, not headphones.

22. Click the menu-bar item. → a small window: Title, Call / In person with
    Call selected, Save to Business, "Microphone: System default (<your
    input>)", Record, Open earshot, Settings… and Quit earshot. Covers: M1.
23. Title "Weekly sync", Call, Business, Record. → "Starting. macOS may ask
    for permission; answer within a minute."; allow the microphone prompt
    (it comes first), then the system audio recording prompt (it comes after
    "Starting…" shows). The menu window may close when a prompt appears;
    click the menu-bar item again to see it. If macOS asks to quit and reopen
    earshot, do so, type the title again (it is empty after a relaunch) and
    press Record. → the menu-bar item shows a filled record symbol and a
    counting time. Click elsewhere, switch to another app, wait a minute. →
    still counting. Play a Safari video with speech for 20 s through
    speakers, then talk for 30 s. Open the menu, Stop. → "Saving", then the
    idle form with an empty title and Save to Business; a notification
    permission prompt: Allow. (Neither `tccutil` nor removing the container
    resets notification permission: if it was answered in an earlier run, no
    prompt appears; record "already answered" in the report.) `~/Notes/meetings/business/<date>_weekly-sync/`
    has `near_me.flac`, `far_remote.flac`, `meeting.json`; there `afinfo
    near_me.flac far_remote.flac` → both flac, 1 ch, 16000 Hz, lengths within
    a second; `afplay near_me.flac` has your voice; `afplay far_remote.flac`
    has the video and not your voice; `cat meeting.json` → mode "call",
    profile "mac", far_device "System audio", near_device your microphone,
    stop_reason "manual". Within a few minutes, without a click: a "Transcript
    ready" notification, "A recording has been transcribed. Open earshot to
    read it.", naming no meeting; the menu's Transcriptions section went
    Uploading, Waiting or Transcribing, Done; the folder gains
    `transcript.json` and `transcript.md`, your lines labelled Alex and the
    video's REMOTE; earmark's log shows one POST /v1/calls, then a DELETE of
    that job. Covers: M2, M3, T1.
24. In person, title "Room test", Save to Personal, talk 30 s, Stop. →
    `personal/<date>_room-test/` has `far_remote.flac` and `meeting.json`
    (mode "in-person") and no `near_me.flac`; then Done, every speaker in
    `transcript.md` is ROOM, earmark's log shows POST /v1/transcriptions. The
    mode stays In person for the next recording. Covers: M4, T2.
25. A real call. Choose Call (it was In person), title "Real call", Record,
    and hold a 5-minute call in your usual calling app with the other person,
    through speakers, both talking. Stop. → Done; `transcript.json` has a
    `channels` block and a `channel` on each segment, your lines Alex, theirs
    REMOTE; earmark's log one POST /v1/calls. Covers: step 08, brief (a real
    call with both channels).
26. Mute the microphone for the whole recording (a mute switch, or System
    Settings > Sound > Input with the input volume all the way down) and stay
    quiet. Call, title "Muted test", play a video 30 s, Stop. → Done, with
    "Your microphone was silent." under its row in the menu and in its
    detail. Restore the input volume. Call, title "Quiet call test", talk 30 s
    with nothing playing, Stop. → "The call channel was silent." Covers: T5,
    step 08.
27. Call, title "Quit test", Record, play audio 30 s, menu > Quit earshot. →
    it quits within a few seconds; the new folder has both FLACs and
    stop_reason "interrupted". Open earshot. → the library; "Quit test"
    reaches Done. Covers: M5.
28. Stop earmark on the Spark (the Mac's network stays up). Call, title
    "Crash test", Record, play audio 30 s, force quit earshot
    (Option-Command-Esc). → nothing new in `~/Notes/meetings/business`. Open
    earshot. → within a few seconds the folder appears with both FLACs
    (`afinfo`: about 30 s), stop_reason "interrupted"; the menu says "A
    recording that was cut short when earshot closed has been saved."; its
    row reads "Waiting for earmark. earshot tries again every few minutes.";
    `earshot pending` lists it. Covers: M6.
29. Title "Offline test", record 30 s, Stop. → its row reads "Waiting for
    earmark. earshot tries again every few minutes." Covers: T4.
30. iPhone (earmark still stopped): record 30 s titled "Phone offline", Stop
    (it waits for earmark). Share > Send to earshot on a Mac, Include audio
    on, AirDrop to this Mac. → earshot comes forward with "Import “Phone
    offline”", its date, "No transcript yet", "With audio", Save to
    Business. (If the file only lands in Downloads, double-click it and
    report.) Import. → the library shows it selected; Pending lists it as In
    person. Covers: I2.
31. Start earmark. Do not click earshot or its menu. → "Crash test" and
    "Offline test" reach Done within about 5 minutes plus transcription time
    (the retry timer runs every 300 s from launch, so the wait is up to one
    interval); earmark's log shows their POSTs and
    none for "Phone offline", which stays in Pending with no transcript.
    Click Transcribe on "Phone offline". → Done; its speaker is ROOM.
    Covers: T4, I2.
32. Cmd-, → a Recording section with a Microphone picker set to "System
    default (<your input>)" listing your inputs. Plug in the USB microphone.
    → it appears while Settings is open. Choose it, quit and reopen earshot.
    → still chosen; the menu says "Microphone: <its name>". Unplug it, title
    "Unplugged test", Record. → "The microphone "<its name>" is not
    connected. Connect it, or choose another one in earshot's Settings.
    Nothing was recorded." and no new folder; the title field still says
    "Unplugged test". Covers: M8.
33. Plug the USB microphone in. Call, title "Mic unplug test" (replace the
    old title), Record, talk 20 s, unplug it. → within about 5 s the
    menu-bar item is idle and the menu says "The recording stopped because
    the microphone stopped sending audio. It may have been disconnected. What
    was recorded is saved."; the folder holds about 20 s with stop_reason
    "recorder-exited". Choose AirPods as the microphone in Settings, title
    "AirPods test", record, talk 20 s, put the AirPods in their case. → the
    same. Set the Microphone back to System default. Covers: M11.
34. Title "Sleep test", Record, Apple menu > Sleep; wake after 30 s. → the
    menu says "The recording stopped because the Mac went to sleep. What was
    recorded is saved."; `meeting.json` has stop_reason "interrupted"; it
    reaches Done. Covers: M13.
35. System Settings > Notifications > earshot: Allow notifications off. Title
    "Silent test", record 30 s, Stop. → no notification; the row reaches
    Done. Turn notifications back on. Covers: T7.

**E. Long jobs and the library (about 60 minutes)**
Starts with: library on the archive; mode as last used; microphone System
default; notifications allowed; every row Done; earmark up.

36. Pending: Transcribe item 2's largest WAV meeting. → Uploading while it
    converts and uploads; scrolling and opening other meetings stay
    responsive; earmark's log shows a POST answered 202 (not 413). When it
    shows Waiting or Transcribing, quit earshot and open it. → it continues
    to Done with no second POST for it; its folder has `transcript.json` and
    `transcript.md`. Covers: B9, B4.
37. Call, title "Long call", play a podcast 10 minutes, Stop. When its row
    shows Waiting or Transcribing: its library row and its detail show that
    status; Rename… to "Long call renamed" (→ the new title shows);
    Delete… (→ refused: "This meeting is being transcribed. Try again when
    it is finished."); Pending (→ its row shows the status and no Ignore
    button). Quit earshot and open it. → it continues to Done; earmark's log
    has one POST /v1/calls for it; `meeting.json` title "Long call renamed".
    If it reaches Done before you finish, repeat with a 20-minute recording
    titled "Long call 2". Covers: T3, L6, L7, B7, T9.
38. Open "Weekly sync", Summarize. → the row shows "Sending for a summary",
    then "Summary waiting" or "Summarizing", then "Summarized"; the notes
    appear without a relaunch. Summarize "Real call"; while it says Summary
    waiting or Summarizing, quit earshot and open it. → its notes arrive;
    earmark's log has one POST /v1/summaries for it, or a second that
    returned the same job. Covers: L4.
39. In Terminal `cd ~/Notes/meetings` and `shasum
    personal/<date>_room-test/transcript.md`. Rename
    "Room test" to "Room test renamed". → the list and `meeting.json` show
    the new title; the folder is still `<date>_room-test`; the `shasum` is
    unchanged. Covers: L5.
40. On "Weekly sync": Reveal in Finder → Finder with its folder selected.
    Copy Recording Pointer, paste into TextEdit (Format > Make Plain Text). →
    `**Recording**: /Users/<you>/Notes/meetings/business/<date>_weekly-sync/`
    and no extra line, as `earshot rec` prints for that folder. Covers: L10,
    L11.
41. With the library open, pick a small meeting with notes from item 2, in
    any context, and use its path as `<context>/<meeting>` below. In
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
    `<date>` (the part of its folder name before the title) so the folder name
    parses; if `/tmp` is on another volume, `mv`
    copies, which is fine.) Covers: L12, L14.

**F. Moving the meetings folder (about 30 minutes; a scratch folder)**
Starts with: library on the archive; every row Done; earmark up.

42. Settings > Meetings folder > Choose…, Shift-Command-H, New Folder
    `earshot-scratch`, Choose. Quit earshot and open it. → the library,
    empty ("No meetings here."); Settings shows `~/earshot-scratch`. Title
    "Scratch test", record 20 s, Stop; wait for Done. → it is listed and in
    `~/earshot-scratch/business/`. Covers: L13 (setup).
43. In Finder rename `earshot-scratch` to `earshot-scratch-2` while earshot
    runs. → the library still lists "Scratch test"; reopened Settings shows
    `~/earshot-scratch-2`. Covers: L13.
44. `mkdir ~/earshot-moved`. Title "Move test", Record; during it move
    `~/earshot-scratch-2` into `~/earshot-moved` in Finder; Stop. → "Move
    test" is in `~/earshot-moved/earshot-scratch-2/business/`; Settings shows
    `~/earshot-moved/earshot-scratch-2`. Wait for Done. (Not the Desktop: with
    iCloud Desktop sync on, it would leave the Mac.) Covers: M9.
45. Title "Trash test", Record; during it move
    `~/earshot-moved/earshot-scratch-2` to the Trash; Stop. → the menu says
    "earshot cannot find the meetings folder. Your recording is kept in
    earshot until you choose the folder again." with "Choose Meetings
    Folder…"; the library window shows "earshot can no longer open the
    meetings folder. It may have been moved or deleted. Choose it again."
    with Choose…. Choose…, New Folder `earshot-scratch-3` in your home,
    Choose. → "Trash test" is in `~/earshot-scratch-3/business/` and the menu
    notice is gone. Wait for Done. Covers: M10.
46. Quit earshot. Move `~/earshot-scratch-3` to the Trash. Open earshot. →
    "earshot can no longer open the meetings folder. It may have been moved
    or deleted. Choose it again." with Choose…. Choose `~/Notes/meetings`. →
    the library of the archive. Covers: D8.

**G. Pending (about 30 minutes)**
Starts with: library on the archive; earshot running since item 46; earmark
up.

47. `shasum near_me.wav far_remote.wav; ls -l` in item 2's pending call.
    Transcribe it. → Uploading, Waiting, Transcribing, then it leaves
    Pending and the library shows its transcript with Alex and REMOTE; the
    same `shasum` and `ls -l` for both WAVs; the folder has `transcript.json`
    and `transcript.md` and no `.earmark.json`; `ls -A
    ~/Library/Containers/<prefix>.earshot.mac/Data/Library/Application\
    Support/Transcription/Uploads` prints nothing (allow Terminal if macOS
    asks). Covers: B2.
48. Transcribe item 2's in-person pending meeting. → its speakers are ROOM.
    Covers: B3.
49. Ignore item 2's meeting to ignore. → it leaves the list; `ls -a` in it
    shows `.earshot-ignore`; `earshot pending` no longer lists it. Turn on
    Show Ignored, Stop Ignoring. → it is back and `.earshot-ignore` is gone.
    Covers: B5.
50. In Terminal `earshot rec -c business -t "CLI test" --in-person --then
    none`; at "Anticipated duration in minutes (Enter for no limit):" press
    Enter; talk. → while it records its folder is not in Pending; in the
    library, Delete… on it → "This meeting is still being recorded. Try again
    when the recording has stopped." Stop it with Ctrl-C. → it appears in
    Pending. Delete Recording… on it. → "Delete “CLI test”?"; Delete; the
    folder is gone from Finder. Covers: B8, L9, B6.
51. A broken copy (item 2's in-person meeting):
    ```
    cp -R ~/Notes/meetings/personal/<meeting> /tmp/earshot-broken
    python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["title"]="Broken copy"; json.dump(d, open(p, "w"), indent=2)' /tmp/earshot-broken/meeting.json
    head -c 4096 /dev/urandom > /tmp/earshot-broken/far_remote.wav
    mv /tmp/earshot-broken ~/Notes/meetings/personal/<date>_broken-copy
    ```
    → "Broken copy" appears in Pending. Transcribe. → its row and detail
    read "Failed: The recording's audio could not be read." and the detail
    has Retry; Retry fails the same way. Covers: T9.

**H. Import (about 30 minutes)**
Starts with: library on the archive; earmark up; the iPhone on the same
network.

52. iPhone: record 30 s titled "Phone import", wait for Done, Share > Send
    to earshot on a Mac, Include audio on, AirDrop to this Mac. → earshot
    comes forward with "Import “Phone import”", the date, "With transcript",
    "With audio", Save to Business (if only Downloads gets it, double-click
    it and report). Import. → All meetings with it selected and its
    transcript; Finder shows its folder under business with `meeting.json`,
    `transcript.json`, `transcript.md` and `far_remote.flac`; the
    `.earshotmeeting` stays in Downloads. Covers: I1.
53. Double-click that file in Downloads, Import. → "A meeting named <its
    folder> is already in the library." Import as Copy → a `<folder>-2`
    folder. Repeat, Cancel. → nothing new in Finder. Covers: I3.
54. Close the library window (earshot stays in the menu bar), double-click
    the file. → the library window opens with the Import sheet; Cancel. Quit
    earshot, double-click it again. → earshot launches and shows the sheet;
    Cancel. Covers: I4.
55. Drag the file onto the library window, then onto earshot's Dock icon. →
    the Import sheet each time; Cancel. Drag any `.txt` file onto the
    window. → nothing happens. Covers: I5.
56. A damaged file:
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
57. Finder > Get Info on the `.earshotmeeting`. → Kind "earshot meeting";
    Open with shows earshot as the default (report the name Finder shows,
    earshot or EarshotMac). Covers: I7.

**I. The long recording (about 2.5 hours)**
Starts with: library on the archive; earmark up; the Mac on power, lid
open; nothing else will play sound.

58. Call, title "Long test". Start a 2-hour podcast or video through the
    speakers, Record, close the library window. → the menu-bar item keeps
    counting with no window open. After about 10 minutes run `pmset -g
    assertions | grep -iE 'audio|PreventUserIdleSystemSleep'` and keep the
    output for the report. Leave the Mac untouched, screen on. After 2 hours:
    menu → about 2:00:00; Stop. → "Saving" (it may take a minute), then idle.
    Leave the Mac idle with every earshot window closed. → a "Transcript
    ready" notification without touching the Mac; note the minutes from Stop.
    `afinfo` of both FLACs: about 7200 s each, within a second; stop_reason
    "manual"; earmark's log one POST /v1/calls for it. If the Mac slept and
    the recording stopped, report it with the `pmset` output. Covers: M7,
    T10, brief (2-hour recording).

**J. A revoked token (about 15 minutes)**
Starts with: every row Done (revoking deletes the token's jobs on earmark);
`alex-mac` stored; earmark up.

59. On the Spark `earmark token revoke alex-mac`. Title "Revoke test", record
    30 s, Stop; open earshot from the menu. → the token screen with "earmark
    no longer accepts the stored token. Enter a new one from the operator.";
    the row reads "Waiting for earmark. It did not accept the token." With
    the token screen showing, double-click the "Phone import" file in
    Downloads. → no sheet. Enter the revoked token, Check. → "earmark did not
    accept this token. Check it, or ask the operator for a new one." On the
    Spark `earmark token add alex-mac-2`; enter it, Check, Save. → the
    library with the Import sheet (Cancel); "Revoke test" reaches Done.
    Covers: T6, I8, step 09.

**K. Evidence and clean-up (about 30 minutes)**
Starts with: `alex-mac-2` stored; nettop still logging.

60. Stop `nettop` with Ctrl-C. Run:
    ```
    python3 -I -c 'import re,sys
    cur, seen, procs = None, set(), set()
    for line in open(sys.argv[1], errors="replace"):
        f = line.rstrip("\n").split(",")
        if len(f) < 2 or not f[1]: continue
        if re.match(r"(tcp|udp)[46] ", f[1]):
            if cur and cur.startswith("EarshotMac."):
                peer = f[1].split("<->")[-1]
                if "*" not in peer: seen.add(peer)
        else:
            cur = f[1]; procs.add(cur)
    print("launches:", len([p for p in procs if p.startswith("EarshotMac.")]))
    print("\n".join(sorted(seen)) or "no connections recorded")' ~/earshot-nettop.csv
    dscacheutil -q host -a name <earmark-host>
    ```
    → "launches:" at least 10 (one per opening of earshot since item 15);
    every other line is earmark's address (from `dscacheutil`) with its port.
    Any other address fails the item; "no connections recorded" or a launch
    count of 1 means nettop did not follow relaunches: report it. If you have
    Little Snitch, its Network Monitor for earshot may be added to the
    report. Covers: L15, B9, brief (no host but earmark).
61. Delete "Weekly sync" in the library: Delete… → "Delete “Weekly sync”?"
    with "The meeting folder, with its audio, transcript and notes, is
    removed. This cannot be undone."; Delete → gone from the list and from
    Finder. Delete the sitting's other meetings, in the app or by moving
    their folders to the Trash: Room test renamed, Real call, Muted test,
    Quiet call test, Quit test, Crash test, Offline test, Phone offline, Mic
    unplug test, AirPods test, Sleep test, Silent test, Long call renamed
    (and Long call 2), Phone import and its `-2` copy, Long test, Revoke
    test, Broken copy. Then run item 21's command with
    `~/earshot-archive-after.txt` and `diff ~/earshot-archive-before.txt
    ~/earshot-archive-after.txt`. → only added lines (`>`), each a
    `transcript.json` or `transcript.md` in a meeting transcribed in items
    36, 47 and 48 (if item 2's pending meetings held a stale `.earmark.json`,
    the diff also shows it removed, a `<` line: expected, since the app
    deletes it when it transcribes the meeting). Leave Settings as they are; `alex-mac-2` stays the Mac's
    token. Covers: L8, brief (archive).

**Report back.** For each item pass or fail and what you saw, with a
screenshot of any unexpected message. Also: item 5's validation result and
any ITMS code; item 15's icon and Debug menu result (A2); item 6's Provisioning Profile line; item 7 (ran, or skipped
with the `codesign` answer); item 10's case; item 13's version, build and
path; item 30's and 52's AirDrop behaviour; item 57's name; item 58's
`pmset` output and minutes; item 60's output with the address replaced by
`<earmark>`; any item not run because the archive had no such meeting.
Replace personal names in device names or labels with "Alex".

**Passing G5.** Every item passes. Item 10 passes with either case,
reported. Items 30 and 52 pass if the sheet appears after a double-click
in Downloads. Item 37 passes on "Long call 2" if needed. If item 5 is
refused, G5 cannot pass until the cause (an icon error, or the profile) is
fixed. Then G5 is done;
the operator (or the main session) flips it in `apps/PLAN.md`, and step 25
retires the command-line tool.

Gate G5 is yours.

### 4.3 `apps/APPLE-SETUP.md`

- Section 4 step 4: "Pick the iPhone (or "My Mac") ..." stays; add one
  sentence: the Mac app's signing may show "Provisioning Profile: None
  Required"; see `RELEASE.md` section 6 on ITMS-90889.
- Section 5: "TestFlight for both apps ... `RELEASE.md` sections 4 and 7".
- New **section 8, The Mac's network path to earmark**: at home the Mac
  reaches earmark on the LAN; away, the WireGuard app for macOS with
  on-demand on. If earmark's TLS uses your own CA, double-click its `.cer`,
  open it in Keychain Access, Trust > When using this certificate: Always
  Trust (install only your CA). Check with `curl
  https://<earmark-host>/healthz` → a small JSON answer.
- New **section 9, Where the Mac keeps meetings**: the meetings folder is
  yours (default `~/Notes/meetings`). Do not choose a folder inside iCloud
  Drive, or inside Desktop or Documents while System Settings > [your name] >
  iCloud > Drive > Desktop & Documents Folders is on: meetings would go to
  iCloud. Time Machine to your own disk is fine. earshot's settings,
  unfinished recordings and upload copies are in
  `~/Library/Containers/<prefix>.earshot.mac`; the token is a device-only
  Keychain item.

### 4.4 `README.md`

- Opening: keep the first two paragraphs' purpose; change the third so it no
  longer says the Mac needs only `python3` and `ffmpeg` (that is the CLI).
  The hard-rule paragraph covers the apps (HTTPS to earmark over the LAN or
  WireGuard) and the CLI (SSH tunnel).
- New `## The Mac app` before `## The iPhone app`: the menu-bar recorder
  (call with all system audio plus your microphone, or in person), the
  library window (browse, search, summaries, rename, delete, Reveal in
  Finder, Copy Recording Pointer), Pending for the CLI backlog (Transcribe,
  Ignore, Delete Recording), import of `.earshotmeeting` bundles from the
  iPhone; it reads the CLI's `~/Notes/meetings` as it is, with no
  migration; installed through TestFlight, macOS 26 or later, sandboxed,
  contacts no host but earmark. "This is the way to use earshot on a Mac."
  Links: `apps/README.md`, `apps/APPLE-SETUP.md`, `apps/RELEASE.md`,
  `apps/LIVE-CHECKLIST.md`, `apps/DESIGN.md` (one list after the iPhone
  section serves both).
- `## The iPhone app`: drop "The Mac app is being built and will replace the
  command-line tool, which keeps working until then."; add that it sends
  meetings to the Mac app.
- New `## The command-line tool (being retired)` immediately before `## How
  it works`: the sections below describe the CLI; it keeps working until the
  Mac app passes its milestone check (gate G5), and is then removed (step
  25); new users should use the Mac app; the archive needs no migration.
- `## Roadmap`: remove the Mac app bullet.

## 5. Behaviour and edge cases

### 5.1 State ledger (what each part starts with)

| Before part | Build | Folder | Token | earmark | Title / mode / Save to | Permissions, notifications | Mic setting |
|---|---|---|---|---|---|---|---|
| A (6) | none, then Xcode | none | none | up | n/a | reset (4) | n/a |
| B (13) | TestFlight only (12 cleaned) | none | maybe in Keychain, unused | up | n/a | reset (12) | n/a |
| C (17) | TestFlight | archive | alex-mac | up | empty / Call / Business | none asked | System default |
| D (22) | TestFlight, freshly opened (17) | archive | alex-mac | up | empty / Call / Business | none asked until 23 | System default |
| E (36) | TestFlight | archive | alex-mac | up (restarted in 31) | empty / last used / Business | all allowed (35 restores) | System default (33 restores) |
| F (42) | TestFlight | archive, then scratch | alex-mac | up | empty / last used / Business | allowed | System default |
| G (47) | TestFlight, opened in 46 | archive (46) | alex-mac | up | empty / Call / Business | allowed | System default |
| H (52) | TestFlight | archive | alex-mac | up | as G | allowed | System default |
| I (58) | TestFlight, opened in 54 | archive | alex-mac | up | empty / Call / Business | allowed | System default |
| J (59) | TestFlight | archive | alex-mac (revoked in 59) | up | empty / Call / Business | allowed | System default |
| K (60) | TestFlight | archive | alex-mac-2 | up | empty | allowed | System default |

Step 22a's items change no state: A1 is part of item 5's upload, A3 is a
look at the menu in item 8 and the window item 11 already opens, and A2 is a
look at the Dock, Finder, Launchpad and menu bar in item 15, before setup.
The Debug menu and the Capture Spike window exist only in part A's Xcode
build; from item 13 on they are absent.

Relaunches (title empty, mode Call, Save to default afterwards): 15 (twice),
17, 23 (only if macOS asks), 27, 28 (force quit), 32, 36, 37, 38, 42, 46,
54. Permission changes: 23 (first prompts), 26 (input volume, restored), 35
(notifications, restored). No launch arguments exist on the Mac. Xcode build
only in part A. earmark stopped only from 28 to 31; the token revoked in 59.
The meetings folder is the archive except items 42 to 46.

### 5.2 Order is load-bearing

- Item 4 before Cmd-U (7): the test host is the real app; with a stored
  server and token it would start transcribing the archive's Mac meetings
  during the tests.
- Item 5 early: processing overlaps part A, and a refusal stops the sitting
  before any device time is spent. It also holds A1, so the upload that
  part B installs is the one checked for icon errors.
- Items 8 and 11 (A3) are in part A because only the Xcode Debug build has
  the Debug menu; item 15 (A2) is the first look at the TestFlight build, so
  it needs the install of item 13 and happens before any setup or recording.
- Item 12 between the builds: same bundle ID, so shared settings and
  permissions would make part B neither a first run (D6) nor a first prompt
  (23); Clean Build Folder removes the Xcode copy so Finder opens bundles
  with the TestFlight copy (13's `mdfind` shows one path).
- Item 14 before item 15: nettop covers every launch of the TestFlight app.
- Part C before any recording: T8 and the archive check need the archive as
  the CLI left it; item 21's diff is taken after browsing, searching and the
  5-minute wait.
- Item 23 is the first saved recording, so the notification prompt appears
  there (asked once per bundle ID).
- Items 28 to 31 share one earmark outage: M6's recovered recording stays
  pending (so `earshot pending` lists it), T4 waits, and I2's import has a
  phone meeting with no transcript.
- Item 36 before 37: earmark busy with the long meeting makes item 37's
  Waiting window longer (not guaranteed; hence the "Long call 2" fallback).
- Part F uses a scratch folder: M9, M10, L13 and D8 move or trash the
  meetings folder, which must never be the archive. Item 44 avoids the
  Desktop (iCloud Desktop sync).
- Item 59 last among earmark checks: revocation deletes `alex-mac`'s jobs;
  every row is Done first. Item 59 also hosts I8 (a setup screen without
  removing the token, for which there is no UI).
- Item 61 after 60, and the final diff after every deletion.

### 5.3 Expected results that changed from the earlier lists

- M3 and M4 "holds only": transcription now adds `transcript.json` and
  `transcript.md` within minutes, so they check for the audio files and the
  absence of `near_me.flac`, not "only".
- M6 "`earshot pending` lists it" holds only because earmark is stopped;
  otherwise the app transcribes the recovered recording at once.
- M9's destination is `~/earshot-moved`, not the Desktop.
- M10 moves the folder to the Trash without emptying it: the Trash rule makes
  it lost either way, and emptying would delete the operator's other Trash.
- T9's "a failed one has Retry" is made to happen (item 51), since no other
  item fails a transcription.
- I8 uses the token screen of a revoked token (item 59).
- L12's copy gets its own title, so it can be told from its original.
- Step 09's Mac "WireGuard off and away from home" is Wi-Fi off (item 9).
- I7 and the app's Finder name are reported, not asserted (2.3).

### 5.4 Things easy to get wrong

- Every quoted message is copied from the code with its punctuation (the
  list in section 7); the curly quotes in "Delete “<title>”?" and "Import
  “<title>”" are the code's.
- The Mac never shows "Uploading <n>%" (foreground transport): write
  "Uploading".
- No `devicectl` command is used on the Mac; the container is a folder
  under `~/Library/Containers`.
- `Application\ Support` needs the escape (or quotes) in item 47.
- The `nettop` process name is `EarshotMac`, not earshot.
- Placeholders only: `<earmark-host>`, `<prefix>`, `<token>`, `Alex`,
  `alex-mac`, `alex-mac-2`, `/Users/<you>`.
- The Mac items say "click", not "tap".
- Capture Spike (the Debug menu, Option-Command-R) runs only on the Xcode
  Debug build. In the TestFlight build it is absent, and item 15 checks that.

## 6. Tests

This step changes documents only. `make check` must still pass unchanged.

| # | Criterion | Check |
|---|---|---|
| 1 | `RELEASE.md` covers archiving and uploading the Mac app: section 7 with the record (`earshot for Mac`, `<prefix>.earshot.mac`, `earshot-mac`), scheme `EarshotMac`, Any Mac, Product > Archive, Validate App, Distribute App > Custom > App Store Connect > Upload with the section 4 options, TestFlight for Mac install (macOS 13, Accept, Install, "will replace what's currently installed"), and troubleshooting for ITMS-90889, the icon codes and ITMS-90296. | `grep -n` each; read. |
| 2 | `RELEASE.md` "What Apple receives" covers the Mac (identifiers, record, build, tester data; never the meetings folder's path) and section 9 says gate G5 is the operator's. | Read. |
| 3 | The Mac section is one sitting of 61 numbered items in "Before the sitting" and parts A to K, each part with a "Starts with:" line, each item with `→` and `Covers:`. | Section 7 count; read. |
| 4 | Every ID M1 to M13, T1 to T10, L1 to L15, B1 to B9, I1 to I8, A1 to A3, D2, D3, D6, D7, D8 and "step 06", "step 08", "step 09", "step 10" appears in a `Covers:` tag of the Mac section. | Section 7 loop. |
| 5 | The brief's four named checks are items: a real call with both channels (25), a 2-hour recording (58), no host but earmark with `nettop` (14, 60), the archive opening unchanged (2, 21). | Read; grep. |
| 6 | Every message quoted in the Mac section is in the code exactly (the list in section 7). | Section 7 loop. |
| 7 | D7's item says how the result is reported (which case, with the Provisioning Profile line) and that adding `keychain-access-groups` is the operator's decision. | Read items 6 and 10. |
| 8 | Tokens: the Mac gets `alex-mac`, then `alex-mac-2`; the iPhone keeps its own; the operator token is never used or revoked. | `grep -n 'token add\|token revoke'`; read. |
| 9 | The iPhone section, the "Step 18" section and the "Gates G1 and G2" section are unchanged. | Section 7 diffs. |
| 10 | `README.md` presents the Mac app as the way to use earshot (a "## The Mac app" section before "## The iPhone app") and marks the CLI as being retired ("## The command-line tool (being retired)"), with the Roadmap's Mac bullet gone. | `grep`; read. |
| 11 | `APPLE-SETUP.md` has sections 8 and 9 as in 4.3. | Read. |
| 12 | The step ends by telling the operator gate G5 is theirs, in `RELEASE.md` section 9 and as the Mac section's last line. | `grep -n 'G5 is yours'`. |
| 13 | (Added.) `make check` passes; no em-dash in the changed docs; relative links resolve; only the files of section 3 changed; no live identifier. | Section 7. |
| 14 | (Added.) No destructive step touches the archive: items 43 to 46 act only on scratch folders, items 41, 50 and 51 on copies or sitting meetings, and item 61's diff expects only added transcript files. | Read. |

No fakes: nothing is compiled.

## 7. Verification

In the sandbox, from the repo root:

```sh
make check
git diff --name-only origin/apps...HEAD; git status --short   # before the commit, read both
#   expect exactly: README.md apps/APPLE-SETUP.md apps/DESIGN.md apps/LIVE-CHECKLIST.md
#                   apps/RELEASE.md apps/steps/23-mac-milestone.md
grep -nP '\x{2014}' README.md apps/RELEASE.md apps/LIVE-CHECKLIST.md apps/APPLE-SETUP.md apps/DESIGN.md   # expect nothing
python3 -I - <<'EOF'
import re, pathlib, sys
bad = []
for f in ["README.md", "apps/RELEASE.md", "apps/LIVE-CHECKLIST.md", "apps/APPLE-SETUP.md"]:
    p = pathlib.Path(f)
    for m in re.finditer(r"\]\(([^)\s]+)\)", p.read_text()):
        t = m.group(1).split("#")[0]
        if not t or "://" in t or t.startswith("mailto:"):
            continue
        if not (p.parent / t).exists():
            bad.append(f"{f}: {t}")
print("\n".join(bad) or "links OK"); sys.exit(1 if bad else 0)
EOF
diff <(git show origin/apps:apps/LIVE-CHECKLIST.md | awk '/^## iPhone \(gate G4\)/{f=1} /^## Mac \(gate G5\)/{f=0} f') <(awk '/^## iPhone \(gate G4\)/{f=1} /^## Mac \(gate G5\)/{f=0} f' apps/LIVE-CHECKLIST.md)   # expect nothing
diff <(git show origin/apps:apps/LIVE-CHECKLIST.md | awk '/^## Step 18/{f=1} f') <(awk '/^## Step 18/{f=1} f' apps/LIVE-CHECKLIST.md)   # expect nothing
mac=$(awk '/^## Mac \(gate G5\)/{f=1} /^## Step 18/{f=0} f' apps/LIVE-CHECKLIST.md)
printf '%s\n' "$mac" | grep -cE '^- \[ \] \*\*[0-9]+\.\*\*'          # expect 61
printf '%s\n' "$mac" | grep -c '^Starts with:'                        # expect 11 (parts A to K)
for id in M1 M2 M3 M4 M5 M6 M7 M8 M9 M10 M11 M12 M13 T1 T2 T3 T4 T5 T6 T7 T8 T9 T10 \
          L1 L2 L3 L4 L5 L6 L7 L8 L9 L10 L11 L12 L13 L14 L15 B1 B2 B3 B4 B5 B6 B7 B8 B9 \
          I1 I2 I3 I4 I5 I6 I7 I8 A1 A2 A3 D2 D3 D6 D7 D8 'step 06' 'step 08' 'step 09' 'step 10'; do
  printf '%s\n' "$mac" | grep -Eq "Covers:.*\b$id\b" || echo "missing $id"
done                                                                  # expect nothing
flat=$(printf '%s\n' "$mac" | tr '\n' ' ' | tr -s ' ')   # messages wrap across lines
while IFS= read -r s; do
  printf '%s\n' "$flat" | grep -qF -- "$s" || echo "not in checklist: $s"
  grep -rqF -- "$s" apps/EarshotCore/Sources apps/Shared/Sources apps/macOS || echo "not in code: $s"
done <<'EOF'
earmark accepted the address and the token.
Could not reach earmark at this address. Check the address, and that WireGuard or the home network is connected.
earmark did not accept this token. Check it, or ask the operator for a new one.
earmark no longer accepts the stored token. Enter a new one from the operator.
earshot can no longer open the meetings folder. It may have been moved or deleted. Choose it again.
earshot could not save the token in the Keychain (error
This copy of earshot is not allowed to use the Keychain. Install earshot through TestFlight.
A token is stored on this device.
Not chosen
No meetings here.
Starting. macOS may ask for permission; answer within a minute.
System default (
A recording that was cut short when earshot closed has been saved.
is not connected. Connect it, or choose another one in earshot's Settings. Nothing was recorded.
The recording stopped because the microphone stopped sending audio. It may have been disconnected. What was recorded is saved.
The recording stopped because the Mac went to sleep. What was recorded is saved.
earshot cannot find the meetings folder. Your recording is kept in earshot until you choose the folder again.
Choose Meetings Folder
Transcript ready
A recording has been transcribed. Open earshot to read it.
Waiting for earmark. earshot tries again every few minutes.
Waiting for earmark. It did not accept the token.
Your microphone was silent.
The call channel was silent.
The recording's audio could not be read.
This meeting is being transcribed. Try again when it is finished.
This meeting is still being recorded. Try again when the recording has stopped.
Sending for a summary
Summary waiting
Summarizing
Summarized
The meeting folder, with its audio, transcript and notes, is removed. This cannot be undone.
**Recording**: 
ignored recordings hidden.
Show Ignored
Stop Ignoring
Delete Recording
No transcript yet
With transcript
With audio
Import as Copy
is already in the library.
earshot could not import this file: 
Nothing was added to the library.
earshot meeting
Play test tone
EOF
grep -n 'G5 is yours' apps/RELEASE.md apps/LIVE-CHECKLIST.md                           # both files
grep -nE 'ITMS-90889|ITMS-90236|ITMS-90296|Validate App|earshot for Mac|earshot-mac|replace what' apps/RELEASE.md
grep -nE '^## The Mac app|^## The iPhone app|^## The command-line tool \(being retired\)' README.md   # in this order
grep -nE 'token (add|revoke)' apps/LIVE-CHECKLIST.md                                   # Mac: alex-mac, alex-mac-2 only; never "operator"
grep -nE '[a-z0-9-]+\.(lan|local|home|internal)\b|Bearer [A-Za-z0-9]{8,}' README.md apps/RELEASE.md apps/LIVE-CHECKLIST.md apps/APPLE-SETUP.md   # expect nothing
```

Notes for the verifier: "System default (" comes from `MicrophoneChoice`;
"Choose Meetings Folder" and
"Delete Recording" are followed by `\u{2026}` in the code, so the grep uses
the prefix. The checklist may write `→` lines with
wording changes around the quoted strings, never inside them.

**CI's macOS job** runs `make check-apple` unchanged; this step changes
nothing it builds.

**The operator (gate G5):** run the Mac sitting from item 1 to item 61 with a
TestFlight build made by `RELEASE.md` section 7, and report back as its
"Report back" part asks. The first things to try, as action and expected
result:

- `RELEASE.md` 7.2 step 5, Validate App. → passes. If it reports an icon
  error, report it (step 22a should have prevented it); if ITMS-90889, report
  it and stop: `keychain-access-groups` is your decision.
- Item 10 (Save from the Xcode build). → it saves, or shows the -34018
  message; report which with item 6's Provisioning Profile line.
- Item 14's `nettop` command and item 60's filter. → a CSV that grows and a
  filter that lists only earmark's address; if the CSV layout differs,
  report its first 20 lines with addresses replaced.

The verifier lists every checklist item as UNVERIFIED.

## 8. Deviations

- **`apps/DESIGN.md`** (agent contracts only; section 2 untouched), made by
  the planner:
  - 4.5 ("Pinned by step 11"), "The Keychain item": "(TestFlight builds have one)" replaced: a
    TestFlight build must carry a profile (ITMS-90889), Xcode embeds one only
    for a restricted entitlement, earshot's are all unrestricted, the sitting
    finds out, and `keychain-access-groups` is the operator's decision.
  - 7: two risk bullets, "A Mac TestFlight upload may be refused for a
    missing provisioning profile" (icons were added by step 22a) and "A Mac
    meetings folder in a synced place leaves the Mac".
- **`apps/APPLE-SETUP.md`** is edited (the orchestrator allowed it "as
  needed"): Mac network path and meetings folder placement.
- **Merged and reworded device checks** (5.3): M3/M4 "only", M6's
  `earshot pending` under an earmark outage, M9 not on the Desktop, M10
  without emptying the Trash, T9's failure made on a broken copy, I8 on the
  revoked-token screen, L12 with a retitled copy, step 09's unreachable check
  with Wi-Fi off. Several items cover more than one ID (for example item 23
  is M2, M3 and T1).
- **Two items added** beyond the earlier lists: item 2/21 (archive checksum
  before and after opening) and item 61's final diff, for "the existing
  archive opening unchanged"; item 25 (a real call) and item 58 (2 hours),
  which the brief names but no earlier list held.
- **The Debug menu is not in the TestFlight build** (step 22a hid it under
  `#if DEBUG`; this plan first expected it to stay). Item 11 runs Capture
  Spike on the Xcode build, and items 8, 11 and 15 check the menu's presence
  and absence.
- **Wrapped messages.** The checklist wraps at 78 columns, so a long quoted
  message can span two lines; the section 7 loop flattens the Mac section
  (`flat`) before it greps. The words are unchanged.
- **Step 22a's A1 to A3** are folded into items 5, 8, 11 and 15 as Covers
  tags, not added as items (see the update at the end).
- **RELEASE.md sections 2 to 6 and 8 keep their numbers**, so the iPhone
  sitting's references stay right; the Mac is section 7 and G5 section 9.

## 9. Out of scope

- `keychain-access-groups` (an entitlement change; see the top). The app
  icon and the Debug menu in Release were step 22a's.
- Running anything on a device; flipping G5 (the operator).
- Family members' Macs (step 24).
- Retiring the CLI and rewriting the README for the apps only (step 25).
- A script to parse `nettop` output beyond the one-line filter.
- Setting `PRODUCT_NAME` so Finder shows "earshot" (it renames the test
  module; a follow-up if item 57 shows "EarshotMac").
- A sleep assertion while recording (a follow-up if item 58 shows the Mac
  slept).

## Orchestrator decisions (dark mode, 2026-12-01)

The operator is away; each open question took the recommended option.

1. **"No host but earmark" on the Mac is checked with `nettop`** logging the
   `EarshotMac` process for the whole TestFlight part, filtered by a stdlib
   Python line (2.4). Little Snitch is an optional extra, not required.
2. **One sitting with two builds**: part A on the Xcode build (D2, D7, the
   capabilities view, the Capture Spike), parts B to K on a fresh TestFlight
   install, with the container and permissions reset between them and the
   Xcode copy cleaned away (same bundle ID).
3. **Each device its own token**: `alex-mac` for the sitting, revoked in item
   59 and replaced by `alex-mac-2`, which the Mac keeps; the iPhone keeps its
   own; the operator token is never used or revoked.
4. **D7 is reported, not fixed**: the item records which case occurred and
   the Provisioning Profile line; `keychain-access-groups` is the operator's
   decision. If the upload itself is refused (ITMS-90889), the sitting stops
   at item 5.
5. **The archive is the meetings folder for the sitting**, guarded by a
   checksum manifest before, after opening (item 21) and at the end (item
   61). Recordings the sitting makes are titled and deleted at the end.
   Destructive folder checks use scratch folders.
6. **Pending checks transcribe real CLI meetings** the operator picks (it is
   what the app is for, and their audio is checked unchanged); deletions and
   failures use copies or the sitting's own CLI recording.
7. **Unreachable for the Check button is Wi-Fi off**; for transcription it
   is earmark stopped on the Spark with the network up, one outage covering
   M6, T4 and I2.
8. **State is reset by relaunching** after a Settings folder change and
   after permission changes, because the library rescans only on activation
   and macOS may restart an app on a permission change.
9. **Several earlier checks merge into one item** where they act on the same
   recording (section 4.2 `Covers:` tags), to keep the sitting near 9.5
   hours.
10. **The 2-hour recording is a call** with a podcast playing (both channels,
    `/v1/calls` at length) and doubles as M7 and T10.
11. **The app icon gap is raised to the orchestrator as a blocker for G4 and
    G5**, with step 22a recommended; this step stays documents only.
12. **RELEASE.md keeps its section numbers**; the Mac is section 7, G5
    section 9.
13. **Finder's app name and AirDrop's auto-open are reported, not asserted**,
    since neither could be checked here.
14. **Hiding the Debug menu in Release is recommended for step 22a**, not
    done here (a code change in a documents step).

## Operator answers / orchestrator update

Step 22a (app icons; the Mac Debug menu and Capture Spike window only in
Debug builds) merged after this plan was written. It resolves the blocker at
the top and decisions 11 and 14 above; the conditional wording that assumed
otherwise ("as if 22a has landed", "the Debug menu ships in the TestFlight
build", "the first needs step 22a") is dropped in the sections above.

- **The icon blocker is closed.** Both apps have an `AppIcon`;
  `make check-apple` checks the built bundles. RELEASE.md troubleshooting
  keeps an icon refusal entry, pointing at `make check-apple`, not at a code
  change.
- **The Debug menu and Capture Spike are Debug-only.** Capture Spike items
  (M12, and the step 18 G3 section, which stays byte for byte) run on the
  Xcode Debug build only.
- **22a's Mac checklist items A1 to A3 are folded into the sitting**, as
  Covers tags and no extra items (the sitting stays at 61): A1 (upload
  accepted, no icon error) in item 5 with Validate App and the upload; A2
  (TestFlight icon in the Dock, Finder and Launchpad, no Debug menu, and
  Option-Command-R does nothing) in item 15, the TestFlight first run; A3
  (the Debug build keeps the Debug menu, and Option-Command-R opens Capture
  Spike) in items 8 and 11, the Xcode part. The iPhone item 15's icon check
  is 22a's own edit and stays.
- **Step 20a** corrected step 20's residual window; no checklist item
  changes.
- **`keychain-access-groups` stays the operator's decision.** The sitting
  reports item 6 (the Provisioning Profile line), item 10 (D7) and item 5
  (Validate App and the upload), and stops if the upload is refused.
