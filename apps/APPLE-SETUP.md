# Apple setup runbook

One-time setup to build the SoundMargin Mac and iPhone apps from Xcode and run
them on your own devices. Nothing here sends meeting data anywhere. Apple sees
your Apple Account, your devices' identifiers when you register them, and the
app binary you upload to TestFlight. It never sees audio, transcripts or
notes. Details are in [`RELEASE.md`](RELEASE.md), "What Apple receives".

Apple changes these screens from time to time. If a menu name differs, look
for the nearest equivalent.

## 1. Join the Apple Developer Program

The free tier works, but apps you install with it stop launching after
7 days until you reinstall from Xcode. The paid program (US$99 a year) makes
a development install last a year.

1. Make sure your Apple ID has two-factor authentication on (Settings > your
   name > Sign-In & Security).
2. Enroll as an **individual**. The quickest route is the **Apple Developer**
   app on the iPhone: Account > Enroll Today. You can also use
   developer.apple.com/programs/enroll in a browser. An individual enrollment
   publishes under your legal name; an organization needs a D-U-N-S number
   and isn't worth it here.
3. Pay, then wait for the confirmation email. It's usually quick, but can take
   a day or two if Apple asks for identity verification.

## 2. Xcode on the Mac

1. Install Xcode from the Mac App Store, open it once, and let it install
   the iOS platform components when it asks.
2. Xcode > Settings > Apple Accounts (Accounts in older Xcode) > + > Apple ID. Sign in. Your team appears as
   "Your Name (Personal Team)" before enrollment completes, and as your name
   with a team ID after.
3. In the same pane, select the team and choose Manage Certificates > + >
   Apple Development. Automatic signing would also create this the first
   time you build.
4. In Terminal, run `xcode-select -p`. It should print
   `/Applications/Xcode.app/Contents/Developer`. If it prints
   `/Library/Developer/CommandLineTools`, run
   `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
   `make check-apple` needs Xcode selected (see [`README.md`](README.md)).

## 3. Prepare the iPhone

1. Connect it to the Mac with a cable, unlock it, and tap **Trust** when it
   asks.
2. In Xcode, open Device Hub: the run destination menu > **Manage
   Devices…**, or **Xcode > Open Developer Tool > Device Hub**. In Xcode 26,
   press **Shift-Command-2**, or choose **Product > Destination > Manage Run
   Destinations…**. Select the phone and click **Pair** if shown. Pairing can
   take a minute the first time.
3. On the iPhone: Settings > Privacy & Security > **Developer Mode** > on.
   The phone restarts and asks you to confirm. This switch appears only after
   Xcode has seen the phone.
4. Optional: after pairing by cable, Xcode can run on the phone over Wi-Fi on
   the same network. Wireless pairing without a cable needs iOS 27 or later
   (Device Hub > + > Pair Nearby Device…).

## 4. Signing the SoundMargin apps

When the Xcode projects land in `apps/`:

1. Open the project and select the app target > **Signing & Capabilities**.
2. Tick **Automatically manage signing** and pick your team. Xcode registers
   the phone and creates the provisioning profile.
3. If Xcode says the bundle identifier is taken, change its prefix to
   something of yours (for example `com.<yourname>.earshot`). Bundle IDs are
   global across all developers.
4. Pick the iPhone (or "My Mac") as the run destination and press Cmd-R. The
   first run from Xcode registers the phone with Apple (its identifiers; see
   [`RELEASE.md`](RELEASE.md)). The Mac app's signing shows an Xcode Managed
   Profile, because its Keychain Sharing entitlement needs one; making it
   registers this Mac with Apple (see [`RELEASE.md`](RELEASE.md) section 1).

With the paid program, a development install keeps working until the profile
expires a year later. Rebuild from Xcode once a year to renew it.

## 5. TestFlight

SoundMargin is installed through TestFlight on both the Mac and the iPhone
(design decision 6). [`RELEASE.md`](RELEASE.md) sections 4 and 7 have the
steps. Archiving and uploading sends only
the app binary (not your data) to App Store Connect, and you install it
through the TestFlight app as an internal tester. Running from Xcode is for
development and for the checks in part A of the live checklist. Builds expire
after 90 days.

## 6. The iPhone's network path to earmark

The app talks to earmark's private URL. WireGuard puts the phone on your
network whenever the app needs it.

1. In the WireGuard app, edit the tunnel and turn on **On-Demand** for
   Cellular and Wi-Fi. Exclude your home Wi-Fi network if earmark is already
   reachable there.
2. If earmark's TLS proxy uses a certificate from your own CA (or a
   self-signed one), install that CA on the phone. AirDrop the CA's `.cer` or
   `.mobileconfig` file to the phone, then go to Settings > General > VPN &
   Device Management and install it. Then go to Settings > General > About >
   Certificate Trust Settings and turn on full trust for it (the checklist's
   item 9 turns this switch off and on). Without this,
   iOS refuses the connection. Install only your CA; it lets anything signed
   by that CA pass as trusted on the phone.
3. Check it: with Wi-Fi off, open Safari on the phone and load
   `https://<earmark-host>/healthz`. You should get a small JSON answer.

## 7. Keep the phone's copies off iCloud

The app marks its recordings and transcripts as excluded from iCloud Backup,
and it uses no iCloud Drive or CloudKit. Two settings are still yours:

- If you back up the phone, prefer an **encrypted Finder backup** to the Mac
  (Finder > the phone > Back up all of the data on your iPhone to this Mac,
  with Encrypt local backup ticked).
- When sharing from the app, use **AirDrop** or **Save to Files > On My
  iPhone**. The share sheet offers AirDrop and Save to Files only (SoundMargin
  hides the rest it can). In Save to Files choose On My iPhone, not iCloud
  Drive. Other apps' share extensions may still appear and can send a file
  off the phone.

SoundMargin keeps its meetings and its settings (the earmark address, your name,
the glossary) in folders marked to stay out of iCloud and Finder backups, and
the token in a device-only Keychain item. Links shared to SoundMargin from the
share sheet wait in a folder of the App Group that is also excluded from
backup; the share setup the extension needs sits in a device-only Keychain
item, like the token. Checklist item 41 checks the backup. A file saved to
Files or another app is that app's to back up.

## 8. The Mac's network path to earmark

At home the Mac reaches earmark on the home network. Away from home, use the
WireGuard app for macOS with on-demand turned on, as in section 6.

If earmark's TLS proxy uses a certificate from your own CA (or a self-signed
one), double-click its `.cer` file, open it in Keychain Access, and under
Trust set "When using this certificate" to Always Trust. Install only your
CA: it lets anything signed by that CA pass as trusted on the Mac.

Check it: `curl https://<earmark-host>/healthz` should print a small JSON
answer.

## 9. Where the Mac keeps meetings

The meetings folder is yours to choose; the default is `~/Notes/meetings`, the
command-line tool's folder. Do not choose a folder inside iCloud Drive, or
inside Desktop or Documents while System Settings > [your name] > iCloud >
Drive > Desktop & Documents Folders is on. Meetings in those places would go
to iCloud. SoundMargin does not check. Time Machine to your own disk is fine.

The same applies to a folder you choose for Business or Personal in
SoundMargin's Settings. It can be anywhere on the Mac, but not in iCloud Drive,
and not in Desktop or Documents with that setting on. SoundMargin does not
check. A folder on another disk works, but Move to cannot move a meeting
onto it from this disk. Use Finder for that.

SoundMargin's settings, unfinished recordings and upload copies are in
`~/Library/Containers/<prefix>.earshot.mac`. The token is a device-only
Keychain item.

## 10. App Group and share extension (gate G8)

The iPhone app now has a share extension (step 24v), so that SoundMargin appears
in the share sheet for a link. The extension and the app share a small
folder (an App Group) and the earmark token (a Keychain group). Register
them once, before you build or archive the iPhone app from step 24v on.
Nothing here sends meeting data anywhere. `<prefix>` is your `EARSHOT_BUNDLE_ID_PREFIX` from
`apps/local.xcconfig`; your Team ID is on developer.apple.com > Account >
Membership.

| What | Identifier |
|---|---|
| The iPhone app (exists) | `<prefix>.earshot.ios` |
| The share extension (new App ID) | `<prefix>.earshot.ios.share` |
| The App Group (new) | `group.<prefix>.earshot.ios` |
| The Keychain group (no registration) | `<Team ID>.<prefix>.earshot.ios`, the app's own app ID |

You need the Account Holder or Admin role.

The descriptions below (`earshot iPhone`, `earshot share`) are labels in your
portal. New records may say SoundMargin; existing ones need no change.

1. **Register the App Group.** developer.apple.com > Account >
   Certificates, Identifiers & Profiles > Identifiers > + > **App Groups** >
   Continue. Description `earshot iPhone`, identifier
   `group.<prefix>.earshot.ios`. Continue, then Register.
2. **Give the iPhone app the group.** Identifiers > select
   `<prefix>.earshot.ios` > tick **App Groups** > **Configure** > select
   `group.<prefix>.earshot.ios` > Continue > Assign > Save, and Confirm if
   asked. If the app's ID is not listed yet, build the app once from Xcode
   (section 4) so that Xcode registers it.
3. **Register the share extension's App ID.** Identifiers > + > **App IDs** >
   Continue > **App** > Continue. Description `earshot share`, **Explicit**
   Bundle ID `<prefix>.earshot.ios.share`. Under Capabilities tick **App
   Groups**, Continue, Register. Then select the new ID, **Configure** App
   Groups, select `group.<prefix>.earshot.ios`, Assign, Save.
4. **Keychain group.** Nothing to register. The group is the iPhone app's own
   app ID, the same idea as the Mac app's group (section 4), so the token
   stays where it is stored now.
5. **Provisioning.** SoundMargin uses automatic signing, and Xcode-managed
   profiles do not appear in the portal: Xcode makes new ones the first
   time it builds step 24v's targets. If you ever made a profile by hand
   for `<prefix>.earshot.ios`, Profiles will show it as Invalid after step
   2: select it, Edit, Save, and download it again in Xcode. Xcode makes a
   profile for each of the two targets; if Signing & Capabilities says a
   profile lacks App Groups, repeat step 2 or 3, then build again.
6. **Check.** Identifiers lists `<prefix>.earshot.ios` and
   `<prefix>.earshot.ios.share`, each with App Groups enabled and
   `group.<prefix>.earshot.ios` assigned, and the App Groups list shows the
   group. Then tell the main session "G8 done".

7. **SoundMargin in the share sheet.** In Safari tap Share. If SoundMargin is not in
   the row of apps, scroll to More and turn it on (or add it to Favorites).
   Open SoundMargin once after installing the update: until it has been opened,
   the extension says "Open SoundMargin first, then share the link again."

Do not add iCloud, Push Notifications or any other capability to either ID.
