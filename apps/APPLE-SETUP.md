# Apple setup runbook

One-time setup to build the earshot Mac and iPhone apps from Xcode and run
them on your own devices. Nothing here sends meeting data anywhere. Apple sees
your Apple ID, your device identifiers (when you register them) and, only if
you use TestFlight, the app binary. It never sees audio, transcripts or notes.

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
2. Xcode > Settings > Accounts > + > Apple ID. Sign in. Your team appears as
   "Your Name (Personal Team)" before enrollment completes, and as your name
   with a team ID after.
3. In the same pane, select the team and choose Manage Certificates > + >
   Apple Development. Automatic signing would also create this the first
   time you build.

## 3. Prepare the iPhone

1. Connect it to the Mac with a cable, unlock it, and tap **Trust** when it
   asks.
2. In Xcode: Window > Devices and Simulators. The phone should appear.
   Pairing can take a minute the first time.
3. On the iPhone: Settings > Privacy & Security > **Developer Mode** > on.
   The phone restarts and asks you to confirm. This switch appears only after
   Xcode has seen the phone.
4. Optional: in Devices and Simulators, tick **Connect via network**, so
   later builds install over Wi-Fi without the cable.

## 4. Signing the earshot apps

When the Xcode projects land in `apps/`:

1. Open the project and select the app target > **Signing & Capabilities**.
2. Tick **Automatically manage signing** and pick your team. Xcode registers
   the phone and creates the provisioning profile.
3. If Xcode says the bundle identifier is taken, change its prefix to
   something of yours (for example `com.<yourname>.earshot`). Bundle IDs are
   global across all developers.
4. Pick the iPhone (or "My Mac") as the run destination and press Cmd-R.

With the paid program, a development install keeps working until the profile
expires a year later. Rebuild from Xcode once a year to renew it.

## 5. Optional: TestFlight

Not needed for one person. It's handy if you'd rather update the phone without
Xcode. Product > Archive > Distribute App > TestFlight uploads the app binary
(not your data) to App Store Connect. You install it through the TestFlight
app as an internal tester. Builds expire after 90 days. Plain Xcode installs
keep everything between your Mac and your phone, so start there.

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
   Certificate Trust Settings and turn on full trust for it. Without this,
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
  iPhone**. The share sheet also offers Mail, Messages and iCloud Drive. Those
  send the file off your hardware.
