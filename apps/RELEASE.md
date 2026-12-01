# Release runbook

earshot is installed through TestFlight (design decision 6). This file covers
the iPhone app; step 23 adds the Mac app. Before you start, finish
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
- The app record: the name, bundle ID, SKU and primary language you enter.
- The uploaded build: the app binary, its `Info.plist` (bundle ID, version,
  the microphone usage text), entitlements and privacy manifest. Symbols are
  not uploaded (the box is unticked, section 4 step 5). The binary holds no
  earmark address and no token: both are typed in on the phone.
- TestFlight's tester data: each tester's name and email, which builds they
  installed, device model and OS, session and crash counts, and any feedback
  they choose to send. A TestFlight feedback screenshot sends whatever is on
  screen; do not send one of a meeting.
- **Never**: audio, transcripts, notes, summaries, titles, the glossary, the
  earmark address or the token. earshot contacts no host but earmark;
  checklist item 47 proves it on your phone.
- Backups: earshot keeps its meetings and settings out of iCloud and Finder
  backups and the token in a device-only Keychain item (checklist item 41);
  see `APPLE-SETUP.md` section 7.

## 2. Version and build numbers

- **Version:** `MARKETING_VERSION` in `apps/project.yml`
  (`CFBundleShortVersionString`), three integers `major.minor.patch`, digits
  and periods only. Both apps share it. It changes only by a pull request to
  `apps`, when the operator decides; it stays `0.1.0` until then.
- **Build number:** `CFBundleVersion`. earshot uses one integer. App Store
  Connect refuses a version and build pair it has seen (iOS), and a Mac build
  number must keep increasing even across versions. earshot's rule for both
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
3. Apps > + > New App: platform iOS; name `earshot` (names are unique per
   account and across the store; if refused, use for example `earshot (Alex)`;
   the name under the icon comes from the app, not from this record); primary
   language; bundle ID `<prefix>.earshot.ios`; SKU `earshot-ios`; user access
   Full. Create. Creating a record publishes nothing.
4. Apps > earshot > TestFlight > + next to Internal Testing; name the group
   (for example `Me`); tick **Enable automatic distribution**; Create; Invite
   Testers; tick yourself; Add.

## 4. Each release: archive and upload

1. On the Mac, on the commit to release (the `apps` branch), run `make check`
   and `make check-apple`. Both must pass.
2. Run `make apple-project`, then open `apps/Earshot.xcodeproj`.
3. Choose the scheme `EarshotiOS` and the run destination **Any iOS Device
   (arm64)**.
4. **Product > Archive**. The Organizer opens on the new archive (or
   **Window > Organizer** > Archives).
5. Select it, then **Distribute App** > **Custom** > **App Store Connect** >
   **Upload**. Options: **Upload your app's symbols** off; **Manage version
   and build number** on; **TestFlight internal testing only** on; Strip
   Swift symbols as offered. Signing: **Automatically manage signing**.
   Review, then **Upload**. (The preset **TestFlight Internal Only** is an
   alternative, but Custom shows each box, so symbols can be left out.)
6. Wait for the email that processing is complete (minutes to an hour). App
   Store Connect > earshot > TestFlight lists the build. No export compliance
   question appears, because `Info.plist` declares
   `ITSAppUsesNonExemptEncryption` NO (earshot uses only HTTPS from the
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
   earshot, then tap **Install**. A later build shows **Update**; meetings
   and settings are kept across updates.
3. A build stops opening 90 days after upload. TestFlight shows the days
   left. Upload a new build before then.
4. Deleting the app and installing again starts fresh (setup screen,
   permission prompts). The token may survive in the Keychain; setup asks for
   it anyway.

## 6. Troubleshooting

- Archive is greyed out: pick Any iOS Device, not a simulator.
- No team, or "no accounts": Xcode > Settings > Apple Accounts.
- Build number refused: see section 2.
- App name refused: see section 3 step 3.
- Build stuck in processing: wait for the email, and check the account's
  agreements.

## 7. The Mac app

Step 23 adds it here. Its app record needs a different name in the same
account.

## 8. Gate G4

Gate G4 is yours: run the iPhone sitting
in [`LIVE-CHECKLIST.md`](LIVE-CHECKLIST.md#iphone-gate-g4) and report back as
it asks. The sitting installs the builds it needs.
