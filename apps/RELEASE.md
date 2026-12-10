# Release runbook

The apps (called SoundMargin since step 24x; the project keeps the name
earshot) are installed through TestFlight (design decision 6). This file covers
both apps. Before you start, finish
`APPLE-SETUP.md` sections 1 to 4 and the one-time config in [`README.md`](README.md).

Apple changes these screens from time to time. If a button name differs from
what is written here, look for the nearest equivalent.

## 1. What Apple receives

- Your Apple Account and developer team (enrollment: legal name, contact
  details, payment).
- The iPhone's identifiers when Xcode registers it for development: device ID
  (UDID), model, and the name you gave the phone. Xcode's automatic signing
  does this on the first run from Xcode. Rename the phone first if its name
  holds a family member's name you would rather not share.
- The Mac's identifiers (hardware UUID, model, the name you gave it) when
  Xcode registers it for development. Xcode does this when it makes the Mac
  app's development profile, on the first build with your team (the Mac app
  needs one since step 24a). Rename the Mac first if its name holds a family
  member's name.
- The app records: the name, bundle ID, SKU and primary language you enter,
  for the iPhone app and again for the Mac app (bundle ID
  `<prefix>.earshot.mac`). Since step 24v the portal also holds a second App
  ID, `<prefix>.earshot.ios.share`, and the App Group
  `group.<prefix>.earshot.ios` (gate G8, `APPLE-SETUP.md` section 10).
- The uploaded builds: the app binary, its `Info.plist` (bundle ID, version,
  the microphone usage text; on the Mac also the system audio usage text and
  the `.earshotmeeting` document type), entitlements and privacy manifest.
  The iPhone build also holds the share extension's binary, `Info.plist`,
  entitlements (the App Group and the Keychain group, the same two as the
  app's) and privacy manifest.
  Symbols are not uploaded (the box is unticked, section 4 step 5). The
  binaries hold no earmark address and no token: both are typed in.
- TestFlight's tester data, from the phone and from the Mac: each tester's
  name and email, which builds they installed, device model and OS, session
  and crash counts, and any feedback they choose to send. A TestFlight
  feedback screenshot sends whatever is on screen; do not send one of a
  meeting.
- **Never**: audio, transcripts, notes, summaries, titles, the glossary, the
  earmark address, the token or the meetings folder's path. SoundMargin contacts
  no host but earmark; checklist item 47 proves it on your phone, and the Mac
  sitting's item 60 (`nettop`) shows it on your Mac.
- Backups: SoundMargin keeps its meetings and settings out of iCloud and Finder
  backups and the token in a device-only Keychain item (checklist item 41);
  see `APPLE-SETUP.md` section 7.

## 2. Version and build numbers

- **Version:** `MARKETING_VERSION` in `apps/project.yml`
  (`CFBundleShortVersionString`), three integers `major.minor.patch`, digits
  and periods only. Both apps share it. It changes only by a pull request to
  `apps`, when the operator decides; it stays `0.1.0` until then.
- **Build number:** `CFBundleVersion`. SoundMargin uses one integer. App Store
  Connect refuses a version and build pair it has seen (iOS), and a Mac build
  number must keep increasing even across versions. SoundMargin's rule for both
  apps: the build number only goes up and is never reused.
- **Xcode sets it at upload.** Leave **Manage version and build number**
  ticked and Xcode takes the next free number. The repo's
  `CURRENT_PROJECT_VERSION` stays `1` and is never edited for a release.
  TestFlight then shows `0.1.0 (N)`.
- If an upload is refused for a build number already used, the box was
  unticked: archive again and leave it ticked.

## 3. Once: the app record and your tester group

1. App Store Connect (appstoreconnect.apple.com) > Business: sign the latest
   agreement if one is waiting (the Account Holder must).
2. Run the iPhone app once from Xcode on your phone (`APPLE-SETUP.md`
   section 4), so the bundle ID `<prefix>.earshot.ios` is registered. Skip
   this if it is already registered. In the checklist sitting, do it after
   item 5, since it installs the current build over any old one.
3. Apps > + > New App: platform iOS; name `SoundMargin` (names are unique per
   account and across the store; if refused, use for example
   `SoundMargin (Alex)`;
   the name under the icon comes from the app, not from this record); primary
   language; bundle ID `<prefix>.earshot.ios`; SKU `earshot-ios`; user access
   Full. Create. Creating a record publishes nothing.
4. Apps > SoundMargin > TestFlight > + next to Internal Testing; name the group
   (for example `Me`); tick **Enable automatic distribution**; Create; Invite
   Testers; tick yourself; Add.

## 3a. Once, after step 24x: rename the app records

The apps are called SoundMargin, but the App Store Connect records are still
named `earshot` and `earshot for Mac`, and TestFlight shows those names. Rename
them by hand:

1. App Store Connect > Apps > earshot > App Information > Name:
   `SoundMargin` > Save.
2. Apps > earshot for Mac > App Information > Name: `SoundMargin for Mac` >
   Save.

Names are unique across the store. If `SoundMargin` is refused, use for
example `SoundMargin (Alex)`. The bundle IDs and SKUs stay as they are. If
Apple's screens differ, look for the nearest equivalent (see the start of this
file).

## 4. Each release: archive and upload

1. On the Mac, on the commit to release (the `apps` branch), run `make check`
   and `make check-apple`. Both must pass.
2. Run `make apple-project`, then open `apps/Earshot.xcodeproj`.
3. Choose the scheme `EarshotiOS` and the run destination **Any iOS Device
   (arm64)**.
4. **Product > Archive**. The Organizer opens on the new archive (or
   **Window > Organizer** > Archives). One archive of the `EarshotiOS`
   scheme holds both the app and its share extension. With automatic
   signing, Review shows two profiles: `EarshotiOS.app` and
   `EarshotShare.appex`.
5. Select it, then **Distribute App** > **Custom** > **App Store Connect** >
   **Upload**. Options: **Upload your app's symbols** off; **Manage version
   and build number** on; **TestFlight internal testing only** on; Strip
   Swift symbols as offered. Signing: **Automatically manage signing**.
   Review, then **Upload**. (The preset **TestFlight Internal Only** is an
   alternative, but Custom shows each box, so symbols can be left out.)
6. Wait for the email that processing is complete (minutes to an hour). App
   Store Connect > SoundMargin > TestFlight lists the build. No export compliance
   question appears, because `Info.plist` declares
   `ITSAppUsesNonExemptEncryption` NO (SoundMargin uses only HTTPS from the
   system).
7. With automatic distribution, the build goes to your group. Otherwise add
   it to the group by hand.

The TestFlight build is a Release build. The DEBUG-only parts used by some
checks (launch arguments, the "Testing (Debug build)" switch, test fakes) are
not in it, which is why part A of the checklist uses the Xcode build.

## 5. Install as an internal tester

1. On the iPhone install **TestFlight** from the App Store and sign in with
   the same Apple Account.
2. Open TestFlight (or the invitation email's View in TestFlight). Accept
   SoundMargin, then tap **Install**. A later build shows **Update**; meetings
   and settings are kept across updates.
3. A build stops opening 90 days after upload. TestFlight shows the days
   left. Upload a new build before then.
4. Deleting the app and installing again starts fresh (setup screen,
   permission prompts). The token may survive in the Keychain; setup asks for
   it anyway.

## 6. Troubleshooting

- `make check-apple` stops with "needs Xcode", or `swift test` fails with
  many `plugin for module 'TestingMacros' not found` errors: the Command
  Line Tools are selected instead of Xcode. Run
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`, or
  start the command with
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- Archive is greyed out: pick Any iOS Device, not a simulator.
- Distribute or Archive says a profile does not include the App Groups
  capability or the `com.apple.security.application-groups` entitlement:
  finish `APPLE-SETUP.md` section 10, then archive again.
- The archive appears under Other Items or is a generic archive:
  `EarshotShare` must have `SKIP_INSTALL: YES` in `apps/project.yml`; report
  it.
- SoundMargin is not in the share sheet: see `APPLE-SETUP.md` section 10 step 7.
- No team, or "no accounts": Xcode > Settings > Apple Accounts.
- Build number refused: see section 2.
- App name refused: see section 3 step 3.
- Build stuck in processing: wait for the email, and check the account's
  agreements.
- Upload or Validate App refused for an icon (ITMS-90022, ITMS-90704,
  ITMS-90717 or ITMS-90236): both apps carry an icon since step 22a, so the
  archive should have one. Run `make check-apple`, which checks the icons in
  the built bundles, and report the message. Do not edit the icon files by
  hand; `apps/ci/app_icon.py` makes them from `apps/art/SoundMargin.png`,
  a copy of the operator's picture with the same pixels and without its
  metadata record
  (`apps/README.md`).
- Mac upload or Validate App refused with ITMS-90889 ("missing a
  provisioning profile"): since step 24a the Mac app carries Keychain
  Sharing (`keychain-access-groups`, its own group only), so Xcode embeds a
  profile. Check that the archive was made from a commit that has it
  (`grep -c keychain-access-groups apps/macOS/Support/EarshotMac.entitlements`
  prints 1) and that the target's Signing & Capabilities shows a profile,
  not "None Required". If both hold, report the message and stop.
  `make check-apple` does not catch this: its Mac build is signed without a
  team and without the Keychain group.
- The Mac app run from Xcode says it "could not save the token in the
  Keychain (error -34018)": the build has no profile. Check that Signing &
  Capabilities shows your team and a profile, then report.
- ITMS-90296 (App Sandbox not enabled): run `make check-apple`, which checks
  the signed entitlements, and report.
- Mac Archive greyed out: pick the run destination Any Mac.

## 7. The Mac app

### 7.1 Once: the Mac app record and its tester group

As section 3, with these values: platform macOS; name `SoundMargin for Mac` (one
name per app; `SoundMargin` is the iPhone record's); bundle ID
`<prefix>.earshot.mac`; SKU `earshot-mac`; user access Full. If the bundle ID
is not in the New App list, either register it at developer.apple.com >
Certificates, Identifiers & Profiles > Identifiers > + > App IDs > App,
Explicit `<prefix>.earshot.mac`, no capabilities, or let the first upload
create the record. Then make the internal group with **Enable automatic
distribution** and yourself as tester, as section 3 step 4.

### 7.2 Each release: archive and upload

1. `make check` and `make check-apple` pass on the commit.
2. `make apple-project`, then open `apps/Earshot.xcodeproj`.
3. Choose the scheme `EarshotMac` and the run destination **Any Mac** (Apple
   silicon and Intel).
4. **Product > Archive**. The Organizer opens on the new archive (or
   **Window > Organizer**). The archive holds
   `SoundMargin.app`; the Organizer may list it as SoundMargin.
5. **Validate App** first. It reports a missing or bad icon, a missing
   provisioning profile or a sandbox problem before anything is uploaded
   (section 6).
6. **Distribute App** > **Custom** > **App Store Connect** > **Upload**, with
   the same options as section 4 step 5: symbols off, **Manage version and
   build number** on, **TestFlight internal testing only** on where offered,
   **Automatically manage signing**.
7. Wait for the processing email. The Mac record's TestFlight page lists the
   build. No export compliance question appears
   (`ITSAppUsesNonExemptEncryption` NO).
8. Automatic distribution sends it to the group.

The build is a Release build: test fakes, the Debug menu and the Capture
Spike window are not in it (step 22a). That is why the checklist runs Capture
Spike from the Xcode build.

### 7.3 Install on the Mac

TestFlight for Mac needs macOS 13 or later (SoundMargin itself needs macOS 26).

1. Install **TestFlight** from the Mac App Store and sign in with the same
   Apple Account.
2. Open the invitation's **View in TestFlight**, or TestFlight > SoundMargin for
   Mac. **Accept**, then **Install**. A later build shows **Update**.
3. Apple says: "The build you choose will replace what's currently
   installed." The meetings folder, settings and token are kept across
   updates (same bundle ID). After the first SoundMargin update,
   `/Applications` holds `SoundMargin.app`. If the old `EarshotMac` app is also
   there, quit both and move the old `EarshotMac` app to the Trash; the container,
   settings, token and meetings are kept (same bundle ID).
4. A build stops opening 90 days after upload, as in section 5 step 3.
5. Do not run an Xcode build of SoundMargin alongside the TestFlight one. They
   share the bundle ID, container, settings, permissions and the token in the
   Keychain, and Finder may open `.earshotmeeting` files with the Xcode copy.
   After running from Xcode, quit it and use Product > Clean Build Folder.
   Run Product > Clean Build Folder once after updating to step 24x too, so
   an old `EarshotMac` Debug build is not left registered.
6. Removing the app (drag it from Applications to the Trash) leaves its
   settings in `~/Library/Containers/<prefix>.earshot.mac`, the token in the
   Keychain, and your meetings folder untouched.

### 7.4 What differs from the iPhone

- Build numbers must increase across versions (section 2 already holds).
- The app record is separate.
- Validate App comes first.
- The Mac's permissions (microphone, System Audio Recording, notifications)
  are asked on the first recording.

## 8. Gate G4

Gate G4 is yours: run the iPhone sitting
in [`LIVE-CHECKLIST.md`](LIVE-CHECKLIST.md#iphone-gate-g4) and report back as
it asks. The sitting installs the builds it needs.

## 9. Gate G5

Gate G5 is yours: run the Mac sitting in
[`LIVE-CHECKLIST.md`](LIVE-CHECKLIST.md#mac-gate-g5) and report back as it
asks. The sitting uploads and installs the build it needs. Step 25 retired the
command-line tool before G5, on the operator's word of 2026-12-10; G5's checks are still owed.
