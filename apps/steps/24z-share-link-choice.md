# Step 24z: Share extension: take the link every host app hands over, and say what was received

**For the operator: nothing blocks the step and no answer is needed before
implementing.** Section 2 of the design is unchanged. No entitlement,
capability, App Group or Keychain group is added. `ci.yml` is unchanged, so
no host action is needed. The activation rule and its pins do not change.

Two choices the brief left to the planner:

- **With two different web links the extension takes the first**, as step
  24v did (Behaviour 1).
- **No text fallback.** It is not needed for any share step 24v sent, and
  its read cannot be bounded before it happens (Findings 6).

## 1. Outcome

The extension goes back to step 24v's way of finding the link, without 24v's
weakness. In the order the host hands the attachments over, it tries every
attachment for which `canLoadObject(ofClass: URL.self)` is true, loads it as
a `URL` value only, and takes the first whose `absoluteString` passes
`LinkAddress.check`, the same and only test `ShareSender` applies before
sending. It no longer asks `hasItemConformingToTypeIdentifier`, and the raw
prefix test `ShareLinkChoice.isHTTP` is removed. The decision lives in a new
EarshotCore value, `ShareReceived`, which also builds a short report. When
the outcome is "no link", the sheet shows the report under the existing
message: item and attachment counts, each attachment's registered type
identifiers, and for each attachment tried the URL's scheme and a reason
code for the check. The report is selectable, bounded to 2000 characters,
never logged and never holds a link, host, path, title or shared text.

## 2. Findings

1. **What step 24v sent, exactly.** 24v
   (`git show 9f7c16e:apps/iOS/Share/ShareExtensionModel.swift`,
   `firstURLText`) passed the first loaded URL's `absoluteString` T to
   `ShareSender.share`. `ShareSender` does no cleaning of its own: nil gives
   `.noLink`; otherwise `LinkAddress.check(T)` decides, and success is sent
   (`ShareSender.swift`, `share`). `LinkAddress.check`
   (`LinkAddress.swift`) removes Python whitespace from both ends; then
   empty fails `.empty`; more than 2048 scalars fails `.tooLong`; a prefix
   other than `https://` or `http://` (ASCII case-insensitive) fails
   `.notHTTP`; any whitespace, control, line or paragraph separator or
   bidirectional control left inside (`LinkTitle.isUnwantedInLink`) fails
   `.notALink`; an empty host (after user info and a numeric port are
   removed, or an unclosed `[`) fails `.notALink`. Anything else succeeds and
   the trimmed text is sent. So "24v sent T" means exactly
   `LinkAddress.check(T)` succeeded, and the new test for "this loaded text
   is a web link" is that call and nothing else. Step 24y's `isHTTP` was
   stricter (no trimming), which is one way it could refuse what 24v sent.
2. **How `loadObject(ofClass:)` chooses what to read (Apple's documentation,
   fetched as JSON from developer.apple.com on 2026-12-09).**
   `canLoadObject(ofClass:)` and `loadObject(ofClass:completionHandler:)`
   take an `NSItemProviderReading` class. That protocol has
   `readableTypeIdentifiersForItemProvider` ("an array of UTI strings
   representing the data types supported by the class") and
   `object(withItemProviderData:typeIdentifier:)` ("creates a new instance
   of a class using the given data and UTI string"). So loading class `URL`
   hands `URL` the provider's data for one of `URL`'s own readable types,
   never data of another registered type. An attachment registered only as
   an image, a movie or `com.adobe.pdf` is never read. The current Swift
   declaration has an `@escaping @Sendable` completion handler and returns
   `Progress`; today's code already matches it.
3. **What the docs do not say:** the values of
   `NSURL.readableTypeIdentifiersForItemProvider` on iOS. If they include
   `public.plain-text`, a text attachment is handed to `URL`'s decoder, as
   in step 24v. The extension still only sees a `URL` value or nil. This is
   pinned on the iOS simulator by a new app-layer test (`ShareURLLoadTests`):
   every readable identifier of `NSURL` conforms to `public.url` or
   `public.text`, and `canLoadObject` is false for JPEG, PNG, MPEG-4 and PDF
   providers. **Not checkable here:** `NSItemProvider` does not exist in
   Linux Foundation (probe: `let p = NSItemProvider()` fails with "cannot
   find 'NSItemProvider' in scope" under Swift 6.0.3), so the first compiler
   and runner of that test is CI's macOS job.
4. **No extra type filter.** Skipping attachments with no identifier
   conforming to `public.url` or text adds nothing once Findings 3's test
   holds, and could wrongly skip a link registered under a host's own
   identifier the extension's type database does not know (one way failure
   mode 1 of the brief can happen). If
   `ShareURLLoadTests.urlReadsOnlyURLOrTextTypes` fails in CI, stop and
   report to the main session; do not weaken the test. The fallback then is
   that filter, with `UTType(identifier)?.conforms(to:)` over
   `registeredTypeIdentifiers`.
5. **24v parity, by reasoning over both versions.** 24v: F is the first
   attachment, flattened in order, with `canLoadObject` true whose load gives
   a URL; T is its text; 24v sent T only if `LinkAddress.check(T)`
   succeeded. New code: N is the first attachment with `canLoadObject` true
   whose loaded text passes `LinkAddress.check`. Every loadable attachment
   before F loaded nothing (else it would be F), so none passed; if T passes,
   N = F and the same T goes to the same `ShareSender`, which sends the same
   trimmed link. This holds whatever follows F, so the brief's "no second
   distinct web link" condition is not needed. The new code also succeeds
   where 24v failed: F loads a non-link (a file, `mailto:`, a text that fails
   the check) and a later attachment loads a link. 24y parity: 24y took L only
   from an attachment with `canLoadObject` true whose text began with
   `http(s)://` with nothing around it, which `LinkAddress.check` may still
   refuse only for inner whitespace, an empty host or length, in which case
   `ShareSender` refused it under 24y too. So the new code sends in every
   share 24y sent: L, or an earlier link, which is also what 24v took.
6. **The text fallback is not planned.** The Shortcuts fact says YouTube's
   share is primarily text, but the rule still offered SoundMargin, so some
   attachment registers a type conforming to `public.url`, and 24v got a URL
   value from it and sent it. Per Findings 5 the new code loads that same
   attachment the same way and sends whatever 24v sent, so for YouTube the
   fallback is unreachable. A share the rule offers whose URL values all fail
   while a text attachment holds a link is possible in principle, but no
   device has shown one. The fallback also has a cost the brief forbids
   making unbounded: `loadObject(ofClass: String.self)` reads the whole text
   before the extension sees its size, and there is no documented way to
   learn the size first. If a future report shows URL values that all fail
   beside a text attachment, a later step can add it; the reason codes say
   exactly which test rejected each value.
7. **The three failure modes of the brief.** (1) `hasItemConforming...`
   disagreeing with the share sheet, including a web link provider answering
   yes for `public.file-url`: no longer asked. (2) A candidate loads nothing:
   the loop goes on. (3) Several values, equal or not, or one that is a link
   only after trimming: the first that passes `LinkAddress.check` is taken.
8. **No new async work.** The loads are the calls 24v made, one per tried
   attachment, sequential, stopping at the first accepted one.
   `registeredTypeIdentifiers` is a synchronous property and loads nothing.
9. **`apps/ci/app_name.py`** lexes Swift string literals under
   `EarshotCore/Sources` and `iOS/Share`. The report's literals contain
   neither "earshot" nor the app name; no `ShareText` constant is added, so
   `ShareTextTests` is untouched.

## 3. Files

- `apps/EarshotCore/Sources/EarshotCore/ShareLinkChoice.swift`: remove
  `ShareAttachment`, `isWebLink`, `candidates`, `choose` and `isHTTP`. Keep
  `urlType` and `fileURLType` (the rule tests use them). Add `ShareLoad`,
  `ShareCheck`, `ShareReceivedAttachment`, `ShareReceived` (below).
- `apps/EarshotCore/Tests/EarshotCoreTests/Support/ShareItemCases.swift`:
  `CaseAttachment` gains `loads`; new `loadCases`; expected links of the
  two-link cases change; 24v and 24y references; a simulated loop.
- `apps/EarshotCore/Tests/EarshotCoreTests/ShareLinkChoiceTests.swift`:
  rewritten (Tests).
- `apps/EarshotCore/Tests/EarshotCoreTests/ShareReceivedReportTests.swift`:
  new.
- `apps/EarshotCore/Tests/EarshotCoreTests/ShareSenderTests.swift`: one new
  test, `paddedLinkIsSentTrimmed`.
- `apps/iOS/Share/ShareExtensionModel.swift`: the new loop; `Phase.finished`
  gains `report`.
- `apps/iOS/Share/ShareView.swift`: shows the report.
- `apps/iOS/Tests/ShareURLLoadTests.swift`: new (Findings 3).
- `apps/DESIGN.md` 4.18: edited by this plan ("What it does", and one
  sentence in "When it is offered"). The implementer checks it matches.
- `apps/LIVE-CHECKLIST.md`: new section "Step 24z" (7.3).

## 4. Interfaces

```swift
/// What happened to one attachment.
public enum ShareLoad: Sendable, Equatable {
    case notTried            // canLoadObject(URL) false, or a link was already taken
    case noURL               // tried; the load gave nil (or an error)
    case url(String)         // tried; URL.absoluteString. Held in memory only.
}

/// The reason code of the web link check, for the report.
public enum ShareCheck: String, Sendable, CaseIterable {
    case notTried = "not tried"
    case noValue = "no value"
    case empty = "empty"
    case tooLong = "too long"
    case notHTTP = "not http"
    case spaceInside = "space inside"   // .notALink with an isUnwantedInLink scalar left after trimming
    case noHost = "no host"             // .notALink otherwise
    case accepted = "accepted"
    public static func of(_ load: ShareLoad) -> ShareCheck
}

public struct ShareReceivedAttachment: Sendable, Equatable {
    public let item: Int     // 0-based index of its NSExtensionItem
    public let types: [String]
    public let load: ShareLoad
}

public struct ShareReceived: Sendable, Equatable {
    public static let reportLimit = 2000
    public init(itemCount: Int)
    public private(set) var itemCount: Int
    public private(set) var attachments: [ShareReceivedAttachment]
    /// The first url(...) text whose LinkAddress.check succeeds, as loaded (untrimmed:
    /// ShareSender checks it again and sends the trimmed text). Set once, never replaced.
    public private(set) var link: String?
    /// True while no link has been taken: the app loads only while this is true.
    public var wantsLoad: Bool { get }
    public mutating func record(item: Int, types: [String], load: ShareLoad)
    /// The report (format below). Built from types, schemes and reason codes only.
    public var report: String { get }
    /// "none", one of http https file mailto tel sms ftp data about, or "other".
    public static func schemeLabel(_ text: String) -> String
}
```

`ShareCheck.of`: `.notTried` and `.noURL` map to `notTried` and `noValue`;
`.url(t)` maps `LinkAddress.check(t)`: success to `accepted`, `.empty`,
`.tooLong`, `.notHTTP` to their codes, `.notALink` to `spaceInside` when a
scalar of `t` trimmed of Python whitespace satisfies
`LinkTitle.isUnwantedInLink` (internal, same module), else `noHost`.
`record` sets `link` when it is nil and `ShareCheck.of(load) == .accepted`.

**The app loop** (`ShareExtensionModel.receive() async -> ShareReceived`,
replacing `webLinkText`):

```swift
let extensionItems = items.compactMap { $0 as? NSExtensionItem }
var received = ShareReceived(itemCount: extensionItems.count)
for (index, item) in extensionItems.enumerated() {
    for provider in item.attachments ?? [] {
        let types = provider.registeredTypeIdentifiers
        if received.wantsLoad && provider.canLoadObject(ofClass: URL.self) {
            let text = await loadURLText(provider)   // today's continuation, @Sendable handler
            received.record(item: index, types: types, load: text.map(ShareLoad.url) ?? .noURL)
        } else {
            received.record(item: index, types: types, load: .notTried)
        }
    }
}
```

`loadURLText` is today's body verbatim: `withCheckedContinuation`,
`provider.loadObject(ofClass: URL.self) { @Sendable url, _ in
continuation.resume(returning: url?.absoluteString) }`. The handler touches
only the continuation. `run()` passes `received.link` to `sender.share`.

**Report format.** Lines joined with `"\n"`, no trailing newline.

- Header: `Received <n> item(s), <m> attachment(s).` with "1 item" / "N
  items" and "1 attachment" / "N attachments" (0 is plural).
- One line per attachment, at most 6:
  `<item+1>.<position in its item, from 1> <types>: <result>`.
  `<types>`: identifiers joined by `", "`, at most 5, then `", +K more"`;
  `(no types)` when empty. Each identifier is cleaned: every scalar outside
  `A-Z a-z 0-9 . - _` becomes `?`; more than 40 scalars becomes the first 37
  plus `...`. `<result>`: `not tried`, `no value`, or
  `URL <label>, <code>` (for example `URL https, space inside`), where
  `<code>` is `ShareCheck.of(load).rawValue`.
- After 6 attachment lines, when more exist: `+K more attachment(s).`
- `schemeLabel`: the text is first trimmed of Python whitespace; then the
  scalars before the first `:`; `none` when there is no `:`, the part is
  empty, does not start with an ASCII letter, or has a scalar outside ASCII
  letters, digits, `+ - .`; else lowercased, kept only if in the list
  above, else `other`.

Example: `Received 1 item, 2 attachments.\n1.1 public.url: URL mailto, not http\n1.2 public.plain-text: not tried`.

Bound: header under 70, each line under 300, at most 8 lines, so under
2000; `report` also truncates to `reportLimit` characters as a backstop.

**Phase:** `case finished(message: String, isProblem: Bool, report: String?)`;
`report` is `received.report` exactly when the outcome is `.noLink`, else
nil.

**ShareView**, under the message when `report` is non-nil:
`ScrollView { Text(verbatim: report).font(.footnote.monospaced())
.multilineTextAlignment(.leading).textSelection(.enabled)
.frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220)`,
then the Done button as today.

## 5. Behaviour and edge cases

1. **Two different web links: take the first.** The rule already declines
   two web-link attachments as the share sheet sees them, so two distinct
   accepted texts reach the extension only from an unusual shape (a short and
   a long form of one video, or one link as URL and as text). Refusing then
   is the very failure being fixed; taking the first is 24v's behaviour,
   which worked on the device. The text shown is the normal outcome of
   sending (for example "Sent to earmark. ..."). Loading stops at the first
   accepted value, so the second is never loaded.
2. A text with whitespace at its ends is accepted (the check trims it);
   `ShareSender` sends the trimmed text. Inner whitespace is refused, as 24v
   refused it.
3. A `file:` URL value is recorded with `not http` and dropped; nothing opens
   the file. `mailto:` likewise.
4. A load error is `noURL`; no error text is kept.
5. With a link taken, `ShareSender`'s other outcomes are unchanged and show
   no report. Since `link` passed the same check, `.notALink` no longer
   happens from the extension; the case stays in `ShareOutcome` for safety.
6. The report is not passed to `AppLogger` or any log; `ShareSender`'s log
   lines are unchanged. The report never includes a loaded text, only
   `schemeLabel` and `ShareCheck` of it.
7. Type identifiers are the host's declarations (reverse-DNS names), not
   shared content; they are cleaned so a newline or odd character cannot
   break the layout.
8. No extension items: `Received 0 items, 0 attachments.` and the "no link"
   text.
9. `ShareView` keeps `Text(verbatim:)` for every string.

## 6. Tests

EarshotCore, all platforms, no sockets, no sleeps. Fakes are plain data in
`Support/ShareItemCases.swift` (file scope, no actor isolation).

**Support changes.** `CaseAttachment` gets `let loads: Bool` (what
`canLoadObject(URL)` answers) with an init `init(types:url:loads:)` whose
`loads` defaults to `url != nil`. New attachments:
`linkLoadsNothing = (["public.url"], nil, loads: true)`,
`linkAnswersFileURL = (["public.url", "public.file-url"], l1)`,
`customLink = (["com.example.share-link"], l1)` (missing from the
conformance maps), `linkAsText = (["public.plain-text", "public.url"], l1)`,
`paddedLink = (["public.url"], " \(l1)\n")`,
`spacedLink = (["public.url"], "https://a.example/x y")`.
`static func simulate(_ c: ShareItemCase) -> (ShareReceived, loads: Int)`
mirrors the app loop of section 4 exactly, using `loads` for
`canLoadObject` and `url` for the load result, and counts loads.
`static func step24v(_ c) -> String?` (the first flat attachment with
`loads` and a non-nil `url`, then `LinkAddress.check` of it, the sent text
or nil) and `static func step24y(_ c) -> String?` (24y's candidates by the
conformance maps, the old prefix rule copied into the support file, exactly
one, then `LinkAddress.check`) are the references. `loadCases` holds the
new named cases, each expanded with `expand`; `all` is unchanged except the
expected link of "two links", "two links and an image" and "three links in
two items", which becomes the first such url in flat order (written as
`order.first { $0.url == l1 || $0.url == l2 }?.url`). `loadCases` are not
evaluated against the rule (their `offered` is documented as unused). A
case's `link` is the expected `received.link` (untrimmed).

| Acceptance | Tests |
|---|---|
| Decided by EarshotCore, by what loads, not by `hasItemConforming` | `ShareLinkChoiceTests.everyCaseTakesItsLink` (all + loadCases); `customIdentifierLinkIsTaken`; `fileURLAnswerStillTakesWebLink` |
| Web link is exactly `LinkAddress.check` | `acceptsExactlyWhatLinkAddressAccepts`: for a list of texts (`l1`, padded, `HTTPS://A.EXAMPLE`, inner space, tab inside, `https://`, `https://@`, `ftp://x`, `mailto:x`, 2049-scalar link, empty, whitespace only), `ShareCheck.of(.url(t)) == .accepted` iff `LinkAddress.check(t)` succeeds; `paddedLinkIsTaken`; `ShareSenderTests.paddedLinkIsSentTrimmed` (the Rig, `" \(link)\n"` gives `.sent` and the request body's url is the trimmed link) |
| Exactly one: taken; none: nil; two distinct: first | `everyCaseTakesItsLink`, `noWebLinkGivesNil`, `twoDistinctLinksTakeTheFirst` ([link, link2] gives l1, [link2, link] gives l2) |
| Identical texts count once | `sameLinkTwiceIsTaken` ([link, link] gives l1, one item and items each) |
| 24v parity | `takesWhatStep24vSent`: for every case in all + loadCases and their orders, if `step24v` is non-nil, `LinkAddress.check(received.link)` gives the same text; plus `linkAfterAttachmentThatLoadsNothing`, `linkAsTextIsTaken`, `linkAfterAFileURL` ([file, link]), `linkAfterASpacedLink` ([spacedLink, link] gives l1, where 24v failed) |
| 24y parity | `sendsWhereStep24yDid`: `step24y` non-nil implies `received.link` non-nil |
| Only loadable attachments are loaded, nothing after the link | `notLoadableIsNeverTried` (an attachment with `loads: false` and a url is `.notTried`, never taken); `stopsAtTheFirstLink` ([link, link2, image] gives loads == 1) |
| Other schemes dropped | `otherSchemesGiveNil` (mail, fileAsURL alone give nil; [mail, link] gives l1) |
| Table complete | `tableHasEveryBriefCase` (updated with the load case names) |
| Reason codes | `ShareReceivedReportTests.reasonCodes`: noURL gives `no value`; `mailto:x` `not http`; `https://a.example/x y` `space inside`; `https://` `no host`; 2049 scalars `too long`; `"  "` `empty`; l1 `accepted` |
| Report: counts, types, schemes, codes | `exactReport` (the section 4 example, exact string); `pluralForms` (0, 1, 2); `zeroItems` |
| Report never holds link, host, path, text | `noHostOrPathInReport`: loads `https://host.example/secret/path?q=word x`, `mailto:someone@example.com`, `file:///private/var/a.pdf`, `word-scheme:abc`, `plain words` give no `host.example`, `secret`, `path`, `word`, `someone`, `private`, `a.pdf`, `abc`, `plain`; labels `https`, `mailto`, `file`, `other`, `none` appear |
| Scheme labels | `schemeLabels`: `HTTPS://x` gives `https`, ` https://x` gives `https`, `C:\x` gives `other`, `:x` and the empty text give `none` |
| Bounded | `reportIsBounded`: 50 items of 50 attachments of 50 identifiers of 300 scalars each, every load `.url` of a 5000-scalar text; `report.count <= 2000`, 8 lines, the last `+2494 more attachments.` |
| Identifiers cleaned | `identifiersAreCleaned`: `a\nb` gives `a?b`, `a b/c` gives `a?b?c`; 41 scalars shortened with `...` |
| No "earshot", no em dash | `reportHasNoAppNameOrEmDash` |
| `@Sendable` handler; image, movie, document never read | iOS `ShareURLLoadTests.urlReadsOnlyURLOrTextTypes`, `mediaCannotLoadAsURL` (JPEG, PNG, MPEG-4, PDF providers made with `NSItemProvider(item: Data([0]) as NSData, typeIdentifier:)` answer false; `NSItemProvider(object: URL(string: "https://a.example/1")! as NSURL)` answers true). A nonisolated `struct` suite, synchronous, no loads. The handler is checked by grep (7.1). |

`ShareTextTests`, `ShareActivationRuleTests` (both) and
`ShareExtensionConfigTests` stay as they are and must pass; the old
`httpPrefixIsCaseInsensitive` goes with `isHTTP`.

CI failure classes avoided: support types stay at file scope; every case a
test asserts on is one the code tries (`notLoadableIsNeverTried` asserts the
skip itself); exact strings are the format above; no timing; the only
closure handed to a system API is the existing `@Sendable` one.

## 7. Verification

### 7.1 Sandbox

- `make check` passes (lint, CLI, `check-core`).
- `swift test --package-path apps/EarshotCore --filter "ShareLinkChoiceTests|ShareReceivedReportTests|ShareSenderTests"` runs the new tests.
- `python3 -I apps/ci/app_name.py --check` passes.
- `grep -rn "isHTTP" apps --include=*.swift` finds nothing outside the test support's copied 24y reference.
- `grep -n "hasItemConformingToTypeIdentifier\|loadDataRepresentation\|loadFileRepresentation\|loadItem(\|ofClass: String\|ofClass: NSString" apps/iOS/Share/*.swift` finds nothing.
- `grep -n "@Sendable url, _ in" apps/iOS/Share/ShareExtensionModel.swift` finds the handler.
- Read: the report reaches no logger; `git diff --stat` touches only the files of section 3 (plus this plan).

### 7.2 What CI's macOS job proves

The extension and `ShareView` compile with Xcode; EarshotCore tests pass on
Darwin, including the activation rule tests; `ShareURLLoadTests` pins
Findings 3 on the iOS simulator. It cannot show what any host app hands over.

### 7.3 Device: `LIVE-CHECKLIST.md`, new section "Step 24z"

TestFlight iPhone build from the step 24z commit, installed over the 24y
build. Report only whether each share was sent; never write down a link.

- **Z0. Recorded (2026-12-10, build with step 24y).** Apple Podcasts:
  offered, sent. The YouTube app: offered, then "SoundMargin takes a web link
  only."; with step 24v's build the same share was sent. The link copied
  from that share sheet and pasted into Add Link transcribed. A Shortcut
  that receives a share and reports its input's type said "Text", one item,
  for the YouTube app, and "URL" for Apple Podcasts.
- **Z1. The YouTube app.** A video > Share > SoundMargin. Expected: "Sent to
  earmark. Open SoundMargin to see the transcript when it is ready." If it
  shows the "no link" text instead, long-press the report, Copy, and give
  the copied report to the main session (it holds no link); the step fails.
- **Z2. Apple Podcasts.** An episode > Share > SoundMargin. Expected: sent,
  as Z1.
- **Z3. Safari.** A YouTube video page > Share > SoundMargin. Expected: sent.
- **Z4. The report.** In Shortcuts make a shortcut: action "URL" with
  `mailto:someone@example.com`, then action "Share". Run it and pick
  SoundMargin. Expected: in red "SoundMargin takes a web link only.", under
  it text starting `Received 1 item, 1 attachment.` with a line ending
  `URL mailto, not http` (type identifiers may differ); no "someone" and no
  "example.com" anywhere; long-press offers Copy. If SoundMargin is not
  offered there, write "Shortcuts: not offered"; that does not fail the
  step (the tests cover the report).
- **Z5. Still not offered.** A photo from Photos > Share. Expected:
  SoundMargin absent (check More).
- **Z6. Logs.** Over Z1 to Z5 in Console, filtered as in 24y. Expected:
  share lines as in 24v's V11 only; no link, host, report text or earmark
  address.

## 8. Deviations

- The brief allowed either choice for two distinct links; this plan takes
  the first (Behaviour 1).
- The text fallback the brief allows is not planned (Findings 6).
- A text attachment may be handed to `URL`'s decoder by the system when
  `URL` can read text (Findings 3), exactly as in 24v. No shared text is
  shown, logged, stored or sent except the link itself, as the brief now
  requires.
- No type filter beyond `canLoadObject` (Findings 4), with a CI test in its
  place and a named fallback.
- `ShareLinkChoice.isHTTP` is removed rather than kept unused.
- DESIGN 4.18 edited as listed in section 3. Section 2 untouched.

## 9. Out of scope

The activation rule, `ShareSender` (beyond one test), the handoff file,
`ShareText`, the app's import, and the Mac. A copy button, a text fallback,
or sending the report anywhere. Finding out what the YouTube app hands over
is left to Z1's report if it ever fails again.
