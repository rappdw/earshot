# Step 03: earmark client: summaries

No operator decision is needed for this step. `apps/DESIGN.md` section 4.1 gains
one clarifying bullet (section 8 below).

## 1. Outcome

`EarmarkClient` can queue a summary with `POST /v1/summaries` and fetch it with
`GET /v1/jobs/{id}/summary`, per contract sections 3, 7 and 8. The request body
is JSON with exactly `transcript` and `instructions`, both sent unaltered. The
default instructions, `SummaryInstructions.default`, are the text of
`SYSTEM_PROMPT` in `python/summarize.py`. A committed reference fixture,
regenerated and checked from Python in `make lint`, keeps the two the same. On
the device, the client refuses blank instructions, instructions over 20000 code
points and a blank transcript before it sends anything. The fetched summary
decodes into `EarmarkSummary` (`model`, `text` verbatim, `warnings`). A failed
or skipped summary job, and the summary-specific submit refusals, map to a
`SummaryFailureReason` (does not fit, cut off, not configured, transcript too
long, other). Each reason has a one-line message and hint for the user. A 503
on submit whose `detail` says summaries are not configured throws an
`EarmarkError` with the new reason `.summariesNotConfigured`. The client still
does no polling and no retrying; that is step 04.

## 2. Findings

Probes ran in a scratch package with `Swift version 6.0.3` on
`aarch64-unknown-linux-gnu`, and with Python 3.13 (`python3 -I`) against
`python/summarize.py` and `python/earmark.py`.

- **The reference.** `summarize_earmark` sends `SYSTEM_PROMPT` as
  `instructions` and the transcript text as is. It refuses instructions longer
  than `earmark.INSTRUCTIONS_MAX_CHARS` (20000, by `len`, so code points)
  before submitting. `Client.submit_summary` POSTs
  `json.dumps({"transcript", "instructions"})` with
  `Content-Type: application/json`, `Accept: application/json` and the bearer
  token, accepts 200, 201 and 202, and requires a `job_id`. `summary(job_id)`
  GETs `/v1/jobs/{id}/summary` and accepts 200 only. The request timeout is the
  client default of 60 s.
- **`SYSTEM_PROMPT`** is 845 code points, all ASCII, with 7 `\n` (two of them
  back to back before "Use only"). It contains two spaces before each
  parenthesis (`## Summary  (2-4 sentences)`) and the quoted `'_None._'`. A
  Swift literal is easy to get subtly wrong, so the parity check compares
  scalars against a Python-generated fixture rather than trusting a hand copy.
- **`_FAIL_HINTS` prefixes**, in order:
  `the transcript and instructions do not fit the model's context`,
  `the summary was cut off`, `summaries are not configured`. `_fail_hint`
  matches with `prefix in error`: a case-sensitive **substring** test, first
  match wins, `""` for none. The third prefix matches both the worker's job
  error (`summaries are not configured on the worker (EARMARK_LLM_BACKEND is
  none)`) and the 503 `detail` (`summaries are not configured on this server
  (EARMARK_LLM_BACKEND)`). The reference also runs the 503 submit error through
  `_fail_hint`, so it decides "not configured" by the detail text and not by
  the status. Python's hints are written for the operator (environment variable
  names, "on the Spark"). The apps are also used by family members, so this
  step writes its own user hints and checks only the prefixes for parity.
- **Not every 503 means "off".** Contract section 10 also lists
  `the job store is unavailable; try again shortly` (503, `Retry-After: 5`),
  and a TLS proxy in front of earmark can answer 503 with an HTML body. Mapping
  every 503 on submit to "not set up" would tell the user summaries are off
  when earmark is only busy or down, and step 04 would not retry. So the plan
  maps only a 503 whose detail contains `summaries are not configured`, as the
  reference does (section 8, Deviations).
- **Swift `String.contains` compares Characters.** Probed:
  `"e\u{301}x".contains("e")` is `false` and `"ex".contains("e")` is `true`.
  Python's `in` compares code points. Do the prefix match on UTF-8 bytes
  (`Array(s.utf8)` window search) so it is exactly Python's substring test.
- **JSON encoding on Linux Foundation.** `JSONEncoder` with
  `outputFormatting = [.sortedKeys, .withoutEscapingSlashes]` encoding a struct
  `{transcript, instructions}` holding `e\u{301} \u{e9} a/b \u{2028} \u{0}
  \u{1f} "q" \ \t\n\r 😀 👍🏽 日 \u{85} \u{feff} \u{200b}`:
  - writes non-ASCII as raw UTF-8, escapes `"`, `\`, `\t`, `\n`, `\r`, and
    every C0 control as `\u00XX` (NUL as `\u0000`), leaves U+2028 and U+0085
    raw, and (with `.withoutEscapingSlashes`) writes `/` unescaped. Without
    that option `/` is `\/`, which is valid JSON but noisier.
  - adds no normalisation: decoding the bytes with `JSONDecoder` and with
    `JSONSerialization` gives back the same `unicodeScalars` array.
  - Python's `json.load` reads the same bytes back to a string equal to the
    original code points. So earmark, a Python service, receives the text
    unaltered.
  - Key order follows `.sortedKeys` (`instructions`, then `transcript`). Order
    does not matter to earmark. Sorted keys make the bytes deterministic for
    tests.
- **Counting.** `"e\u{301}" * 3` has `count` 3, `unicodeScalars.count` 6 and
  `utf16.count` 6. The 20000 cap is in code points (contract section 3), so
  count `unicodeScalars`. 😀 is one scalar and two UTF-16 units, so a cap
  measured in UTF-16 would wrongly refuse 20000 emoji.
- **Swift 6.0 globals.** `public static let \`default\`: String` and
  `public static let prefixes: [(prefix: String, reason: R)]` with `R`
  `Sendable` compile in Swift 6 mode with no concurrency diagnostics.
- **Existing code** (step 02, as merged). `EarmarkClient`'s helpers
  (`baseHeaders`, `send`, `httpError`, `decode`, `request`) are `private`, so
  the summary methods go in `EarmarkClient.swift` itself. `EarmarkError.Reason`
  has no `@frozen`, and no source or test file switches on it exhaustively. The
  existing `reasonsAreDistinct` test lists the cases in an array, so adding a
  case breaks nothing. `EarmarkRequestError` is likewise never switched on
  exhaustively. `FakeTransport` captures `.bytes` bodies as sent.
  `ContractExamples.data("summary")`, `"summary-accepted"` and `"summary-error"`
  read the section 12 blocks. `InitialPrompt.isPythonWhitespace` (internal) is
  the 29-scalar table of Python's `str.isspace`.
- **earmark's blank test** cannot be read from here (earmark's source is not in
  this sandbox). The contract says "non-blank strings ... neither is stripped".
  The plan treats a string as blank when it is empty or every scalar is Python
  whitespace, which is what `not s.strip()` gives. If earmark is stricter, it
  answers 422 and nothing is lost.
- **Not checked here:** anything under Xcode. CI's `apple` job runs the
  package tests with Xcode 26's Foundation, which proves Apple's `JSONEncoder`
  output round-trips the same way.

## 3. Files

Create, under `apps/EarshotCore/Sources/EarshotCore/`:

| File | Purpose |
|---|---|
| `SummaryInstructions.swift` | `SummaryInstructions.default` (the text of `SYSTEM_PROMPT`) and `maxCharacters` (20000). |
| `SummaryFailure.swift` | `SummaryFailureReason` (reasons, messages, hints, the section 8 prefixes, `classify`) and `SummaryFailure` (from a job or a submit error). |

Change:

| File | Change |
|---|---|
| `Sources/EarshotCore/EarmarkClient.swift` | Add `submitSummary(transcript:instructions:)` and `summary(_:)` under `// MARK: Summaries`, and a private `SummaryRequestBody` Encodable. Existing methods unchanged. |
| `Sources/EarshotCore/EarmarkModels.swift` | Add `EarmarkSummary`. |
| `Sources/EarshotCore/EarmarkError.swift` | Add `Reason.summariesNotConfigured`. Nothing else changes. |
| `Sources/EarshotCore/EarmarkRequestError.swift` | Add `emptyTranscript`, `emptyInstructions`, `instructionsTooLong(characters:limit:)`. |
| `Makefile` | One line in `lint` after the trim_prompt line (section 4.6). |
| `apps/DESIGN.md` | Section 4.1, one bullet (section 8). Already made by the planner. |

Create, test side:

| File | Purpose |
|---|---|
| `apps/ci/summary_reference.py` | Writes (`--write`) or checks (`--check`, the default) the reference fixture from `python/summarize.py` and `python/earmark.py`. |
| `apps/EarshotCore/Tests/Fixtures/summary-reference.json` | Generated by the script, never edited by hand. |
| `Tests/EarshotCoreTests/Support/SummaryReference.swift` | Loads the fixture. |
| `Tests/EarshotCoreTests/SummaryInstructionsTests.swift` | Default text and prefixes match Python; the cap. |
| `Tests/EarshotCoreTests/SummarySubmitTests.swift` | The request, local refusals, submit errors. |
| `Tests/EarshotCoreTests/SummaryFetchTests.swift` | Decoding and fetching the summary, its errors. |
| `Tests/EarshotCoreTests/SummaryFailureTests.swift` | Job error and submit error to reason, messages and hints. |

Do not edit existing test files, fakes, `Package.swift`, `apps/ci/check-core.sh`,
`apps/ci/check-apple.sh`, `apps/ci/ci.yml`, `apps/ci/trim_prompt_cases.py` or
anything under `.github/`, `bin/`, `python/`, `tests/`. No host action is
needed.

## 4. Interfaces

All public types are `Sendable`. Only Foundation is imported.

### 4.1 SummaryInstructions

```swift
public enum SummaryInstructions {
    /// Contract section 3: instructions are at most 20000 code points.
    public static let maxCharacters = 20_000
    /// The text of SYSTEM_PROMPT in python/summarize.py, scalar for scalar.
    public static let `default`: String
}
```

Write the literal as concatenated pieces that mirror the Python source line by
line, with `\n` where Python has `\n`. Copy from
`summary-reference.json`'s `system_prompt` after running the script with
`--write`, and let `SummaryInstructionsTests.defaultMatchesPython` prove it.

### 4.2 EarmarkSummary

```swift
/// GET /v1/jobs/{id}/summary (contract section 7).
public struct EarmarkSummary: Sendable, Equatable, Decodable {
    public let jobID: JobID?       // "job_id"; optional; an invalid id fails decoding
    public let model: String?      // "model"; nil when absent or null
    public let text: String        // "text", required; verbatim, untrusted Markdown, never trimmed
    public let warnings: [String]  // absent or null gives []
    public init(jobID: JobID? = nil, model: String? = nil, text: String, warnings: [String] = [])
}
```

Unknown fields are ignored. A wrong type on a known field, or a missing or null
`text`, fails decoding, so the client throws `unexpectedResponse`.

### 4.3 EarmarkClient additions

```swift
extension EarmarkClient {   // written inside EarmarkClient.swift's struct body or an extension in that file
    /// POST /v1/summaries. Refuses on the device, before sending, with
    /// EarmarkRequestError: .emptyInstructions, .instructionsTooLong,
    /// .emptyTranscript (in that order of checks).
    public func submitSummary(transcript: String,
                              instructions: String = SummaryInstructions.default) async throws -> AcceptedJob
    /// GET /v1/jobs/{id}/summary.
    public func summary(_ id: JobID) async throws -> EarmarkSummary
}
```

| Call | Method and path (after the prefix) | Accepted statuses | Timeout | Route template |
|---|---|---|---|---|
| submit summary | `POST /v1/summaries` | 200, 201, 202 | `requestTimeout` | `POST /v1/summaries` |
| summary | `GET /v1/jobs/{id}/summary` | 200 | `requestTimeout` | `GET /v1/jobs/{id}/summary` |

Headers, in this order: `Authorization: Bearer <token>`, `Accept:
application/json` (from `baseHeaders()`); submit adds `Content-Type:
application/json` (exactly that, no charset parameter, as Python sends). No
`Content-Length` is set for a `.bytes` body (the transport sets it). The body
is `.bytes(data)`, where `data` is `JSONEncoder` output with
`outputFormatting = [.sortedKeys, .withoutEscapingSlashes]` of:

```swift
private struct SummaryRequestBody: Encodable {
    let transcript: String
    let instructions: String
}
```

### 4.4 EarmarkError and EarmarkRequestError additions

```swift
extension EarmarkError.Reason {
    // new case in the existing enum:
    case summariesNotConfigured   // 503 on POST /v1/summaries whose detail says summaries are not configured
}

public enum EarmarkRequestError {   // existing; new cases
    case emptyTranscript                                  // empty or only Python whitespace
    case emptyInstructions                                // same test
    case instructionsTooLong(characters: Int, limit: Int) // code points; limit is SummaryInstructions.maxCharacters
}
```

`retryAfter` stays nil for `.summariesNotConfigured`. `description` is
unchanged (`HTTP 503: <detail>`).

### 4.5 SummaryFailureReason and SummaryFailure

```swift
public enum SummaryFailureReason: Sendable, Equatable, CaseIterable {
    case doesNotFit          // section 8: "the transcript and instructions do not fit the model's context"
    case cutOff              // section 8: "the summary was cut off"
    case notConfigured       // section 8 worker text, or the 503 on submit
    case transcriptTooLong   // submit: 413, or 422 whose detail starts "transcript is too long"
    case other               // anything else

    /// Section 8 texts in match order: Python's _FAIL_HINTS prefixes.
    public static let jobErrorPatterns: [(text: String, reason: SummaryFailureReason)]
    /// The first pattern whose text occurs in `error` (case-sensitive,
    /// compared as UTF-8 bytes, like Python's `in`); .other for nil, empty or
    /// no match.
    public static func classify(jobError error: String?) -> SummaryFailureReason

    /// One line: what happened.
    public var message: String
    /// One line: what the user can do.
    public var hint: String
}

/// Why a summary did not arrive. Thrown by later steps; built here.
public struct SummaryFailure: Error, Sendable, Equatable {
    public let reason: SummaryFailureReason
    /// earmark's own text, verbatim and untrusted: the job's `error`, or the
    /// job's status when `error` is null, or the EarmarkError's detail.
    public let detail: String
    public init(reason: SummaryFailureReason, detail: String)
    /// nil unless job.status is .failed or .skipped.
    public init?(job: EarmarkJob)
    /// .notConfigured for reason .summariesNotConfigured; .transcriptTooLong
    /// for status 413, or 422 whose detail starts with "transcript is too long";
    /// nil for any other error (the caller handles it as a plain EarmarkError).
    public init?(submitError: EarmarkError)
}
```

`jobErrorPatterns`, exactly:

| text | reason |
|---|---|
| `the transcript and instructions do not fit the model's context` | `.doesNotFit` |
| `the summary was cut off` | `.cutOff` |
| `summaries are not configured` | `.notConfigured` |

Messages and hints, exactly (plain, no em-dashes, US spelling to match the
Summarize button):

| reason | message | hint |
|---|---|---|
| `.doesNotFit` | `This meeting is too long for the summary model.` | `Ask the person who runs earmark to give the model a larger context.` |
| `.cutOff` | `The summary was cut off before the model finished.` | `Ask the person who runs earmark to raise the summary length limit, then tap Summarize again.` |
| `.notConfigured` | `Summaries are not set up on earmark.` | `Ask the person who runs earmark to set up a summary model.` |
| `.transcriptTooLong` | `This transcript is longer than earmark accepts for a summary.` | `Ask the person who runs earmark to raise its transcript limit.` |
| `.other` | `The summary failed.` | `Tap Summarize to try again. If it keeps failing, tell the person who runs earmark.` |

### 4.6 Reference fixture and its check

`apps/EarshotCore/Tests/Fixtures/summary-reference.json`, written by
`json.dumps(obj, ensure_ascii=True, indent=1, sort_keys=True) + "\n"`:

```json
{
 "fail_prefixes": ["...", "...", "..."],
 "instructions_max_chars": 20000,
 "system_prompt": "You are a meeting-notes assistant. ..."
}
```

`fail_prefixes` is `[p for p, _ in summarize._FAIL_HINTS]`,
`instructions_max_chars` is `earmark.INSTRUCTIONS_MAX_CHARS` and
`system_prompt` is `summarize.SYSTEM_PROMPT`.

`apps/ci/summary_reference.py`, stdlib only, run as `python3 -I`, shaped like
`apps/ci/trim_prompt_cases.py`: inserts `Path(__file__).resolve().parents[2] /
"python"` at the front of `sys.path`, imports `summarize` and `earmark`,
`--write` writes the file (creating `Tests/Fixtures` if needed), `--check` (the
default) compares the file's text with a fresh render and on a difference
prints
`summary-reference.json is out of date; run python3 -I apps/ci/summary_reference.py --write`
and exits 1. Unknown arguments print usage to stderr and exit 2.

`Makefile`, in `lint`, directly after the trim_prompt line:

```make
	@python3 -I apps/ci/summary_reference.py --check && echo "summary reference matches python/summarize.py"
```

Test support:

```swift
enum SummaryReference {
    struct Contents: Decodable {
        let failPrefixes: [String]          // "fail_prefixes"
        let instructionsMaxChars: Int       // "instructions_max_chars"
        let systemPrompt: String            // "system_prompt"
    }
    /// Decodes RepoFiles.fixtures/summary-reference.json.
    static func load() throws -> Contents
}
```

## 5. Behaviour and edge cases

- **Order inside `submitSummary`:** `try Task.checkCancellation()`; if
  `instructions` is blank throw `.emptyInstructions`; if
  `instructions.unicodeScalars.count > SummaryInstructions.maxCharacters`
  throw `.instructionsTooLong(characters: count, limit: 20000)`; if
  `transcript` is blank throw `.emptyTranscript`; encode the body; send through
  the existing `send(_:)` (so cancellation, `EarmarkError` pass-through and
  token redaction behave as for transcriptions). Nothing is sent when any check
  fails.
- **Blank** means empty, or every scalar satisfies
  `InitialPrompt.isPythonWhitespace`. Nothing is stripped from what is sent:
  `"  text \n"` goes out as `"  text \n"`.
- **Exactly 20000 code points is accepted**; 20001 is refused. Count scalars,
  never `count` (Characters) or `utf16.count`.
- **No transcript cap on the device.** The server's
  `EARMARK_LLM_MAX_TRANSCRIPT_CHARS` is the operator's setting (400000 by
  default); earmark's 422 names it, and `SummaryFailure(submitError:)` maps it.
- **Unaltered.** The transcript and instructions are not trimmed, normalised,
  re-encoded or escaped beyond JSON's own escaping. The test compares scalars
  after decoding the sent bytes.
- **Submit answers.** 200, 201 or 202 decode as `AcceptedJob`; a bad body is
  `unexpectedResponse(response, route: "POST /v1/summaries")`. Any other status
  builds `httpError(response)` (redacting the token). Then, only when the
  status is 503 and that error's `detail` contains `summaries are not
  configured` (UTF-8 byte search, case-sensitive), throw
  `EarmarkError(status: 503, detail: <that detail>, reason:
  .summariesNotConfigured)`; otherwise throw the error as built (a 503 job
  store answer stays `.unavailable(retryAfter: 5)` for step 04 to retry).
- **Summary fetch answers.** 200 decodes as `EarmarkSummary`. 404, 409 (not
  ready, failed, skipped, or a transcription job), 410 and 500 throw through
  the existing reason mapping. The client does not interpret the 409 detail.
- **`text` is carried verbatim**, including leading and trailing whitespace,
  `\r\n`, HTML, links and an empty string. Whether a blank summary counts as a
  failure (Python says yes) is decided by the runner in step 04.
- **Classification** looks only at earmark's `error` text, never at `stage`.
  First match in `jobErrorPatterns` order wins. A text such as
  `worker: the summary was cut off at 4096 tokens` is `.cutOff` (substring, as
  in Python); `The summary was cut off` (capital T) is `.other`; nil and `""`
  are `.other`.
- **`SummaryFailure(job:)`** returns nil for `.done`, `.queued`, `.running` and
  `.unknown` statuses. For `.failed` and `.skipped` it classifies `job.error`;
  `detail` is `job.error` when non-nil, otherwise `job.status.rawValue`
  (Python's `view.get("error") or view.get("status")`).
- **`SummaryFailure(submitError:)`** looks at `reason` and `status`, never
  re-parses the body. A 422 whose detail is `instructions is too long ...`
  cannot happen (the device refuses first) and returns nil like any other 422.
- **Untrusted text.** `detail`, `error`, `text`, `model` and `warnings` are
  stored as `String` and never interpreted. `message` and `hint` are fixed
  strings that never embed earmark's text. No logging anywhere in this step.
- **No polling, retrying, resubmitting or deleting** in the client. Resubmitting
  the same request is safe within earmark's dedupe window (contract section 3).

## 6. Tests

Swift Testing, `import EarshotCore` (not `@testable`). Every network test uses
its own `FakeTransport` and `TestEnv.client`. No sockets, no sleeps. The fake
token is `TestEnv.tokenText`; the host is `earmark.example.invalid`. Compare
strings by `Array(x.unicodeScalars)` wherever "unaltered" or "same text" is the
claim, never by `==` alone.

| Acceptance criterion | Tests |
|---|---|
| Submit sends JSON with exactly `transcript` and `instructions`, unaltered | `SummarySubmitTests.bodyHasExactlyTwoFields` (parse `sent[0].body` with `JSONSerialization` as `[String: Any]`: keys exactly `{"transcript", "instructions"}`, both `String`); `transcriptAndInstructionsAreUnaltered` (a transcript with leading and trailing spaces and `\n`, `\r\n`, `\u{0}`, `\u{1f}`, `e\u{301}` next to `\u{e9}`, U+2028, U+0085, U+FEFF, U+200B, 😀, 👍🏽, `/`, `"`, `\`, `<script>`, `[x](javascript:y)`, and custom instructions with the same mix: decoded scalars equal the inputs'); `largeTranscriptIsUnaltered` (400000 scalars mixing ASCII and 日, round-trips); `defaultInstructionsAreSent` (no `instructions` argument: sent value's scalars equal `SummaryInstructions.default`'s); `requestIsPostToSummaries` (method `.post`, URL `https://earmark.example.invalid/v1/summaries`, headers exactly `Authorization`, `Accept`, `Content-Type` in that order with `Content-Type: application/json`, body is `.bytes`, timeout `requestTimeout`); `prefixIsKept` (endpoint `https://earmark.example.invalid/earmark/` gives `/earmark/v1/summaries` and `/earmark/v1/jobs/<id>/summary`); `acceptedAnswerDecodes` (the `summary-accepted` example gives job id `7b1e4d9a2c3f4e5a8b6c0d1e2f3a4b5c`, status `.queued`; 200 and 201 also accepted); `acceptedWithBadBodyIsUnexpected` (202 with `{}` and with `{"job_id": "../x"}`: reason `.unexpectedResponse`, detail names `POST /v1/summaries`). |
| Default instructions are the same text as `SYSTEM_PROMPT`; a test fails if the two drift | `SummaryInstructionsTests.defaultMatchesPython` (scalars equal `SummaryReference.load().systemPrompt`; on failure, report the first differing scalar index); `fixtureIsNotVacuous` (system prompt longer than 500 scalars, contains `## Action Items`); `capMatchesPython` (`maxCharacters == instructionsMaxChars == 20000`); `defaultFitsTheCap`. Python side: `make lint` runs `summary_reference.py --check`, which fails when `python/summarize.py` changes and the fixture is not regenerated. Together, a change on either side fails `make check`. |
| Instructions over 20000 characters are refused before any request | `SummarySubmitTests.instructionsOverCapAreRefused` (20001 ASCII: throws `.instructionsTooLong(characters: 20001, limit: 20000)`, `transport.sent.isEmpty`); `instructionsAtCapAreSent` (20000 ASCII: one request sent); `capCountsScalarsNotCharacters` (20000 copies of `e\u{301}`, 20000 Characters but 40000 scalars: refused with `characters: 40000`, nothing sent); `capDoesNotCountUTF16` (20000 copies of 😀: sent). |
| Blank input refused before any request (own) | `SummarySubmitTests.blankInstructionsAreRefused` (`""`, `" \n\t"`, `"\u{a0}\u{3000}"`: `.emptyInstructions`, nothing sent); `blankTranscriptIsRefused` (`""`, `"\u{1c}\u{85} "`: `.emptyTranscript`, nothing sent); `zeroWidthSpaceIsNotBlank` (transcript `"\u{200b}"` is sent: U+200B is not Python whitespace); `checksRunInOrder` (blank instructions and blank transcript together: `.emptyInstructions`); `cancelledBeforeSendSendsNothing` (cancelled task: `CancellationError`, nothing sent). |
| The summary result exposes `model`, `text` and `warnings`; `text` verbatim | `SummaryFetchTests.decodesContractExample` (the `summary` example: job id, `model == "example-model"`, `text` scalars equal `"## Decisions\n\n- Ship the roadmap in March.\n"` including the trailing newline, `warnings == []`); `textIsVerbatim` (a body whose `text` is `"  \r\n<b>x</b> [a](http://192.0.2.1) \u{e9}e\u{301}\n\n"`: scalars equal, nothing trimmed); `emptyTextDecodes` (`""`); `warningsAreKept` (`["w1", "w2"]` in order); `missingOptionalFields` (no `job_id`, no `model`, `warnings` null: nil, nil, `[]`); `ignoresUnknownFields` (extra top-level fields including a nested object); `missingOrNullTextIsUnexpected` and `wrongTypeIsUnexpected` (`"model": 3`), through the client: `.unexpectedResponse` naming `GET /v1/jobs/{id}/summary`; `summaryRequestsTheSummaryRoute` (GET, path `/v1/jobs/<id>/summary`, no query, timeout `requestTimeout`); `summaryExamplesArePresent` (`summary-accepted`, `summary-error`, `summary` all found). |
| Fetch errors map like other routes (own) | `SummaryFetchTests.contractErrorExampleIsConflict` (409 with the `summary-error` example: `.conflict`, detail kept); `httpErrorsThrowEarmarkError` (409 `this job is a transcription; fetch its transcript from /v1/jobs/{job_id}/transcript`: `.conflict`; 410 `this job was deleted; its summary is gone`: `.gone`; 404: `.notFound`; 500 `the summary of this job is unreadable; send the transcript again`: `.other(status: 500)`); `transportFailureIsNoResponse`. |
| A failed summary job's `error` maps to a typed reason for each section 8 prefix, each with a one-line hint, and to a generic reason otherwise | `SummaryFailureTests.classifiesEachContractText` (the three full texts from contract section 8, the worker text in full: `.doesNotFit`, `.cutOff`, `.notConfigured`); `classifiesPythonPrefixes` (each of `SummaryReference.load().failPrefixes` in order maps to `[.doesNotFit, .cutOff, .notConfigured]`, and `jobErrorPatterns.map(\.text) == failPrefixes`, so drift in `_FAIL_HINTS` fails); `matchesAsSubstringLikePython` (`worker: the summary was cut off at 4096 tokens`: `.cutOff`); `isCaseSensitive` (`The summary was cut off`: `.other`); `firstPatternWins` (a text holding the cut-off text before the does-not-fit text: `.doesNotFit`); `combiningMarkAfterMatchStillMatches` (`the summary was cut off\u{301}`: `.cutOff`, the byte search; Character-based `contains` would miss it); `otherForUnknownNilAndEmpty` (`model server timed out`, nil, `""`: `.other`); `everyReasonHasOneLineMessageAndHint` (for each of `allCases`: both non-empty, no `\n` or `\r`, no U+2014 or U+2013, distinct messages); `hintsAreExact` (the table in section 4.5, verbatim); `failureFromFailedJob` (`EarmarkJob(kind: .summary, status: .failed, error: <does-not-fit text>)`: reason `.doesNotFit`, detail scalars equal the error); `failureFromSkippedJobWithoutError` (`.skipped`, error nil: `.other`, detail `"skipped"`); `noFailureForOtherStatuses` (`.done`, `.queued`, `.running`, `.unknown("paused")`: nil). |
| 503 on submit maps to "summaries are not set up on earmark" | `SummarySubmitTests.notConfiguredIs503Reason` (503 with the contract's `summaries are not configured on this server (EARMARK_LLM_BACKEND)`: `EarmarkError` with status 503, reason `.summariesNotConfigured`, detail kept, `retryAfter == nil`); `SummaryFailureTests.notConfiguredSubmitMapsToReason` (`SummaryFailure(submitError:)` of that error: `.notConfigured`, whose `message` is `Summaries are not set up on earmark.`). |
| Other 503s stay transient (own) | `SummarySubmitTests.jobStore503StaysUnavailable` (503 `the job store is unavailable; try again shortly` with `Retry-After: 5`: `.unavailable(retryAfter: 5)`); `proxy503StaysUnavailable` (503 HTML body, no header: `.unavailable(retryAfter: nil)`); `SummaryFailureTests.unavailableSubmitIsNotASummaryFailure` (nil). |
| Transcript over the server's cap (own) | `SummaryFailureTests.serverTranscriptCapIsTooLong` (422 `transcript is too long (at most 400000 characters on this server; EARMARK_LLM_MAX_TRANSCRIPT_CHARS)` and 413 with the contract's summary 413 text: `.transcriptTooLong`); `otherSubmitErrorsAreNil` (401, 415, 422 `unknown field 'x' (allowed: transcript, instructions)`, no response: nil). |
| New reason is distinct (own) | `SummaryFailureTests.summariesNotConfiguredIsDistinct` (`.summariesNotConfigured` differs from every existing reason, `.unavailable(retryAfter: nil)` included). |
| Token on both new routes, and in no error (own) | `SummarySubmitTests.bothRoutesSendBearerOnce` (exactly one `authorization` field, `Bearer test-token-not-real-0001`, and `Accept: application/json`); `notConfiguredDetailIsRedacted` (503 whose detail is `summaries are not configured; token test-token-not-real-0001`: reason `.summariesNotConfigured`, token absent from `detail`, `description`, `String(reflecting:)` and `dump`). |
| Existing tests pass unchanged (own) | The whole suite; the verifier checks no existing test file is modified. |

The only fake is the existing `FakeTransport`. `SummaryReference` is a helper in
`Tests/EarshotCoreTests/Support/`, not a fake. No new fakes.

## 7. Verification

In the sandbox, from `/home/sandy/dev/earshot`:

1. `make check`: passes. Lint prints `summary reference matches
   python/summarize.py` as well as the trim_prompt line. The Swift Testing run
   ends with every test passed, none skipped.
2. `swift test --package-path apps/EarshotCore 2>&1 | grep -E '✘|failed'`: no
   output.
3. `python3 -I apps/ci/summary_reference.py --check; echo $?`: `0`. Then
   `python3 -I -c "import json,sys; sys.path.insert(0,'python'); import summarize; d=json.load(open('apps/EarshotCore/Tests/Fixtures/summary-reference.json')); print(d['system_prompt']==summarize.SYSTEM_PROMPT, len(d['fail_prefixes']))"`:
   `True 3`.
4. Drift bites, Python side: copy `python/summarize.py` aside, change one
   character of `SYSTEM_PROMPT` in place, run
   `python3 -I apps/ci/summary_reference.py --check`: exits 1 with the
   out-of-date message. Restore the file from the copy, then check
   `git diff --quiet python/` succeeds.
5. Drift bites, Swift side: back up the fixture, change one character of
   `system_prompt` in it, run `swift test --package-path apps/EarshotCore
   --filter SummaryInstructionsTests`: `defaultMatchesPython` fails. Restore.
   Then change one prefix in `fail_prefixes`: `classifiesPythonPrefixes`
   fails. Restore.
6. Behaviour bites (revert each after): count `instructions.count` instead of
   scalars: `capCountsScalarsNotCharacters` fails. Map every 503 on submit to
   `.summariesNotConfigured`: `jobStore503StaysUnavailable` fails. Replace the
   byte search with `String.contains`: `combiningMarkAfterMatchStillMatches`
   fails. Trim the transcript before sending: `transcriptAndInstructionsAreUnaltered` fails.
7. `git diff --name-status apps -- apps/EarshotCore/Tests apps/EarshotCore/Package.swift`
   (against the `apps` branch): every line starts with `A`.
8. `grep -rn '^ *\(@[A-Za-z_]* \)*import ' apps/EarshotCore/Sources`: only
   Foundation and FoundationNetworking.
9. Privacy: `grep -rnE 'https?://' apps/EarshotCore apps/ci/summary_reference.py`
   shows only `earmark.example.invalid` and `192.0.2.x`; no logging calls
   (`print(`, `NSLog`, `os_log`, `Logger`) in `apps/EarshotCore/Sources`; the
   new user strings contain no em-dash (`grep -n $'—' apps/EarshotCore/Sources/EarshotCore/SummaryFailure.swift`
   prints nothing).
10. `git status --porcelain`: changes only under `apps/EarshotCore/`,
    `apps/ci/summary_reference.py`, `Makefile`, `apps/DESIGN.md` and
    `apps/steps/`.

CI:

- `lint` (ubuntu-latest) runs `make lint`, now including the summary reference
  check against `python/summarize.py`.
- `core` (swift:6.0.3 container) runs the package tests.
- `apple` (macos-26) runs the package tests with Xcode 26's toolchain, which
  proves Apple's `JSONEncoder` and `JSONSerialization` round-trip the text the
  same way.

Device checks: none. This step has no app-layer code.

## 8. Deviations

- **503 on submit is "not set up" only when its detail says so.** The brief
  says "503 on submit maps to 'summaries are not set up on earmark'". The
  contract has a second 503 (the job store, with `Retry-After`), and a proxy
  can answer 503 too. Calling those "not set up" would mislead the user and
  stop step 04 retrying. The reference (`_fail_hint` on the 503 text) also
  decides by the detail. Every 503 earmark sends for summaries being off
  carries that detail, so the brief's case is covered exactly.
- **Prefixes match as substrings**, as `_fail_hint` does, not only at the start
  as contract section 8 words it. Every text that starts with a prefix also
  contains it, so the contract's cases are covered, and the reference's
  behaviour is kept.
- **The user hints are not Python's.** Python's hints name environment
  variables for the operator; the apps' users include family members. Parity is
  checked for the prefixes and the default instructions, which are what the
  brief names.
- **Added a `.transcriptTooLong` reason** for the server's transcript cap (422)
  and the body cap (413) on submit, so the summary screen can explain them like
  the section 8 failures. Additive.
- **New `EarmarkError.Reason.summariesNotConfigured`** and three new
  `EarmarkRequestError` cases. Additive to step 02's types.
- **`Makefile` `lint`** runs the Python check, as step 02's trim parity check
  does, because `lint` is the CI job that has Python.
- **`apps/DESIGN.md` 4.1** gains one bullet: summary failures are matched by
  earmark's text (section 8 prefixes as substrings, and the 503 by its detail),
  and the default instructions are `SYSTEM_PROMPT`, checked in `make lint`. A
  clarification; no operator decision changes.

## 9. Out of scope

- Polling the summary job, retrying 502, 503 (other than not configured), 504
  and no response, resubmitting after 404 or 410, deleting the job after the
  notes are stored, treating a blank `text` as a failure: step 04.
- `.earmark-summary.json` state and its resume key (Python's `_summary_key`,
  SHA-256 of instructions, NUL and transcript): step 04 or 05. Foundation on
  Linux has no CryptoKit, so that step must plan a pure Swift SHA-256 or a
  different key.
- Building the transcript text from `transcript.md` or `transcript.json`, and
  writing `notes.md` with the generated-by footer: step 05 and the runner.
- Custom instructions in settings: not in the design.
- The Summarize button, showing `message`, `hint` and earmark's `detail`:
  steps 15 and 21.
