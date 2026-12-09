# Step 24u: Links: earmark client and iPhone library item

**For the operator: nothing blocks the step, no decision in section 2 of the
design changes, and no answer is needed.** The brief left these choices to
the planner. Each is made below, recorded in `apps/DESIGN.md` (4.1, 4.2,
4.6, 4.9, 4.10, 4.12, 4.14, the new 4.17, section 8), and is easy to reverse:

- **Where a link job lives: in a ledger file, beside the upload machinery,
  not in it.** A link that is not yet a meeting is one entry of
  `Meetings/.earshot-links.json`. The meeting folder is made only when the
  transcript is ready, because the folder is named from earmark's title,
  which earmark knows only after it has read the link, and folder names
  never change once made. A new actor, `LinkTranscriber`, follows the
  entries with the existing `JobRunner` (the entry is its state store), in
  the foreground, through `TokenRejectionWatch`. `PhoneTranscriber`, the
  background session, `JobRunner`, `UploadJob` and `TranscriptionModel`
  are not touched: the background session exists for large bodies that must
  outlive the app, a link submit is a few hundred bytes of JSON, and an
  upload's job is also followed by foreground polling once it is answered.
- **For step 24v.** "A link waiting to be sent" is an entry whose job state
  is `submitting` with no job id; "a link job the app did not start itself"
  is an entry with a job id. A pass follows both whoever wrote them, and
  the tests write such entries by hand to prove it. The submit
  (`EarmarkClient.submitLink`) needs only a client: no app, no UI, no actor.
  24v adds the App Group copy and the import into this ledger; nothing for
  24v is built here.
- **The new mode is `link`.** `meeting.json` keeps every CLI field (those
  that do not apply are `null`, `files` holds three `null`s) and adds
  `source_url` and `source` after `context`. `started_at` is the time the
  link was added, `ended_at` the time the meeting was made, `duration_sec`
  earmark's `duration_s` in whole seconds. The transcript's speaker is
  `SPEAKER`, the CLI's label for a file that is not a recording.
- **"Add Link…" is a text button in the list's top bar** (leading side; the
  Settings gear stays on the trailing side). It opens a sheet with a URL
  text field and the system's Paste button. Links in progress are rows of
  their own above the meetings; a done link is an ordinary meeting row with
  its title on one line and "Link" where a recording shows its state.
- **Identifiers for gate G8** (the new `apps/APPLE-SETUP.md` section 10):
  App Group `group.<prefix>.earshot.ios`; share extension App ID
  `<prefix>.earshot.ios.share` (an extension's bundle ID must begin with its
  app's, `<prefix>.earshot.ios`); shared Keychain access group
  `<Team ID>.<prefix>.earshot.ios`, which is the iPhone app's own app ID, as
  the Mac's group is the Mac app's (DESIGN 4.5, step 24a). The token is
  already stored in that group, so 24v should need no token migration; its
  planner confirms that on a device. The Keychain group needs nothing in
  the portal. `<prefix>` is `EARSHOT_BUNDLE_ID_PREFIX`; no team ID or
  personal detail is written anywhere.

Two smaller decisions: surrounding whitespace is removed from a pasted link
(earmark strips it too, contract section 19) and nothing inside it is
changed (Deviation 2); the small Mac detail change that shows a link item's
source instead of "Audio removed" is in this step (Deviation 1).

**No split proposed.** The step is large but one piece: the app layer is
thin wiring over EarshotCore types that `swift test` covers. Section 3 gives
an implementation order so that CI's first compile of the app layer meets a
finished, tested core.

This plan has already edited `apps/DESIGN.md` (sections 4 and 8 only; section
2 is untouched). The implementer does not rewrite those paragraphs, but
corrects them if the code has to differ and says so.

## 1. Outcome

The iPhone library has "Add Link…". A pasted or typed `http`/`https` link is
saved in a ledger and sent to earmark as `POST /v1/links` (contract 1.5) with
the link exactly as given, the glossary and the language. A row follows it
(Sending to earmark, Waiting, Transcribing, Waiting for earmark, or earmark's
failure text verbatim) across relaunches. When the job is done, a meeting
folder appears with `meeting.json` (mode `link`, the title, the source link,
the context, the time added, the duration), `transcript.json` and
`transcript.md`, and no audio; the job is then deleted on earmark. Against an
earmark older than 1.5 nothing is sent and one fixed message is shown. Every
reader copes with a link item: the iPhone list, meeting screen, search,
Summarize, both share formats, retention and Delete Recording (nothing to
remove), the Mac's bundle import, library and detail, the Mac's transcriber,
pending list, Transcribe Again, Move and earlier-folder moves, and the CLI's
scan. `apps/APPLE-SETUP.md` gains the gate G8 section with 24v's
identifiers, and `apps/LIVE-CHECKLIST.md` a "Step 24u" section. No
entitlement, no dependency.

## 2. Findings

What was checked, and how.

1. **Contract 1.5** (`apps/contract/api-v1.md`, read in full: sections 1, 5,
   6, 9, 10, 12, 16, 17, 19, 20). `POST /v1/links` takes JSON `{url,
   initial_prompt?, language?}`; `null` or empty prompt or language means
   none; any other field is 422; body at most 64 KiB; 202 `{job_id,
   status}`. Older servers answer the route `404 Not Found`. The job is kind
   `transcription` with `source` and `title`; `title` is `null` until the
   server has read the link and after DELETE, at most 200 characters,
   "third-party text: show it as text, never as markup". A link job ends
   `done`, `failed` or `skipped` (Apple episodes without public audio).
   Transient failures go back to `queued` with the same `error` first. Its
   transcript, 409/410/500 and DELETE are an upload's. Dedupe: same link (by
   earmark's notion), prompt and language within 600 s returns the same job;
   a failed, skipped or deleted job is never returned. The section 19 table
   has 54 rows: 401, 413, 415, 503, 18 rows of 422, 30 `failed` and 2
   `skipped` (the brief's "32 texts" are the job texts). The examples
   `link-accepted`, `link-job-queued`, `link-job-done` and `link-job-failed`
   exist under `<!-- api-v1-example:… -->` markers, so
   `Support/ContractExamples.swift` can read them.
2. **Issue 67** (`gh issue view 67 -R rappdw/earshot --comments`): the link
   is sent exactly as given, never escaped or re-encoded; the operator's
   three answers are those in the brief. Nothing else changes the plan.
3. **JSON encoding on Linux.** A probe compiled with Swift 6.0.3 on this
   sandbox (aarch64 Linux): `JSONEncoder` with `[.sortedKeys,
   .withoutEscapingSlashes]` writes `{"language":"en","url":"https://…"}`
   with `/`, `&`, `%2F`, `+`, `#` and `ü` as given; `nil` optionals of a
   synthesized `Encodable` are left out; U+2028 is written raw (valid JSON);
   decoding with `JSONSerialization` gives back the identical string for
   every case. So the body test compares decoded values and also asserts
   the bytes hold no `\/`.
4. **Unicode properties on Linux.** `Unicode.Scalar.Properties.generalCategory`
   works in the sandbox: U+202E is `.format`, U+2028 `.lineSeparator`, a
   ZWJ inside an emoji is `.format`. So the title cleaner removes named
   bidirectional controls, not every format character (which would break
   emoji).
5. **`FileManager.moveItem` onto an existing directory** throws
   `CocoaError(.fileWriteFileExists)` on Linux even when the target is an
   empty directory (probe). `MeetingBundle.importBundle` already relies on
   that on both platforms; the link writer does the same.
6. **`PasteButton`** (Apple's documentation JSON for SwiftUI):
   `init<T: Transferable>(payloadType: T.Type, onPaste: @escaping ([T]) -> Void)`,
   iOS 16+, "a system button that reads items from the pasteboard"; also
   `init(supportedContentTypes: [UTType], payloadAction: @escaping
   ([NSItemProvider]) -> Void)`. The docs do not say which thread calls the
   closure, so the plan makes it `@Sendable` and hops to the main actor.
   Whether a link copied in Safari arrives as `String` was not checkable
   here (device check U3); the fallback is named in section 5.
7. **App Groups and App IDs** (Apple's Account Help pages, fetched): an app
   group is registered under Certificates, Identifiers & Profiles >
   Identifiers > + > App Groups (Account Holder or Admin); an App ID's App
   Groups capability is then enabled and "Configure"d with the group;
   "Provisioning profiles that contain a modified App ID become invalid";
   "Xcode-managed development provisioning profiles and distribution
   provisioning profiles don't appear in your developer account". Xcode's
   docs: a group's container ID "must begin with `group.`", and "you can
   also use an app group … as a Keychain Access Group". The portal screens
   themselves could not be seen from the sandbox.
8. **The code as it is.** `EarmarkClient`'s helpers (`baseHeaders`, `send`,
   `decode`, `httpError`) are `private`, so the link methods go in
   `EarmarkClient.swift` as the calls extension does. `EarmarkJob` has no
   `source`/`title`. `JobRunner.run` saves `submitting` before the submit,
   rethrows any error that is not an `EarmarkError` (so a
   `LinksUnsupportedError` leaves the state `submitting` and reaches the
   caller), treats 413/415/422 as refusals, and returns the transcript
   only, not the job view: `LinkJob.fetch` reads the job view itself.
   `JobStateStore` is synchronous. `MeetingMode` has `.call`, `.inPerson`,
   `.other(String)` and no `switch` over it outside `MeetingRecord.swift`.
   `EarmarkRequestError` is switched exhaustively in `PhoneTranscriber`, so
   no case is added to it; link input problems get their own type.
   `RecordingFinisher` acts only on folders with `.earshot-recording`.
   `PhoneTranscriber` shows "Done" for every meeting with
   `transcript.json`, so a link item gets that line like any other.
9. **Every reader of a meeting folder**, read one by one for an assumption
   about audio or the two modes. "Changes" is what this step does:

   | Reader | What it assumes | With a link item | Changes |
   |---|---|---|---|
   | `MeetingLibrary.scan` (`MeetingLibrary.swift`) | a meeting has `meeting.json`, `transcript.json` or `far_remote.*` | listed by `meeting.json`; `mode` `.link` after this step; duration from `duration_sec` | `MeetingMode.link` |
   | `LibraryPending.select`/`isStillRecording` | pending needs channel audio | never pending; `ended_at` set, no audio | none |
   | `MeetingListRow.rows` (iPhone list) | `audioRemoved` = transcript and no audio | would say "Audio removed" | `isLink`; `audioRemoved` false for a link |
   | `MeetingRowMenu.items` | Play needs audio; Delete Recording needs audio | neither offered | none |
   | `MeetingScreen` + `PlaybackControls` (iPhone) | `.noAudio` shows "Audio removed" | would say "Audio removed" | source line, no player |
   | `PlayerSheet` | opened only from Play Recording | never opened | none |
   | `MeetingSearchRows` / `LibrarySearch` | reads `transcript.json`, `notes.md` | found | `isLink` on the row (one-line title) |
   | `MeetingFolder.summaryInput`, `PhoneSummarizer`, `SummaryWarmRule.wantsWarm` | transcript only | works | none |
   | `MeetingShare.choices`/`prepare` | `audioRemoved` = transcript and no audio | would say "Audio removed" | false for a link |
   | `MeetingBundle.export`/`inspect`/`importBundle`, `MacBundleImport` | audio optional, known names | round trip without audio; preview "Without audio" | none |
   | `AudioRetention`, `PhoneAudioRetention` | due audio files of entries | nothing due | none |
   | `MeetingAudioRemoval` | refuses `noAudio` | refused, never offered | none |
   | `MeetingPlaybackFiles` | local channel files | empty | none |
   | `MeetingDeletion` (Delete Meeting) | job ids from `.earmark*.json` | none to queue; folder removed | none |
   | `MeetingRename` | `meeting.json` title | works | none |
   | `RecordingFinisher` (launch recovery) | acts only with `.earshot-recording` | untouched | none |
   | `PhoneTranscriber` pass | uploads only with far audio of 1024 bytes | shows "Done" | none |
   | `MacTranscriber` (24o, 24p) | only `profile` `mac`, or `.earshot-transcribe-again`; route needs audio | not taken; route `.none` | none |
   | `MacTranscriptionRoute`, `MacTranscribeAgain` (`entry.mode == .inPerson`, then route must be a call) | `.link` is not in person; no audio, so no call | not offered | none |
   | `MacPendingRow.modeText` (`.inPerson` ? "In person" : "Call") | two modes | unreachable (not pending) | none |
   | `MacLibraryRow`, sidebar sections (24r) | context from folder | listed; no Delete Recording | none |
   | `MacMeetingDetail` + Mac `MeetingDetailView` | player or "Audio removed" | would say "Audio removed" | `sourceURL`; source line, no player |
   | `MacMeetingMover`, `MeetingMoveMenu` (24k) | one `rename(2)`, rewrite `context` | moves; `context` rewritten in place | none |
   | `EarlierMeetings`, `MacEarlierMeetingsMover` (24s) | counts what the scan counts | counted and moved | none |
   | `ContextFolderChoice` meeting markers (24r) | `meeting.json` etc. marks a meeting folder | a link folder is a meeting folder | none |
   | `LibraryChanges` (FSEvents) | hidden names ignored | `.link-*` and the ledger ignored | none |
   | `RecordingDelivery` (Mac) | staged recordings only | not involved | none |
   | `python/meetings.py` `meetings`/`pending_meetings`/`cmd_list`/`cmd_grep`/`cmd_clean` | `is_meeting` by `meeting.json`; pending needs audio; clean acts on audio files | listed with audio `-`; not pending; grep finds; clean does nothing | none (a test in `apps/ci`) |
   | `python/transcribe.py` `meeting_mode` | `"in-person"` else call | returns `"link"`; only used when transcribing audio | none |
   | `python/summarize.py` `read_transcript` | `transcript.md` then json | reads it | none |
   | `bin/earshot pending` delete guard | meeting.json or audio | a link folder qualifies, but pending never lists it | none |
   | `skills/meeting-narrative` | reads `transcript.json`, `meeting.json` title and times | works; `SPEAKER` segments | none (outside the step) |

   `json.load` of `meeting.json` in the CLI reads only `title`, `mode`,
   `duration_sec` through `dict.get`, so `null` fields and the new keys are
   harmless; no CLI code reads `files`.
10. **Dead ends to avoid.** Do not route links through `PhoneTranscriber`
    or `BackgroundUploads`: both key work by folder name or upload ticket and
    a link has neither until it is done, and the brief requires the upload
    path unchanged. Do not make the meeting folder at submit time and rename
    it later: folder names are stable keys everywhere (statuses, routes,
    share holds). Do not add a case to `EarmarkRequestError` or
    `JobFailure.Reason`: both are switched exhaustively elsewhere. Do not
    use `URLComponents` to judge a link: its parsing differs between Linux
    and Apple Foundation and it may normalize text; the rule in 5.1 is a
    plain scan. Do not read `UIPasteboard` anywhere.

Not checkable here: anything on a device or in Xcode (PasteButton payloads
and thread, the toolbar's look, Keychain group sharing, the portal screens,
profile regeneration). The plan for those rests on the Apple docs above and
on the device checks in section 7.

## 3. Files

Implementation order: 1 to 4 (EarshotCore with tests, `swift test` green),
then 5 (fixtures and the CLI test), then 6 and 7 (app layer), then 8 (docs).

**1. EarshotCore, changed**

- `Sources/EarshotCore/EarmarkModels.swift`: `EarmarkJob` gains `source` and
  `title` (lenient decode).
- `Sources/EarshotCore/EarmarkIdentity.swift`: `EarmarkAPIVersion.links`,
  `supportsLinks`; `LinksUnsupportedError`.
- `Sources/EarshotCore/EarmarkClient.swift`: a "Links (contract section
  19)" extension at the end: `LinkOptions`, `PreparedLinkRequest`,
  `prepareLinkRequest`, `requireLinks`, `acceptedLinkJob`, `submitLink`.
- `Sources/EarshotCore/JobSpec.swift`: `LinkResult`, `LinkJob`.
- `Sources/EarshotCore/RequestKey.swift`: `RequestKey.link`.
- `Sources/EarshotCore/MeetingRecord.swift`: `MeetingMode.link`;
  `isLink`, `sourceURL`, `newLink(…)`.
- `Sources/EarshotCore/MeetingFolder.swift`: `linkSource()`.
- `Sources/EarshotCore/RecordingTypes.swift`: `PhoneMeetingsLocation`
  `linkLedgerFileName`, `linkLedger(root:)`.
- `Sources/EarshotCore/MeetingListRow.swift`: `isLink`, `kindText`;
  `audioRemoved` false for a link.
- `Sources/EarshotCore/MeetingSearchRows.swift`: `MeetingSearchRow.isLink`.
- `Sources/EarshotCore/MeetingShare.swift`: `audioRemoved` false for a link.
- `Sources/EarshotCore/MacMeetingDetail.swift`: `sourceURL`.

**2. EarshotCore, new**

- `Sources/EarshotCore/LinkAddress.swift`: `LinkAddress`,
  `LinkInputProblem`, `LinkTitle`.
- `Sources/EarshotCore/LinkLedger.swift`: `LinkEntry`, `LinkLedger`,
  `LinkJobStore`, `LinkLedgerError`.
- `Sources/EarshotCore/LinkMeeting.swift`: the meeting a link becomes.
- `Sources/EarshotCore/LinkStatus.swift`: `LinkProblem`, `LinkStatus`,
  `LinkRow`, `LinkFacts`, `LinkStep`, `LinkPlan`, `LinkText`.
- `Sources/EarshotCore/LinkTranscriber.swift`: `LinkReadyNotice`,
  `LinkAddRefusal`, `LinkTranscriberEnvironment`, `LinkTranscriber`.

**3. EarshotCore tests, new** (no existing test is edited)

- `Tests/EarshotCoreTests/LinkAddressTests.swift`
- `Tests/EarshotCoreTests/LinkTitleTests.swift`
- `Tests/EarshotCoreTests/LinkClientTests.swift`
- `Tests/EarshotCoreTests/LinkJobModelTests.swift`
- `Tests/EarshotCoreTests/LinkRequestKeyTests.swift`
- `Tests/EarshotCoreTests/LinkLedgerTests.swift`
- `Tests/EarshotCoreTests/LinkPlanTests.swift`
- `Tests/EarshotCoreTests/LinkTranscriberTests.swift`
- `Tests/EarshotCoreTests/LinkFixedTextTests.swift`
- `Tests/EarshotCoreTests/LinkMeetingTests.swift`
- `Tests/EarshotCoreTests/LinkReadersTests.swift`
- `Tests/EarshotCoreTests/ClipboardRuleTests.swift`
- `Tests/EarshotCoreTests/Support/LinkHarness.swift`: builds a
  `LinkTranscriber` over a temp `Meetings` folder with `FakeTransport`,
  `FakeClock`, a `MemoryLogSink`, a recording `rowsChanged`, `notify`,
  `filesChanged`, `warmSummaryModel` and `protectFolder`, an
  `EarmarkDeletionQueue` in the temp folder, settings it can change, and
  helpers: `whoami(_ version:)`, `accepted()`, `job(status:, title:,
  duration:, error:)` (from `JobScript` where it fits), `transcript()`,
  `deleted()`, `writeLedger(_ json:)`, `ledgerJSON()`, `meetingFolders()`.
- `Tests/Fixtures/link-meeting/2026-12-08_100000_the-roadmap-explained/`
  `meeting.json`, `transcript.json`, `transcript.md`: written once by the
  implementer from `LinkMeeting` with the inputs in 6.10, then checked into
  git and compared byte for byte.

**4. Fakes.** Existing `FakeTransport`, `FakeClock`, `MemoryLogSink`,
`FakeJobStateStore` and `ContractExamples` cover it; nothing new in `Fakes/`.

**5. CI script, new**

- `apps/ci/test_link_meeting_cli.py`: run by `make lint`'s
  `python3 -I -m unittest discover -s apps/ci -p 'test_*.py'`. Imports
  `python/meetings.py`, `transcribe.py` and `summarize.py` the way
  `apps/ci/request_key_cases.py` does (`sys.path.insert` of `python/`), and
  runs the CLI's scan over a copy of the fixture folder. No change under
  `python/`, `bin/` or `tests/`.

**6. iPhone app**

- `apps/iOS/App/Links/LinkModel.swift` (new): the observable wiring around
  `LinkTranscriber`.
- `apps/iOS/App/Links/AddLinkSheet.swift` (new): the sheet.
- `apps/iOS/App/Links/LinkDebugSupport.swift` (new, `#if DEBUG`): test
  factory and waits.
- `apps/iOS/App/EarshotiOSApp.swift`: builds, connects and injects
  `LinkModel`.
- `apps/iOS/App/Transcription/PhoneRootView.swift`: runs the link pass on
  active and on a route change; background grace.
- `apps/iOS/App/Recording/PhoneHomeView.swift`: "Add Link…" toolbar item
  and sheet; link rows; link meeting rows (one-line title, "Link"); search
  row title one line for a link.
- `apps/iOS/App/Recording/RecorderModel.swift`: `RecordingRow.isLink` and
  `kindText` from `MeetingListRow`.
- `apps/iOS/App/Library/LibraryModel.swift`: `linkSource(folderName:)`;
  `SearchRow.isLink`.
- `apps/iOS/App/Library/MeetingScreen.swift`: source line instead of the
  player for a link.
- `apps/iOS/Tests/LinkWiringTests.swift` (new).

**7. Mac app** (Deviation 1)

- `apps/macOS/App/Library/MacLibraryModel.swift`: `Detail.sourceText`.
- `apps/macOS/App/Library/MeetingDetailView.swift`: the source line in place
  of `PlaybackControls` for a link.
- `apps/macOS/Tests/LinkMeetingWiringTests.swift` (new).

**8. Docs**

- `apps/DESIGN.md`: already edited by this plan.
- `apps/APPLE-SETUP.md`: new section 10 (text in 4.12).
- `apps/LIVE-CHECKLIST.md`: new "Step 24u" section at the end (text in 7.3).

Not touched: `PhoneTranscriber.swift`, `JobRunner.swift`, `UploadJob.swift`,
`UploadTicket.swift`, `Shared/Sources/BackgroundUpload*.swift`,
`iOS/App/Transcription/TranscriptionModel.swift`, every `.entitlements`
file, `Info.plist`s, privacy manifests, `project.yml` (new files under
`iOS/App` are picked up by its `sources`), `apps/ci/apple_config.py`,
`.github/`, `bin/`, `python/`, `tests/`, `etc/`, `install.sh`, DESIGN
section 2, `apps/PLAN.md`.

## 4. Interfaces

All new public EarshotCore types are `Sendable`. Signatures are exact unless
marked "shape".

### 4.1 `EarmarkJob` (EarmarkModels.swift)

```swift
/// "source": "apple_podcasts", "youtube", "url" or a later value on a link job;
/// nil on an upload, a call and a summary, and when absent or not a string. Raw.
public let source: String?
/// "title": a link job's title, untrusted third-party text, raw. nil when absent,
/// null or not a string.
public let title: String?
```

`init(…)` gains `source: String? = nil, title: String? = nil` as its last two
parameters. `CodingKeys` gain `source`, `title`. Decoding is lenient for
these two only: `(try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil`,
so a wrong type never makes the job view unreadable.

### 4.2 Version and refusal (EarmarkIdentity.swift)

```swift
extension EarmarkAPIVersion {
    /// The first version with POST /v1/links.
    public static let links = EarmarkAPIVersion(major: 1, minor: 5)
    public var supportsLinks: Bool { self >= .links }
}

/// earmark cannot take a link: whoami was 404 or unreadable, its api_version
/// is missing, not a version, or below 1.5, or POST /v1/links answered 404.
/// Nothing was sent to /v1/links.
public struct LinksUnsupportedError: Error, Sendable, Equatable, CustomStringConvertible {
    public static let message = "This earmark cannot transcribe links yet. Update earmark, then tap Retry."
    /// Parsed; nil when unknown. Never raw server text.
    public let serverVersion: EarmarkAPIVersion?
    public init(serverVersion: EarmarkAPIVersion?)
    public var description: String { Self.message }
}
```

### 4.3 Client (EarmarkClient.swift, new extension at the end)

```swift
public struct LinkOptions: Sendable, Equatable {
    /// The raw glossary; trimmed by the client.
    public var initialPrompt: String?
    /// Any case; nil or blank means detect.
    public var language: String?
    public init(initialPrompt: String? = nil, language: String? = nil)
}

public struct PreparedLinkRequest: Sendable, Equatable {
    /// POST <base>/v1/links, body .bytes(JSON), headers set.
    public let request: HTTPRequest
    /// What initial_prompt carries; nil when left out.
    public let initialPrompt: String?
    /// What language carries (lowercased); nil when left out.
    public let language: String?
    public let promptWasTrimmed: Bool
}

extension EarmarkClient {
    /// Builds the request. No network. Throws EarmarkRequestError.unknownLanguage.
    public func prepareLinkRequest(_ link: LinkAddress, options: LinkOptions = LinkOptions()) throws -> PreparedLinkRequest
    /// As requireCalls(): whoami, then the version. Throws LinksUnsupportedError for
    /// a 404, an unexpected-response (body not an object), a missing or unparsable
    /// api_version, or one below 1.5. Every other error is rethrown as is.
    public func requireLinks() async throws -> EarmarkAPIVersion
    /// 200/201/202: the job. 404: LinksUnsupportedError(serverVersion: nil).
    /// Any other status: EarmarkError (token redacted). 2xx with an unreadable
    /// body: EarmarkError.unexpectedResponse(route: "POST /v1/links").
    public func acceptedLinkJob(from response: HTTPResponse) throws -> AcceptedJob
    /// Checks the language, then requireLinks(), then prepares, sends, reads the answer.
    public func submitLink(_ link: LinkAddress, options: LinkOptions = LinkOptions()) async throws -> AcceptedJob
}
```

The request: method POST, `endpoint.url(path: "/v1/links")`, headers exactly
`baseHeaders()` (Authorization, Accept) plus `Content-Type:
application/json`, in that order; `timeout: requestTimeout`. No
Content-Length (as `submitSummary`). Body: a private
`Encodable` struct `{url, initial_prompt?, language?}` encoded with
`[.sortedKeys, .withoutEscapingSlashes]`; `url` is `link.text`;
`initial_prompt` is `InitialPrompt.trim(options.initialPrompt).text` when
non-empty, else left out; `language` is `WhisperLanguage.normalize` when
non-nil, else left out. Nothing else is in the body.

### 4.4 Link text (LinkAddress.swift)

```swift
public enum LinkInputProblem: String, Error, Sendable, CaseIterable {
    case empty, tooLong, notHTTP, notALink
    public var message: String
}

/// A link that passed the app's rule (DESIGN 4.17). `text` is what is sent.
public struct LinkAddress: Sendable, Hashable {
    public static let maxCharacters = 2048
    /// The input with surrounding Python whitespace removed; otherwise verbatim.
    public let text: String
    /// The host, ASCII letters lowercased, without user, password or port.
    public let host: String
    public static func check(_ raw: String) -> Result<LinkAddress, LinkInputProblem>
}

public enum LinkTitle {
    public static let maxScalars = 200
    /// nil when nothing is left. See 5.2.
    public static func clean(_ raw: String?) -> String?
    /// clean(raw) ?? link.host
    public static func title(_ raw: String?, link: LinkAddress) -> String
}
```

Messages (fixed):

| Case | Message |
|---|---|
| `empty` | `Paste or type a link.` |
| `tooLong` | `That link is too long. earmark takes links of up to 2048 characters.` |
| `notHTTP` | `earshot sends links that start with https:// or http://.` |
| `notALink` | `That is not a whole link. Copy the link again and paste it here.` |

### 4.5 Job spec and key

```swift
// RequestKey.swift
/// SHA-256 (first 16 hex digits) of the UTF-8 bytes "link|<url>|<prompt>|<language>",
/// nil as "". Not a CLI key: the CLI never makes a link job.
public static func link(url: String, prompt: String?, language: String?) -> String

// JobSpec.swift
public struct LinkResult: Sendable, Equatable {
    public let job: EarmarkJob
    public let transcript: EarmarkTranscript
    public init(job: EarmarkJob, transcript: EarmarkTranscript)
}

public struct LinkJob: JobSpec {
    public typealias Output = LinkResult
    public let link: LinkAddress
    public let options: LinkOptions
    public init(link: LinkAddress, options: LinkOptions = LinkOptions())
    /// Normalizes the language (throws unknownLanguage), then
    /// RequestKey.link(url: link.text, prompt: InitialPrompt.trim(options.initialPrompt).text, language:).
    public func requestKey() throws -> String
    public func submit(using client: EarmarkClient) async throws -> AcceptedJob   // client.submitLink
    /// GET /v1/jobs/{id}, then GET /v1/jobs/{id}/transcript?format=json.
    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> LinkResult
    public func failure(for output: LinkResult) -> JobFailure? { nil }
}
```

### 4.6 Ledger (LinkLedger.swift)

```swift
public struct LinkEntry: Sendable, Equatable {
    /// A UUID string (36 characters: hex digits and "-" at 8, 13, 18, 23); any case.
    public let id: String
    public var link: LinkAddress
    /// Whole seconds.
    public var addedAt: Date
    /// nil: decided from the settings when the meeting is made.
    public var context: MeetingContext?
    /// As sent: InitialPrompt.trim(...).text; nil when none.
    public var initialPrompt: String?
    /// As sent: lowercased; nil when detected.
    public var language: String?
    public var job: JobState
    /// The meeting folder name chosen when the meeting is made.
    public var folder: String?

    public var options: LinkOptions { LinkOptions(initialPrompt: initialPrompt, language: language) }
    public var spec: LinkJob { LinkJob(link: link, options: options) }

    /// id = UUID().uuidString; context = RecordingChoices.phoneStart(settings);
    /// prompt and language from settings, trimmed and normalized (throws
    /// EarmarkRequestError.unknownLanguage); job = JobState(key: spec.requestKey(),
    /// phase: .submitting, startedAt: now in whole seconds); addedAt = the same.
    public static func new(_ link: LinkAddress, settings: EarshotSettings, now: Date) throws -> LinkEntry
    /// The same id, link, addedAt, context and folder; prompt and language from
    /// `settings` now; job = a new submitting state for the new key.
    public func restarted(settings: EarshotSettings, now: Date) throws -> LinkEntry
}

public enum LinkLedgerError: Error, Sendable, Equatable {
    /// The file exists and cannot be read, or has another schema. It is never written.
    case unreadable
    case alreadyListed
    case entryGone
    /// Another entry already holds this job id; this entry was removed.
    case duplicateJob
}

/// Meetings/.earshot-links.json. Every call locks, reads the file, and (for a
/// change) writes it with AtomicFile. One instance per file per process.
public final class LinkLedger: @unchecked Sendable {
    public static let schema = 1
    public let fileURL: URL
    public init(fileURL: URL)
    /// [] when the file is missing or is not JSON. Throws .unreadable as above.
    public func entries() throws -> [LinkEntry]
    /// Throws .alreadyListed when an entry's link.text equals this one's.
    public func add(_ entry: LinkEntry) throws
    /// Throws .entryGone when no entry has the id.
    public func update(id: String, _ change: (inout LinkEntry) throws -> Void) throws
    /// The removed entry, nil when there was none.
    @discardableResult public func remove(id: String) throws -> LinkEntry?
    public func store(for id: String) -> LinkJobStore
}

/// The job slot of one entry, for JobRunner.
public struct LinkJobStore: JobStateStore {
    public let ledger: LinkLedger
    public let id: String
    /// The entry's job; nil when the entry is gone. Throws .unreadable.
    public func load() throws -> JobState?
    /// Sets the entry's job. Throws .entryGone when the entry is gone. When
    /// state.jobID is non-nil and another entry's job has that id, removes this
    /// entry and throws .duplicateJob (the other entry follows the job).
    public func save(_ state: JobState) throws
    /// Removes the entry; no error when it is gone.
    public func clear() throws
}
```

File format (keys sorted, compact, `/` not escaped, written atomically):

```json
{"links":[{"added_at":"2026-12-08T09:00:00Z","context":"business","folder":null,"id":"6F1C2D8E-0A4B-4C5D-9E7F-112233445566","initial_prompt":"Alex, earmark","job":{"job_id":"9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90","key":"0123456789abcdef","phase":"waiting","resubmits":0,"started_at":"2026-12-08T09:00:00Z","submitted_at":"2026-12-08T09:00:01Z"},"language":"en","url":"https://youtu.be/k3Jx9Qp2LmA"}],"schema":1}
```

`job` uses `JobState`'s own `Codable` (the shape of an `.earmark.json`
entry). `added_at` is ISO 8601 UTC, whole seconds. Optional fields are
written as `null` or left out (either reads back the same; pick one and pin
it in the format test). Reading: no file, or bytes that are not JSON or not
an object → `[]` (log once, "link ledger unreadable, starting empty"); a file
that exists but cannot be read (before first unlock), or `schema` other
than 1, or `links` not an array → `.unreadable` and every write refuses. Per
entry: dropped when `id` is not a UUID string, `url` fails
`LinkAddress.check`, `added_at` does not parse, or `job` does not decode;
`context` other than `business`/`personal` reads as nil; `folder` that is not
a `MeetingFolderName` with no `/` reads as nil. Two entries with the same id
or the same url: the first is kept. `PhoneMeetingsLocation.linkLedgerFileName
= ".earshot-links.json"`, `linkLedger(root:)` = `root/.earshot-links.json`.

### 4.7 The meeting (LinkMeeting.swift, MeetingRecord.swift, MeetingFolder.swift)

```swift
// MeetingRecord.swift
public enum MeetingMode { case call, inPerson, link; case other(String) }   // "link" <-> .link
extension MeetingRecord {
    public static let sourceURLKey = "source_url"
    public static let sourceKey = "source"
    /// modeText == "link"
    public var isLink: Bool
    /// source_url when isLink and it is a string; else nil.
    public var sourceURL: String?
    /// The CLI's fields in the CLI's order, then context, source_url, source (DESIGN 4.17).
    public static func newLink(title: String, link: LinkAddress, source: String?, context: MeetingContext?,
                               addedAt: Date, madeAt: Date, durationSeconds: Double?,
                               timeZone: TimeZone) -> MeetingRecord
}

// MeetingFolder.swift
/// readRecord()?.sourceURL; nil on any problem.
public func linkSource() -> String?

// LinkMeeting.swift
public enum LinkMeeting {
    public static let profile = "iphone"
    /// The CLI's label for a file that is not a recording.
    public static let speaker = "SPEAKER"
    public static let stagingPrefix = ".link-"
    /// earmark's source when it is 1...32 of a-z, 0-9, "_"; else nil.
    public static func safeSource(_ raw: String?) -> String?
    /// TranscriptDocument.assemble(title:, results: [ChannelResult(channel: .far,
    /// speaker: speaker, outcome: .transcribed(result.transcript, jobLanguage: result.job.language))],
    /// requestedLanguage:, generatedAt:).
    public static func transcript(title: String, result: LinkResult, requestedLanguage: String?,
                                  generatedAt: String) -> TranscriptDocument
    /// MeetingFolderName(startedAt: addedAt, title: title, timeZone:), then its
    /// withCollisionSuffix(2...99): the first with nothing at root/<name>.
    /// Throws MeetingFolderError.nameTaken.
    public static func freeName(in root: URL, addedAt: Date, title: String, timeZone: TimeZone) throws -> String
    /// Removes root/.link-<id> if present, creates it, calls protect(staging), writes
    /// meeting.json (record.encoded()), transcript.json (jsonText()) and transcript.md
    /// (markdown(folderName: name)) with AtomicFile, then FileManager.moveItem to
    /// root/<name>. On any error the staging folder is removed and the error thrown
    /// (CocoaError .fileWriteFileExists when <name> appeared meanwhile).
    public static func write(id: String, name: String, record: MeetingRecord,
                             transcript: TranscriptDocument, root: URL,
                             protect: (URL) throws -> Void) throws -> MeetingFolder
    /// root/<name> is a directory whose meeting.json isLink with sourceURL == link.text.
    public static func isMade(name: String, link: LinkAddress, root: URL) -> Bool
    /// Removes every directory root/.link-<id> whose id is not in `keeping`.
    public static func sweepStaging(in root: URL, keeping: Set<String>)
}
```

`meeting.json` of a link, field by field and in this order (all through
`MeetingRecord`'s JSON object and `pythonDump(indent: 2)` + newline):

| Key | Value |
|---|---|
| `title` | `LinkTitle.title(job.title, link:)` |
| `profile` | `"iphone"` |
| `mode` | `"link"` |
| `far_device`, `near_device` | `null` |
| `sample_rate` | `null` |
| `far_channels`, `near_channels` | `null` |
| `started_at` | `MeetingTime.cliTimestamp(addedAt, timeZone:)` |
| `ended_at` | `MeetingTime.cliTimestamp(madeAt, timeZone:)` |
| `duration_sec` | `Int(floor(d))` for `d = job.durationSeconds ?? transcript.durationSeconds` when finite and >= 0, else `null` |
| `stop_reason` | `null` |
| `files` | `{"far_remote": null, "near_me": null, "monitor_stereo": null}` |
| `context` | the entry's context, else `RecordingChoices.phoneStart(settings)`; written as `newRecording` writes it |
| `source_url` | `link.text` |
| `source` | `LinkMeeting.safeSource(job.source)` (`null` when nil) |

### 4.8 Statuses and plan (LinkStatus.swift)

```swift
public enum LinkText {
    /// The Add Link sheet's footer (decision 1).
    public static let privacyNote = "earshot sends only the link to earmark. earmark then downloads the audio from the link's site, which sees earmark's address, and transcribes it."
    public static let removeTitle = "Remove this link?"
    public static let removeMessage = "earshot stops following it, and earmark's job is deleted."
    public static let kind = "Link"
    public static let sourcePrefix = "Link: "
}

public enum LinkProblem: Error, Sendable, Equatable {
    case earmark(detail: String)                   // earmark's own text, verbatim
    case unsupported                               // LinksUnsupportedError
    case lost
    case earmarkError(status: Int?, detail: String)
    case unknownLanguage
    case couldNotSave
    case unexpected
    /// .failed/.skipped -> earmark(detail); .refused with status nil -> unsupported,
    /// with a status -> earmark(detail); .lost -> lost; .emptySummary -> unexpected.
    public init(_ failure: JobFailure)
    public static let noTextMessage = "earmark could not transcribe this link."
    public var message: String
}

public enum LinkStatus: Sendable, Equatable {
    case sending, waiting, transcribing
    case waitingForEarmark(WaitReason)
    case failed(LinkProblem)
    public var text: String
    public var canRetry: Bool { failed }
    public var isFailure: Bool { failed }
}

public struct LinkRow: Sendable, Equatable, Identifiable {
    public let id: String          // the entry id
    public let title: String       // link.host
    public let addedAt: Date
    public let status: LinkStatus
}

public struct LinkFacts: Sendable, Equatable {
    public var saved: JobState
    public var isBusy: Bool
    public var held: LinkStatus?
    public var retryRequested: Bool
}

public enum LinkStep: Sendable, Equatable { case leave, show(LinkStatus), run, startOver }

public enum LinkPlan {
    public static func decide(_ facts: LinkFacts) -> LinkStep
}
```

Texts:

| Status / problem | Text |
|---|---|
| `.sending` | `Sending to earmark` |
| `.waiting` | `Waiting` |
| `.transcribing` | `Transcribing` |
| `.waitingForEarmark(.unreachable)` | `TranscriptionStatus.waitingForEarmark(.unreachable).text` (same words as an upload) |
| `.waitingForEarmark(.tokenRejected)` | `TranscriptionStatus.waitingForEarmark(.tokenRejected).text` |
| `.failed(p)` | `p.message` alone, no prefix |
| `.earmark(d)` | `d`, verbatim; `noTextMessage` when `d` is empty, `failed` or `skipped` (`JobRunner`'s fallback when `error` is null) |
| `.unsupported` | `LinksUnsupportedError.message` |
| `.lost` | `earmark lost the job several times.` |
| `.earmarkError(s, d)` | `TranscriptionProblem.earmarkError(status: s, detail: d).message` |
| `.unknownLanguage` | `TranscriptionProblem.unknownLanguage.message` |
| `.couldNotSave` | `earshot could not save the transcript.` |
| `.unexpected` | `Something went wrong. Tap Retry.` |

`LinkPlan.decide`, first match wins:

1. `isBusy` → `.leave`.
2. `saved.phase == .failed`: `retryRequested` → `.startOver`; else
   `.show(.failed(LinkProblem(saved.failure)))` (`.unexpected` when nil).
3. `held` is `.failed` and not `retryRequested` → `.show(held)`.
4. Otherwise (`submitting`, `waiting`, `done`, `deleting`, a held wait, a
   retried held failure) → `.run`.

### 4.9 Tracker (LinkTranscriber.swift)

```swift
public struct LinkReadyNotice: Sendable, Equatable {
    public static let title = "Transcript ready"
    public static let body = "A link has been transcribed. Open earshot to read it."
    public static let identifierPrefix = "earshot.link."
    public let identifier: String          // prefix + the job's request key
    public init(requestKey: String)
}

public enum LinkAddRefusal: Error, Sendable, Equatable {
    case invalid(LinkInputProblem), alreadyListed, notSetUp, unknownLanguage, couldNotSave
    public var message: String
}
```

| Refusal | Message |
|---|---|
| `invalid(p)` | `p.message` |
| `alreadyListed` | `This link is already in the list.` |
| `notSetUp` | `earshot is not connected to earmark yet. Open Settings first.` |
| `unknownLanguage` | `TranscriptionProblem.unknownLanguage.message` |
| `couldNotSave` | `earshot could not save the link. Unlock the iPhone or free some space, then try again.` |

```swift
public struct LinkTranscriberEnvironment: Sendable {
    public var root: URL                                   // <Application Support>/Meetings
    public var clock: any Clock
    public var timeZone: TimeZone
    public var policy: JobRunnerPolicy
    public var logger: AppLogger
    /// nil when no server or token. Its transport is the app's TokenRejectionWatch.
    public var makeClient: @Sendable () async -> EarmarkClient?
    public var settings: @Sendable () async -> EarshotSettings
    public var notify: @Sendable (LinkReadyNotice) async -> Void
    /// Every row, newest added first, whenever an entry or a status changes.
    public var rowsChanged: @Sendable ([LinkRow]) async -> Void
    public var deletions: EarmarkDeletionQueue?
    /// Called with the folder name after a meeting is made.
    public var filesChanged: @Sendable (String) async -> Void
    /// Must return at once (step 24q).
    public var warmSummaryModel: @Sendable (SummaryWarmTrigger) -> Void
    /// Called on the staging folder before any file is written in it.
    public var protectFolder: @Sendable (URL) throws -> Void
    public init(root:, clock:, timeZone:, policy: = JobRunnerPolicy(), logger:, makeClient:, settings:,
                notify:, rowsChanged:, deletions: = nil, filesChanged: = { _ in },
                warmSummaryModel: = { _ in }, protectFolder: = { _ in })
}

public actor LinkTranscriber {
    public init(environment: LinkTranscriberEnvironment)
    /// Checks and saves the link, then runs a pass (which sends it). Returns once the
    /// pass has spawned its work, never waiting for earmark's answer.
    public func add(_ text: String) async -> Result<LinkRow, LinkAddRefusal>
    /// One pass over the ledger; coalesced like PhoneTranscriber.runPass.
    public func runPass() async
    /// Clears the held status and runs a pass with a retry for the entry.
    public func retry(id: String) async
    /// Stops the entry's task, removes it, queues its job id for deletion, removes its
    /// staging folder. False when there was no such entry.
    @discardableResult public func remove(id: String) async -> Bool
    public func rows() -> [LinkRow]
    public var hasWork: Bool
    public func waitForIdle() async
}
```

Log lines (category "links"), fixed text and counts only: `link added`,
`link sent`, `link refused`, `link failed`, `links unsupported by earmark`,
`link merged with another`, `link meeting made`, `link meeting could not be
made`, `link removed`, `link ledger unreadable, starting empty`, `link
ledger cannot be read yet`, `could not delete the finished link job on
earmark`.

### 4.10 Rows and readers (changed EarshotCore types)

```swift
// MeetingListRow
public let isLink: Bool                         // entry.mode == .link; init param `isLink: Bool = false`
public var kindText: String { isLink ? LinkText.kind : "" }
// rows(from:): audioRemoved = hasTranscript && state == .none && !hasAudio && !isLink

// MeetingSearchRow
public let isLink: Bool                         // init param `isLink: Bool = false`; rows(from:) sets it from entry.mode

// MeetingShare.choices
audioRemoved: isFile(transcript.json) && !hasAudio && !(readRecord()?.isLink ?? false)

// MacMeetingDetail
public let sourceURL: String?                   // folder.linkSource()
```

### 4.11 App layer (shape)

```swift
// iOS/App/Links/LinkModel.swift
@MainActor @Observable final class LinkModel {
    struct Row: Identifiable, Equatable {        // Foundation types only
        let id: String; let title: String; let dateText: String
        let statusText: String; let isFailure: Bool; let canRetry: Bool
    }
    enum AddResult: Equatable { case added, refused(String) }
    private(set) var rows: [Row] = []
    var draftText = ""                            // the sheet's text field
    static func live(transcriptions: TranscriptionModel) -> LinkModel
    func connect(app: AppModel, recorder: RecorderModel)
    /// nil when the text may be added, or for an empty field; the problem's message otherwise.
    func inputMessage(_ text: String) -> String?
    func canAdd(_ text: String) -> Bool
    func add(_ text: String) async -> AddResult
    func retry(id: String)
    func remove(id: String) async
    func runPass()
    func enteredBackground()
}
```

`live`: root `PhoneMeetingsLocation.root(applicationSupport:)`, a
`TokenRejectionWatch(wrapping: URLSessionTransport())` routed to
`app.tokenRejected()` through a weak relay (as `LibraryModel` does),
`PhoneEarmarkAccess.makeClient`/`currentSettings`, `deletions:
transcriptions.deletions`, `warmSummaryModel: { _ = transcriptions.warmer.fire($0) }`,
`protectFolder: DeviceFileProtection.protectFolder`, `notify` posting
`LinkReadyNotice` only when notifications are allowed (same code as
`TranscriptionModel.post`, with the link texts), `filesChanged` →
`recorder.refreshList()`, `rowsChanged` → `rows` on the main actor
(`dateText` = `addedAt.formatted(date: .abbreviated, time: .shortened)`).
`runPass` does nothing unless `app?.screen == .ready`.

```swift
// iOS/App/Links/LinkDebugSupport.swift (#if DEBUG)
extension LinkModel {
    /// Over `root`, talking to https://<host> through URLSessionTransport(protocolClasses:)
    /// with `token`, policy JobRunnerPolicy(pollInterval: 0), SystemClock, settings with
    /// the given glossary, language and default context. No app or recorder model:
    /// runPass always runs.
    static func forTesting(root: URL, host: String, protocolClasses: [AnyClass], token: String,
                           glossary: String? = nil, language: String? = nil,
                           defaultContext: String? = "business") -> LinkModel
    func waitForIdleForTesting() async            // tracker.waitForIdle(), then rows refreshed
    func ledgerTextForTesting() -> String?        // the ledger file's text, or nil
}
```

`LibraryModel`: `func linkSource(folderName: String) async -> String?`
(off the main actor, `PhoneMeetingsLocation.folder(named:in:)?.linkSource()`);
`SearchRow` gains `isLink`. `RecordingRow` gains `isLink` and `kindText`.
Mac `MacLibraryModel.Detail` gains `sourceText: String?` from
`MacMeetingDetail.sourceURL`.

### 4.12 `apps/APPLE-SETUP.md`, new section 10 (the implementer writes this text)

```markdown
## 10. App Group and share extension (gate G8)

Step 24v adds a share extension to the iPhone app, so that earshot appears
in the share sheet for a link. The extension and the app share a small
folder (an App Group) and the earmark token (a Keychain group). Register
them once, before step 24v is built. Nothing here sends meeting data
anywhere. `<prefix>` is your `EARSHOT_BUNDLE_ID_PREFIX` from
`apps/local.xcconfig`; your Team ID is on developer.apple.com > Account >
Membership.

| What | Identifier |
|---|---|
| The iPhone app (exists) | `<prefix>.earshot.ios` |
| The share extension (new App ID) | `<prefix>.earshot.ios.share` |
| The App Group (new) | `group.<prefix>.earshot.ios` |
| The Keychain group (no registration) | `<Team ID>.<prefix>.earshot.ios`, the app's own app ID |

You need the Account Holder or Admin role.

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
5. **Provisioning.** earshot uses automatic signing, and Xcode-managed
   profiles do not appear in the portal: Xcode makes new ones the first
   time it builds step 24v's targets. If you ever made a profile by hand
   for `<prefix>.earshot.ios`, Profiles will show it as Invalid after step
   2: select it, Edit, Save, and download it again in Xcode.
6. **Check.** Identifiers lists `<prefix>.earshot.ios` and
   `<prefix>.earshot.ios.share`, each with App Groups enabled and
   `group.<prefix>.earshot.ios` assigned, and the App Groups list shows the
   group. Then tell the main session "G8 done".

Do not add iCloud, Push Notifications or any other capability to either ID.
```

## 5. Behaviour and edge cases

### 5.1 The link rule (`LinkAddress.check`)

1. `trimmed` = `raw` with leading and trailing scalars removed while
   `InitialPrompt.isPythonWhitespace` holds (the same set as `str.strip`).
2. Empty → `.empty`.
3. More than 2048 Unicode scalars → `.tooLong` (contract: code points).
4. Unless it starts with `http://` or `https://`, compared ASCII
   case-insensitively → `.notHTTP` (so `youtu.be/x`, `ftp://…`,
   `javascript:…` are refused here).
5. Any scalar that is Python whitespace, of category control,
   lineSeparator or paragraphSeparator, or a bidirectional control (U+061C,
   U+200E, U+200F, U+202A to U+202E, U+2066 to U+2069) → `.notALink`.
6. Authority = the text after `://` up to the first `/`, `?`, `#` or the end.
   Host part = the authority after its last `@`. If it starts with `[`, the
   host is up to and including the first `]` (none → `.notALink`); else the
   host is the host part without a trailing `:<ASCII digits or nothing>`.
   Empty host → `.notALink`. `host` has ASCII A-Z lowercased and nothing else
   changed.
7. `text` = `trimmed`, byte for byte. Nothing is escaped, decoded or
   case-folded; `HTTPS://Example.ORG/A%2Fb?x=1#f` is sent as written.

Everything else (user names, Apple vs YouTube vs direct, private
addresses) is earmark's to judge (section 19's 422 texts).

### 5.2 The title (`LinkTitle.clean`)

For each scalar: Python whitespace becomes one space; a control,
lineSeparator, paragraphSeparator or a bidi control from 5.1.5 is dropped;
anything else is kept. Runs of spaces become one; the result is stripped;
cut to 200 scalars and stripped again; empty → nil. Emoji with ZWJ survive.
The title is shown with `Text(verbatim:)` and `.lineLimit(1)` (list row,
search row) or as the inline navigation title (one line); never with
`LocalizedStringKey`, Markdown or `AttributedString`. The folder slug comes
from it by `MeetingFolderName`'s rule, so only `a-z0-9-_` reach a path.
`transcript.md`'s heading holds it as text, like any transcript text.

### 5.3 Adding

`add(text)`: check (refuse `.invalid`); `makeClient()` nil → `.notSetUp`;
read settings; `LinkEntry.new` (`.unknownLanguage`); `ledger.add`
(`.alreadyListed`; `.unreadable` or a write error → `.couldNotSave`); log
`link added`; publish rows (the new row shows `.sending`); `await
runPass()`; return the row. A failed `add` writes nothing and sends nothing.
The sheet closes on success; on a refusal it stays open with the message in
red and the text kept.

"The same link is not submitted twice while a job for it is known":
(a) `add` refuses a text already in the ledger, whatever its phase; (b) an
entry with a job id is polled, never resubmitted, except by `JobRunner`'s
existing rule after 404 or 410 (the job is then no longer known); (c) after a
relaunch the job id is read from the ledger; (d) when earmark's dedupe
returns a job id another entry holds, `LinkJobStore.save` removes the later
entry (log `link merged with another`), so one meeting is made. An answer
lost after earmark received the POST leaves the entry `submitting`; the next
pass POSTs again and earmark's dedupe (600 s) returns the same job. A link
already made into a meeting can be added again and makes a second item
(the ledger no longer knows it).

### 5.4 A pass

Coalesced as `PhoneTranscriber.runPass` (`passRunning`, `rerun`,
`pendingRetries`). `makeClient()` nil → nothing. `ledger.entries()`
`.unreadable` → log `link ledger cannot be read yet`, nothing else. Then
`LinkMeeting.sweepStaging(keeping:)` with every entry id. For each entry,
`LinkPlan.decide` with `isBusy = tasks[id] != nil`; `.show` sets the
status; `.run` spawns `poll(id)`; `.startOver` replaces the entry with
`restarted(settings:now:)` through `ledger.update`, clears `held`, spawns
`poll(id)`. Statuses of ids no longer in the ledger are dropped. Rows are
published once at the end.

### 5.5 Following a job (`poll(id)`)

Reads the entry (gone → end). Runner: `JobRunner(spec: entry.spec, client:,
clock:, store: ledger.store(for: id), policy:)`, `run()` with a progress
stream (as `PhoneTranscriber.poll`). Progress → status: `retrying != nil` →
ignore; phase `submitting` → `.sending`; `waiting` with status `running` or
`done` → `.transcribing`, else `.waiting`; `done` → `.transcribing`;
`deleting`, `failed` → ignore. The first `waiting` report after a
`submitting` report in the same run calls `warmSummaryModel(.submit)` once
and logs `link sent`; a run that starts in `waiting` never warms `.submit`.

Outcome:

- `LinksUnsupportedError` → `ledger.update(id)` sets `job` to `phase
  .failed`, no job id, `failure: JobFailure(reason: .refused, detail:
  LinksUnsupportedError.message, status: nil)` (keeping `key`,
  `startedAt`, `resubmits`); status `.failed(.unsupported)`; log `links
  unsupported by earmark`. Later passes show it and send nothing (rule 2 of
  `LinkPlan`); Retry starts over and asks `whoami` again.
- `.failed(failure, _)` (earmark's `failed`/`skipped`, a 413/415/422 refusal,
  or lost) → the runner already saved it; status
  `.failed(LinkProblem(failure))`; log `link refused` for `.refused`, else
  `link failed`. `skipped` is a failure for a link, never an empty
  transcript.
- `EarmarkError`: `isTokenRejection` → hold `.waitingForEarmark(.tokenRejected)`
  (`TokenRejectionWatch` already routed the app); `JobRunner.isTransient` →
  hold `.waitingForEarmark(.unreachable)`; else hold
  `.failed(.earmarkError(status:detail:))`. Held statuses live in memory
  only, as for uploads; the entry keeps its saved phase, so the next pass
  tries again (a held failure waits for Retry or a relaunch).
- `LinkLedgerError.entryGone` → nothing (it was removed);
  `.duplicateJob` → drop the status, publish rows; `.unreadable` or another
  `LinkLedgerError` → hold `.failed(.couldNotSave)`.
- `CancellationError` → nothing.
- `EarmarkRequestError.unknownLanguage` → hold `.failed(.unknownLanguage)`;
  any other error → hold `.failed(.unexpected)`.
- `.cleanedUp` → the runner cleared the entry; drop the status, publish.
- `.finished(result, state)` → make the meeting (5.6), then
  `runner.finish(state)` (DELETE; the store's `clear` removes the entry; a
  failed DELETE is logged `could not delete the finished link job on
  earmark` and changes nothing else), then `filesChanged(name)`, drop the
  status, publish rows, `notify(LinkReadyNotice(requestKey: state.key))`,
  then `warmSummaryModel(.transcript)` (after the notice, as uploads do).

### 5.6 Making the meeting

1. `title = LinkTitle.title(result.job.title, link:)`; `madeAt = clock.now()`
   in whole seconds; settings read now (for the context fallback and the
   requested language, which is the entry's `language`).
2. If `entry.folder` is set and `LinkMeeting.isMade(name:link:root:)` →
   skip to step 5 (a kill after the rename).
3. `name = freeName(in:addedAt:title:timeZone:)`; `ledger.update(id) {
   $0.folder = name }` **before** the rename.
4. `LinkMeeting.write(id:name:record:transcript:root:protect:)`. On
   `CocoaError(.fileWriteFileExists)`: repeat from 3 (at most 99 times
   overall, then `nameTaken`). On any other error, or `nameTaken`: log `link
   meeting could not be made`, hold `.failed(.couldNotSave)`; the entry
   stays `done`, so the next pass fetches and tries again.
5. Log `link meeting made`, continue in 5.5.

A kill before step 3's save leaves the entry `done` with no `folder`: the
next pass fetches again and makes the meeting. A kill between 3 and the
rename leaves `folder` set and no folder there: `isMade` is false, so the
meeting is made under a free name. A kill after the rename: `isMade` is
true, nothing is written twice. A kill after `finish` saved `deleting`: the
runner's `deleting` path deletes and clears. A leftover `.link-<id>` whose
entry is gone is swept at the next pass; one whose entry still exists is
replaced by step 4.

### 5.7 Retry and Remove

Retry on a failed row: `retry(id)` → `startOver` (stored failure) or `run`
(held failure). The restarted entry takes the glossary and language from
Settings now (as an upload's Retry does) and keeps its id, link, time added,
context and `folder`.

Remove (iPhone: swipe "Remove" and the long-press menu's "Remove", on every
link row, after a confirmation with `LinkText.removeTitle`/`removeMessage`):
cancel and await the entry's task, drop held and shown status, `ledger.remove`,
then if the entry had a job id: `deletions.add([id])` and `drain(using:)`
(or one DELETE when there is no queue), remove `root/.link-<id>`, publish,
log `link removed`. A job earmark still runs answers DELETE 409 and stays
queued (DESIGN 4.9), so removal is safe at any phase.

### 5.8 iPhone screens

- **Toolbar.** `PhoneHomeView` adds `ToolbarItem(placement: .topBarLeading)
  { Button("Add Link…") { … } }` with `.accessibilityIdentifier("add-link")`,
  opening `AddLinkSheet` as a sheet. RootView's trailing Settings gear stays.
- **AddLinkSheet.** `NavigationStack` > `Form`: one `TextField("Link",
  text: $links.draftText, prompt: Text(verbatim: "https://"))` with
  `.keyboardType(.URL)`, `.textContentType(.URL)`,
  `.textInputAutocapitalization(.never)`, `.autocorrectionDisabled()`,
  `.submitLabel(.go)`, `.onSubmit { add }`; under it
  `PasteButton(payloadType: String.self, onPaste: paste)` where `paste` is
  built as `let model = links; let paste: @Sendable ([String]) -> Void =
  { strings in let first = strings.first; Task { @MainActor in if let first
  { model.draftText = first } } }` (thread-safe whatever thread SwiftUI
  uses). The section footer is `Text(verbatim: LinkText.privacyNote)`.
  Below: `inputMessage(draftText)` or the last refusal, red, `Text(verbatim:)`.
  Toolbar: Cancel, and Add (`.confirmationAction`, disabled unless
  `canAdd(draftText)` and not adding). Add awaits `links.add`; `.added`
  clears `draftText` and dismisses. No `UIPasteboard` anywhere; the text
  field's own Paste menu is the system's, user-initiated. If on a device a
  link copied in Safari does not arrive as `String` (U3), switch to
  `PasteButton(supportedContentTypes: [.url, .plainText])` loading `URL`
  then `String` from the first provider, and use `absoluteString` of a
  `URL` without changing it. Record what was done in the PR.
- **Link rows.** In the "Recordings" section, above the meeting rows, one
  row per `links.rows`: title `Text(verbatim:)` `.lineLimit(1)`; date; the
  status `Text(verbatim:)` red when `isFailure`; a borderless "Retry" when
  `canRetry`. Swipe (trailing): Remove (destructive). Context menu: Retry
  (when `canRetry`), Remove. Not a `NavigationLink`. "No recordings yet."
  only when both lists are empty.
- **Link meeting rows.** When `row.isLink`: the title gets `.lineLimit(1)`,
  `kindText` ("Link") is shown in the footnote `HStack` after the date and
  duration, and "Audio removed" never shows (`audioRemoved` is false). The
  menu and swipe actions are the existing ones (the core already leaves out
  Play and Delete Recording).
- **Search rows.** `.lineLimit(1)` on the title when `row.isLink`.
- **MeetingScreen.** A `@State var source: String??` (unknown, none, link).
  One `.task`: `source = .some(await library.linkSource(folderName:))`;
  when it is `.some(nil)`, `playback.loadPhoneMeeting(folderName:)` (the
  existing call moves into this task). Show `PlaybackControls` only when
  `source == .some(nil)`. For a link show `Text(verbatim:
  LinkText.sourcePrefix + url)` `.lineLimit(1)` `.truncationMode(.middle)`
  `.textSelection(.enabled)` `.foregroundStyle(.secondary)` in its place.
  Never `Link`, `openURL` or `LocalizedStringKey`.
- **PhoneRootView.** On `.active` and on a route change also `links.runPass()`;
  on `.background` also `links.enteredBackground()` (a `BackgroundTaskBox`
  "earshot links" kept until `tracker.waitForIdle()` when `hasWork`, as
  `TranscriptionModel.enteredBackground`).
- **EarshotiOSApp.** `let links = LinkModel.live(transcriptions: .shared)`,
  `links.connect(app:recorder:)`, kept in `@State`, `.environment(links)`.

### 5.9 Mac

`MeetingDetailView`: `if let source = detail.sourceText { Text(verbatim:
LinkText.sourcePrefix + source) .lineLimit(1) .truncationMode(.middle)
.textSelection(.enabled) .foregroundStyle(.secondary) .padding(.horizontal) }
else { PlaybackControls(model: playback).padding(.horizontal) }`. Nothing
else on the Mac changes; Add Link is iPhone only.

### 5.10 Things that stay as they are

The upload path (files in section 3's "Not touched" list). The CLI. Every
entitlement and the privacy manifests: `PasteButton` and `UIPasteboard` are
not required-reason APIs, and no new file category is read. The Mac never
writes a ledger. A link row never uses the background session. Nothing is
fetched from the link's host by earshot; only earmark is contacted.

## 6. Tests

Every test below is new. **No existing test is edited.** EarshotCore tests
use `FakeTransport` and `FakeClock` (no sockets, no sleeps); app tests use
`StubURLProtocol` and await the model's idle points (no timing).

### 6.1 Acceptance criteria → tests

| Criterion (brief) | Tests |
|---|---|
| "Add Link…" takes a pasted or typed link; clipboard only via the system's paste control | `ClipboardRuleTests.noAppSourceReadsThePasteboard` (scans every `.swift` under `apps/iOS/App` and `apps/Shared/Sources`: no `UIPasteboard`); `ClipboardRuleTests.addLinkSheetUsesPasteButton` (`AddLinkSheet.swift` holds `PasteButton(`); `LinkWiringTests.addSendsTheLinkAndMakesAMeeting` (typed text path); device U1, U3 |
| Request is `POST /v1/links`: URL exactly as given, glossary, language, bearer token, nothing else | `LinkClientTests.requestShape` (method, path, header names and values in order, body keys exactly `url`, `initial_prompt`, `language`); `LinkClientTests.urlIsSentVerbatim` (table: query, `&`, `%2F`, `+`, `#fragment`, `ü`, upper-case scheme and host; decoded `url` equals `LinkAddress.text`; bytes hold no `\/`); `LinkClientTests.emptyGlossaryAndDetectedLanguageAreLeftOut`; `LinkClientTests.longGlossaryIsTrimmedAsForAnUpload` (equals `InitialPrompt.trim`); `LinkClientTests.unknownLanguageSendsNothing`; `LinkClientTests.tokenIsRedactedFromErrors`; `LinkWiringTests.addSendsTheLinkAndMakesAMeeting` (body and `Authorization` through URLSession) |
| api_version below 1.5, missing, unreadable, or 404 → nothing sent again, one fixed message | `LinkClientTests.requireLinksAcceptsOneFiveAndLater` (1.5, 1.5.1, 1.10, 2.0); `LinkClientTests.requireLinksRefuses` (1.4, missing, `"abc"`, number type, whoami 404, body not an object; no POST sent in each); `LinkClientTests.requireLinksPassesOtherErrorsThrough` (401, 503, no response are `EarmarkError`, not unsupported); `LinkClientTests.postNotFoundIsUnsupported`; `LinkTranscriberTests.oldEarmarkFailsOnceAndSendsNothingAgain` (row text equals `LinksUnsupportedError.message`; a second pass and a new instance send no request at all; Retry asks whoami again); `LinkWiringTests.oldEarmarkShowsTheFixedMessage` |
| earmark's fixed refusal and failure texts shown as sent | `LinkFixedTextTests.everyJobTextIsShownVerbatim` (parses the 32 `failed`/`skipped` rows of contract section 19 from `apps/contract/api-v1.md`, ends a scripted job with each as `error`, row text equals it exactly; asserts there are 32); `LinkFixedTextTests.everyRefusalTextIsShownVerbatim` (the 413, 415 and 18 422 rows as POST `detail`; texts with `<name>` are used as written); `LinkFixedTextTests.joinedRefusalsAreShownVerbatim` (two 422 texts joined by `; `); `LinkTranscriberTests.nullErrorShowsTheFixedFallback`; `LinkWiringTests.refusalTextIsShownVerbatim` |
| Tracked like an upload: survives relaunch, polled, transcript stored; rows show waiting, transcribing, done or failure | `LinkTranscriberTests.statusesFollowTheJob` (`.sending`, `.waiting`, `.transcribing`, then the row is gone and the meeting exists); `LinkTranscriberTests.relaunchResumesAWaitingJob` (ledger written by hand in `waiting` with a job id; a new instance polls and makes the meeting; no POST); `LinkTranscriberTests.relaunchSendsALinkWaitingToBeSent` (hand-written `submitting` entry with no job id is sent; this and the previous one are 24v's two states); `LinkTranscriberTests.unreachableWaitsAndTheNextPassSends`; `LinkTranscriberTests.tokenRejectionWaitsAndKeepsTheEntry`; `LinkTranscriberTests.lostAfterThreeResubmitsFails`; `LinkTranscriberTests.doneMeetingRowShowsDone` (a `PhoneTranscriber` pass over the made folder shows `.done`); `LinkWiringTests.relaunchResumesAWaitingLink` |
| Same link not submitted twice while a job is known | `LinkLedgerTests.addRefusesTheSameText`; `LinkTranscriberTests.addingTheSameLinkTwiceIsRefused` (one POST); `LinkTranscriberTests.sameJobIdFromTwoEntriesMakesOneMeeting`; `LinkTranscriberTests.waitingEntryIsPolledNotResubmitted` (across two passes and a relaunch: one POST) |
| Result: folder with `meeting.json` and transcript files, no audio; title, new mode, source link, context (default), time added, duration; new fields additive | `LinkMeetingTests.fixtureBytesMatch` (meeting.json, transcript.json, transcript.md against `Tests/Fixtures/link-meeting/…`); `LinkMeetingTests.recordFieldsAndOrder` (keys in order, values of 4.7's table, `files` three nulls); `LinkMeetingTests.noAudioFile`; `LinkMeetingTests.durationIsWholeSecondsOrNull`; `LinkMeetingTests.contextIsTheSettingsDefaultMappedForThePhone` (business, personal, nil → business); `LinkMeetingTests.addedTimeIsStartedAt`; `LinkMeetingTests.sourceIsKeptOnlyWhenSafe`; `LinkMeetingTests.readsBackThroughMeetingRecord` (every CLI field present; `mode` `.link`; `newRecording` callers unchanged); `LinkWiringTests.addSendsTheLinkAndMakesAMeeting` |
| Title untrusted: plain text, one line; folder name by existing rules; no title → host | `LinkTitleTests.*` (controls, U+2028/2029, bidi controls, tabs and newlines, emoji with ZWJ kept, cap 200, empty → nil); `LinkAddressTests.hostIsLowercasedWithoutUserOrPort` (incl. IPv6); `LinkMeetingTests.folderNameFromTitleSlug`; `LinkMeetingTests.noTitleUsesTheHost` (null, absent, wrong type, whitespace only); `LinkMeetingTests.collisionTakesTheNextName`; `LinkJobModelTests.titleOfWrongTypeIsNil`; `LinkReadersTests.searchRowMarksALink`; one-line display: device U1, U2 |
| Every existing reader copes | `LinkReadersTests` (one test each): `scanListsItWithModeLink`, `neverPending` (`LibraryPending`, `isStillRecording`), `phoneRowHasNoAudioRemoved` (`isLink`, `kindText`), `rowMenuHasNoPlayOrDeleteRecording`, `searchFindsItsWords` (`LibrarySearch`, `MeetingSearchRows.isLink`), `summaryInputReadsIt` and `warmRuleWantsIt`, `shareChoicesHaveNoAudioRemoved` and `textShareCopiesBothFiles`, `bundleRoundTripsWithoutAudio` (`MeetingBundle.export` then `importBundle`, files byte-identical), `macImportPreviewSaysNoAudio` (`MacBundleImport` inspect), `macDetailHasTheSourceAndNoPlaybackFiles`, `macRowOffersNoDeleteRecording`, `macTranscriberDoesNotTakeIt` (`MacTranscriptionRoute.choose` gives `.none`; a `MacTranscriber` pass over a layout holding it sends no request and shows no status for it), `macTranscribeAgainIsNotOffered`, `macPendingLeavesItOut`, `macMoveMovesItAndRewritesContext` (`MacMeetingMover` with the standard layout), `earlierMeetingsCountAndMoveIt` (24s: `EarlierMeetings.counts` counts it and `MacEarlierMeetingsMover.run` moves it), `stagingAndLedgerAreHiddenFromTheScan` (`.link-<id>` and `.earshot-links.json` give no entry and no problem); `apps/ci/test_link_meeting_cli.py` (`meetings()` lists it; `pending_meetings(include_ignored=True)` does not; `cmd_list` prints `-` for audio and `x` for the transcript; `cmd_grep` finds a word; `cmd_clean` with `--purge-audio --apply` reports 0 actions and changes no file; `transcribe.meeting_mode` is `"link"`; `summarize.read_transcript` returns `transcript.md`); `LinkWiringTests.linkRowAndMenu` (iPhone `rowForTesting`, `rowMenuForTesting`); `LinkWiringTests.shareChoicesForALink`; `LinkWiringTests.linkSourceForTheMeetingScreen`; `LinkMeetingWiringTests.detailShowsTheSource` (Mac) |
| Playback, Delete Recording and retention not offered without audio | `LinkReadersTests.rowMenuHasNoPlayOrDeleteRecording`, `LinkReadersTests.deleteRecordingRefusesNoAudio`, `LinkReadersTests.retentionLeavesItAlone` (`AudioRetention.expiredAudio` empty; `PhoneAudioRetention.sweepIfDue(days: 1)` with a clock a year later changes no file), `LinkReadersTests.playbackFilesAreEmpty`; `LinkWiringTests.linkRowAndMenu`; `LinkMeetingWiringTests.detailShowsTheSource` (no playback files) |
| Warm call applies to a link as to an upload | `LinkTranscriberTests.warmsOnSubmitAndOnTranscript` (`.submit` once when the POST is accepted, `.transcript` once after the meeting is made, in that order, after the notice); `LinkTranscriberTests.noSubmitWarmForAResumedPoll`; `LinkTranscriberTests.noWarmWhenRefusedOrUnsupported`; `LinkTranscriberTests.warmNeverDelaysAnything` (a warm closure that blocks on a gate does not delay the meeting; `hasWork` false at the end) |
| Only http/https accepted; link only to earmark; never logged | `LinkAddressTests.acceptsHttpAndHttps`, `LinkAddressTests.refusesEverythingElse` (empty, whitespace, no scheme, `ftp:`, `javascript:`, `mailto:`, `http:/x`, `https://`, `https://@/`, inner space, tab, newline, U+2028, U+202E, 2049 scalars; 2048 accepted), `LinkAddressTests.surroundingWhitespaceOnly`; `LinkTranscriberTests.onlyEarmarkIsContacted` (every request's host is the endpoint's); `LinkTranscriberTests.logsHoldNoLinkHostOrTitle` (every `MemoryLogSink` line over add, send, fail, make, remove contains neither the link, the host, nor the title); `LinkWiringTests.addRefusesNonHTTPAndSendsNothing` |
| No new entitlement, no new dependency | `IOSAppConfigTests.entitlementsStayEmpty` (existing, unchanged) and `apple_config.py --check` (existing); `PackageManifestTests` (existing); verification greps in 7.1 |
| App test code does not import EarshotCore | verification grep in 7.1 (`LinkWiringTests`, `LinkMeetingWiringTests` use `@testable import EarshotiOS`/`EarshotMac` and Foundation only) |
| `make check` passes; LIVE-CHECKLIST "Step 24u" | `make check`; 7.3 |

### 6.2 Criteria added by the planner

| Criterion | Tests |
|---|---|
| The ledger never overwrites a file it cannot read, and survives garbage | `LinkLedgerTests.unreadableFileIsNeverWritten` (a file with mode 000 where the platform honours it, else a `schema: 2` file: `entries()` throws `.unreadable`, `add` throws, bytes unchanged); `LinkLedgerTests.notJSONReadsEmpty`; `LinkLedgerTests.badEntriesAreDropped` (bad id, `../x` id, non-http url, bad date, bad job); `LinkLedgerTests.formatIsPinned` (one entry's exact bytes); `LinkLedgerTests.roundTrip` |
| The job store behaves as `JobRunner` needs | `LinkLedgerTests.storeLoadSaveClear`; `LinkLedgerTests.saveOfAGoneEntryThrowsAndSendsNothing` (a runner whose entry was removed before `run` sends no request); `LinkLedgerTests.duplicateJobRemovesTheLaterEntry` |
| A kill at any point makes exactly one meeting | `LinkTranscriberTests.killBeforeFolderIsSavedMakesOneMeeting` (entry `done`, no folder); `killAfterFolderIsSavedBeforeRename`; `killAfterRenameBeforeDelete` (entry `done`, folder made: no second folder, DELETE sent, entry gone); `killAfterDeletingWasSaved`; `leftoverStagingIsSweptOrReplaced` |
| Remove is safe in every phase | `LinkTranscriberTests.removeWhileWaitingQueuesTheJob` (deletion queue holds the id; 409 keeps it); `removeWhileSendingStopsTheTask`; `removeOfAFailedEntry`; `removeUnknownIdReturnsFalse` |
| Retry starts over with Settings now | `LinkTranscriberTests.retryUsesTheGlossaryNow`; `LinkPlanTests.*` (each rule of 4.8, in order) |
| Settings changed while a job waits do not restart it | `LinkTranscriberTests.changedGlossaryDoesNotRestartAWaitingJob` (no DELETE, no second POST) |
| Status texts | `LinkPlanTests.statusTexts` (every row of 4.8's table) |
| The notification names nothing | `LinkTranscriberTests.noticeIsFixedText` (title and body as 4.9; identifier is the prefix + key, no link or title) |
| Job view decoding is additive | `LinkJobModelTests.linkExamplesDecode` (`link-job-queued`, `link-job-done`, `link-job-failed` from the contract: `source`, `title`, `error`, `duration_s`); `LinkJobModelTests.uploadExamplesHaveNilSourceAndTitle` (`job-queued`, `job-done`); `LinkJobModelTests.acceptedLinkExampleDecodes` |
| Request key | `LinkRequestKeyTests.formula` (equals SHA-256 prefix of the documented bytes, computed with `PortableSHA256` in the test), `.changesWithEachInput`, `.trimmedPromptAndLowercasedLanguage` |

### 6.3 The fixture (6.1 "fixtureBytesMatch")

Inputs: link `https://youtu.be/k3Jx9Qp2LmA`; time zone `Europe/Berlin`;
`addedAt` 2026-12-08T09:00:00Z; `madeAt` 2026-12-08T09:10:07Z; context
`.business`; job = the contract's `link-job-done` example; transcript = the
`link-job-done` job's id with `language` `"en"`, `duration_s` 9.8, two
segments (`0.0`–`4.2` "Here is the roadmap.", `4.2`–`9.8` "It has three
parts."), `warnings` []; requested language `"en"`; `generatedAt` =
`MeetingTime.isoSeconds(madeAt, timeZone:)`. Folder name
`2026-12-08_100000_the-roadmap-explained`. The implementer writes the three
files once with `LinkMeeting`, reads them to check every value against
4.7's table by eye and by `recordFieldsAndOrder`, and commits them. The
Python test copies this folder.

### 6.4 App wiring tests (CI's macOS job)

`apps/iOS/Tests/LinkWiringTests.swift`, `@MainActor @Suite(.serialized)`,
each test with its own host under `example.invalid` and a temp root:

- `addSendsTheLinkAndMakesAMeeting`: stub answers whoami `1.5`, POST 202,
  job `done` with title `The roadmap, explained`, `duration_s` 9.8, source
  `youtube`, transcript, DELETE 200. `add` → `.added`;
  `waitForIdleForTesting()`. The root holds exactly one non-hidden folder,
  `…_the-roadmap-explained`, with `meeting.json` whose `mode` is `link`,
  `source_url` equals the typed text, `title` the title; no `far_remote.*`
  or `near_me.*`. The ledger is empty (`{"links":[],"schema":1}`). Requests
  in order: GET whoami, POST /v1/links, GET job, GET job, GET transcript,
  DELETE; the POST's `Authorization` is `Bearer <token>`, its body's `url`
  equals the typed text.
- `oldEarmarkShowsTheFixedMessage`: whoami `1.4` → one row whose
  `statusText` equals the fixed message; no POST; `runPass()` and
  `waitForIdleForTesting()` again → still no POST.
- `refusalTextIsShownVerbatim`: POST 422 `{"detail": "This links to a whole
  show. Share a single episode instead."}` → `statusText` equals it.
- `relaunchResumesAWaitingLink`: a ledger file written by the test with one
  `waiting` entry and a job id; `forTesting` then `runPass()`: the meeting
  is made, no POST.
- `addRefusesNonHTTPAndSendsNothing`: `"youtu.be/x"` → `.refused(<notHTTP
  message>)`; no request; no ledger file. Same link twice →
  `.refused("This link is already in the list.")`.
- `linkRowAndMenu`: a link folder from the fixture's files in the root;
  `RecorderModel.forTesting(...)`, `refreshList()`, `rowForTesting` has
  `isLink`, `kindText` `"Link"`, `audioRemoved` false; `rowMenuForTesting`
  has neither `playRecording` nor `deleteRecording`.
- `shareChoicesForALink`: `ShareModel.forTesting` choices: no audio, no
  "Audio removed", bundle and text both offered.
- `linkSourceForTheMeetingScreen`: `LibraryModel.forTesting(root:)`
  `linkSource` is the URL for the link folder and nil for a recorded one.

`apps/macOS/Tests/LinkMeetingWiringTests.swift`: with the setup of the
existing `LibraryWiringTests` (its own copy of the small `Folders` helper),
a link folder in `business/`; select it; `detail?.sourceText` is the URL and
`detail?.playbackFiles` is empty.

None of these wait on time: each awaits `waitForIdleForTesting()`,
`refreshList()` or the model's own async call.

## 7. Verification

### 7.1 In the sandbox

```sh
make check                                   # the gate, nothing loosened
cd apps/EarshotCore && swift test --filter 'Link|ClipboardRule'   # the new suites, quickly
python3 -I -m unittest discover -s apps/ci -p 'test_link_*.py'
# The upload path is untouched:
git diff --stat origin/apps...HEAD -- apps/EarshotCore/Sources/EarshotCore/PhoneTranscriber.swift \
  apps/EarshotCore/Sources/EarshotCore/JobRunner.swift apps/EarshotCore/Sources/EarshotCore/UploadJob.swift \
  apps/EarshotCore/Sources/EarshotCore/UploadTicket.swift apps/Shared/Sources/BackgroundUploader.swift \
  apps/Shared/Sources/BackgroundUploads.swift apps/iOS/App/Transcription/TranscriptionModel.swift   # empty
# No entitlement, manifest, project or CLI change:
git diff --stat origin/apps...HEAD -- '*.entitlements' '*.xcprivacy' apps/iOS/Support apps/macOS/Support \
  apps/project.yml apps/ci/apple_config.py .github bin python tests etc install.sh   # empty
# No clipboard read, no EarshotCore import in app tests:
grep -rn 'UIPasteboard' apps/iOS apps/Shared                       # nothing
grep -rln 'import EarshotCore' apps/iOS/Tests apps/macOS/Tests apps/Shared/Tests   # nothing
# Section 2 of the design is untouched (lines 28 to 83 before this step):
git diff -U0 origin/apps...HEAD -- apps/DESIGN.md | grep '^@@'     # no hunk in 28-83
# No existing test edited:
git diff --name-status origin/apps...HEAD -- apps/EarshotCore/Tests apps/iOS/Tests apps/macOS/Tests apps/Shared/Tests  # only A lines, plus the fixture
# No logging of a link: every new log call is a literal
grep -n 'logger\.\(info\|error\|debug\)' apps/EarshotCore/Sources/EarshotCore/Link*.swift
```

`origin/apps...HEAD` assumes the branch is based on `apps` after step 24s;
if 24s is still unmerged, compare against the 24s commit (`1e47dc3`).

### 7.2 What CI's macOS job proves

`make check-apple` compiles both apps with Xcode under Swift 6 strict
concurrency (the first compiler of `LinkModel`, `AddLinkSheet`,
`PhoneHomeView`, `MeetingScreen`, the Mac detail change), runs
`LinkWiringTests` in the iOS simulator and `LinkMeetingWiringTests` on the
Mac, and every existing app test, so a regression in the list, sharing,
playback or the Mac library shows there. It proves nothing about the
pasteboard, the share sheet, Keychain groups or the portal.

### 7.3 On a device (`apps/LIVE-CHECKLIST.md`, new "Step 24u" section)

Run with a TestFlight iPhone build made after step 24u was merged, against
the Spark at contract 1.5; Console open with a filter on subsystem
`earshot`. The implementer writes this section with these items:

- [ ] **U1. A YouTube video.** Library > Add Link…, type a YouTube video
      link, Add. → The sheet closes; a row with the host shows "Sending to
      earmark", then "Waiting", then "Transcribing". When done, the row is
      replaced by a meeting row with the video's title on one line, "Link",
      the duration and "Business" (the default context). Tap it. → The
      transcript shows, with "Link: <the link>" on one line where the
      player would be; no player, no "Audio removed". The link is not
      tappable; long-press selects and copies it.
- [ ] **U2. An Apple Podcasts episode.** Copy an episode's link in the
      Podcasts app (Share > Copy Link), then U1 with the Paste button. →
      As U1, with the episode's title.
- [ ] **U3. The clipboard.** Copy a link in Safari. Open earshot and Add
      Link…. → No "Allow Paste" alert and no pasted text until you tap the
      Paste button; then the field holds the link. Long-press the empty
      field > Paste also works with no alert.
- [ ] **U4. A refusal.** Add a YouTube channel link. → The row says "This
      YouTube link is not a single video. Share a video, not a channel,
      playlist or search." in red, with Retry. Swipe > Remove > confirm. →
      The row is gone.
- [ ] **U5. Not a web link.** Type `youtu.be/abc` → "earshot sends links
      that start with https:// or http://." under the field; Add is
      disabled; nothing is added.
- [ ] **U6. The same link twice.** Add the U1 link again while it is
      transcribing. → "This link is already in the list." in the sheet.
- [ ] **U7. Relaunch.** Add a long podcast episode; while it is
      Transcribing, swipe earshot away in the app switcher and open it
      again. → The row comes back with its status and the meeting appears
      when earmark is done.
- [ ] **U8. No connection.** Turn on Airplane Mode, Add a link. → After a
      short while "Waiting for earmark. earshot tries again when you open
      it." Turn Airplane Mode off and open earshot again. → It goes on.
- [ ] **U9. Summarize and search.** Summarize the U1 item. → A summary.
      Search for a word from its transcript. → The item is a result, its
      title on one line.
- [ ] **U10. No audio actions.** Long-press the U1 item. → Open Transcript,
      Rename, Share, Delete Meeting; no Play Recording, no Delete
      Recording. Settings > audio retention changes nothing about it.
- [ ] **U11. Share.** Share the U1 item: "Send to earshot on a Mac" shows no
      Include audio switch and no "Audio removed". AirDrop it to the Mac and
      import. → The Mac library lists it; its detail shows "Link: <the
      link>" and no player or "Audio removed". In Terminal `earshot list`
      shows it with audio `-`; `earshot pending` does not list it.
- [ ] **U12. Warm and notify.** With notifications allowed, add a link
      and stay in earshot. → Console shows `summary warm submit:` once
      after the row leaves "Sending to earmark", and `summary warm
      transcript:` once when the meeting appears, with a "Transcript
      ready" banner "A link has been transcribed. Open earshot to read it."
- [ ] **U13. Logs.** In Console over U1 to U8: no link, host or title in
      any earshot line; only fixed lines such as `link added`, `link sent`,
      `link meeting made`.
- [ ] **U14. Old earmark (only if a server at 1.4 is at hand).** Point a
      test install at it and add a link. → "This earmark cannot transcribe
      links yet. Update earmark, then tap Retry."; earmark's log shows no
      `POST /v1/links`.

## 8. Deviations

1. **The Mac app changes** (two files and one test), though the brief's
   Build names only the iPhone app: the Mac detail showed "Audio removed"
   for an imported link item, which is false, and the brief requires the
   Mac's import and library to cope. The change shows the source line in
   place of the player and touches nothing else.
2. **Surrounding whitespace is removed** before the link is checked, sent
   and stored. The brief says "exactly as given"; a paste often carries a
   trailing newline, and earmark strips surrounding whitespace itself
   (contract section 19), so the request means the same. Nothing inside the
   link is changed.
3. **A link in progress is a ledger entry, not a meeting folder**; the
   folder appears only when the transcript is stored. The brief's "tracked
   like an upload" holds (survives a relaunch, polled, statuses), and
   "done" is the meeting row's existing Done line.
4. **The transcript speaker is `SPEAKER`**, not the iPhone's `ROOM`
   (DESIGN 4.2 says every iPhone recording is `ROOM`; a link is not a
   recording).
5. **A link that ends `skipped` is a failure row**, not an empty transcript
   as an upload's skipped job is (DESIGN 4.8): a skipped link has no audio
   at all, and the brief wants earmark's text shown.
6. **The CLI is proven by a new test in `apps/ci`**, not under `tests/`,
   so no file the convention protects is touched.
7. **`apps/DESIGN.md` edited by this plan**: 4.1 (contract 1.5; the Links
   bullet), 4.2 (the `meeting.json` row names `link`), 4.6 (a link item), 4.9
   (Links bullet), 4.10 (share and "Audio removed"), 4.12 and 4.14 (the
   source line), the new 4.17, and a section 8 decision. Section 2 is
   untouched.
8. **The link's notification has its own body** ("A link has been
   transcribed…"); the upload's says "A recording".

## 9. Out of scope

- Everything of step 24v: the share extension target, the App Group and
  Keychain-group entitlements and their allowlist in `apps/ci/apple_config.py`,
  reading the token from a shared group, the App Group container and its
  import into the ledger, the extension's queue and timeout, `RELEASE.md`.
- Add Link on the Mac.
- Showing earmark's title while the job is still running (the row shows the
  host until the meeting exists), and earmark's `stage` words.
- Refusing a link already made into a meeting (only a link still in the
  ledger is refused).
- Polling in the background, or any background session for links.
- Changing the CLI, the skills, or `apps/PLAN.md`.

## Left for step 24v

- `ClipboardRuleTests.noAppSourceReadsThePasteboard` scans `apps/iOS/App` and
  `apps/Shared/Sources` only. The share extension's source folder must be
  added to that scan when 24v creates it.
