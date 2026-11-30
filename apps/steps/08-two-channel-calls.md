# Step 08: earmark client: two-channel calls

No operator decision is needed for this step. `apps/DESIGN.md` gains three
paragraphs (the call's job state and request key, the call transcript mapping,
the whoami gate) and its contract version is corrected to 1.3; see section 8.

## 1. Outcome

EarshotCore can send a call's two channels to `POST /v1/calls` (contract
section 13) and turn earmark's merged answer (section 15) into the meeting
folder's `transcript.json` and `transcript.md`. Before anything is uploaded the
client asks `GET /v1/whoami` (section 16) and refuses the call with a plain
message when the server's `api_version` is below 1.2 or unknown. The transcript
model decodes the per-segment `channel`, the `channels` block and the
`harmonize` block. A `CallJob` spec lets the existing `JobRunner` drive a call
with step 04's resume, retry, resubmit and delete behaviour, with its state in
`.earmark.json` under the channel name `call`. A stored transcript with a
skipped channel yields a notice the UI can show ("The call channel was
silent."). No app-layer code changes.

## 2. Findings

What was checked, and how:

- **Contract 1.3** (`apps/contract/api-v1.md`, read in full). Section 13: fields
  `near`, `far` (exactly one file each), optional `initial_prompt`, `language`,
  `harmonize` (`true`/`false`, any case, absent means `true`); any other field
  is 422; at most 8 parts; 202 `{"job_id","status"}`. Section 14: the server
  does the silence skip and harmonize; a skipped channel's `reason` is
  `silent (peak -91.0 dB)` or `silent (no signal)`. Section 15: segments carry
  `channel`; `channels.{near,far}` is `{status, reason, language, duration_s,
  peak_dbfs}`; `harmonize` is `{enabled, dropped}`; segments are already merged
  and sorted (start, end, near before far); `warnings` are the channels'
  warnings plus `no speech found on the <channel> channel`. Section 16: whoami
  answers `{"label","api_version"}`, `api_version` is a string (`"1.3"`).
  Section 5: job `kind` may be `call`. Section 9: DELETE of a call deletes both
  channel transcripts; a queued or running call is 409. Section 12 has the
  examples `call-accepted`, `call-job-done`, `call-transcript-json`, `whoami`,
  `whoami-person`, which the tests read through `ContractExamples`.
- **The CLI never calls `/v1/calls`.** `python/transcribe.py` sends one
  `/v1/transcriptions` job per channel, skips a silent channel locally
  (`resolve_inputs`, the same `-70.0` dB rule and the same `silent (peak %.1f
  dB)` text earmark now uses), merges and harmonizes locally, and writes
  `channels: {transcribed, skipped, harmonized_drops, duration_s}`. So "the
  shape python/transcribe.py writes" is that block, filled from earmark's
  answer; this plan defines the mapping (section 5) and DESIGN 4.2 records it.
- **`write_outputs` output for a call** was produced with Python from the
  contract's call example (command in section 7) and is pinned as two fixture
  files (section 4.6). `TranscriptDocument.jsonText()` and `markdown(...)`
  already reproduce `write_outputs` byte for byte (step 05), so only the
  mapping is new.
- **`tests/fixtures/harmonize.json`** hashes to
  `cb48664528fca496e508ee32fa6029d16e72a9f6c3cb10056646e5a037829eb5`, the hash
  contract section 14 gives for earmark's `tests/fixtures/calls/harmonize.json`
  (`sha256sum`). The apps do not run the rule (DESIGN decision 12), so no Swift
  code or test reads this file. Do not port `harmonize_channels`.
- **Existing code** (read): `EarmarkClient` (prepare/submit split, `send`,
  `decode`, `httpError`, `contentType(for:)`), `EarmarkModels` (`JobKind` has
  no `call` case; `EarmarkTranscript.Segment` has synthesized `Decodable`),
  `JobRunner` (generic over `JobSpec`; a non-`EarmarkError` thrown by
  `submit` propagates out of `run` with the state left in `.submitting`; a
  saved `.failed` state with the same key is returned again without a request,
  until `startOver`), `MeetingJobStateFile` (`.transcription(channel:)` stores
  any channel name under `jobs`, and `clear` removes the file only when `jobs`
  is empty), `TranscriptDocument.assemble` (the CLI's language rule and
  ordering), `SpeakerLabel`, `RequestKey`, `AudioIdentity` (throws
  `fileMissing(field: "file")`). No app-layer file uses `JobKind`,
  `EarmarkTranscript` or `EarmarkRequestError` (grep of `apps/Shared`,
  `apps/iOS`, `apps/macOS`), so adding an enum case breaks no switch there.
- **Foundation on Linux decoding**, probed with `swiftc -swift-version 6`
  (Swift 6.0.3): a struct with an added `channel: String?` property and a
  synthesized `Decodable` decodes segments with and without `channel`; a nested
  optional block with `null` members decodes; unknown keys are ignored;
  `"dropped": 1.0` decodes into `Int`; a wrong type (`"enabled": "yes"`) fails
  the whole decode. The plan therefore decodes `channels` and `harmonize`
  strictly by type (a wrong type is `unexpectedResponse`) and tolerates only
  their absence, except whoami's `api_version`, which is read leniently
  (section 5.1).
- **Dead ends.** Do not put the version check in `requestKey()`: it is
  synchronous and must not touch the network. Do not record a version refusal
  as a saved `JobFailure`: the runner returns a saved failure forever (until
  `startOver`), so a server upgraded later would never be tried. Do not decode
  `channels` into a `[String: …]` and iterate it: dictionary order is not
  stable; read `near` and `far` by name.

Nothing here needs Xcode, a simulator or a device.

## 3. Files

All under `apps/EarshotCore/` unless noted.

| File | Change |
|---|---|
| `Sources/EarshotCore/EarmarkModels.swift` | `JobKind.call`; `EarmarkTranscript.Segment.channel`; `EarmarkTranscript.channels` and `.harmonize`; new `CallChannelReport`, `CallChannelStatus`, `CallChannels`, `HarmonizeReport`. |
| `Sources/EarshotCore/EarmarkIdentity.swift` (new) | `EarmarkIdentity` (whoami answer), `EarmarkAPIVersion`, `CallsUnsupportedError`. |
| `Sources/EarshotCore/EarmarkClient.swift` | `whoami()`, `requireCalls()`, `prepareCallUpload(...)`, `submitCall(...)`, `acceptedCallJob(from:)`, `callTranscript(_:)`; `CallOptions`, `PreparedCallUpload`. |
| `Sources/EarshotCore/RequestKey.swift` | `RequestKey.call(near:far:prompt:language:harmonize:)`. |
| `Sources/EarshotCore/JobSpec.swift` | `CallJob: JobSpec`. |
| `Sources/EarshotCore/JobStateStore.swift` | `MeetingJobStateFile.callChannel = "call"`. |
| `Sources/EarshotCore/CallTranscript.swift` (new) | `TranscriptDocument.fromCall(...)`, `ChannelSkipNotice`, `TranscriptDocument.channelSkipNotices`. |
| `Sources/EarshotCore/MeetingFolder.swift` | `makeCallTranscript(...)`. |
| `Tests/Fixtures/call-transcript/both.transcript.json`, `both.transcript.md`, `skipped-far.transcript.json` (new) | `write_outputs` output, section 4.6. |
| `Tests/EarshotCoreTests/Support/CallScript.swift` (new) | Builders for whoami, call answers; a happy call server. |
| `Tests/EarshotCoreTests/Support/CallHarness.swift` (new) | Temp folder with `near_me.flac` and `far_remote.flac`, fakes, `CallJob` runner builders. |
| `Tests/EarshotCoreTests/CallSubmitTests.swift` (new) | The form, the gate before upload. |
| `Tests/EarshotCoreTests/WhoamiTests.swift` (new) | whoami decoding, version parsing, `requireCalls`. |
| `Tests/EarshotCoreTests/CallTranscriptModelTests.swift` (new) | Decoding the call examples. |
| `Tests/EarshotCoreTests/CallTranscriptAssemblyTests.swift` (new) | The stored transcript. |
| `Tests/EarshotCoreTests/CallSkipNoticeTests.swift` (new) | The skipped-channel notice. |
| `Tests/EarshotCoreTests/CallRequestKeyTests.swift` (new) | The call's request key and `CallJob.requestKey()` refusals. |
| `Tests/EarshotCoreTests/JobRunnerCallTests.swift` (new) | The runner driving a call. |
| `apps/DESIGN.md` | Already edited by this plan (section 8). |

No existing test file is edited. `JobScript`, `RunnerHarness` and the fakes stay
as they are.

## 4. Interfaces

### 4.1 Models (`EarmarkModels.swift`)

```swift
public enum JobKind { case transcription, summary, call; case unknown(String) }
// "call" <-> .call, in init(rawValue:) and rawValue.

public struct EarmarkTranscript: Sendable, Equatable, Decodable {
    public struct Segment: Sendable, Equatable, Decodable {
        public let start: Double
        public let end: Double
        public let text: String
        /// "near" or "far" on a call; nil on a transcription. Raw and untrusted.
        public let channel: String?
        public init(start: Double, end: Double, text: String, channel: String? = nil)
    }
    // existing: jobID, language, durationSeconds, segments, warnings
    /// A call's "channels" block; nil when absent (every transcription).
    public let channels: CallChannels?
    /// A call's "harmonize" block; nil when absent.
    public let harmonize: HarmonizeReport?
    public init(jobID: JobID? = nil, language: String? = nil, durationSeconds: Double? = nil,
                segments: [Segment], warnings: [String] = [],
                channels: CallChannels? = nil, harmonize: HarmonizeReport? = nil)
}

public enum CallChannelStatus: Sendable, Hashable, Decodable {
    case transcribed, skipped
    case unknown(String)
    public init(rawValue: String)
    public var rawValue: String
}

/// One entry of a call transcript's "channels" block (contract section 15).
public struct CallChannelReport: Sendable, Equatable, Decodable {
    public let status: CallChannelStatus
    public let reason: String?           // untrusted
    public let language: String?
    public let durationSeconds: Double?  // "duration_s"
    public let peakDBFS: Double?         // "peak_dbfs"
    public init(status: CallChannelStatus, reason: String? = nil, language: String? = nil,
                durationSeconds: Double? = nil, peakDBFS: Double? = nil)
}

public struct CallChannels: Sendable, Equatable, Decodable {
    public let near: CallChannelReport?
    public let far: CallChannelReport?
    public init(near: CallChannelReport?, far: CallChannelReport?)
    public subscript(channel: MeetingChannel) -> CallChannelReport? { get }
}

public struct HarmonizeReport: Sendable, Equatable, Decodable {
    public let enabled: Bool?
    public let dropped: Int?
    public init(enabled: Bool?, dropped: Int?)
}
```

`status` is required in `CallChannelReport`; every other member is
`decodeIfPresent`. `CallChannels` reads only the keys `near` and `far`.

### 4.2 whoami and versions (`EarmarkIdentity.swift`)

```swift
/// GET /v1/whoami (contract section 16).
public struct EarmarkIdentity: Sendable, Equatable, Decodable {
    /// The token holder's label; untrusted, nil when absent or not a string.
    public let label: String?
    /// "api_version" as sent; nil when absent or not a string.
    public let apiVersionText: String?
    /// apiVersionText parsed; nil when absent or not a version.
    public var apiVersion: EarmarkAPIVersion? { get }
    public init(label: String?, apiVersionText: String?)
}

public struct EarmarkAPIVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int            // 0 when the text has two parts
    public static let calls = EarmarkAPIVersion(major: 1, minor: 2)
    public init(major: Int, minor: Int, patch: Int = 0)
    /// Two or three parts joined by ".", each 1...6 ASCII digits; nothing else
    /// (no spaces, signs, "v" or other digits). nil otherwise.
    public init?(parsing text: String)
    public var supportsCalls: Bool { self >= .calls }
    /// "major.minor" when patch is 0, else "major.minor.patch".
    public var description: String
}

/// earmark cannot take a call: whoami was 404, or its api_version is missing,
/// not a version, or below 1.2. Nothing was uploaded.
public struct CallsUnsupportedError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The parsed version, nil when unknown. Never raw server text.
    public let serverVersion: EarmarkAPIVersion?
    public init(serverVersion: EarmarkAPIVersion?)
    public var description: String
}
```

`CallsUnsupportedError.description`, exactly:

- known: `earmark at this address speaks API version 1.1. Two-channel calls need version 1.2 or later. Update earmark, then try again.`
  (the version is `serverVersion.description`)
- unknown: `earmark at this address did not say which API version it speaks. Two-channel calls need version 1.2 or later. Update earmark, then try again.`

### 4.3 Client (`EarmarkClient.swift`)

```swift
public struct CallOptions: Sendable, Equatable {
    public var initialPrompt: String?   // raw glossary; trimmed by the client
    public var language: String?        // any case; blank means detect
    /// nil leaves the field out (earmark's default, on); true/false send "true"/"false".
    public var harmonize: Bool?
    public init(initialPrompt: String? = nil, language: String? = nil, harmonize: Bool? = nil)
}

public struct PreparedCallUpload: Sendable, Equatable {
    public let request: HTTPRequest     // POST /v1/calls, body .file(bodyURL)
    public let bodyURL: URL             // the caller deletes it
    public let contentLength: Int64
    public let initialPrompt: String?   // what initial_prompt carries; nil when left out
    public let language: String?        // lowercased; nil when left out
    public let harmonize: Bool?         // nil when left out
    public let promptWasTrimmed: Bool
}

extension EarmarkClient {
    /// GET /v1/whoami. Errors as every other route (401, 404, 503, no response...).
    public func whoami() async throws -> EarmarkIdentity

    /// Returns the server's version when it can take a call. Throws
    /// CallsUnsupportedError for a 404 from whoami, a 200 whose body is not a
    /// JSON object (EarmarkError .unexpectedResponse), a missing or unparsable
    /// api_version, or a version below 1.2. Every other EarmarkError
    /// (401, 503, no response, ...) and CancellationError are rethrown as is.
    public func requireCalls() async throws -> EarmarkAPIVersion

    /// Builds the form and writes it to stagingDirectory. No network. A caller
    /// that sends the request itself must call requireCalls() first.
    public func prepareCallUpload(near: URL, far: URL, options: CallOptions = CallOptions(),
                                  stagingDirectory: URL,
                                  boundary: String = MultipartForm.makeBoundary()) async throws -> PreparedCallUpload

    /// Reads a submit answer (202 {"job_id","status"}), route "POST /v1/calls".
    public func acceptedCallJob(from response: HTTPResponse) throws -> AcceptedJob

    /// Checks the local inputs, then requireCalls(), then prepares, sends and
    /// deletes the staged body (on every path). Returns the accepted job.
    public func submitCall(near: URL, far: URL, options: CallOptions = CallOptions(),
                           stagingDirectory: URL) async throws -> CallSubmission

    /// GET /v1/jobs/{id}/transcript?format=json, requiring a "channels" block:
    /// a 200 without one throws EarmarkError.unexpectedResponse(route:
    /// "GET /v1/jobs/{id}/transcript").
    public func callTranscript(_ id: JobID) async throws -> EarmarkTranscript
}

public struct CallSubmission: Sendable, Equatable {
    public let job: AcceptedJob
    public let serverVersion: EarmarkAPIVersion
    public let promptWasTrimmed: Bool
}
```

The form, in this part order, each only when given:

| Part | Content |
|---|---|
| `initial_prompt` | `InitialPrompt.trim(options.initialPrompt).text`, when non-empty |
| `language` | `WhisperLanguage.normalize(options.language)`, when non-nil |
| `harmonize` | `"true"` or `"false"`, when `options.harmonize` is non-nil |
| `near` | file, filename = `near.lastPathComponent`, content type by extension (`contentType(for:)`) |
| `far` | the same for `far` |

Headers as `prepareTranscriptionUpload`: `Authorization`, `Accept`,
`Content-Type` (the form's), `Content-Length` (bytes written). Timeout
`uploadTimeout`. Staged file name `earmark-call-<UUID>.multipart`.

### 4.4 Request key, spec and state (`RequestKey.swift`, `JobSpec.swift`, `JobStateStore.swift`)

```swift
extension RequestKey {
    /// SHA-256 hex, first 16 digits, of the UTF-8 bytes
    /// "call|<n.name>|<n.size>|<n.mtime>|<f.name>|<f.size>|<f.mtime>|<prompt>|<language>|<harmonize>",
    /// prompt and language "" when nil, harmonize "true" or "false".
    public static func call(near: AudioIdentity, far: AudioIdentity, prompt: String?,
                            language: String?, harmonize: Bool) -> String
}

public struct CallJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let near: URL
    public let far: URL
    public let options: CallOptions
    public let stagingDirectory: URL
    public init(near: URL, far: URL, options: CallOptions = CallOptions(), stagingDirectory: URL)
    public var promptWasTrimmed: Bool { get }
    /// Language normalize (throws unknownLanguage); AudioIdentity of near and far
    /// (fileMissing(field: "near"/"far")); size 0 throws fileEmpty(field: "near"/"far").
    /// Key: RequestKey.call(..., prompt: trimmed text, language: normalized,
    /// harmonize: options.harmonize ?? true).
    public func requestKey() throws -> String
    public func submit(using client: EarmarkClient) async throws -> AcceptedJob  // submitCall(...).job
    public func fetch(_ id: JobID, using client: EarmarkClient) async throws -> EarmarkTranscript  // callTranscript
    public func failure(for output: EarmarkTranscript) -> JobFailure?  // always nil
}

extension MeetingJobStateFile {
    public static let callChannel = "call"   // store: .transcription(channel: callChannel)
}
```

Pinned keys (computed with Python `hashlib.sha256`), for near
`("near_me.flac", 2048, 1795856400)` and far `("far_remote.flac", 4096,
1795856400)`:

| prompt | language | harmonize | key |
|---|---|---|---|
| `Kubernetes, Alex` | `en` | true | `32268771d13c568f` |
| nil | nil | true | `56e7ca110c1ede03` |
| nil | nil | false | `1a41515fba50112e` |

### 4.5 Transcript (`CallTranscript.swift`, `MeetingFolder.swift`)

```swift
extension TranscriptDocument {
    /// transcript.json from a call's merged answer (section 5.3).
    public static func fromCall(title: String, transcript: EarmarkTranscript,
                                nearSpeaker: String, requestedLanguage: String?,
                                generatedAt: String) -> TranscriptDocument

    /// One notice per entry of channels.skipped, in that order. Works on any
    /// transcript.json, the CLI's included.
    public var channelSkipNotices: [ChannelSkipNotice] { get }
}

public struct ChannelSkipNotice: Sendable, Equatable {
    public static let callChannelSilent = "The call channel was silent."
    public static let microphoneSilent = "Your microphone was silent."
    public static let channelSkipped = "A channel was skipped."
    public let channel: String   // as stored
    public let reason: String    // as stored; untrusted, show as text
    /// far -> callChannelSilent, near -> microphoneSilent, else channelSkipped.
    public var message: String { get }
}

extension MeetingFolder {
    /// fromCall with title transcriptTitle() and nearSpeaker
    /// SpeakerLabel.near(userName:). far is REMOTE whatever meeting.json's mode says.
    public func makeCallTranscript(_ transcript: EarmarkTranscript, userName: String?,
                                   requestedLanguage: String?, generatedAt: String) -> TranscriptDocument
}
```

### 4.6 Fixtures (`Tests/Fixtures/call-transcript/`)

Produced by `write_outputs` in `python/transcribe.py` (section 7 has the
command). Each file is the exact bytes below; `.json` files have no trailing
newline, `.md` ends with one blank line as shown (`\n\n` after the last
paragraph).

`both.transcript.json`: the contract's `call-transcript-json` example, title
`Weekly sync`, user name `Alex`, requested language `en`, generated at
`2026-11-30T09:30:00+01:00`:

```json
{
  "schema": 1,
  "title": "Weekly sync",
  "backend": "earmark",
  "model": null,
  "language": "en",
  "languages": {
    "near": "en",
    "far": "en"
  },
  "channels": {
    "transcribed": [
      "near",
      "far"
    ],
    "skipped": {},
    "harmonized_drops": 1,
    "duration_s": {
      "near": 8.4,
      "far": 12.0
    }
  },
  "warnings": [],
  "generated_at": "2026-11-30T09:30:00+01:00",
  "segments": [
    {
      "speaker": "Alex",
      "channel": "near",
      "start": 0.0,
      "end": 4.0,
      "text": "Good morning, everyone.",
      "words": null
    },
    {
      "speaker": "REMOTE",
      "channel": "far",
      "start": 4.2,
      "end": 8.5,
      "text": "So the migration lands on Friday.",
      "words": null
    },
    {
      "speaker": "REMOTE",
      "channel": "far",
      "start": 8.6,
      "end": 12.0,
      "text": "Great, see you then.",
      "words": null
    }
  ]
}
```

`both.transcript.md`:

```text
# Transcript - Weekly sync

_earmark - lang en - generated 2026-11-30T09:30:00+01:00_

**[00:00:00] Alex:** Good morning, everyone.

**[00:00:04] REMOTE:** So the migration lands on Friday.

**[00:00:08] REMOTE:** Great, see you then.

```

`skipped-far.transcript.json`: input is a call transcript with one segment
`{start 0.0, end 4.0, text "Good morning, everyone.", channel "near"}`,
`warnings: []`, `channels.near = {transcribed, null, "en", 8.4, -6.0}`,
`channels.far = {skipped, "silent (peak -91.0 dB)", null, null, -91.0}`,
`harmonize = {enabled: true, dropped: 0}`; title `Weekly sync`, no user name,
no requested language, same `generatedAt`:

```json
{
  "schema": 1,
  "title": "Weekly sync",
  "backend": "earmark",
  "model": null,
  "language": "en",
  "languages": {
    "near": "en"
  },
  "channels": {
    "transcribed": [
      "near"
    ],
    "skipped": {
      "far": "silent (peak -91.0 dB)"
    },
    "harmonized_drops": 0,
    "duration_s": {
      "near": 8.4
    }
  },
  "warnings": [],
  "generated_at": "2026-11-30T09:30:00+01:00",
  "segments": [
    {
      "speaker": "YOU",
      "channel": "near",
      "start": 0.0,
      "end": 4.0,
      "text": "Good morning, everyone.",
      "words": null
    }
  ]
}
```

## 5. Behaviour and edge cases

### 5.1 The version gate

- `submitCall` order: (1) `Task.checkCancellation`; (2) language normalize,
  then near and far each exist and are non-empty (`fileMissing` /
  `fileEmpty` with field `near` or `far`), so a local refusal sends **no
  request at all**; (3) `requireCalls()`; (4) prepare, send, delete the staged
  body (also when the send throws or the answer is an error).
- `requireCalls()`: whoami 404 → `CallsUnsupportedError(serverVersion: nil)`.
  A 200 whose body is not a JSON object → the same. `api_version` missing,
  `null`, not a string (`1.3` as a number), or not parsable (`"abc"`, `"1"`,
  `" 1.3"`, `"v1.3"`, `"1.3.0.1"`) → the same. A parsed version below 1.2 →
  `CallsUnsupportedError(serverVersion: v)`. Comparison is numeric per part:
  `1.10` is above `1.2`; `2.0` is accepted.
- `EarmarkIdentity` decoding is lenient per field: `label` and `api_version`
  are each read as `String` with `try?`, so a wrong type gives nil, not a
  decode error. Only a body that is not a JSON object fails (as
  `unexpectedResponse`, route `GET /v1/whoami`).
- The message never contains server text: it prints only the parsed version's
  digits. The token never appears (the existing redaction applies to every
  `EarmarkError`).
- Every submit asks whoami again, including a resubmit after a lost job; a
  resumed run in `.waiting` or `.done` does not ask (it sends no submit).
- In the runner, `CallsUnsupportedError` is not an `EarmarkError`, so it
  propagates out of `run()`. The saved state stays `.submitting` with the key
  and no job id; it is **not** saved as `.failed`. A later run, after earmark
  is upgraded, submits normally. A transient whoami failure (503, 502, 504, no
  response) is an `EarmarkError` and is retried by the runner's submit
  back-off; 401 is rethrown as in step 04.

### 5.2 Submit details

- `harmonize: nil` sends no field; the request key treats nil as true, the
  server's default, so nil and true give the same key.
- The prompt is trimmed exactly as for a transcription (`InitialPrompt.trim`),
  applied once; earmark applies it to both channels.
- The near and far files are separate parts even when their bytes are equal.
  The same URL for both is not refused (earmark accepts it).
- A 413, 415 or 422 on `POST /v1/calls` ends the runner as
  `.failed(JobFailure(reason: .refused, ...))` with earmark's `detail`
  verbatim, by step 04's existing rule.

### 5.3 Building transcript.json (`fromCall`)

- **Segments.** Each earmark segment becomes `TranscriptSegment(speaker:,
  channel: segment.channel, start:, end:, text: PythonText.strip(text))`.
  Speaker: `near` → `nearSpeaker`, `far` → `SpeakerLabel.remote`, anything
  else or nil → `"?"` (channel kept as given). Segments with empty text are
  kept (the Markdown skips them, as `write_outputs` does). Then a stable sort
  by `start` (the input order is kept for equal starts), which leaves
  earmark's order unchanged when earmark keeps its contract.
- **channels.transcribed:** `near` then `far`, each when its report exists
  and its status is not `.skipped` (`.transcribed` or `.unknown`).
- **channels.skipped:** `near` then `far`, each whose status is `.skipped`,
  mapped to `reason` when non-empty, else `no reason given`.
- **channels.harmonized_drops:** `max(0, harmonize?.dropped ?? 0)`.
- **channels.duration_s:** for each transcribed channel whose
  `durationSeconds` is non-nil, in transcribed order.
- **languages:** for each transcribed channel, its `language ?? ""`.
- **language:** the CLI's rule from `assemble`: `requestedLanguage` if
  non-empty, else `languages["far"]` if non-empty, else the first entry of
  `languages` (even if empty), else `""`.
- **warnings:** earmark's `warnings`, verbatim and in order. Not prefixed
  with a channel (earmark's call warnings are already merged and some name
  their channel).
- **model** nil, **backend** `earmark`, **schema** 1, **generatedAt** and
  **title** as given.
- A transcript with `channels == nil` cannot reach `fromCall` through
  `CallJob` (`callTranscript` refuses it). Called directly, `fromCall` treats
  it as no channel transcribed and none skipped.

### 5.4 State in the meeting folder

- The call's state is `MeetingJobStateFile(folder:, slot:
  .transcription(channel: "call"))`, which writes `jobs.call` in
  `.earmark.json` and leaves any `near` or `far` entry untouched. `clear()`
  removes only `jobs.call`, deleting the file when nothing else is left.
- The CLI reads only `jobs.near` and `jobs.far`, and rewrites the file whole,
  so it keeps `jobs.call`. A CLI run that finishes deletes `.earmark.json`;
  the app's next run then submits the call again (earmark's dedupe answers
  with the same job within its window). Acceptable; step 20 decides which
  route a folder takes.

### 5.5 Notices

- `channelSkipNotices` reads `channels.skipped` of any `TranscriptDocument`,
  so a CLI transcript with a local silence skip also shows it. The message
  is a fixed string per channel; `reason` is carried for display as plain
  text only.

### 5.6 Privacy

No new network destination (only the configured endpoint). No log lines.
Error texts contain no token, transcript text or server label. Test data uses
`earmark.example.invalid`, `Alex` and `test-token-not-real-0001`.

## 6. Tests

Swift Testing, in `EarshotCoreTests`. No sockets, no sleeps: `FakeTransport`,
`FakeClock`, `FakeJobStateStore` (existing, in `Fakes/`). Files in
`RepoFiles.temporaryDirectory()`, removed at the end.

New support:

```swift
// Support/CallScript.swift
enum CallScript {
    static func whoami(_ version: String?, label: String = "alex") -> HTTPResponse   // 200; nil omits api_version
    static func whoamiRaw(_ body: String) -> HTTPResponse                             // 200 with body as given
    static func job(_ id: JobID = TestEnv.jobID, _ status: String, error: String? = nil) -> HTTPResponse  // kind "call"
    /// 200, the contract's call-transcript-json example with job_id replaced by id.
    static func transcript(_ id: JobID = TestEnv.jobID) throws -> HTTPResponse
    /// An earmark that answers whoami 1.3, accepts POST /v1/calls, polls
    /// queued, running, done, serves the example transcript, and deletes.
    /// killAtRequest throws CancellationError once at that 0-based request.
    final class Happy: @unchecked Sendable { init(killAtRequest: Int? = nil); func handle(_: HTTPRequest) throws -> HTTPResponse }
}

// Support/CallHarness.swift
final class CallHarness: @unchecked Sendable {
    let dir: URL; let near: URL; let far: URL; let staging: URL
    let transport: FakeTransport; let clock: FakeClock; let store: FakeJobStateStore
    init(saved: JobState? = nil) throws   // near_me.flac (2048 bytes), far_remote.flac (4096 bytes), mtime 1795856400
    func cleanup()
    func runner(options: CallOptions = CallOptions(), policy: JobRunnerPolicy = JobRunnerPolicy(),
                store: (any JobStateStore)? = nil) -> JobRunner<CallJob>
    func key(_ options: CallOptions = CallOptions()) -> String
    var calls: [String] { get }           // "METHOD /path"
    var stagingFiles: [String] { get }    // contents of staging, [] when absent
}
```

| Acceptance criterion | Tests |
|---|---|
| Submit sends `near`, `far`, and the optional `initial_prompt`, `language` and `harmonize`, as the contract states | `CallSubmitTests.formHasNearAndFarOnly` (no options: parts `["near","far"]`; each part's bytes equal its file; filenames `near_me.flac`, `far_remote.flac`; content type `audio/flac`; request is `POST /v1/calls`; `Content-Length` equals the captured body size; `Authorization` is `Bearer test-token-not-real-0001`). `.formHasEveryOption` (prompt `"  Kubernetes, Alex "`, language `"DE"`, harmonize false: parts `["initial_prompt","language","harmonize","near","far"]` with values `Kubernetes, Alex`, `de`, `false`). `.harmonizeField` (parameterized: nil → no `harmonize` part; true → `"true"`; false → `"false"`). `.stagingIsEmptyAfterSubmit` (after a 202 and after a 422 answer, `stagingFiles == []`). `.acceptedAnswerDecodes` (the `call-accepted` example gives job id `5c8d2b7a1e3f4a6b9c0d2e4f6a8b1c3d`). |
| A call is refused with a plain message before any upload when the server's `api_version` (from `whoami`) is below 1.2 or unknown | `CallSubmitTests.oldServerRefusedBeforeUpload` (whoami `"1.1"`: throws `CallsUnsupportedError(serverVersion: 1.1)`; requests are exactly `["GET /v1/whoami"]`; `stagingFiles == []`; `description` equals the known-version text of 4.2). `.unknownVersionRefusedBeforeUpload` (parameterized over whoami 404, `api_version` missing, `null`, number `1.3`, `"abc"`, and a 200 HTML body: throws with `serverVersion == nil`; no POST; `description` equals the unknown text). `.supportedServerUploads` (parameterized `"1.2"`, `"1.3"`, `"1.10"`, `"2.0"`: requests `["GET /v1/whoami","POST /v1/calls"]`). `.localRefusalSendsNothing` (missing near → `fileMissing(field: "near")`, empty far → `fileEmpty(field: "far")`, language `"xx"` → `unknownLanguage`; zero requests). `WhoamiTests.contractExamplesDecode` (`whoami` → label `operator`, version 1.3; `whoami-person` → `alex`). `.versionParsing` (parameterized valid and invalid texts of 5.1, plus `"１.３"` full-width and `"1.3 "`). `.versionOrdering` (1.2 < 1.3 < 1.10 < 2.0; 1.2.0 == 1.2). `.otherErrorsPassThrough` (whoami 401 → `EarmarkError` `.unauthorized`; 503 → `.unavailable`; no response → `.noResponse`). `.messageHasNoServerText` (api_version `"1.1; drop"` → unknown; description contains neither `;` nor `drop`). |
| The transcript's per-segment `channel`, its `channels` block and its `harmonize` block decode from the contract's examples | `CallTranscriptModelTests.callExampleDecodes` (`call-transcript-json`: channels of segments `["near","far","far"]`; `channels.near` = transcribed, nil reason, `en`, 8.4, -6.0; `channels.far` = transcribed, `en`, 12.0, -12.0; `harmonize` enabled true, dropped 1). `.callJobExampleIsKindCall` (`call-job-done`: `kind == .call`, status done, duration 12.0). `.transcriptionExampleHasNoCallFields` (`transcript-json`: every `channel` nil, `channels` nil, `harmonize` nil). `.skippedChannelDecodes` (a far report `{"status":"skipped","reason":"silent (no signal)","language":null,"duration_s":null,"peak_dbfs":null}`). `.unknownStatusAndFieldsDecode` (status `"partial"` → `.unknown("partial")`; extra keys ignored). `.callTranscriptNeedsChannels` (`client.callTranscript` on the `transcript-json` example throws `EarmarkError` with reason `.unexpectedResponse`). |
| Stored `transcript.json` maps near to the user's label and far to `REMOTE`, and its `channels` block records transcribed, skipped (with earmark's reason) and `harmonized_drops`, in the shape `python/transcribe.py` writes | `CallTranscriptAssemblyTests.contractExampleMatchesCLIWriter` (a meeting folder with `meeting.json` title `Weekly sync`, mode `call`; `makeCallTranscript(example, userName: "Alex", requestedLanguage: "en", generatedAt: "2026-11-30T09:30:00+01:00")`; `writeTranscript`; the written `transcript.json` and `transcript.md` equal `both.transcript.json` and `both.transcript.md` byte for byte). `.skippedFarMatchesCLIWriter` (the 4.6 input, userName nil: equals `skipped-far.transcript.json`). `.nearIsYouWithoutName` (userName `"  "` → near speaker `YOU`). `.farIsRemoteInPersonFolder` (folder mode `in-person`: far speaker still `REMOTE`). `.skipWithoutReason` (skipped far with reason nil → `skipped["far"] == "no reason given"`). `.unknownSegmentChannel` (channel `"both"` → speaker `?`, channel `both`; channel absent → speaker `?`, channel nil). `.languageRule` (requested beats channels; far beats near; near alone; none → `""`). `.warningsAreVerbatim` (`["no speech found on the far channel"]` stored as is). `.segmentsStableByStart` (input starts 1, 0, 1 → order 0, 1, 1 with the two 1s in input order). `.roundTripThroughFolder` (written document read back with `readTranscript()` has the same `channels`). |
| A skipped channel produces a warning the UI can show ("the call channel was silent") | `CallSkipNoticeTests.farSkipped` (one notice, message `The call channel was silent.`, reason `silent (peak -91.0 dB)`). `.nearSkipped` (`Your microphone was silent.`). `.noSkipNoNotice` (contract example → `[]`). `.cliTranscriptNotice` (a CLI-shaped `transcript.json` text with `"skipped": {"far": "silent (peak -80.0 dB)"}` read with `TranscriptDocument(data:)` → the far notice). `.otherChannelIsGeneric` (`"single"` → `A channel was skipped.`). |
| The job runner drives a call job with the same resume, retry and delete behaviour as step 04 | `JobRunnerCallTests.happyCall` (calls `GET /v1/whoami`, `POST /v1/calls`, `GET /v1/jobs/{id}`, `GET /v1/jobs/{id}/transcript`; output has `channels`; state `.done`; `finish` sends one `DELETE` and clears the store). `.resumeWaitingSendsNoUpload` (saved `.waiting` with `key()`: no whoami, no POST; finishes). `.resumeFromMeetingFolder` (real `MeetingJobStateFile` with channel `call`, `.earmark.json` preloaded with a `far` entry; `CallScript.Happy(killAtRequest: 2)` cancels the first poll; `.earmark.json` then has `jobs.call.job_id` and the `far` entry; a second run sends no POST and finishes; after `finish` only the `far` entry is left). `.transientSubmitRetried` (whoami 503 once, then POST 503 once, then success: one job, `retries` reported, clock slept twice). `.lostJobResubmits` (404 on the first poll: a second whoami and POST; `resubmits == 1`). `.failedCallEndsAndDeletes` (job `failed` with error `no speech found on any channel`: `.failed(.failed, cleanup: .deleted)`, saved `.failed`). `.refusedCallFails` (POST 422 `unknown field 'x' ...`: `.failed(reason: .refused, status: 422)`, no DELETE). `.oldServerKeepsSubmitting` (whoami `1.1`: `run()` throws `CallsUnsupportedError`; no POST; store holds `.submitting` with the key and no failure; a second run with whoami `1.3` submits and finishes). `.changedInputsDeleteOldJob` (saved `.waiting` with another key: one DELETE of the old id, then whoami and POST). |
| (added) The call's request key is pinned and covers every input | `CallRequestKeyTests.pinnedKeys` (the three rows of 4.4). `.everyInputChangesKey` (near name, size, mtime; far name, size, mtime; swapping near and far; prompt; language; harmonize false vs true: each differs from the base). `.harmonizeNilEqualsTrue`. `.jobKeyUsesTrimmedPromptAndLanguage` (`CallJob.requestKey()` with prompt `"  Kubernetes, Alex "` and language `"EN"` on the harness files equals `RequestKey.call(..., prompt: "Kubernetes, Alex", language: "en", harmonize: true)`). `.jobKeyRefusals` (missing near, empty far, unknown language: the errors of 4.4, nothing written to the store). |
| (added) No existing behaviour changes | The existing suite passes unchanged (`make check`); `EarmarkModelsTests` still sees `JobKind(rawValue: "diarization") == .unknown("diarization")`. |

## 7. Verification

In the sandbox:

```sh
make check
swift test --package-path apps/EarshotCore --filter 'Call|Whoami'
git diff --name-only apps...HEAD   # only apps/EarshotCore/**, apps/DESIGN.md, apps/steps/08-two-channel-calls.md
grep -rn "import " apps/EarshotCore/Sources/EarshotCore/EarmarkIdentity.swift apps/EarshotCore/Sources/EarshotCore/CallTranscript.swift
```

To reproduce the fixtures of 4.6 from the CLI's writer (both must match the
committed files byte for byte; adjust the segments and `meta` for the
skipped-far case as 4.6 describes):

```sh
D=$(mktemp -d) && printf '{"title": "Weekly sync", "mode": "call"}\n' > "$D/meeting.json"
python3 -I -c '
import sys, types; sys.path.insert(0, "python"); import transcribe
args = types.SimpleNamespace(meeting_dir=sys.argv[1], file=None)
segs = [
 {"speaker":"Alex","channel":"near","start":0.0,"end":4.0,"text":"Good morning, everyone.","words":None},
 {"speaker":"REMOTE","channel":"far","start":4.2,"end":8.5,"text":"So the migration lands on Friday.","words":None},
 {"speaker":"REMOTE","channel":"far","start":8.6,"end":12.0,"text":"Great, see you then.","words":None}]
meta = {"language":"en","languages":{"near":"en","far":"en"},
 "channels":{"transcribed":["near","far"],"skipped":{},"harmonized_drops":1,"duration_s":{"near":8.4,"far":12.0}},
 "warnings":[],"generated_at":"2026-11-30T09:30:00+01:00"}
transcribe.write_outputs(args, segs, meta)' "$D"
cmp "$D/transcript.json" apps/EarshotCore/Tests/Fixtures/call-transcript/both.transcript.json
cmp "$D/transcript.md" apps/EarshotCore/Tests/Fixtures/call-transcript/both.transcript.md
```

The verifier also checks by reading: no `print`/log of transcript text or
labels; `CallsUnsupportedError.description` uses only the parsed version;
nothing under `bin/`, `python/`, `tests/`, `etc/`, `install.sh` or
`.github/` changed.

CI's macOS job: `make check-apple` builds both apps against the changed
EarshotCore. This step adds no app-layer code; the job proves only that the
new public API compiles with Xcode 26's compiler and that no app code switched
exhaustively over `JobKind` (none does today).

On a device: nothing in this step. A real call against a live earmark is
exercised by step 20 and checked at gate G5.

## 8. Deviations

- **`apps/DESIGN.md` 4.1** said the contract is version 1.1; it is 1.3 (gates G1
  and G2). Corrected. A sentence was added: before uploading a call the apps
  call whoami and refuse on 404, a missing or unparsable `api_version`, or one
  below 1.2.
- **`apps/DESIGN.md` 4.2** gains two paragraphs: the call job's state is
  `jobs.call` in `.earmark.json`, with the request key of 4.4; and how a
  call's `transcript.json` is built from earmark's answer (5.3), with the two
  notice texts. The CLI has no call route, so "the shape python/transcribe.py
  writes" is met by the same `channels` block filled from earmark's answer,
  pinned by fixtures that `write_outputs` produces.
- **Warnings are not channel-prefixed** for a call, unlike the CLI's
  per-channel jobs, because earmark returns them already merged.
- **The refusal is a new error type** (`CallsUnsupportedError`), not an
  `EarmarkRequestError` case, because that type means "refused before anything
  was sent", and whoami was sent.
- **The notice is derived from the stored document** (`channelSkipNotices`),
  not returned only by the submit, so the library (step 20, "shows the warning
  on the meeting") and CLI-written transcripts get it too.

## 9. Out of scope

- Choosing the route for a folder (call with both channels → `/v1/calls`,
  in-person or a missing channel → `/v1/transcriptions`), settings wiring,
  status display and notifications: step 20.
- The connection check and its `GET /v1/jobs/<random id>` fallback for
  servers older than 1.2, and caching whoami's label and version: step 09.
  This step only adds `whoami()` and `EarmarkAPIVersion`, which step 09 reuses.
- Deleting orphaned per-channel CLI jobs (`jobs.near`, `jobs.far`) when a
  folder moves to the call route: step 20.
- Any harmonize rule on the device (earmark runs it; DESIGN decision 12).
- Background upload of a call (`prepareCallUpload` exists for it; no caller
  yet).
