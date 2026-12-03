# Step 24h: Token AutoFill

No section 2 decision changes and no operator question is open. **No
workflow, `apps/ci/ci.yml`, `Makefile`, `project.yml`, entitlement or
EarshotCore change; no host action.** Nothing under `bin/`, `python/`,
`tests/`, `etc/` or `install.sh` changes. Three files change:
`apps/Shared/Sources/SetupView.swift`, `apps/DESIGN.md` and
`apps/LIVE-CHECKLIST.md`. No new test (see Findings, "No test seam").

## 1. Outcome

The setup screen's token `SecureField` carries `.textContentType(.password)`
on both iOS and macOS, so the system offers Password AutoFill on it (the
QuickType key on the iPhone, the passwords pop-up on the Mac) and the
operator can pick the earmark token from Bitwarden or whichever AutoFill
provider is enabled. The field keeps its existing modifiers. DESIGN.md 4.5
records that the field accepts AutoFill, that there is no associated domain,
and that a "Save password?" offer should be declined unless it saves to the
operator's own provider. The live checklist gains a "Step 24h" section for
both apps.

## 2. Findings

- **The field today** (`apps/Shared/Sources/SetupView.swift`, `tokenField`):
  iOS branch is `SecureField(...).textInputAutocapitalization(.never)
  .autocorrectionDisabled().privacySensitive()`; macOS branch is
  `SecureField(...).autocorrectionDisabled().privacySensitive()`. No content
  type on either. The address field already uses `.textContentType(.URL)`
  on iOS, so the pattern is in the file.
- **API availability, checked against Apple's documentation JSON**
  (`developer.apple.com/tutorials/data/documentation/...`, fetched
  2026-12-03):
  - `View.textContentType(_ textContentType: NSTextContentType?) -> some View`
    (SwiftUI, macOS 11.0+).
  - `View.textContentType(_ textContentType: UITextContentType?) -> some View`
    (SwiftUI, iOS 13.0+).
  - `NSTextContentType.password` (AppKit, macOS 11.0+) and
    `UITextContentType.password` (UIKit, iOS 11.0+). Neither is deprecated.
  - `apps/project.yml` sets `deploymentTarget` iOS `26.0` and macOS `26.0`,
    so both overloads and both constants are available with no
    `#available` check. The literal `.textContentType(.password)` resolves
    on each platform to that platform's overload by the implicit member, so
    the same text works in both `#if` branches. `import SwiftUI` is enough
    (it is already the file's only import).
  - Not compiled: SwiftUI is not in the Linux toolchain. Planned from the
    documentation above; CI's macOS job (`make check-apple`) compiles it.
- **No entitlement is needed.** Password AutoFill into a field marked
  `.password` works without associated domains; associated domains only let
  the provider *match* an entry to the app. Without them the provider shows
  its own search (Bitwarden: "Passwords" / key, then search), which is what
  the brief wants. `apps/iOS/Support/EarshotiOS.entitlements` stays empty and
  the Mac entitlements keep only `keychain-access-groups`;
  `apple_config.py --check` therefore keeps passing untouched.
- **No test seam.** App tests (`apps/Shared/Tests`, `apps/iOS/Tests`,
  `apps/macOS/Tests`) test view models and wiring through `@testable import
  EarshotiOS` / `EarshotMac`; none inspects a SwiftUI view, and nothing in
  the repo does. SwiftUI exposes no public way to read a modifier back from a
  `View` value; the only routes are a third-party inspector (forbidden, rule
  7) or hosting `SetupView` in an `NSHostingView` / `UIHostingController`
  and walking SwiftUI's private subview tree to find the backing
  `NSSecureTextField` / `UITextField` and read its `contentType` /
  `textContentType`. That walk depends on private, release-to-release
  hierarchy, needs a window on iOS, and cannot be tried from this sandbox. A
  DEBUG constant (for example `SetupView.tokenContentType`) compared by a
  test would only test itself, not that the field uses it. **Decision: no
  automated test; the behaviour is covered by the live checklist** (H1-H6
  below), and by reading the two-line diff.
- **"Save password?" offers.** After Save the setup screen disappears, and
  iOS (and Safari-style heuristics on macOS) may offer to save the password
  to the system Passwords app. Saving there writes the token to iCloud
  Keychain, which syncs it, against privacy rule 2 (no synchronizable
  Keychain item) in spirit. The app cannot suppress the offer without
  dropping the content type, so DESIGN.md tells the operator to decline it
  unless the offer is from their own provider (for example Bitwarden), and
  the checklist asks them to note it.
- **Mac providers.** Third-party AutoFill providers appear in the Mac
  passwords pop-up only when the provider's Mac app ships an AutoFill
  extension and it is enabled in System Settings > General > AutoFill &
  Passwords. If Bitwarden is not offered on the Mac, that is the provider's
  setup, not a fault in this step; the checklist says to note what is offered
  and paste the token as before.

## 3. Files

- `apps/Shared/Sources/SetupView.swift`: add `.textContentType(.password)` to
  `tokenField` in both branches.
- `apps/DESIGN.md`: one bullet under section 4.5, "Pinned by step 12", after
  the **Setup.** bullet (text in section 4).
- `apps/LIVE-CHECKLIST.md`: a "Step 24h: Token AutoFill" section after the
  "Step 24g" section (text in section 5).

## 4. Interfaces

`tokenField` becomes (order of the existing modifiers unchanged; the new one
goes first after the initializer, matching `addressField`):

```swift
#if os(iOS)
SecureField(tokenPlaceholder, text: $model.tokenText)
    .textContentType(.password)
    .textInputAutocapitalization(.never)
    .autocorrectionDisabled()
    .privacySensitive()
#else
SecureField(tokenPlaceholder, text: $model.tokenText)
    .textContentType(.password)
    .autocorrectionDisabled()
    .privacySensitive()
#endif
```

No other type, signature, setting key or file format changes. The address
field is not touched (no macOS `.URL` hint is added in this step).

DESIGN.md bullet, to add after the **Setup.** bullet in 4.5 "Pinned by step
12":

> - **Token AutoFill** (step 24h). The token field is a `SecureField` with
>   `.textContentType(.password)` on both apps, so the system offers
>   Password AutoFill and the operator can fill the token from Bitwarden or
>   any enabled AutoFill provider. The app has no associated domain and no
>   password-manager code, entitlement or network call for this, so the
>   provider shows a search rather than a matched entry. The token is still
>   stored only in the Keychain item above. If the system offers to save the
>   password after Save, decline it unless it saves to the operator's own
>   provider: saving to Apple Passwords would sync the token through iCloud
>   Keychain, against the no-iCloud rule (section 5).

## 5. Behaviour and edge cases

- Keep `.privacySensitive()`, `.autocorrectionDisabled()` and (iOS)
  `.textInputAutocapitalization(.never)`. Do not switch `SecureField` to
  `TextField`, and do not add a username field: a lone password field is
  enough for AutoFill, and a username field would change the form and the
  view model.
- Do not use `.oneTimeCode`, `.newPassword` or any other type: `.newPassword`
  invites a strong-password suggestion that would replace the operator's
  token with a generated one.
- An AutoFill fill is an ordinary edit of `tokenText`, so the existing rule
  "any edit to either field undoes the check" applies; Check then Save works
  as with typing or pasting. No view model change.
- On a settings-driven server change the field may be left blank to keep the
  stored token; AutoFill does not change that.
- `make check`'s lint (no other logging, no synchronizable Keychain item)
  is unaffected.

LIVE-CHECKLIST section, after "Step 24g":

```markdown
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
```

## 6. Tests

| Acceptance criterion | Proof |
|---|---|
| Token field carries `.textContentType(.password)` on iOS and macOS, other modifiers kept | Reading the `SetupView.swift` diff (verifier); `make check-apple` / CI macOS job compiles both apps; LIVE-CHECKLIST H1, H4 |
| No new entitlement, associated domain, dependency or network call; token only in the Keychain | `git diff --stat` touches only the three files; `apple_config.py --check` inside `make check-apple`; LIVE-CHECKLIST H3, H6 |
| DESIGN.md text | Reading DESIGN.md 4.5 against section 4 of this plan |
| LIVE-CHECKLIST "Step 24h" section for both apps | Reading LIVE-CHECKLIST.md against section 5 of this plan |
| `make check`, `make check-apple`, CI pass | Commands in section 7 |

Added criterion: an AutoFill fill behaves as an edit (undoes a prior check)
— already covered by the existing `SetupViewModelTests` that edit
`tokenText`; no change. No new test and no new fake (see Findings, "No test
seam").

## 7. Verification

Sandbox:

- `cd /home/sandy/dev/earshot && make check` → exits 0.
- `git diff --stat main...HEAD` (or against the merge base) → only
  `apps/Shared/Sources/SetupView.swift`, `apps/DESIGN.md`,
  `apps/LIVE-CHECKLIST.md`, `apps/PLAN.md` (status row) and this plan.
- `grep -n "textContentType(.password)" apps/Shared/Sources/SetupView.swift`
  → two lines, one in each branch of `tokenField`, each followed by the
  branch's previous modifiers unchanged.
- `git diff main -- apps/iOS/Support apps/macOS/Support apps/project.yml
  apps/EarshotCore` → empty.

CI's macOS job: `make check-apple` builds and tests both apps on the
26.0 SDK/targets, proving the modifier compiles for iOS (`UITextContentType`)
and macOS (`NSTextContentType`) and that entitlement and Info.plist checks
still pass. It does not prove AutoFill appears.

Operator, on devices: the checklist section above (H1-H6). Each is an action
with its expected result; the key ones are H1 (iPhone offers Passwords on the
token field and Bitwarden fills it) and H4 (the Mac offers AutoFill on the
token field).

## 8. Deviations

- The brief allows "a test if one can observe the hint without importing
  EarshotCore in app tests". None can, honestly (Findings, "No test seam"),
  so the step adds no test and relies on compile + live checklist.

## 9. Out of scope

- A username field, associated domains / `webcredentials`, or any matching
  of the provider's entry to earshot.
- A `.URL` content type on the Mac address field.
- Suppressing the system "Save password?" offer.
- Any change to the Keychain item, `TokenStore` or `SetupViewModel`.
