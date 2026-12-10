# Step 24y: Offer the share extension when a link comes with other items

**For the operator: nothing blocks the step and no answer is needed before
implementing.** Every case the brief lists can be expressed in the predicate
language (Findings 3). Section 2 of the design is unchanged. No entitlement,
App Group, Keychain group or capability is added. `ci.yml` is unchanged, so
no host action is needed.

Two things worth knowing:

- **Nothing in this sandbox or in CI can prove what Apple Podcasts hands
  over today.** The only evidence is a forum thread about six years old.
  If Podcasts hands its link as a type that does not conform to
  `public.url` (for example only as text), no rule that keeps "not for text
  alone" can offer SoundMargin there. That goes to the operator as its own
  question after the device check (7.3, P1).
- **One known gap, by design of the predicate language.** The rule sees
  each attachment's type identifiers, never the link itself, so it cannot
  tell `https:` from another non-file scheme such as `mailto:`. A share of
  one such URL is offered, and the extension then shows the existing "no
  link" text ("SoundMargin takes a web link only."). That is not one of the
  brief's "not offered" cases, so it does not need a decision.

## 1. Outcome

The share extension's activation rule is a predicate string, committed once
in `apps/iOS/Support/EarshotShare-Info.plist` and pinned exactly by
`apple_config.py --check` (source) and by a new `--check-activation-rule`
mode that `check-apple.sh` runs on the built extension's Info.plist. The rule
is true when exactly one attachment, across all extension items, is a web
link: it registers a type conforming to `public.url` and none conforming to
`public.file-url`. So SoundMargin is offered for one link with an image
and/or a title, in any order and grouping, and not for a photo, a file, text
alone or two links. The extension now takes the one `http` or `https` link:
a new EarshotCore type, `ShareLinkChoice`, says which attachments may be
loaded as a URL (web links only, never an image or a file) and picks the one
`http`/`https` text from what was loaded. A shared case table drives both
the choice tests (Linux and macOS) and tests that evaluate the committed rule
with `NSPredicate` on macOS (EarshotCore under `check-apple.sh`) and on the
iPhone simulator (the embedded rule). Everything else of step 24v is
unchanged. `DESIGN.md` 4.18 (already edited) and `LIVE-CHECKLIST.md` are
updated.

## 2. Findings

1. **The rule's two forms** (Apple's archived Information Property List Key
   Reference, "App Extension Keys", fetched 2026-12-09 from
   developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/AppExtensionKeys.html).
   Quoted:
   - `NSExtensionActivationDictionaryVersion`: "Activation dictionary
     version 1 Only when the app extension handles all of the asset types
     being offered by a host app item provider"; "Activation dictionary
     version 2 When the app extension handles at least one of the asset
     types being offered by a host app item provider". Its example: "say an
     item provider in a host app is offering an image asset and a text
     asset, and a Share extension is capable of handling only text assets.
     If the app extension's Info.plist file does not have this key, or has
     this key and its value is set to 1, the extension will not appear".
   - `NSExtensionActivationSupportsWebURLWithMaxCount`: "Include this key to
     indicate to the system and to other apps that your app supports web
     URLs." Nothing on the page says whether the max count still caps the
     number of links under version 2, or how counts add up across several
     extension items.
   - "If these predefined keys cannot express the activation rule you need,
     you can provide an entry to the NSExtensionActivationRule dictionary
     that is a string representing a predicate. The system evaluates the
     predicate against dictionary representations of NSItemProvider
     objects." (This page says "an entry to the dictionary"; the guide in 2
     says the bare string is the key's value. The plan follows the guide,
     which is the more specific text and gives the example.)
2. **The predicate syntax** (Apple's App Extension Programming Guide,
   "App Extension Programming Guide: Common Types of App Extensions",
   section "Declaring Supported Data Types for a Share or Action
   Extension", fetched 2026-12-09 from
   developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html).
   Quoted:
   - "If you need to do more complex or more specific filtering, such as
     distinguishing between public.url and public.image, you can create a
     predicate statement. Then, use the bare string that represents the
     predicate as the value of the NSExtensionActivationRule key. (At
     runtime, the system compiles this string into an NSPredicate object.)"
   - The dictionary shape: "an app extension item's attachments property
     can specify a PDF file like this:
     `{extensionItems = ({ attachments = ({ registeredTypeIdentifiers = ( "com.adobe.pdf", "public.file-url" ); }); })}`".
     So a file shared from Files registers `public.file-url`.
   - The example rule:
     ```
     SUBQUERY (
         extensionItems,
         $extensionItem,
         SUBQUERY (
             $extensionItem.attachments,
             $attachment,
             ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "com.adobe.pdf"
         ).@count == $extensionItem.attachments.@count
     ).@count == 1
     ```
   - "During development only, you can use the TRUEPREDICATE constant ...
     If any app extensions in your containing app include the string
     TRUEPREDICATE, the app will be rejected."
3. **`UTI-CONFORMS-TO` is ordinary predicate grammar, not a share-sheet
   special** (Apple's Predicate Programming Guide, "Predicate Format String
   Syntax", fetched from
   developer.apple.com/library/archive/documentation/Cocoa/Conceptual/Predicates/Articles/pSyntax.html):
   "The clause A UTI-CONFORMS-TO B provides the same result as employing the
   UTTypeConformsTo method", and `UTI-CONFORMS-TO` and `UTI-EQUALS` are in
   its list of reserved words. The public `NSComparisonPredicate.Operator`
   enum (documentation JSON, fetched) has no case for it, so it is parsed
   into an operator the SDK does not name. **Not checkable here:** that
   `NSPredicate(format:)` in a plain macOS or iOS-simulator test process
   parses and evaluates it. The guide documents it as general grammar, so
   the plan expects it to work, and the tests are built so that a failure is
   loud, never silent (5.6).
   With these constructs every brief case is expressible: "web link" is
   `(ANY tids UTI-CONFORMS-TO "public.url") AND NOT (ANY tids UTI-CONFORMS-TO "public.file-url")`;
   "exactly one across items" is two `SUBQUERY` counts (5.1). The scheme
   (`http` against `mailto`) is not visible to the rule: the dictionary
   holds type identifiers only.
4. **Choice of form: the predicate string.** Reasons, from the sources above:
   - Version 1 (today) is what fails: an image plus a link is "all of the
     asset types" only if the extension also handles images, and adding an
     image key would offer it for photos.
   - Version 2 would offer it when "at least one" type is handled, but the
     reference does not say whether `WebURLWithMaxCount = 1` still refuses
     two links, nor how it counts across extension items, and no API off a
     device evaluates the dictionary form. Two of the brief's cases would
     rest on undocumented behaviour that no test could check.
   - The predicate's meaning is the documented `NSPredicate` grammar, and
     `NSPredicate` evaluates it in a test (5.6), so each case is checked by
     a test rather than by reading.
5. **Linux cannot evaluate a predicate string.** Probe compiled in this
   sandbox with Swift 6.0.3: `NSPredicate(format:)` is unavailable:
   "'init(format:_:)' has been renamed to 'init(block:)': Predicate strings
   and key-value coding are not supported in swift-corelibs-foundation."
   So the evaluating tests live under `#if canImport(Darwin)`, and run in
   CI's macOS job, where `check-apple.sh` runs `swift test` on EarshotCore
   with Xcode's toolchain (lines 34 to 54). On Linux, `apple_config.py`'s
   exact pin and the choice tests run.
6. **Testing type conformance off a device.** EarshotCore is Foundation
   only and Linux has no type database, so the app layer computes per
   attachment two booleans with `NSItemProvider.hasItemConformingToTypeIdentifier(_:)`
   (documentation JSON fetched: "Returns a Boolean value indicating whether
   an item provider contains a data representation conforming to a
   specified universal type identifier file options parameter with a value
   of zero"; `hasRepresentationConforming(toTypeIdentifier:fileOptions:)`
   adds "To check all registered UTIs for type conformance, pass the value 0
   in the fileOptions parameter"). That is the same conformance over the
   same `registeredTypeIdentifiers` (documented: "the array of type
   identifiers for the item provider, in the same order they were
   registered") that the rule tests, without importing
   UniformTypeIdentifiers in the extension. The test table carries a small
   hand-written conformance map for the identifiers it uses; on macOS a test
   checks that map against `UTType` (5.6).
7. **The code as it is.**
   - `apps/iOS/Share/ShareExtensionModel.swift:55-66` takes the first
     attachment for which `canLoadObject(ofClass: URL.self)` is true. An
     image or a file backed by a file URL may satisfy that, and the result
     depends on order. It is replaced (5.3).
   - `ShareSender.share(nil, ...)` logs `share without a web link` and
     returns `.noLink` (`ShareText.noLink`, "\(appName) takes a web link
     only."). A non-`http` text returns `.notALink(.notHTTP)`. After this
     step, a non-web URL never reaches the sender: the choice returns nil.
   - The rule is asserted today as a dictionary in
     `EarshotCoreTests/ShareExtensionConfigTests.activationRuleIsOneWebURL`
     and `apps/iOS/Tests/ShareExtensionBundleTests.embeddedExtensionHasTheRule`.
     `apple_config.py` and `check-apple.sh` do not pin it at all; the
     fixture in `test_apple_config.make_tree` writes the share Info.plist
     with only `EarshotAppGroup`.
   - The Info.plist is processed by Xcode, which expands `$(NAME)` and
     `${NAME}`. The rule's `$extensionItem` and `$attachment` have no
     parentheses or braces; the plan expects them to pass unchanged (Apple's
     own example uses them), and `check-apple.sh` pins the built value, so
     any expansion fails CI (Not checkable here).
8. **Dead ends to avoid.**
   - Do not add `NSExtensionActivationSupportsImageWithMaxCount` or `Text`:
     either offers SoundMargin for photos or text alone.
   - Do not use `TRUEPREDICATE`, not even in a comment in the plist.
   - Do not use KVC collection operators such as `@unionOfArrays` to flatten
     items: they are not in Apple's examples and the share sheet's evaluator
     is not documented to accept them. Two `SUBQUERY` clauses do the job.
   - Do not decide "web link" in the extension with `canLoadObject(ofClass: URL.self)`:
     file-backed images and files can answer true.
   - Do not import UniformTypeIdentifiers in EarshotCore's sources (Linux).
     Test files may, under `#if canImport(UniformTypeIdentifiers)`.
   - Do not build a predicate test with an extension item that lacks the
     `attachments` key: a `SUBQUERY` over nil may raise an Objective-C
     exception, which Swift cannot catch and which kills the test process.
     Use `attachments: []`.
   - Do not log the link, its host, the type identifiers or the number of
     attachments.

Not checkable from this sandbox, planned from the documentation above:
what Safari, YouTube, Podcasts or any app hands over today; whether the
share sheet builds the dictionary exactly as the guide shows (the rule reads
only `extensionItems`, `attachments` and `registeredTypeIdentifiers`, the
three keys the guide shows); that `NSPredicate(format:)` evaluates
`UTI-CONFORMS-TO` in a test process (CI shows it); Xcode's Info.plist
processing of `$attachment` (CI's built pin shows it); the share sheet
itself.

## 3. Files

Implementation order: 1 and 2 (EarshotCore with tests; `swift test` green
on Linux), then 3 (plist and CI scripts; `make lint` green), then 4 (app
layer, which CI compiles), then 5 (docs).

**1. EarshotCore, new source**

- `Sources/EarshotCore/ShareLinkChoice.swift`: `ShareAttachment` and
  `ShareLinkChoice` (4.1).

**2. EarshotCore tests**

- New `Tests/EarshotCoreTests/Support/ShareItemCases.swift`: the case
  table and the conformance map (4.3). Plain data; compiles on Linux.
- New `Tests/EarshotCoreTests/ShareLinkChoiceTests.swift`: the choice,
  every case and every order (6.1).
- New `Tests/EarshotCoreTests/ShareActivationRuleTests.swift`: reads the
  rule from the plist; on Darwin evaluates it with `NSPredicate` against
  every case; checks the conformance map against `UTType` (6.1).
- Changed `Tests/EarshotCoreTests/ShareExtensionConfigTests.swift`:
  `activationRuleIsOneWebURL` becomes `activationRuleIsAWebLinkPredicate`
  (4.4). The rest of the file is unchanged.

**3. Plist and CI scripts** (`apps/ci`, no workflow change)

- `apps/iOS/Support/EarshotShare-Info.plist`: the rule becomes the string
  of 4.2. Nothing else in the file changes.
- `apps/ci/apple_config.py`: `SHARE_INFO_PLIST`, `SHARE_ACTIVATION_RULE`,
  `activation_rule_problems`, a section in `check_tree`, the mode
  `--check-activation-rule FILE`, the docstring (4.5).
- `apps/ci/test_apple_config.py`: the fixture writes the rule; new tests
  (6.2).
- `apps/ci/check-apple.sh`: one call on the built extension's Info.plist,
  after the Release device build (4.6).
- `apps/ci/test_check_apple.py`: one test for that line (6.2).

**4. iPhone extension and app tests (CI)**

- `apps/iOS/Share/ShareExtensionModel.swift`: `firstURLText()` becomes
  `webLinkText()` (4.7). Nothing else in the file changes.
- `apps/iOS/Tests/ShareExtensionBundleTests.swift`: `embeddedExtensionHasTheRule`
  reads the rule as a string (4.8).
- New `apps/iOS/Tests/ShareActivationRuleTests.swift`: evaluates the
  embedded rule on the simulator against a short table (4.8).

**5. Docs**

- `apps/DESIGN.md` 4.18: already edited by this plan ("When it is
  offered", "What it does", `ShareLinkChoice` in the list of deciders).
- `apps/LIVE-CHECKLIST.md`: a new section "Step 24y" at the end (7.3).

Not touched: `ShareSender`, `ShareText`, `ShareImport` and every other 24v
source; `apps/iOS/Share/ShareView.swift`, `ShareViewController.swift`;
`apps/iOS/Common`; `project.yml`; entitlements; privacy manifests;
`apps/macOS`, `apps/Shared`; `apps/ci/ci.yml`, `.github/`; `bin/`,
`python/`, `tests/`, `etc/`, `install.sh`; DESIGN section 2;
`apps/PLAN.md`.

## 4. Interfaces

### 4.1 `ShareLinkChoice.swift` (EarshotCore)

```swift
/// What the extension knows about one attachment before loading anything: whether it
/// registers a type conforming to public.url, and whether it registers one conforming to
/// public.file-url. The app layer fills it with NSItemProvider.hasItemConformingToTypeIdentifier.
public struct ShareAttachment: Sendable, Equatable {
    public var offersURL: Bool
    public var offersFileURL: Bool
    public init(offersURL: Bool, offersFileURL: Bool)
}

/// Which shared item the extension takes (DESIGN 4.18). The same definition of "web link"
/// as the activation rule in EarshotShare-Info.plist.
public enum ShareLinkChoice {
    public static let urlType = "public.url"
    public static let fileURLType = "public.file-url"

    /// A web link by the rule: offers a URL and no file URL.
    public static func isWebLink(_ attachment: ShareAttachment) -> Bool

    /// Positions, in the flattened attachment list, of the attachments that may be loaded
    /// as a URL. Ascending. Never an image, text or file.
    public static func candidates(_ attachments: [ShareAttachment]) -> [Int]

    /// True when the text starts with "http://" or "https://", ASCII case-insensitive.
    /// Nothing else is checked here; ShareSender applies 4.17's rule.
    public static func isHTTP(_ text: String) -> Bool

    /// The one http or https text among the loaded candidates (nil entries are loads that
    /// gave nothing). Nil when there is none or more than one. Order does not matter.
    public static func choose(_ loaded: [String?]) -> String?
}
```

`isHTTP` uses the same ASCII-lowercasing prefix test as
`LinkAddress.check`, without trimming (a loaded URL's `absoluteString` has
no surrounding whitespace). Do not use `URL(string:)` or `URLComponents`.

### 4.2 The rule (EarshotShare-Info.plist)

The value of `NSExtension` > `NSExtensionAttributes` > `NSExtensionActivationRule`
becomes a `<string>` holding exactly this one line (no line breaks, single
spaces, straight double quotes):

```
SUBQUERY(extensionItems, $extensionItem, SUBQUERY($extensionItem.attachments, $attachment, (ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.url") AND NOT (ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.file-url")).@count == 1).@count == 1 AND SUBQUERY(extensionItems, $extensionItem, SUBQUERY($extensionItem.attachments, $attachment, (ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.url") AND NOT (ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.file-url")).@count != 0).@count == 1
```

Read as: (exactly one extension item holds exactly one web link) AND
(exactly one extension item holds any web link). Together: one item holds
web links, and it holds exactly one, so the total is one. It holds no `<`,
`>` or `&`, so the XML text is the string itself. `NSExtensionAttributes`
keeps only this key (no `NSExtensionActivationDictionaryVersion`, no
`NSExtensionActivationUsesStrictMatching`).

### 4.3 The case table (`Support/ShareItemCases.swift`, tests only)

```swift
/// One attachment as a host hands it: its registered type identifiers, and what a URL load
/// would give (nil when it has no URL representation).
struct CaseAttachment: Sendable { let types: [String]; let url: String? }

struct ShareItemCase: Sendable {
    let name: String
    let items: [[CaseAttachment]]      // extension items, each a list of attachments
    let offered: Bool                  // what the rule must answer
    let link: String?                  // what ShareLinkChoice must take
}

enum ShareItemCases {
    static let all: [ShareItemCase]                  // 4.3 table, expanded (below)
    /// Hand-written conformance for every identifier the table uses.
    static let conformsToURL: [String: Bool]
    static let conformsToFileURL: [String: Bool]
    static func attachment(_ a: CaseAttachment) -> ShareAttachment?  // from the two maps
    static func dictionary(_ c: ShareItemCase) -> [String: Any]      // the guide's shape
}
```

Declare these at file scope, not nested in a suite (a type nested in an
isolated suite does not inherit its isolation, and these must be usable
from any test). `dictionary` returns
`["extensionItems": items.map { ["attachments": $0.map { ["registeredTypeIdentifiers": $0.types] }] }]`.
`attachment` returns nil for an identifier missing from either map
(signature `-> ShareAttachment?`), and every test unwraps it with
`try #require`, so a new case cannot silently use an unmapped type and no
helper traps.

Identifiers and the conformance map (true for URL / true for file URL):
`public.url` (yes / no), `public.file-url` (yes / yes), `public.jpeg`,
`public.png`, `public.heic`, `public.plain-text`,
`public.utf8-plain-text`, `com.adobe.pdf` (no / no for each).

Links: `L1 = "https://podcasts.example/episode/1"`,
`L2 = "https://video.example/watch/2"`, `F = "file:///private/var/mobile/a.pdf"`,
`M = "mailto:someone@example.com"`. Placeholders only; no real host.

Base attachments: `link = (["public.url"], L1)`,
`link2 = (["public.url"], L2)`, `image = (["public.png"], nil)`,
`photo = (["public.jpeg"], nil)`, `text = (["public.plain-text"], nil)`,
`file = (["com.adobe.pdf", "public.file-url"], F)`,
`fileOnly = (["public.file-url"], F)`,
`fileImage = (["public.jpeg", "public.file-url"], F)` (an image backed by a
file), `linkAndText = (["public.url", "public.plain-text"], L1)` (one
provider with two representations), `imageAndLink = (["public.png", "public.url"], L1)`,
`mail = (["public.url"], M)`, `fileAsURL = (["public.url"], F)` (a provider
that registers a file URL only as `public.url`).

Offered, link L1. Each set below is expanded by `all` into every order of
its attachments, and for each order two groupings: all in one extension
item, and one attachment per extension item:
1. `[link]`
2. `[link, image]`
3. `[link, text]`
4. `[link, image, text]`
5. `[link, fileImage, text]` (a file-backed image with the link)
6. `[linkAndText]`, `[imageAndLink]`
7. `[link, file]` (a link with a file: offered, the link is taken)

Not offered, link nil (expanded the same way):
8. `[]` as no extension items at all, and as one item with `attachments: []`
9. `[photo]`, `[photo, text]` (a photo with a caption)
10. `[file]`, `[fileOnly]`, `[fileImage]`
11. `[text]`
12. `[link, link2]`, `[link, link2, image]`
13. `[link, link2, link]` in the grouping item A = `[link]`,
    item B = `[link2, link]` (the case a single nested count gets wrong; fixed
    grouping, every order within each item)

Documented limits (offered by the rule, nil from the choice; the test names
say so):
14. `[mail]`, `[mail, image]`: the rule cannot see the scheme.
15. `[fileAsURL]`: the rule cannot see the scheme; the choice refuses the
    `file:` text.

### 4.4 `ShareExtensionConfigTests.activationRuleIsAWebLinkPredicate`

Keeps every assertion of `activationRuleIsOneWebURL` above the rule, then:
the rule is a `String`; it does not contain `TRUEPREDICATE`; it contains
`"\"" + ShareLinkChoice.urlType + "\""` and
`"\"" + ShareLinkChoice.fileURLType + "\""`; it contains no newline. It does
not repeat the exact string (the exact pin is `apple_config.py`'s).

### 4.5 `apple_config.py`

```python
SHARE_INFO_PLIST = "iOS/Support/EarshotShare-Info.plist"        # relative to apps/
SHARE_ACTIVATION_RULE = ('SUBQUERY(extensionItems, ...')         # the 4.2 line, exactly

def activation_rule_problems(info: dict) -> list[str]:
    """Problems with a share extension Info.plist's activation rule (step 24y)."""
```

`activation_rule_problems` returns one line each for: no `NSExtension`
dict; no `NSExtensionAttributes` dict; attribute keys other than
exactly `{"NSExtensionActivationRule"}`; a rule that is not a `str`; a rule
containing `TRUEPREDICATE`; a rule not equal to `SHARE_ACTIVATION_RULE`
("NSExtensionActivationRule is not the committed rule (see
apple_config.SHARE_ACTIVATION_RULE)"). It never prints the rule.

- `check_tree` gains a section after the privacy manifests: load
  `apps/SHARE_INFO_PLIST` with `_load_plist` ("missing" if absent) and add
  `f"apps/{SHARE_INFO_PLIST}: {m}"` for each problem.
- New mode `--check-activation-rule FILE`: load FILE with `plistlib`
  (binary or XML), report `f"{FILE}: {m}"`. It joins the `modes` list so
  exactly one mode is allowed. Exit codes as the other modes.
- The module docstring gains one paragraph saying `--check` and
  `--check-activation-rule` pin the share extension's rule exactly
  (step 24y), and the usage line for the new mode.

Write `SHARE_ACTIVATION_RULE` as a single Python string literal in single
quotes (it holds double quotes), split over lines only by implicit
concatenation of adjacent literals, and check with a test that it equals
the plist's value byte for byte.

### 4.6 `check-apple.sh`

After the bundled privacy manifest checks (the block after
`echo "check-apple: checking the bundled privacy manifests"`), add:

```bash
echo "check-apple: checking the built share extension's activation rule"
python3 -I "${APPS}/ci/apple_config.py" \
  --check-activation-rule "${DERIVED}/Build/Products/Release-iphoneos/EarshotiOS.app/PlugIns/EarshotShare.appex/Info.plist"
```

(The `--check-activation-rule` flag and the path on the second line, as the
manifest calls are written, so the 6.2 test can find one line holding both.)

### 4.7 `ShareExtensionModel.webLinkText()`

Shape (the implementer writes it; behaviour is exact):

```swift
private func webLinkText() async -> String? {
    let providers = items.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
    let attachments = providers.map {
        ShareAttachment(offersURL: $0.hasItemConformingToTypeIdentifier(ShareLinkChoice.urlType),
                        offersFileURL: $0.hasItemConformingToTypeIdentifier(ShareLinkChoice.fileURLType))
    }
    var loaded: [String?] = []
    for index in ShareLinkChoice.candidates(attachments) {
        let provider = providers[index]
        guard provider.canLoadObject(ofClass: URL.self) else { loaded.append(nil); continue }
        let text = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in
                continuation.resume(returning: url?.absoluteString)
            }
        }
        loaded.append(text)
    }
    return ShareLinkChoice.choose(loaded)
}
```

`run()` calls `webLinkText()` where it called `firstURLText()`. The doc
comment says: only web-link attachments are loaded, as URLs; the handler is
`@Sendable` because the system may call it on any queue, and it touches
only the continuation. Keep the `@Sendable`: a closure formed in this
`@MainActor` class without it is inferred main-actor isolated and traps
when called off the main queue.

### 4.8 iPhone app tests

- `ShareExtensionBundleTests.embeddedExtensionHasTheRule`: the rule is a
  `String`, contains no `TRUEPREDICATE`, contains `"public.url"` and
  `"public.file-url"`, and contains no `$(` (Xcode did not expand
  anything that looks like a build setting). Other assertions unchanged.
- `ShareActivationRuleTests` (new, `struct`, no `@MainActor`, helpers at
  file scope): reads the rule from the embedded appex (the same
  `Bundle.main.builtInPlugInsURL` lookup as `ShareExtensionBundleTests`,
  copied, not shared) and evaluates it with `NSPredicate(format:)` against
  a short literal table in the guide's dictionary shape: one link (true),
  link plus image in one item (true), link plus image in two items, image
  first (true), link plus text (true), photo (false), file `["com.adobe.pdf", "public.file-url"]`
  (false), text (false), two links in one item (false), two links in two
  items (false). It does not import EarshotCore (24v's rule for app
  tests), so the table is written out in the file.

## 5. Behaviour and edge cases

1. **Exactly one across items.** A naive nested count ("exactly one item
   has exactly one link") offers item A = one link plus item B = two links.
   The second clause (exactly one item has any link) closes that. Case 13
   pins it.
2. **File URL against web link.** The rule and the choice both treat an
   attachment registering any type conforming to `public.file-url` as not
   a link, even if it also registers `public.url` (file-backed images,
   files from Files). The choice also refuses any loaded text that is not
   `http`/`https`, so a file URL is never taken even from a provider that
   registered it only as `public.url` (case 15).
3. **Two web links.** Not offered. If a host still runs the extension with
   two (a rule the system did not apply), `choose` returns nil and the
   sheet shows `ShareText.noLink`. No request is sent.
4. **Order and grouping.** `candidates` is positional over the flattened
   list; `choose` depends only on the multiset of loaded texts. Every
   permutation in the table gives the same answer.
5. **What is loaded.** Only candidates, and only as `URL`. An image, a
   file or text is never loaded, whatever its position. The model asks
   each provider two `hasItemConformingToTypeIdentifier` questions, which
   read registrations and load nothing.
6. **What the evaluating tests prove, and what they cannot.**
   They prove: the committed string parses; under Foundation's
   `NSPredicate` on macOS (and on the simulator for the embedded copy) it
   answers each case as the table says; the hand conformance map matches
   the system's type database. Because the table has both offered and
   not-offered cases, a rule that always answers true or always false
   fails; a `UTI-CONFORMS-TO` that never matches fails every offered case.
   They cannot prove: what any host app hands over (the dictionaries are
   ours); that the share sheet builds the dictionary exactly in the guide's
   shape; that the share sheet's evaluator behaves as `NSPredicate` does in
   a test process; that Podcasts is not on a fixed list of targets (forum
   thread 762784's report about Apple Books).
   If `NSPredicate(format:)` raises on `UTI-CONFORMS-TO` in a test process
   (the test process dies; CI is red, not silently green): move the
   evaluation to the simulator test alone if that one passes, and say so in
   the step's notes; if neither evaluates it, delete the evaluating tests,
   keep the exact pin and the 6.1 choice tests, add the hand-evaluated
   table of 4.3 (case, expected answer, reason) to this plan's Findings,
   and report it. Do not replace `UTI-CONFORMS-TO` with `IN` or `==` on
   literal identifiers to make a test pass: that changes the rule the share
   sheet sees.
7. **Unchanged.** One `POST /v1/links`, the handoff file, the 10-second
   limit, every `ShareText` string, every log line (`share without a web
   link` still covers no link), the app's import rules.
8. **App Store.** The plist holds no `TRUEPREDICATE` (Findings 2), asserted
   by three checks.

## 6. Tests

### 6.1 EarshotCore (sandbox: `swift test`)

| Acceptance | Tests |
|---|---|
| Rule's form chosen and pinned exactly | `apple_config` tests (6.2); `ShareExtensionConfigTests.activationRuleIsAWebLinkPredicate` |
| Offered for one link alone, with image, with text, with both, any order, one or several items | `ShareActivationRuleTests.offeredCasesAreOffered` (Darwin), over `ShareItemCases.all` where `offered` |
| Not offered for photo, file, text, two or more links | `ShareActivationRuleTests.otherCasesAreNotOffered` (Darwin) |
| Rule not `TRUEPREDICATE` | `activationRuleIsAWebLinkPredicate`; `apple_config` test; bundle test |
| Test reads the committed rule from the plist | `ShareActivationRuleTests` loads `iOS/Support/EarshotShare-Info.plist` through `RepoFiles.packageRoot`, as `ShareExtensionConfigTests` does |
| Conformance map is the system's | `ShareActivationRuleTests.conformanceMapMatchesTheTypeDatabase` (`#if canImport(UniformTypeIdentifiers)`): for each identifier, `UTType(id)!.conforms(to: .url)` and `.conforms(to: .fileURL)` equal the map |
| `UTI-CONFORMS-TO` works in this process | `ShareActivationRuleTests.utiConformsToEvaluates` (Darwin): `"public.file-url"` conforms to `"public.url"`, `"public.jpeg"` does not, through `NSPredicate(format: "SELF UTI-CONFORMS-TO %@", "public.url")` |
| Extension takes the one http/https link, never a file URL, order-free | `ShareLinkChoiceTests.everyCaseTakesItsLink`: for each case, `choose(candidates(flat).map { flat[$0].url })` equals `link` |
| Never loads image or other data | `ShareLinkChoiceTests.candidatesAreOnlyWebLinks`: for each case, every candidate index's types include `public.url` and no file URL; no image, text or file attachment is a candidate |
| Order-independence | `ShareLinkChoiceTests.orderDoesNotMatter`: for each base set, all permutations give the same result (covered by the expansion; assert explicitly over the permutations of `[link, image, text]`) |
| No web link shows "no link" | `ShareLinkChoiceTests.noWebLinkGivesNil`; existing `ShareSenderTests` already pin nil to `.noLink` and `ShareText.noLink` (unchanged) |
| Added: two links give nil | `ShareLinkChoiceTests.twoWebLinksGiveNil` (`choose([L1, L2])`, `choose([L1, nil, L2])`) |
| Added: a duplicated identical link is still two links | `ShareLinkChoiceTests.sameLinkTwiceGivesNil` (`choose([L1, L1])` is nil, matching the rule's count of attachments) |
| Added: `isHTTP` | `ShareLinkChoiceTests.httpPrefixIsCaseInsensitive` (`HTTPS://`, `Http://` true; `mailto:`, `file:///`, `ftp://`, `https:/x`, `" https://x"` false) |
| Added: the documented limits | `ShareActivationRuleTests.otherSchemesAreOfferedByDesign` (cases 14 and 15 offered) and `ShareLinkChoiceTests.otherSchemesGiveNil` |
| Added: the table covers its claims | `ShareLinkChoiceTests.tableHasEveryBriefCase` asserts the table holds at least one case named for each brief case (names in 4.3) and both groupings for each expandable set |

Write the Darwin-only tests inside `#if canImport(Darwin)` blocks in
`ShareActivationRuleTests.swift`; the plist-reading helper and a test that
the rule is a non-empty `String` stay outside, so the file has a test on
Linux too. Each `#expect` carries the case name as its comment. No sockets,
no sleeps, no clocks; no fakes beyond the table.

### 6.2 CI scripts (sandbox: `make lint`)

`test_apple_config.py`:
- `make_tree` writes `EarshotShare-Info.plist` as
  `{"EarshotAppGroup": IOS_APP_GROUP, "NSExtension": {"NSExtensionAttributes": {"NSExtensionActivationRule": ac.SHARE_ACTIVATION_RULE}}}`,
  so the clean tree passes.
- `test_committed_rule_matches_the_pin`: loads the real
  `apps/iOS/Support/EarshotShare-Info.plist` from `ac.ROOT` and asserts its
  rule equals `ac.SHARE_ACTIVATION_RULE`, and that it has no
  `TRUEPREDICATE`.
- `test_share_rule_changed_fails` (one character changed),
  `test_share_rule_dictionary_fails` (the 24v dictionary),
  `test_share_rule_truepredicate_fails`, `test_share_rule_missing_fails`,
  `test_share_rule_extra_attribute_fails` (adds
  `NSExtensionActivationDictionaryVersion: 2`): each asserts the problem
  names `iOS/Support/EarshotShare-Info.plist`.
- `test_check_activation_rule_mode`: a temporary binary plist with the
  rule passes (exit 0); one with the 24v dictionary fails (exit 1); two
  modes at once exit 2.

`test_check_apple.py`:
- `test_share_rule_is_checked_in_the_build`: a line holds
  `--check-activation-rule` and
  `Release-iphoneos/EarshotiOS.app/PlugIns/EarshotShare.appex/Info.plist`,
  after the `xcodebuild build -scheme EarshotiOS -configuration Release`
  line (as `test_share_manifest_is_checked_in_the_build`).

### 6.3 iPhone app (CI only)

- `ShareExtensionBundleTests.embeddedExtensionHasTheRule` (4.8).
- `ShareActivationRuleTests.embeddedRuleAnswersTheTable` (4.8), one
  `#expect` per row with the row's name.

## 7. Verification

### 7.1 Sandbox

```
cd /home/sandy/dev/earshot
swift test --package-path apps/EarshotCore --filter 'ShareLinkChoiceTests|ShareActivationRuleTests|ShareExtensionConfigTests'
swift test --package-path apps/EarshotCore
make lint
make check
python3 -I apps/ci/apple_config.py --check
plutil -lint apps/iOS/Support/EarshotShare-Info.plist 2>/dev/null || python3 -I -c "import plistlib;print(plistlib.load(open('apps/iOS/Support/EarshotShare-Info.plist','rb'))['NSExtension']['NSExtensionAttributes'])"
grep -rn TRUEPREDICATE apps/iOS apps/ci/apple_config.py   # only the checks' own strings in apple_config.py
git diff --stat -- bin python tests etc install.sh .github apps/macOS apps/Shared   # empty
```

The verifier also reads `ShareExtensionModel.swift` against 4.7 (the
handler is `@Sendable`; no `canLoadObject` outside the candidate loop; no
new log line) and checks that the Darwin-only tests are inside
`#if canImport(Darwin)`.

### 7.2 What CI's macOS job proves

`check-apple.sh` on macOS: the EarshotCore suite including the Darwin
evaluation of the committed rule against every case and the conformance
map against `UTType`; the app and extension compile (the `@Sendable`
handler, `hasItemConformingToTypeIdentifier`); the simulator run of
`ShareExtensionBundleTests` and `ShareActivationRuleTests` on the embedded
plist; the built Release extension's rule equals the pin (Xcode did not
change `$extensionItem` or `$attachment`). It does not prove what any host
app hands over.

### 7.3 Device: `LIVE-CHECKLIST.md`, new section "Step 24y"

Header text: "Run with a TestFlight iPhone build from the step 24y commit,
installed over 0.1.0 (7), against the Spark, Console filtered on subsystem
`earshot`. Report for each check whether SoundMargin was offered, and
nothing more: the link is never written down or logged."

- **P0. Recorded result (2026-12-09, build 0.1.0 (7)).** V4 of step 24v
  failed: SoundMargin was offered in Safari and the YouTube app, and not in
  Apple Podcasts, not even under More. Step 24y changes the activation rule
  for this.
- **P1. Apple Podcasts (V4 restated).** In Podcasts open an episode > Share
  (also try More). → SoundMargin is offered. Send it. → "Sent to earmark.
  Open SoundMargin to see the transcript when it is ready.", and the
  episode becomes a meeting as in 24v's V2. If SoundMargin is still not
  offered, report "Podcasts: not offered" and nothing else; change nothing
  and do not try other settings. That goes to the operator as its own
  question (a way to record what Podcasts hands over is not in this step).
- **P2. Still offered where it was.** Safari, a YouTube video page > Share;
  the YouTube app, a video > Share. → SoundMargin offered in both; sending
  gives "Sent to earmark…".
- **P3. A link with an image from another app.** In the App Store app, an
  app's page > Share, and in Apple Music, a song > Share. → Report for each
  whether SoundMargin was offered. Neither result fails the step: what
  these apps hand over is not known. If offered and sent, earmark's answer
  is shown verbatim (it may refuse a link it does not handle; open
  SoundMargin → no row for a refused link).
- **P4. Not offered elsewhere (V5 extended).** Share each of: a photo from
  Photos; a photo with a caption (Photos > a photo > swipe up > Add a
  Caption, then Share); a PDF from Files; another file from Files (a
  `.txt` or an image file); selected text from Notes. → SoundMargin is in
  none of the five share sheets (check More too).
- **P5. Logs.** Over P1 to P4 in Console. → Share lines only as in 24v's
  V11; no link, host, title or earmark address.

Two web links in one share cannot be produced on demand on a phone; that
case is covered by the tests only.

## 8. Deviations

1. **The pin lives in `apple_config.py` and `check-apple.sh`, the
   evaluation in EarshotCore and the app tests.** The brief names
   `apple_config.py` and `check-apple.sh` "where they pin the rule"; today
   neither pins it, so both gain the pin (source and built).
2. **The rule offers a link that comes with a file.** "One web link,
   whatever other items come with it" includes a file; the brief's lists
   do not name this case. The rule offers it and the extension takes the
   link (case 7).
3. **A single URL of a non-`http` scheme is offered** (Findings 3, 5.6):
   the predicate cannot see schemes. The extension shows `ShareText.noLink`
   and sends nothing. Previously such a share (where the old rule offered
   it) showed `notALink(.notHTTP)`; now it shows `noLink`, which is the
   brief's "no web link" text.
4. **`DESIGN.md` 4.18** was edited by this plan: "When it is offered" and
   "What it does" are rewritten, and `ShareLinkChoice` joins the list of
   EarshotCore deciders. Section 2 is untouched.
5. **A short duplicated table in the iPhone app test** (4.8), because app
   tests do not import EarshotCore (24v).

## 9. Out of scope

- Recording on a device what a host app hands over (the brief's "not in
  this step"); a Podcasts failure after P1 goes to the operator.
- Any change to what the extension sends, saves or shows beyond the choice
  of link; the Mac (no share extension).
- Text shares that contain a link (would break "not offered for text
  alone").

## Implementer notes

No departures from the plan. Files nothing here compiled (no Apple SDK):
`apps/iOS/Share/ShareExtensionModel.swift`, `apps/iOS/Tests/ShareActivationRuleTests.swift`,
`apps/iOS/Tests/ShareExtensionBundleTests.swift`, and the `#if canImport(Darwin)` and
`#if canImport(UniformTypeIdentifiers)` blocks of
`apps/EarshotCore/Tests/EarshotCoreTests/ShareActivationRuleTests.swift`. Small additions:
`ShareActivationRuleTests.ruleIsANonEmptyString` (Linux test in that file),
`test_share_info_missing_fails`, and `ShareLinkChoiceTests` also covers an unmapped-type guard.
