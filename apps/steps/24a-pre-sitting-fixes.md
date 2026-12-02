# Step 24a: Pre-sitting fixes: Mac Keychain group, iPhone title

No section 2 decision changes and no operator question is open. The two
operator decisions of 2026-12-02 (the brief's decisions 1, 2 and 4) are
settled and planned as given. **One entitlement is added (Mac only); no
privacy manifest, `project.yml`, workflow or `apps/ci/ci.yml` change; no host
action.** `apps/ci/check-apple.sh` changes (one argument added to an existing
call). Nothing under `bin/`, `python/`, `tests/`, `etc/` or `install.sh`
changes (decision 4).

The shapes that matter most:

- **`EarshotMac.entitlements` gains `keychain-access-groups` =
  `["$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac"]`.** That
  is `$(AppIdentifierPrefix)` followed by EarshotMac's
  `PRODUCT_BUNDLE_IDENTIFIER` exactly as `apps/project.yml` writes it. The
  value equals the app ID, so the default access group, and with it the token
  item, does not move. `KeychainItem` does not change.
- **`apple_config.py --check` requires that key in the Mac file with exactly
  that one value, and refuses it anywhere else.** The expected value is
  derived from `project.yml`, not hard-coded.
- **`apple_config.py --signed-entitlements` takes `--bundle-id`** (the built
  app's `CFBundleIdentifier`, which `check-apple.sh` reads) and accepts the
  signed group only as `<bundle id>` or `<10-character team ID>.<bundle id>`.
- **The iPhone's `RecorderModel.stopTapped()` empties `titleText` as soon as
  `recorder.stop()` has ended a recording** (saved or discarded). This happens
  before any `await`, so text typed while the recording is being finished is
  kept for the next one. `MeetingRecorder.stop()` has already written the
  title to `meeting.json` by then.
- **The checklists are rewritten so each expected result is one the app
  produces after this step**: the Xcode Mac build now stores the token, and
  the iPhone title field is empty after every Stop (section 5.5 has the
  exact text).

## 1. Outcome

When this step is done:

- The Mac app's entitlements carry Keychain Sharing with only its own group,
  so Xcode embeds a provisioning profile in every signed Mac build: a run
  from Xcode with the operator's team, and the archive uploaded to App Store
  Connect (which refuses a Mac build without a profile, ITMS-90889). An
  Xcode Debug build can therefore use the data protection keychain. The
  iPhone entitlements stay an empty dict. The token's Keychain item is
  unchanged: service `earshot.earmark`, account `token`, no access group in
  code, never synchronizable, `AfterFirstUnlockThisDeviceOnly`, data
  protection keychain.
- `make check` fails if that entitlement is missing, has another value or a
  second value, or appears in the iPhone file. CI's signed-entitlements check
  accepts the group only as Xcode expands it.
- On the iPhone, the title field is empty after every Stop that ends a
  recording (by the button, the banner, the token screen, or a stop the
  recorder asks for itself). The title, including one typed during the
  recording, is in that meeting's `meeting.json`.
- `DESIGN.md` 4.5 and section 7, `RELEASE.md` (section 6, and one line each
  in sections 1 and 7.3), `APPLE-SETUP.md` section 4 and the live checklist
  (iPhone items 19, 21 to 24; Mac items 6, 7, 10, 12, the part B "Starts
  with" line, Report back and Passing G5) describe the new behaviour.

## 2. Findings

### 2.1 The code as it is (read)

- `apps/macOS/Support/EarshotMac.entitlements`: five boolean keys (sandbox,
  network client, audio input, microphone, user-selected read-write).
  `apps/iOS/Support/EarshotiOS.entitlements`: `<dict/>`, pinned by
  `IOSAppConfigTests.entitlementsStayEmpty` (EarshotCore), which keeps
  passing.
- `apps/project.yml`: EarshotMac's `PRODUCT_BUNDLE_IDENTIFIER` is
  `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`. `CODE_SIGN_STYLE: Automatic`.
  `Earshot.xcconfig` sets `EARSHOT_BUNDLE_ID_PREFIX = com.example` and an
  empty `DEVELOPMENT_TEAM`, then includes `local.xcconfig`.
- `apps/ci/apple_config.py` `check_tree` step 4 requires every entitlement
  key to be in `ALLOWED_ENTITLEMENTS[platform]` and its value to be `True`.
  So a list value would fail today ("must be true"). `compare_signed(signed,
  source)` requires the signed dict, minus `get-task-allow`, to equal the
  source dict key for key. The source file still holds
  `$(AppIdentifierPrefix)…`, unexpanded, so the group needs its own rule
  there too.
- `apps/ci/check-apple.sh`: the Mac tests run unsigned
  (`CODE_SIGNING_ALLOWED=NO`, so no entitlements are applied and the two
  Mac Keychain tests skip, as today). The Release Mac app is built ad hoc
  (`CODE_SIGN_IDENTITY=-`, empty `DEVELOPMENT_TEAM`, no profile) and is
  **never launched**: only `codesign --verify`, the signed-entitlements
  comparison, the manifest, icon and debug-marker checks read it. The
  Debug-marker check reads the unsigned Debug test host.
- `apps/Shared/Sources/KeychainItem.swift`: `baseQuery()` sets no
  `kSecAttrAccessGroup`; `storedAttributes()` returns the item's attributes
  (`kSecReturnAttributes`). `KeychainItemTests` pins the query shape.
  `KeychainHost.canUseDataProtectionKeychain` is true on macOS only when the
  process has `com.apple.application-identifier`.
- `apps/iOS/App/Recording/RecorderModel.swift`: `titleText` is bound to the
  `TextField` in `PhoneHomeView`, whose `.onChange(of: model.titleText)`
  calls `titleEdited()` → `recorder.setTitle(titleText)`.
  `MeetingRecorder.setTitle` is a no-op when the phase is `.idle`.
  `stopTapped()` calls `recorder.stop()` synchronously, then for `.saved`
  sets `lastNotice` and `await finish(folder)`. `finish` sets
  `isFinishing = true` before its first suspension. Every stop path (the
  Stop button, `RecordingBanner`, the token screen's Stop Recording from
  step 24, and `StopRelay` for low storage or a recorder exit) goes through
  `stopTapped()`. Nothing clears `titleText` today; it lives as long as the
  process (`RecorderModel` is held by `EarshotiOSApp`).
- `MeetingRecorder.stop()` copies `title`/`titleChanged` out of its state,
  resets the state to idle, and, when `titleChanged`, calls
  `record.setTitle(title)` and writes `meeting.json` **before it returns**.
  So once `stop()` has returned, the meeting holds the title and clearing
  the field cannot affect it. A recording with zero frames returns
  `.discarded` and its folder is removed.
- Launch recovery (`recoverAtLaunch`) runs only in a new process, where
  `titleText` starts as `""`. A recovered recording's title comes from its
  `meeting.json` on disk, and the field never held it. Text typed while
  recovery runs (the field is editable; Record is disabled) is meant for the
  next recording. So the brief's "if the field could hold its title then"
  does not arise on the iPhone, and recovery must **not** clear the field.
- The Mac already empties its title after Stop (Mac checklist item 23 expects
  "the idle form with an empty title"). Nothing changes on the Mac side.
- `RecorderModelTests` (iOS, runs in CI's simulator job) uses
  `RecorderModel.forTesting(root:freeBytes:permission:)` and
  `deliverForTesting(seconds:)` from `RecordingDebugSupport.swift` (DEBUG
  only). A test that sets `titleText` does not trigger `titleEdited()`,
  because there is no view, so tests call `titleEdited()` themselves, as the
  view does.
- `MeetingRecord.newRecording(title:)` writes `"title": ""` for an untitled
  recording, and `MeetingFolderName` gives it no suffix.

### 2.2 Apple documentation (fetched)

- "Configuring keychain sharing" (DocC JSON): "Although not visible, Xcode
  prepends the name of each keychain group with the `$(AppIdentifierPrefix)`
  build variable, which it automatically resolves at build time." The
  entitlement is an array of strings.
- "Sharing access to keychain items among a collection of apps" (DocC JSON):
  an app's groups are, in order, `keychain-access-groups`, then the
  application identifier (`com.apple.application-identifier` on macOS, team
  ID plus bundle ID), then app groups. "The first keychain access group, if
  any, … becomes the app's default access group." An add with no
  `kSecAttrAccessGroup` uses the default group, and a query with none
  "matches any of your app's groups". On macOS this applies with
  `kSecUseDataProtectionKeychain`. **Consequence:** with exactly one group
  equal to the app ID, the default group is the app ID, as before. Items
  written by earlier builds are still found, and the code needs no change.
- Step 23's findings (DTS, forums threads 733942 and 758859): a Mac
  TestFlight build must carry a provisioning profile (ITMS-90889), and Xcode
  embeds one only when the app signs a restricted entitlement, such as
  Keychain Sharing.
- Forums thread 785181 (Xcode Cloud, 2025): a Mac app with Keychain Sharing
  **crashed at launch** in a CI test run whose test products had no embedded
  profile. earshot's CI never launches a signed-without-profile Mac app: the
  test host is unsigned (no entitlements at all), and the ad-hoc Release app
  is only inspected. Do not change that arrangement.
- Forums (692904 and others): a profile authorizes `keychain-access-groups`
  as the wildcard `<TEAMID>.*`. An app's own entitlement must name a
  concrete group, never a wildcard. Keychain Sharing needs no capability
  ticked for the App ID in the developer portal. This is not stated in
  Apple's docs; RELEASE 7.1's "no capabilities" is left as it is, and Xcode's
  automatic signing handles it.

### 2.3 Probes (sandbox: Python 3.13.5, Swift 6.0.3)

- `plistlib` round-trips `{"keychain-access-groups": ["$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac"]}`
  as an `<array>` of one `<string>`. `$` and parentheses need no escaping.
- A line scan of `apps/project.yml` finds the `  EarshotMac:` block (2-space
  indent) and stops at the next line indented 2 or less. Inside it, the
  `PRODUCT_BUNDLE_IDENTIFIER:` value is `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`.
  The `EarshotMacTests` block is a separate block and yields `….earshot.mac.tests`.
  The same scan works on the test fixture `PROJECT_YML` in
  `test_apple_config.py`.
- No Swift probe was needed: no EarshotCore code changes.

### 2.4 Dead ends

- **Do not name an access group in code**, and do not use
  `$(PRODUCT_BUNDLE_IDENTIFIER)` or `$(TeamIdentifierPrefix)` in the
  entitlement. The brief fixes `$(AppIdentifierPrefix)` plus the bundle ID as
  `project.yml` builds it. The check compares the string literally.
- **Do not add the key through Xcode's Signing & Capabilities editor.**
  Xcode would write the literal bundle ID (with `com.example` or the
  operator's prefix) into the tracked file. Edit the plist by hand.
- **Do not add `keychain-access-groups` to `ALLOWED_ENTITLEMENTS["macOS"]`**.
  That set holds boolean entitlements, and the fixtures build
  `{k: True for k in MAC_KEYS}` from it. The group gets its own rule.
- **Do not strip or override the entitlement in CI** (as the 785181 poster
  did) and do not sign the Mac tests. See 5.3 for what to do if CI's ad-hoc
  build rejects it.
- **Do not clear the title after `await finish(...)`.** By then the user may
  have typed the next title while the recording was being encoded.
- **Do not clear on `.notRecording`.** A late `StopRelay` call, or Stop
  tapped twice, would erase a title typed for the next recording.

### 2.5 Not checkable here

- What `$(AppIdentifierPrefix)` expands to in CI's ad-hoc build (planned:
  empty, giving `com.example.earshot.mac`; a 10-character team prefix is also
  accepted), and whether xcodebuild signs an ad-hoc Mac app that has this
  entitlement. CI's macOS job answers both.
- That Xcode shows "Xcode Managed Profile" and embeds a profile in the Debug
  build, and that the Mac Keychain tests then run. Planned from Apple's DTS
  statements (step 23) and checked by the operator (Mac items 6, 7, 10).
- That App Store Connect accepts the Mac upload (Mac item 5).
- Anything about the iPhone UI beyond what `RecorderModelTests` proves
  (iPhone items 19, 21 to 24).

## 3. Files

### Mac entitlement and its checks

| File | Change |
|---|---|
| `apps/macOS/Support/EarshotMac.entitlements` | Add `keychain-access-groups` = array with the one string `$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`. Keep the five boolean keys. Keep the file's existing formatting (tabs, key order); add the new key last. |
| `apps/ci/apple_config.py` | New group rule in `check_tree` step 4; `target_bundle_id`, `mac_keychain_group`; `compare_signed` gains `bundle_id`; CLI gains `--bundle-id`; docstring updated (4.1). |
| `apps/ci/test_apple_config.py` | The fixture's Mac entitlements and `SignedTests` sources gain the group; new tests (section 6). Existing tests keep their assertions; only the fixture builders change. |
| `apps/ci/check-apple.sh` | Read the Release Mac app's `CFBundleIdentifier` and pass it as `--bundle-id` (5.3). |
| `apps/Shared/Tests/KeychainGroupTests.swift` | New, macOS only (`#if os(macOS)`): the signed app's group is exactly its app ID, and a stored item lands in it (4.3). |

### iPhone title

| File | Change |
|---|---|
| `apps/iOS/App/Recording/RecorderModel.swift` | `stopTapped()` sets `titleText = ""` right after `recorder.stop()` returns `.saved` or `.discarded`, before any `await` (4.4). Update the doc comment on `titleEdited()`/`stopTapped()`. |
| `apps/iOS/Tests/RecorderModelTests.swift` | New tests (section 6). The existing four keep their assertions unchanged. |

### Docs

| File | Change |
|---|---|
| `apps/DESIGN.md` | 4.5 "The Keychain item" rewritten; section 7's ITMS-90889 risk rewritten (5.6). |
| `apps/RELEASE.md` | Section 6's ITMS-90889 line rewritten, one new line for -34018 from an Xcode build; section 1's Mac-identifiers bullet and section 7.3 step 5 adjusted (5.6). |
| `apps/APPLE-SETUP.md` | Section 4 step 4's last sentence (5.6). |
| `apps/LIVE-CHECKLIST.md` | The items listed in 5.5, with the exact text given there. |

No change to `apps/project.yml`, `apps/Earshot.xcconfig`,
`apps/iOS/Support/*`, `KeychainItem.swift`, EarshotCore, `Makefile`,
`apps/ci/ci.yml`, `.github/`, `apps/PLAN.md` (except the loop's status flip),
or the command-line tool.

## 4. Interfaces

### 4.1 `apps/ci/apple_config.py`

New constants:

```python
KEYCHAIN_GROUPS = "keychain-access-groups"
APP_ID_PREFIX = "$(AppIdentifierPrefix)"
MAC_TARGET = "EarshotMac"
SIGNED_TEAM_PREFIX = re.compile(r"^(?:[A-Z0-9]{10}\.)?$")   # "" or "ABCDE12345."
SIGNED_APP_ID = "com.apple.application-identifier"
SIGNED_TEAM_ID = "com.apple.developer.team-identifier"
```

`ALLOWED_ENTITLEMENTS` is unchanged: it stays the set of boolean entitlements.

New functions:

```python
def target_bundle_id(project_yml: str, target: str) -> str | None:
    """PRODUCT_BUNDLE_IDENTIFIER inside the `  <target>:` block of project.yml
    (2-space indent; the block ends at the next non-blank line indented 2 or
    less). None when the block or the key is missing."""

def mac_keychain_group(project_yml: str) -> str | None:
    """APP_ID_PREFIX + target_bundle_id(project_yml, MAC_TARGET), or None."""
```

`check_tree` step 4, per entitlements file, replaces the per-key loop with:

- For `KEYCHAIN_GROUPS`:
  - in the iOS file: `apps/<rel>: entitlement keychain-access-groups is not
    allowed for iOS` (the existing generic message; the iOS allowlist is
    empty, so the existing branch already produces it, and that is kept).
  - in the Mac file, when `mac_keychain_group(project_yml)` is None:
    `apps/project.yml: cannot find EarshotMac's PRODUCT_BUNDLE_IDENTIFIER`.
  - in the Mac file, when the value is not a `list` of exactly one `str`
    equal to the expected group:
    `apps/<rel>: keychain-access-groups must be exactly ['<expected>'] (the app's own group)`.
- Every other key: unchanged (not in the allowlist → "not allowed"; value not
  `True` → "must be true").
- After the loop, for the Mac file only: if `KEYCHAIN_GROUPS` is absent,
  `apps/<rel>: keychain-access-groups is missing (the Mac app needs its own group so Xcode embeds a provisioning profile)`.

`compare_signed` becomes:

```python
def compare_signed(signed: dict, source: dict, bundle_id: str | None = None) -> list[str]:
```

- Keys other than `KEYCHAIN_GROUPS`, `SIGNED_APP_ID` and `SIGNED_TEAM_ID` are
  compared exactly as today (`SIGNED_EXTRA_ALLOWED` still drops
  `get-task-allow`), and the sandbox check stays.
- When `source` has `KEYCHAIN_GROUPS`:
  - `bundle_id` None →
    `keychain-access-groups needs --bundle-id to be checked`.
  - The source value must be a list of one string starting with
    `APP_ID_PREFIX`; else `source keychain-access-groups is not one $(AppIdentifierPrefix) group`.
  - The signed value must be a list of exactly one string `g` with
    `g.endswith(bundle_id)` and `SIGNED_TEAM_PREFIX.match(g[:-len(bundle_id)])`;
    else `signed keychain-access-groups is <repr>, expected [<team>.]<bundle_id>`.
    A missing signed key → `signed entitlements lack keychain-access-groups`.
- When `source` lacks `KEYCHAIN_GROUPS` and the signed dict has it →
  `signed entitlements have extra key keychain-access-groups`. This is the
  generic extra-key message, kept.
- `SIGNED_APP_ID` and `SIGNED_TEAM_ID` in the signed dict are accepted only
  when the source has the group and the signed group `g` has a non-empty team
  prefix `T.`. Then `SIGNED_APP_ID` must equal `g` and `SIGNED_TEAM_ID` must
  equal `T`. Otherwise each is reported as
  `signed entitlement <key> is <repr>, expected <value>`, or as an extra key
  when no team prefix exists. (This keeps the comparison usable on a
  team-signed build and stops Xcode adding those keys from failing CI. It
  allows nothing beyond the group's own app ID.)

CLI: new `--bundle-id ID`, valid only with `--signed-entitlements`. With
another mode it prints `--bundle-id is used only with --signed-entitlements`
and exits 2. `main` passes it to `compare_signed`. Exit codes are unchanged.

Docstring: add `--signed-entitlements FILE --source FILE [--bundle-id ID]`
and one sentence: "--check also requires the Mac entitlements to hold
keychain-access-groups with exactly the app's own group,
$(AppIdentifierPrefix) followed by EarshotMac's bundle id from project.yml,
and refuses it in the iPhone file."

### 4.2 The entitlement

```xml
	<key>keychain-access-groups</key>
	<array>
		<string>$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac</string>
	</array>
```

Expanded by Xcode at signing. With the operator's team this gives
`<TEAMID>.<prefix>.earshot.mac`, equal to `com.apple.application-identifier`.
In CI's ad-hoc build it is expected to give `com.example.earshot.mac`.

### 4.3 `apps/Shared/Tests/KeychainGroupTests.swift` (new)

```swift
#if os(macOS)
import Foundation
import Security
import Testing
@testable import EarshotMac

@Suite(.serialized) struct KeychainGroupTests {
    @Test(.enabled(if: KeychainHost.canUseDataProtectionKeychain, Comment(rawValue: KeychainHost.skipReason)))
    func storedItemUsesTheAppIDGroup() throws
}
#endif
```

`storedItemUsesTheAppIDGroup`:

1. `SecTaskCreateFromSelf(nil)`. Read `com.apple.application-identifier` as
   `String` (`#require`) and `keychain-access-groups` as `[String]`.
2. `#expect(groups == [appID])`.
3. `#expect(appID == teamPrefix + Bundle.main.bundleIdentifier!)`, where
   `teamPrefix` is the 11 characters before the bundle ID: 10 of `A-Z0-9`
   followed by `.`. In a hosted test, `Bundle.main` is EarshotMac.app.
4. Write a scratch `KeychainItem` (service `earshot.tests.<UUID>`, deleted in
   `defer`, as `KeychainItemTests.scratchItem` does), then read
   `storedAttributes()`. `#expect(attributes[kSecAttrAccessGroup as String] as? String == appID)`.

It is skipped in CI (unsigned host) with the existing reason. It runs in Mac
item 7.

### 4.4 `RecorderModel.stopTapped()` (iPhone)

```swift
func stopTapped() async {
    let result = recorder.stop()
    // meeting.json already holds the title (MeetingRecorder.stop wrote it).
    switch result {
    case .saved, .discarded: titleText = ""
    case .notRecording: break
    }
    pollTask?.cancel()
    …   // the rest unchanged
}
```

The clear sits immediately after `recorder.stop()` and before the first
`await`. The rest of the function is unchanged. `titleEdited()` and
`startTapped()` are unchanged.

## 5. Behaviour and edge cases

### 5.1 The Keychain item does not move

The new group equals the app ID and is first in the list, so the default
group is still the app ID. `KeychainItem` names no group. The add query is
unchanged (`AfterFirstUnlockThisDeviceOnly`, `kSecAttrSynchronizable` false,
`kSecUseDataProtectionKeychain` true), and so is the query used by read,
update and delete. A token stored by an earlier team-signed build (only
TestFlight builds could store one on the Mac) is still found.
`KeychainItemTests.queriesAreDeviceOnly` (unchanged) pins "no access group
in code". `storedItemUsesTheAppIDGroup` pins where the item lands.

### 5.2 Xcode and TestFlight builds share the token

Both are signed with the same team and bundle ID, so they have the same app
ID and group. The token an Xcode build saves is the one a TestFlight build
reads, and the other way round. RELEASE 7.3 step 5 already says not to run
both. Its list of shared things gains the token. The Mac sitting is
unaffected: after item 12 removes the container, the TestFlight build has no
server URL and opens on first-run setup (`AppRouting`), whose Save replaces
the token.

### 5.3 `check-apple.sh`

After `MAC_APP=…`:

```bash
MAC_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${MAC_APP}/Contents/Info.plist")"
python3 -I "${APPS}/ci/apple_config.py" --signed-entitlements "${TMP}/signed.plist" \
  --source "${APPS}/macOS/Support/EarshotMac.entitlements" --bundle-id "${MAC_BUNDLE_ID}"
```

The comment above the Mac test run changes from "ad-hoc signing does not
give a Mac app the app identifier entitlement (only a provisioning profile
does), so its two Keychain tests are skipped here" to say the Mac Keychain
tests (now three) are skipped here. Keep it to one line's change. No other
line changes: the Mac test host stays unsigned, and the Release app stays ad
hoc and is never launched.

**If CI's ad-hoc Release build or `codesign --verify` fails because of the
new entitlement**, or the signed group has a form other than the two
accepted ones: do not widen the comparison, strip the entitlement, or change
how the Mac app is signed. Leave the step unmerged and report the log line
to the operator. The options then are (a) build the Release Mac app unsigned
in CI and check the source file only, which loses the signed sandbox check,
or (b) give CI a signing identity, which needs secrets in CI. Neither is this
step's to choose.

### 5.4 The iPhone title

- **Cleared on:** `.saved` (any reason: manual, interrupted, low storage,
  recorder exited) and `.discarded` (zero frames; nothing is saved, and the
  field is still emptied, because the recording ended).
- **Kept on:** `.notRecording`, meaning Stop when nothing records, or a late
  relay call.
- **Order:** the clear comes after `recorder.stop()` has written
  `meeting.json` and before the first `await` (`finish`'s encode, or
  `refreshList`). So a title typed while the recording is finished stays in
  the field.
- **The view's `onChange` fires for the programmatic clear** and calls
  `titleEdited()` → `recorder.setTitle("")`. The recorder is idle by then,
  so this is a no-op. Even if a new recording had started, it would push the
  field's current value, which is what that recording started with. The view
  needs no change.
- **A title typed during a recording** reaches the recorder through
  `titleEdited()` (onChange) and is written by `stop()`. The step adds no
  extra flush.
- **Recovery** does not touch the field (2.1). After a relaunch the field is
  empty because the process is new.
- The folder name still keeps the start title (step 13's rule).

### 5.5 Live checklist rewrites (exact text)

Each item keeps its number, its `- [ ]` form, its indentation (6 spaces for
continuation lines, as now) and its "Covers:" line. Add `24a` to the Covers
of every item changed here. Wrap at the file's width.

**iPhone item 19**, replace the body (keep "Covers: U6." and add 24a):

> Title "Banner test", record 30 s, Stop, and stay in earshot. → a banner
> "Transcript ready", "A recording has been transcribed. Open earshot to
> read it.", no title; the title field is empty again after Stop. Type "Lock
> test", record 30 s, Stop, lock at once. → the same notification on the
> lock screen if the transcript finished within iOS's grace time, otherwise
> when earshot is next opened. Settings > Notifications > earshot off, type
> "Silent test", record 30 s, Stop. → no notification; the row reaches
> Done. Turn notifications back on.

**iPhone item 21**, replace the expected result:

> Title "Pause test". Record 30 s, Pause for 30 s (elapsed stops), Resume
> for 30 s, Stop. → one meeting "Pause test" of about 1:00 (its audio is
> checked in item 39), and the title field is empty.

**iPhone item 22**, replace its first sentence:

> Leave the title field empty (item 21's Stop emptied it), so the meeting is
> untitled. Record, and during it … (rest unchanged)

**iPhone item 23**, replace the body (Covers R3, 24a):

> Interrupting calls. With the title field empty, tap Record, then type
> "Call test" while it records. With earshot on screen, call the phone from
> the other phone, answer, talk 30 s, hang up. → recording resumes on its
> own. Stop. → the row is titled "Call test" and the title field is empty.
> Title "Lock call test", Record, lock, call, answer, talk 30 s, hang up,
> wait 30 s, unlock, open earshot, Stop. → one meeting "Lock call test";
> note whether elapsed grew while locked (resumed by itself) or only once
> opened (iOS refused a background restart): either passes, report which.
> Set Settings > Apps > Phone > Incoming Calls to Banner, title "Declined
> call test", Record, call, decline. → the recording does not pause. Stop.

(These titles keep item 31's "the untitled meetings (item 22 and the ones
recorded after item 24)" true. Item 23's resume case is still reported, as
"Report back" says.)

**iPhone item 24**, append to the expected result: "; the title field is
empty." So it reads "… and the meeting listed with about 1:00 (its files
are checked in item 39); the title field is empty."

**iPhone item 18** is unchanged ("iOS restarts earshot … the title field is
empty" is still true).

**Mac item 6** (Covers: step 10, D7, 24a):

> EarshotMac target > Signing & Capabilities. Look only; change nothing
> here. → your team; Provisioning Profile shows a profile ("Xcode Managed
> Profile"), not "None Required", and no signing error; App Sandbox with
> Outgoing Connections (Client), Audio Input and User Selected File
> Read/Write; Keychain Sharing with exactly one group, the app's own (shown
> as `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac` or with your prefix filled
> in); no iCloud capability. If Xcode shows a signing error (for example
> that this Mac is not registered), use the button it offers (Register
> Device or Try Again) and report the message. Then in Terminal, in the
> repo, `git status --porcelain apps/macOS`. → prints nothing (Xcode did not
> rewrite the entitlements file).

**Mac item 7** (Covers: D2, 24a):

> Cmd-U on My Mac. → all tests pass; `queriesAreDeviceOnly`,
> `roundTripSaveReadReplaceDelete`, `storedItemIsDeviceOnly` and
> `storedItemUsesTheAppIDGroup` run (not skipped) and pass. Product > Show
> Build Folder in Finder, then
> `codesign -d --entitlements - --xml <Products/Debug/EarshotMac.app> | plutil -p -`
> and `ls <Products/Debug/EarshotMac.app>/Contents/embedded.provisionprofile`.
> → `com.apple.application-identifier` is `<team ID>.<prefix>.earshot.mac`;
> `keychain-access-groups` lists exactly that one value; the profile file
> is listed. If the Keychain tests are skipped or fail, stop and report
> with this output.

**Mac item 10** (Covers: D7, 24a):

> Check. → "earmark accepted the address and the token." Choose…, press
> Shift-Command-H, New Folder `earshot-xcode`, Choose; Save. → the library
> window (an empty list, "No meetings here."), with no Keychain error.
> Cmd-, → "A token is stored on this device." Close Settings.

**Mac item 12**, replace the expected result (keep the action):

> → no earshot container. The token item 10 saved stays in the Keychain:
> the TestFlight build has the same app ID and can read it, and item 15's
> Save replaces it.

**Mac part B "Starts with:"**:

> Starts with: no container, no permissions, no Xcode copy, item 10's token
> in the Keychain (replaced in item 15), earmark up.

**Mac item 5** is unchanged. ITMS-90889 is still listed as a refusal that
stops the sitting, now as an unexpected one.

**Mac "Report back"**: replace "item 6's Provisioning Profile line; item 7
(ran, or skipped with the `codesign` answer); item 10's case;" with "item
6's Provisioning Profile line; item 7's `codesign` output with the team ID
and prefix replaced by `<team>` and `<prefix>`;".

**Mac "Passing G5"**: delete the sentence "Item 10 passes with either case,
reported." The rest is unchanged.

Every other item stays as it is. The state each later item starts from is
unchanged, except for the facts these rewrites state: the token is in the
Keychain from item 10 on, and the iPhone field is empty after each Stop.

### 5.6 Doc rewrites (exact text)

**`DESIGN.md` 4.5, "The Keychain item"**: replace from "On the Mac the data
protection keychain needs the app ID entitlement" to the end of that bullet
with:

> On the Mac the data protection keychain needs the app ID entitlement,
> which comes from a provisioning profile, and Xcode embeds a profile in a
> Mac app only when it signs a restricted entitlement. App Store Connect
> refuses a Mac build without one (ITMS-90889). So the Mac entitlements
> carry `keychain-access-groups` with exactly one value,
> `$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`: the
> app's own app ID (operator decision, 2026-12-02; step 24a). As the first
> group it is the default group, and it equals the app ID, so the item is
> stored where it was before and the code still names no group. No other app
> shares it. `apple_config.py --check` requires this value on the Mac and
> refuses the key on the iPhone, whose entitlements stay empty. An Xcode
> build and a TestFlight build of the Mac app have the same app ID and share
> the token.

**`DESIGN.md` section 7**: replace the bullet "A Mac TestFlight upload may be
refused for a missing provisioning profile …" with:

> - **A Mac TestFlight upload needs a provisioning profile** (found by step
>   23; ITMS-90889). Step 24a added Keychain Sharing with the app's own group
>   (4.5, "The Keychain item"), so Xcode embeds one. Gate G5's item 5
>   confirms it. Both apps got their icons in step 22a, which App Store
>   Connect also requires.

**`RELEASE.md` section 6**: replace the ITMS-90889 bullet with:

> - Mac upload or Validate App refused with ITMS-90889 ("missing a
>   provisioning profile"): since step 24a the Mac app carries Keychain
>   Sharing (`keychain-access-groups`, its own group only), so Xcode embeds a
>   profile. Check that the archive was made from a commit that has it
>   (`grep -c keychain-access-groups apps/macOS/Support/EarshotMac.entitlements`
>   prints 1) and that the target's Signing & Capabilities shows a profile,
>   not "None Required". If both hold, report the message and stop.
> - The Mac app run from Xcode says it "could not save the token in the
>   Keychain (error -34018)": the build has no profile. Check that Signing &
>   Capabilities shows your team and a profile, then report.

**`RELEASE.md` section 1**, the Mac identifiers bullet: replace "Xcode does
this only when it makes a development profile for the Mac app." with "Xcode
does this when it makes the Mac app's development profile, on the first
build with your team (the Mac app needs one since step 24a)."

**`RELEASE.md` section 7.3 step 5**: "They share the bundle ID, container,
settings and permissions" becomes "They share the bundle ID, container,
settings, permissions and the token in the Keychain".

**`APPLE-SETUP.md` section 4 step 4**: replace "The Mac app's signing may show
"Provisioning Profile: None Required"; see `RELEASE.md` section 6 on
ITMS-90889." with "The Mac app's signing shows an Xcode Managed Profile,
because its Keychain Sharing entitlement needs one; making it registers this
Mac with Apple (see [`RELEASE.md`](RELEASE.md) section 1)."

Prose rule: no em-dashes, plain words.

## 6. Tests

### 6.1 Brief criteria

| Criterion | Proof |
|---|---|
| Mac entitlements add `keychain-access-groups` with exactly one value, `$(AppIdentifierPrefix)` + the Mac bundle ID as `project.yml` builds it | `TreeTests.test_repository_tree_passes` and `make check`'s `apple_config.py --check` on the real tree (both fail if the key is missing or wrong, by the rules below). Signed: CI's `--signed-entitlements … --bundle-id`; device: Mac item 7 and `KeychainGroupTests.storedItemUsesTheAppIDGroup`. |
| iPhone entitlements unchanged | `IOSAppConfigTests.entitlementsStayEmpty` (EarshotCore, unchanged); `TreeTests.test_ios_keychain_group_fails`. |
| Token item unchanged (no group in code, not synchronizable, `AfterFirstUnlockThisDeviceOnly`, data protection keychain) | `KeychainItemTests.queriesAreDeviceOnly` and `storedItemIsDeviceOnly` (unchanged, not edited); `SynchronizableTests` (unchanged); `KeychainGroupTests.storedItemUsesTheAppIDGroup` (the item lands in the app ID group); `git diff` shows `KeychainItem.swift` untouched. |
| `--check` allows the key only for macOS, only with that single value | `TreeTests`: `test_mac_keychain_group_passes` (the fixture), `test_mac_keychain_group_wrong_value_fails` (`$(AppIdentifierPrefix)com.example.other`), `test_mac_keychain_group_wildcard_fails` (`$(AppIdentifierPrefix)*`), `test_mac_keychain_group_second_value_fails` (own group plus `$(AppIdentifierPrefix)com.example.shared`), `test_mac_keychain_group_not_a_list_fails` (the string alone), `test_mac_keychain_group_empty_list_fails`, `test_mac_keychain_group_true_fails` (`True`), `test_mac_keychain_group_without_prefix_fails` (`$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`), `test_ios_keychain_group_fails` (the correct Mac value in the iPhone file → "not allowed for iOS"), `test_mac_keychain_group_follows_project_yml` (fixture `PROJECT_YML` with the Mac bundle id changed to `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.desk`: the old value fails; the value `$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.desk` passes). Each asserts a problem naming `keychain-access-groups` and the file. |
| Signed comparison accepts the value as Xcode expands it and nothing broader | `SignedTests`: `test_signed_group_without_team_passes` (`["com.example.earshot.mac"]`, bundle id `com.example.earshot.mac`), `test_signed_group_with_team_passes` (`["ABCDE12345.com.example.earshot.mac"]`), `test_signed_group_unexpanded_fails` (the source string itself), `test_signed_group_wildcard_fails` (`ABCDE12345.*`), `test_signed_group_other_bundle_fails` (`ABCDE12345.com.example.other`), `test_signed_group_bad_team_fails` (`abcde12345.…`, `ABCDE1234.…`, `ABCDE12345..…`), `test_signed_group_second_value_fails`, `test_signed_group_missing_fails`, `test_signed_group_needs_bundle_id` (`bundle_id=None` → problem), `test_signed_app_id_matching_group_passes` (team prefix, with `com.apple.application-identifier` = the group and `com.apple.developer.team-identifier` = `ABCDE12345`), `test_signed_app_id_mismatch_fails`, `test_signed_app_id_without_team_fails` (group without a team prefix plus an application-identifier → reported). `CliTests.test_cli_signed_bundle_id` (exit 0 with the right `--bundle-id`, 1 with a wrong one, 2 for `--bundle-id` with `--check-manifest`). |
| After Stop the iPhone title field is empty; the title reaches the meeting | `RecorderModelTests.stopEmptiesTitleAndSavesIt` ("Weekly sync", start, 1 s, stop → `titleText == ""`, `meeting.json` title "Weekly sync"). |
| …including a title typed during recording | `RecorderModelTests.titleTypedDuringRecordingIsSaved` (start with `""`, deliver 1 s, set `titleText = "Typed later"` and call `titleEdited()` as the view does, deliver 1 s, stop → `meeting.json` title "Typed later"; `titleText == ""`). |
| …after a recovered recording is finished, if the field could hold its title | Not possible on the iPhone (2.1): recovery runs only in a new process. Proved by reading `recoverAtLaunch` (does not touch `titleText`) and device item 24 ("the title field is empty"). |
| DESIGN 4.5, RELEASE 6 and ITMS-90889 line, LIVE-CHECKLIST Mac 6, 7, 10 and iPhone 21/22 rewritten with producible results | Verifier compares the files with 5.5 and 5.6. Checks: `grep -n "None Required" apps/*.md` finds only the new "not None Required" wordings; `grep -n "either case" apps/LIVE-CHECKLIST.md` finds nothing in the Mac section; `grep -n "keeps the last title" apps/LIVE-CHECKLIST.md` finds nothing. |
| CLI unchanged (decision 4) | `git diff --stat origin/apps -- bin python tests etc install.sh` is empty. |
| `make check` and CI pass | Section 7. |

### 6.2 Criteria added by this plan

| Criterion | Proof |
|---|---|
| The Mac file must have the group (its absence brings ITMS-90889 back) | `TreeTests.test_mac_without_keychain_group_fails`. |
| A missing EarshotMac bundle id in `project.yml` is reported, not crashed on | `TreeTests.test_mac_bundle_id_missing_fails` (fixture without the EarshotMac `PRODUCT_BUNDLE_IDENTIFIER` line → "cannot find EarshotMac's PRODUCT_BUNDLE_IDENTIFIER"). `target_bundle_id` unit tests: `BundleIdTests.test_finds_mac_not_tests_target` (on the real `apps/project.yml`: `EarshotMac` → `$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac`, `EarshotMacTests` → `….earshot.mac.tests`), `test_missing_target_is_none`. |
| Stop with nothing recording keeps a typed title | `RecorderModelTests.stopWhenIdleKeepsTitle` (`titleText = "Next"`, `await stopTapped()` without start → `"Next"`). |
| A discarded recording also empties the field | `RecorderModelTests.discardedRecordingEmptiesTitle` (title "Nothing", start, no audio, stop → no folder, `titleText == ""`). |
| The next recording does not carry the title | `RecorderModelTests.nextRecordingStartsUntitled` ("Weekly sync", 1 s, stop; start again with no typing, 1 s, stop → two folders; the second's `meeting.json` title is `""` and its name has no `weekly-sync`). |
| The clear happens before finishing, so typing during the encode is kept | By reading: in `stopTapped` the assignment is the first statement after `recorder.stop()`, ahead of every `await`. No deterministic test exists without sleeps. |

### 6.3 Fakes and fixtures

- Python: `make_tree` in `test_apple_config.py` writes the Mac entitlements
  as `{k: True for k in MAC_KEYS}` plus
  `KEYCHAIN_GROUPS: [ac.APP_ID_PREFIX + "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac"]`.
  Add a module helper `mac_source()` returning that dict and use it in
  `SignedTests.source()`. Pass `bundle_id="com.example.earshot.mac"` in the
  existing `SignedTests` calls. Their expectations are unchanged. The
  existing `test_signed_*` tests keep their assertions; only how the source
  and the call are built changes, since the source now holds the group.
- iPhone: the existing `RecorderModel.forTesting` and `deliverForTesting`. No
  new fake.
- Mac: none; `KeychainGroupTests` reads the real signed process.

## 7. Verification

### 7.1 Sandbox

```
make check
python3 -I -m unittest discover -s apps/ci -p 'test_apple_config.py' -v
python3 -I apps/ci/apple_config.py --check
python3 -I -c 'import plistlib; print(plistlib.load(open("apps/macOS/Support/EarshotMac.entitlements","rb")))'
python3 -I -c 'import plistlib; print(plistlib.load(open("apps/iOS/Support/EarshotiOS.entitlements","rb")))'   # {}
bash -n apps/ci/check-apple.sh && shellcheck -S warning apps/ci/check-apple.sh
bash apps/ci/parse_swift.sh
git diff --stat origin/apps -- .github apps/ci/ci.yml apps/project.yml apps/iOS/Support apps/EarshotCore apps/Shared/Sources bin python tests etc install.sh   # empty
git status --porcelain     # only the files of section 3 (and apps/PLAN.md)
```

Read: `RecorderModel.stopTapped` (the clear is right after `recorder.stop()`
and before any `await`; `.notRecording` keeps the field). Read the doc and
checklist text against 5.5 and 5.6.

### 7.2 CI's macOS job (`check-apple.sh`)

Proves: both apps compile with the new test file and the iPhone change. The
four new `RecorderModelTests` pass on the simulator.
`storedItemUsesTheAppIDGroup` compiles and is skipped on the unsigned Mac
host with the `KeychainHost` reason. The ad-hoc Release Mac build signs with
the new entitlement, passes `codesign --verify --strict`, and its signed
entitlements pass `--signed-entitlements --bundle-id`, with the group
expanded as `com.example.earshot.mac` (or a team-prefixed form). The build
writes no tracked file. Not proved: that a profile is embedded, that the
Keychain works from Xcode, and App Store Connect acceptance. If this job
fails on the entitlement itself, follow 5.3.

### 7.3 Operator (UNVERIFIED until then; in `apps/LIVE-CHECKLIST.md`)

- Mac item 5: archive, Validate App, upload. → accepted, no ITMS-90889.
- Mac item 6: Signing & Capabilities. → a profile ("Xcode Managed
  Profile"), not "None Required"; Keychain Sharing with one group, the
  app's own; `git status --porcelain apps/macOS` prints nothing.
- Mac item 7: Cmd-U. → the four Keychain tests run and pass; `codesign`
  shows `keychain-access-groups` = `[<team>.<prefix>.earshot.mac]`, equal to
  the application identifier; `embedded.provisionprofile` exists.
- Mac item 10: Save from the Xcode build. → the library window, no Keychain
  error; Settings says "A token is stored on this device."
- iPhone items 19, 21, 23, 24: after each Stop (and after the relaunch in
  24) the title field is empty; item 23's "Call test", typed during the
  recording, is the row's title.

## 8. Deviations

- **Docs beyond the brief's list.** The brief names `DESIGN.md` 4.5,
  `RELEASE.md` section 6 and `LIVE-CHECKLIST.md`. The plan also changes
  `DESIGN.md` section 7, `RELEASE.md` sections 1 and 7.3 (one sentence
  each) and `APPLE-SETUP.md` section 4 step 4. Each states the old
  behaviour ("None Required", "may be refused", the Xcode build registering
  the Mac "only when" it makes a profile), and leaving them would contradict
  Mac item 6.
- **Checklist items beyond the brief's numbers.** Besides Mac 6, 7, 10 and
  iPhone 21 and 22, the plan rewrites Mac 12, the part B "Starts with" line,
  Report back and Passing G5 (they refer to item 10's two cases or to the
  Keychain state). It also rewrites iPhone 19, 23 and 24, which state or
  depend on the old title carry-over, or are where the new behaviour is seen.
- **A new Mac-only test file in `apps/Shared/Tests/`**, which the brief does
  not list. It is the only test that proves on the real signed app that the
  group is exactly the app's own and that the item still lands there.
- **`apps/ci/check-apple.sh`** changes (`--bundle-id`). It is the "and its
  tests" side of `apple_config.py`, since the signed comparison needs the
  built bundle ID.
- **The group is required on the Mac, not just allowed.** The brief says
  "allows"; requiring it stops ITMS-90889 coming back unnoticed.
- **The recovered-recording case** of decision 2 is planned as "does not
  arise" (2.1), with no code. Clearing the field at recovery would erase
  text typed for the next recording.
- No `DESIGN.md` edit is made by the planner. The implementer applies 5.6.

## 9. Out of scope

- The Mac title field (already empty after Stop).
- `TokenStoreError`'s hint "Install earshot through TestFlight" for -34018.
  It is still right for an unsigned copy, and EarshotCore text is not this
  step's.
- Signing the Mac tests in CI, or any CI secret.
- Sharing the token with any other app or extension; App Groups.
- Running the sittings (gates G4 and G5 are the operator's, on a TestFlight
  build made after this step is merged).
- Step 25 and the command-line tool.
- Flipping step 24a's status in `apps/PLAN.md` (the loop does it).

## Orchestrator additions

- `apple_config.py`: `compare_signed` reports a problem when `bundle_id` is
  empty or only whitespace, and the CLI exits 2 for an empty `--bundle-id`.
  Tests: `SignedTests.test_signed_group_empty_bundle_id_fails` and an
  empty-id case in `CliTests.test_cli_signed_bundle_id`.
- `LIVE-CHECKLIST.md` item 22: Covers is now "R7, 24a".
- `RELEASE.md` sections 1 and 7.3 step 5 and `APPLE-SETUP.md` section 4: the
  lines added by this step are rewrapped, wording unchanged. The same for
  `LIVE-CHECKLIST.md` Report back and Passing G5.
- `BundleIdTests.test_block_without_key_does_not_read_next_target`: an
  EarshotMac block with no `PRODUCT_BUNDLE_IDENTIFIER`, followed by
  EarshotMacTests that has one, reads as missing. It fails if the block-end
  rule in `target_bundle_id` is removed.
