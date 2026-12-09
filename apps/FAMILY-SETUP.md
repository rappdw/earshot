# Family setup runbook

This is the operator's guide to adding a family member to SoundMargin, and to
replacing or removing their token later. It uses placeholders only: `Alex` is
the person, `alex-phone` and `alex-mac` are token labels,
`earmark.example.invalid` and `<earmark-host>` stand for your earmark's name,
`192.0.2.x` stands for addresses on your network, and `<...>` stands for keys
and tokens. Replace them with your own values as you work. Do not paste real
values back into this file.

Read it with [`APPLE-SETUP.md`](APPLE-SETUP.md) and [`RELEASE.md`](RELEASE.md)
beside it. They cover the pieces that are the same for you and for the family.

## 1. Before you start

The person needs:

- an iPhone on iOS 26, or a Mac on macOS 26;
- an Apple Account;
- the WireGuard app from the App Store;
- the TestFlight app from the App Store.

Each device gets its own token and its own WireGuard peer. Label them by
person and device, for example `alex-phone` and `alex-mac`. Then one lost
phone is cut off alone, and the same person's Mac keeps working.

You need access to the Spark (to add tokens and edit WireGuard), to App Store
Connect, and to a Mac with the Shortcuts app for the QR code.

## 2. A WireGuard peer that reaches only earmark

1. Make a new key pair for each device. Either let the device's WireGuard app
   make it (add an empty tunnel and copy only the public key from it), or
   make it on the server. For the server route, run
   `umask 077; wg genkey > alex-phone.key` in a private directory, build the
   device's `.conf` from that file, and copy the `.conf` to your Mac with
   `scp`. AirDrop it from the Mac to the device and import it there. Then
   delete the key file and the `.conf` from the Spark, the Mac and the device's
   Files. Never paste a private key into chat or mail. Only public keys are
   safe to paste.
2. On the server, add a `[Peer]` to the WireGuard config with the device's
   public key and one address:

   ```
   [Peer]
   PublicKey = <alex-phone-public-key>
   AllowedIPs = 192.0.2.21/32
   ```

3. On the device, the tunnel's `[Peer]` has `AllowedIPs` set to earmark's
   address only: `192.0.2.10/32`. If the earmark name is resolved through the
   tunnel, add the DNS server's own `/32` as well. Nothing else goes through
   the tunnel.
4. Limit the peer on the server. The `AllowedIPs` on the device is not a
   control, because the person can edit it. The server rule is what limits
   them. Let the peer's address reach only earmark on TCP 443 (and DNS on
   port 53, if you use it) and drop the rest. Two chains matter. If earmark
   runs on the Spark itself, which also runs WireGuard, the peer reaches it
   through the `input` chain. Traffic to other hosts goes through `forward`.
   An `nftables` example for both:

   ```
   table inet family {
     chain input {
       type filter hook input priority 0; policy accept;
       ct state established,related accept
       iifname "wg0" ip saddr 192.0.2.21 ip daddr 192.0.2.10 tcp dport 443 accept
       iifname "wg0" ip saddr 192.0.2.21 ip daddr 192.0.2.53 udp dport 53 accept
       iifname "wg0" ip saddr 192.0.2.21 drop
     }
     chain forward {
       type filter hook forward priority 0; policy accept;
       ct state established,related accept
       iifname "wg0" ip saddr 192.0.2.21 ip daddr 192.0.2.10 tcp dport 443 accept
       iifname "wg0" ip saddr 192.0.2.21 ip daddr 192.0.2.53 udp dport 53 accept
       iifname "wg0" ip saddr 192.0.2.21 drop
     }
   }
   ```

   This is a sketch. Adapt it to your existing ruleset instead of replacing
   that ruleset. Change the interface name and addresses to yours, add a
   line for each family device (or use a set of their addresses), and keep
   the established-traffic rule first so replies still get through. Drop the
   DNS line if you do not resolve through the tunnel. Then test from the
   device that nothing but earmark answers, including other ports on the
   Spark.
5. Turn on On-Demand for Cellular and Wi-Fi in the device's WireGuard app, as
   in `APPLE-SETUP.md` section 6. Exclude their home Wi-Fi if earmark is
   already reachable there.
6. Check it from the device with the tunnel up. `https://<earmark-host>/healthz`
   loads in Safari. Another address on the network does not: from a Mac on
   the tunnel, `curl -m 5 http://192.0.2.1/` times out.

## 3. The certificate profile

If earmark's certificate comes from your own CA, the device must trust that
CA.

1. AirDrop the CA's `.cer` file to the device. Never send the CA's private
   key.
2. iPhone: open the file, then Settings > General > VPN & Device Management
   and install it. Then open
   Settings > General > About > Certificate Trust Settings and turn on full
   trust for it.
3. Mac: double-click the `.cer`, open it in Keychain Access, and set "When
   using this certificate" to Always Trust (`APPLE-SETUP.md` section 8).

Why it matters: a CA the device trusts can vouch for any site on that device.
Keep its private key off the network. If you can make one, a CA with a name
constraint limited to the earmark host is safer.

## 4. The TestFlight invitation

Builds are uploaded for internal testing only (`RELEASE.md` section 4). So
the person becomes an App Store Connect user and an internal tester.

1. App Store Connect > Users and Access > add the person's Apple Account
   email. Give the role with the least access that still lists them as a
   tester, and access to the SoundMargin apps only.
2. After they accept the invitation, open each SoundMargin app > TestFlight >
   Internal Testing, add them to an internal group (for example `Family`) of
   each app they use. Use the iPhone app's group for a phone and the Mac
   app's group for a Mac.
3. They install TestFlight, open the invitation email on the device, and
   accept. A build stops opening 90 days after upload, so upload a new one
   before that.

Be plain with them about what this means: being a user lets them see what that
role allows in your account. External testing would avoid that, but it needs
Apple's review of a build that cannot work without your server, so it is not
used here.

## 5. Issuing a token

1. On the Spark run `earmark token add alex-phone`. A label is 1 to 32 of
   `a-z`, `0-9` and `-`. The command prints the token once.
2. Get the token to the person without email or SMS. AirDrop it as a text
   file, or show it to them in person. They paste it into SoundMargin, and then
   the file is deleted. Never put the token in the setup link or the QR code.
3. Check it before you hand it over:

   ```
   read -rs TOKEN
   curl -s -H "Authorization: Bearer $TOKEN" https://<earmark-host>/v1/whoami
   unset TOKEN
   ```

   `read -rs` takes the token without showing it, so it does not land in
   your shell history. Paste the token when it waits, then press Return. The
   answer holds `"label": "alex-phone"`.

## 6. The setup link and QR code

The link fills in the address on SoundMargin's first setup screen, so the person
does not have to type it. Its format is `earshot://setup?url=` followed by
the earmark address with every special character percent-encoded. An example:

```
earshot://setup?url=https%3A%2F%2Fearmark.example.invalid
```

To build it, run this with your address at the end:

```
python3 -c 'import sys, urllib.parse; print("earshot://setup?url=" + urllib.parse.quote(sys.argv[1], safe=""))' https://earmark.example.invalid
```

To make a QR code on your Mac, open the Shortcuts app and make a shortcut
with a Text action that holds the link, then Generate QR Code, then Quick
Look. Show the code on your own screen only. The person scans it with the
iPhone's Camera app and taps the banner that appears.

On a Mac, the person pastes the link into Safari's address bar and allows it
to open earshot.

The link only fills the address, and only on the first setup screen. It never
sets anything else, it never holds a token, and SoundMargin refuses it once it is
set up. If the link does not open, the person types the address instead.

## 7. What to tell the person

- What SoundMargin does: it records a meeting and turns it into a transcript and
  notes.
- Audio and transcripts go only to your earmark, over WireGuard, and stay on
  their device otherwise.
- While a job runs, their audio and transcript are on your Spark, and you
  could read them. SoundMargin deletes each job once the result is on their
  device (`DESIGN.md` section 7).
- The setup steps: open the link or scan the code, paste the token, tap
  Check, then Save. Allow the microphone and notifications.
- Settings shows whose token is stored, so they can tell you which one it is.
- The token screen means "ask me for a new token". Nothing on the device is
  lost meanwhile.
- Share a meeting by AirDrop or Save to Files only (`APPLE-SETUP.md`
  section 7).
- TestFlight updates arrive as notifications. Install them within 90 days.

## 8. Replacing a token (rotate)

1. On the Spark run `earmark token rotate alex-phone`. Confirm the exact
   command with `earmark token --help` first.
2. The old token stops working at once. SoundMargin shows the token screen the
   next time it talks to earmark.
3. Send the new token as in section 5. They enter it and tap Save.
4. Work that was waiting continues with the same jobs. Nothing is sent
   again.

## 9. Cutting someone off (revoke)

Do these in order:

1. `earmark token revoke alex-phone`. The token gets 401 at once. earmark
   deletes that token's jobs unless you keep them.
2. Remove their WireGuard `[Peer]` from the server and reload WireGuard.
3. Remove them from the TestFlight group. If they should not keep access,
   remove them from Users and Access too.

What they see: the token screen. Their recordings, transcripts and notes stay
on their device and can still be read. Nothing is sent.

If you later give them a new token, the recordings that were waiting are sent
again and transcribed. A deletion they had queued under the old token may
leave a job on earmark if you kept the old jobs, so remove those yourself.
