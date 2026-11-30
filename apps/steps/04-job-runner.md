# Step 04: Job runner

No operator decision is needed for this step. `apps/DESIGN.md` section 4.2 gains
one clarifying paragraph on the job state files (section 8 below). The request
key question that step 03 left open is decided here: a pure Swift SHA-256 that
reproduces the CLI's keys exactly.

## 1. Outcome

EarshotCore has one resumable job runner, `JobRunner<Spec>`, that drives an
earmark job from submit to a fetched result and then, once the caller confirms
the result is stored, deletes the job on earmark. Two specs exist:
`TranscriptionJob` (one audio file, `POST /v1/transcriptions`) and `SummaryJob`
(`POST /v1/summaries`); step 08 adds a call spec. The runner reads and writes its
state through a `JobStateStore`. `MeetingJobStateFile` is the store for a meeting
folder: it reads and writes `.earmark.json` and `.earmark-summary.json` in the
CLI's own shape plus the apps' fields. Request keys are computed exactly as
`request_key` in `python/transcribe.py` and `_summary_key` in
`python/summarize.py`, on a pure Swift SHA-256 (`PortableSHA256`), so the CLI and
the apps resume each other's jobs. Polling, retries and back-off use the injected
`Clock`. Transient failures (no response, 502, 503, 504) are retried up to a
limit; a job or result that answers 404 or 410 is resubmitted at most three
times; a `failed` or `skipped` job ends with earmark's error and its id is
cleared. The runner reports progress through a callback and stops cleanly on
task cancellation, leaving a state the next run continues from. A Python script
in `make lint` keeps the key fixture equal to what the CLI computes.

## 2. Findings

Probes ran in a scratch package with `Swift version 6.0.3
(swift-6.0.3-RELEASE)` on Linux (aarch64), in Swift 6 language mode, and with
Python 3.13 (`python3 -I`) against `python/transcribe.py`,
`python/summarize.py` and `python/earmark.py`.

### The reference

- **`request_key(path, prompt, language)`** in `python/transcribe.py` is
  `sha256(f"{basename}|{st_size}|{int(st_mtime)}|".encode() + (prompt or "").encode("utf-8") + b"|" + (language or "").encode()).hexdigest()[:16]`.
  `prompt` is the output of `trim_prompt` (None for blank); `language` is
  `args.language or None`, not lowercased. Probed:
  `request_key(<far_remote.flac, 2048 bytes, mtime 1795856400.75>, "Kong Kafka", "en")`
  is `ddb7cfc0ce7f9260`, equal to
  `sha256(b"far_remote.flac|2048|1795856400|Kong Kafka|en")[:16]`.
- **`_summary_key(transcript, instructions)`** in `python/summarize.py` is
  `sha256(instructions.encode("utf-8") + b"\0" + transcript.encode("utf-8")).hexdigest()[:16]`.
  Note the argument order: the transcript is the first argument but is hashed
  second. Probed: `_summary_key("t", "i")` is `3467c0f2e22c795a`, equal to
  `sha256(b"i\0t")[:16]`.
- **`.earmark.json`** (transcribe): `{"jobs": {"far": {"job_id", "key",
  "submitted_at"}, "near": {...}}}`, written with `json.dump(indent=2)` to
  `.tmp` then `os.replace`. `submitted_at` is local time with offset, whole
  seconds (`2026-11-28T10:00:00+01:00`). `load_state` returns `{"jobs": {}}` on
  any exception or a wrong shape. `submit_jobs` resumes a channel only when
  `saved.get("job_id")` is truthy and `saved.get("key") == key`; it reads no
  other field, and on submit replaces that channel's entry wholesale. A failed
  job pops its channel; success removes the whole file (`clear_state`).
- **`.earmark-summary.json`** (summarize): `{"key", "job_id"}`, compact
  `json.dump`, `.tmp` then `os.replace`. A mismatched key or unreadable file
  means submit again. Any non-`done` terminal view clears the file and exits.
- **`wait_jobs` / `_wait_job`** poll immediately, then sleep `poll` (default
  `EARSHOT_POLL_SECS` or 10 s). A poll error with status None, 502, 503 or 504
  is retried while `misses < POLL_RETRIES` (30), `misses` resetting on any
  successful poll, so the 31st consecutive failure raises. 404 and 410 mean
  "earmark lost the job": resubmit. Any other error raises.
- **Resubmits.** `run` and `summarize_earmark` loop `for attempt in (1, 2, 3)`
  / `range(3)`: three submissions in total (two resubmits), then
  "earmark keeps losing jobs". The brief says "resubmit, at most three times,
  then fail"; this plan follows the brief: up to three resubmits (four
  submissions), and the fourth loss fails. Recorded under Deviations.
- **Transcript and summary fetches.** 404 or 410 on the result also resubmits
  (both scripts). Python does not retry transient errors on a fetch, submit or
  delete; this plan retries them (section 5) because the phone's network is
  less steady than a laptop on a tunnel.
- **Skipped.** Python's transcription treats a skipped channel as a warning and
  continues with the other channel. The brief makes a skipped job end with its
  error; step 08 turns a skipped call channel into a warning from that outcome.
- **Blank summary.** `summarize_earmark` fails with "earmark returned an empty
  summary" when `text.strip()` is empty. The runner does the same (Python
  whitespace, as `InitialPrompt.isPythonWhitespace`).
- **Delete.** Python deletes after `notes.md` / the transcript files are
  written, logs a failed delete and still clears the state. It never deletes a
  failed job. This plan deletes a failed or skipped job once, best effort,
  because contract section 9 says DELETE removes "any staged upload, and the
  stored `initial_prompt`", which a failed job may still hold (privacy).

### The contract

- **Dedupe** (sections 2 and 3): a request identical to one queued, running or
  done within 600 s returns that job's id. A deleted job is never returned. So
  re-sending an upload whose answer was lost (killed mid-upload) usually gets
  the same job back. This is why resuming from the `submitting` phase uploads
  again and is still safe.
- **DELETE** (section 9): a repeated DELETE answers 200; a queued or running job
  answers 409 and cannot be cancelled. 404 after a delete means it is gone.
- **503** on `GET /v1/jobs/{id}` is the job store (`Retry-After: 5`); a proxy may
  answer 502, 503 or 504 with an HTML body. Only `POST /v1/summaries` has the
  "not configured" 503, which step 03 already maps to
  `EarmarkError.Reason.summariesNotConfigured`.

### Swift and Foundation on Linux

- **No CryptoKit, no CommonCrypto.** `import CryptoKit` and
  `import CommonCrypto` both fail to compile on Linux; `import Crypto`
  (swift-crypto) is third-party and forbidden anyway. Dead end: do not try
  `#if canImport(CryptoKit)` either, because the keys must be identical on both
  platforms and the Linux path is the one the sandbox tests.
- **A pure Swift SHA-256** (FIPS 180-4: 64 round constants, 8 initial words,
  0x80 padding to 56 mod 64, 64-bit big-endian bit length) compiled in Swift 6
  mode with `&+` arithmetic and gave `ba7816bf...f20015ad` for `"abc"`,
  `e3b0c442...7852b855` for empty input, and `cdc76e5c...7112cd0` for one million
  `a`, in 0.045 s in a **debug** build. A 400000-code-point transcript is at most
  1.6 MB of UTF-8, so hashing it in tests is cheap.
- **mtime.** `FileManager.attributesOfItem(atPath:)[.modificationDate]` and
  `URLResourceValues.contentModificationDate` give a `Date` with sub-second
  precision (`1795856400.75` read back as set with `setAttributes`).
  `setAttributes([.modificationDate: Date])` works on Linux. Python's
  `int(st_mtime)` truncates toward zero; Swift must do the same
  (`rounded(.towardZero)`). A boundary case differs: for an mtime of
  `...400.999999999` ns Python's float rounds to `...401.0` (key uses 401)
  while Foundation on Linux reads `...400.999999` (Swift uses 400). The only
  effect is that the CLI and the app do not resume each other's job for that
  file; each resumes its own. The fixture avoids such values.
- **`JSONSerialization`** on Linux writes with
  `[.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]` as
  `"key" : "value"` with two-space indentation. Python's `json.load` reads it.
  The tests compare parsed objects, never exact bytes, because Apple's
  pretty-printer may differ in whitespace.
- **`Data.write(to:options: .atomic)`** on Linux leaves only the final file in
  the directory (no temp file left behind) and replaces an existing file.
  `.completeFileProtectionUntilFirstUserAuthentication` exists in the Linux
  `Data.WritingOptions` too, but it is not used here: whether it is accepted on
  macOS volumes could not be checked from the sandbox, and on iOS a new file
  inherits the folder's protection class, which steps 11 and 13 set.
- **`ISO8601DateFormatter`** with `.withInternetDateTime` writes
  `2026-11-28T09:00:00Z` and truncates fractions (`.9` s is dropped). It does
  not parse fractional seconds without `.withFractionalSeconds`; the existing
  internal `parseEarmarkDate` tries both and accepts `+01:00` offsets
  (`2026-11-28T10:00:00+01:00` parsed to `1795856400`). The runner stores
  dates truncated to whole seconds so a saved state round-trips equal.
- **JSON NUL and astral scalars.** `JSONDecoder` on Linux decodes
  `"a\u0000b😀"` to scalars `[97, 0, 98, 128512]`, so a fixture written
  with `ensure_ascii=True` round-trips text containing NUL and emoji.
- **Generics and concurrency.** A `protocol JobSpec: Sendable` with
  `associatedtype Output: Sendable`, a `struct JobRunner<Spec: JobSpec>:
  Sendable` holding `any JobStateStore` and `any Clock`, a generic
  `enum JobOutcome<Value: Sendable>: Sendable` with
  `extension JobOutcome: Equatable where Value: Equatable`, and a
  `progress: @escaping @Sendable (JobProgress) -> Void = { _ in }` parameter
  all compiled in Swift 6 mode with no diagnostics. Do not name the generic
  parameter or associated type `Result`: it shadows `Swift.Result`.

### The existing code

- `EarmarkClient` (steps 02, 03) has `submitTranscription(audio:options:stagingDirectory:)`,
  `job(_:)`, `transcript(_:)`, `deleteJob(_:)`, `submitSummary(transcript:instructions:)`
  and `summary(_:)`. Its private `send` rethrows `CancellationError` (also when
  the task is cancelled and the transport fails), passes `EarmarkError`
  through, and wraps any other transport error as `.noResponse`. So the runner
  sees only `EarmarkError`, `EarmarkRequestError` and `CancellationError` from
  the client.
- `EarmarkError.retryAfter` is set only for a 503 with a valid `Retry-After`.
- `FakeClock.sleep` records the duration, checks cancellation, then throws a
  queued failure or advances time. `failNextSleep(with: CancellationError())`
  simulates a cancel during the wait between polls.
- `FakeTransport.enqueue(failure: CancellationError())` makes the client throw
  `CancellationError` at that request, which simulates the app being killed
  mid-request. `.file` bodies are read at send time.
- Tests use `import EarshotCore`, not `@testable`, so everything a test needs
  is public. `InitialPrompt.isPythonWhitespace` and `parseEarmarkDate` are
  internal and usable from the new sources.

### Not checked here

Anything under Xcode. CI's `apple` job runs the same package tests with Xcode
26's Foundation, which proves `JSONSerialization`, `.atomic` writes and
`setAttributes` behave the same on macOS.

## 3. Files

Create, under `apps/EarshotCore/Sources/EarshotCore/`:

| File | Purpose |
|---|---|
| `PortableSHA256.swift` | `PortableSHA256`: pure Swift SHA-256 digest and lowercase hex. |
| `RequestKey.swift` | `AudioIdentity` (file name, size, whole-second mtime) and `RequestKey` (the CLI's two key functions). |
| `JobState.swift` | `JobPhase`, `JobState`, `JobFailure` (with `summaryFailure`), and their JSON coding. |
| `JobStateStore.swift` | `JobStateStore` protocol and `MeetingJobStateFile` (the two meeting-folder files). |
| `JobSpec.swift` | `JobSpec` protocol, `TranscriptionJob`, `SummaryJob`. |
| `JobRunner.swift` | `JobRunnerPolicy`, `JobProgress`, `JobOutcome`, `DeleteReport`, `JobRunnerError`, `JobRunner`. |

Change:

| File | Change |
|---|---|
| `Makefile` | One line in `lint` after the summary reference line (section 4.8). |
| `apps/DESIGN.md` | Section 4.2, one paragraph (section 8). Already made by the planner. |

Create, test side:

| File | Purpose |
|---|---|
| `apps/ci/request_key_cases.py` | Writes (`--write`) or checks (`--check`, the default) the key fixture from `python/transcribe.py` and `python/summarize.py` and `hashlib`. |
| `apps/EarshotCore/Tests/Fixtures/request-key-cases.json` | Generated by the script, never edited by hand. |
| `Tests/EarshotCoreTests/Fakes/FakeJobStateStore.swift` | In-memory `JobStateStore` that records saves and clears and can fail a chosen save. |
| `Tests/EarshotCoreTests/Support/RequestKeyCases.swift` | Loads the fixture. |
| `Tests/EarshotCoreTests/Support/JobScript.swift` | Builders for earmark answers (accepted, job view, transcript, summary, deleted, error) and a second job id. |
| `Tests/EarshotCoreTests/Support/ProgressLog.swift` | Thread-safe recorder for `JobProgress` events. |
| `Tests/EarshotCoreTests/Support/RunnerHarness.swift` | Builds a temp folder, an audio file, a `FakeTransport`, a `FakeClock`, a `FakeJobStateStore` and a runner for either spec. |
| `Tests/EarshotCoreTests/PortableSHA256Tests.swift` | Digest vectors. |
| `Tests/EarshotCoreTests/RequestKeyTests.swift` | Key parity with Python and input coverage. |
| `Tests/EarshotCoreTests/JobStateCodingTests.swift` | State and failure JSON, CLI-written entries. |
| `Tests/EarshotCoreTests/MeetingJobStateFileTests.swift` | The two files on disk. |
| `Tests/EarshotCoreTests/JobRunnerFlowTests.swift` | Happy paths for both specs, failures, refusals. |
| `Tests/EarshotCoreTests/JobRunnerRetryTests.swift` | Polling, transient retries, Retry-After. |
| `Tests/EarshotCoreTests/JobRunnerResubmitTests.swift` | 404 and 410, the resubmit limit. |
| `Tests/EarshotCoreTests/JobRunnerResumeTests.swift` | Reloading every phase, kills at every request and every save, changed inputs. |
| `Tests/EarshotCoreTests/JobRunnerFinishTests.swift` | Delete after confirmation, delete failures. |
| `Tests/EarshotCoreTests/JobRunnerProgressTests.swift` | Progress events and cancellation. |

Do not edit existing source files, existing test files, existing fakes,
`Package.swift`, `apps/ci/check-core.sh`, `apps/ci/check-apple.sh`,
`apps/ci/ci.yml`, the other `apps/ci/*.py` scripts, or anything under
`.github/`, `bin/`, `python/`, `tests/`. No host action is needed (the CI
workflow already runs `make lint`, which picks up the new line).

## 4. Interfaces

All public types are `Sendable`. Only Foundation is imported. No logging
anywhere.

### 4.1 PortableSHA256

```swift
/// SHA-256 (FIPS 180-4) in pure Swift: Foundation on Linux has no CryptoKit.
public enum PortableSHA256 {
    /// The 32-byte digest.
    public static func digest(_ bytes: some Sequence<UInt8>) -> [UInt8]
    /// The digest as 64 lowercase hex digits.
    public static func hexDigest(_ bytes: some Sequence<UInt8>) -> String
}
```

The name avoids clashing with CryptoKit's `SHA256` in app code that imports
both. Hex is built from a fixed `"0123456789abcdef"` table (no
`String(format:)`).

### 4.2 AudioIdentity and RequestKey

```swift
/// What the CLI's request_key reads from an audio file.
public struct AudioIdentity: Sendable, Equatable {
    public let fileName: String        // last path component, as is
    public let size: Int64             // bytes
    public let modifiedSeconds: Int64  // mtime in whole seconds since 1970, truncated toward zero
    public init(fileName: String, size: Int64, modifiedSeconds: Int64)
    /// Reads size and modification date. Throws EarmarkRequestError.fileMissing(field: "file")
    /// when either cannot be read.
    public init(of url: URL) throws
    /// Python's int(): truncates toward zero (-1.5 gives -1).
    public static func wholeSeconds(_ interval: TimeInterval) -> Int64
}

public enum RequestKey {
    public static let length = 16
    /// request_key in python/transcribe.py: the first 16 hex digits of
    /// sha256("<fileName>|<size>|<modifiedSeconds>|" + (prompt ?? "") + "|" + (language ?? "")), all UTF-8.
    public static func transcription(audio: AudioIdentity, prompt: String?, language: String?) -> String
    /// _summary_key in python/summarize.py: the first 16 hex digits of
    /// sha256(utf8(instructions) + [0x00] + utf8(transcript)).
    public static func summary(transcript: String, instructions: String) -> String
}
```

`TranscriptionJob` passes the prompt as sent (`InitialPrompt.trim(options.initialPrompt).text`)
and the language as sent (`WhisperLanguage.normalize(options.language)`,
lowercased, nil when blank). `AudioIdentity(of:)` reads
`FileManager.default.attributesOfItem(atPath: url.path)`: `.size` as
`NSNumber.int64Value`, `.modificationDate` as `Date`, then
`wholeSeconds(date.timeIntervalSince1970)` via `rounded(.towardZero)`.

### 4.3 JobPhase, JobState, JobFailure

```swift
public enum JobPhase: String, Sendable, Codable, CaseIterable {
    case submitting  // no job id yet: the request is being sent (or its answer was lost)
    case waiting     // earmark accepted the job; polling
    case done        // earmark said done; the result is being fetched, or the caller is storing it
    case deleting    // the caller stored the result; only the DELETE is left
    case failed      // ended without a result; no job id
}

public struct JobState: Sendable, Equatable, Codable {
    public var key: String           // "key"
    public var phase: JobPhase       // "phase"
    public var jobID: JobID?         // "job_id": non-nil exactly in waiting, done, deleting
    public var startedAt: Date?      // "started_at": when this request was first submitted
    public var submittedAt: Date?    // "submitted_at": when earmark accepted the current job
    public var resubmits: Int        // "resubmits": 404/410 resubmissions so far (>= 0)
    public var failure: JobFailure?  // "failure": non-nil exactly in failed
    public init(key: String, phase: JobPhase, jobID: JobID? = nil, startedAt: Date? = nil,
                submittedAt: Date? = nil, resubmits: Int = 0, failure: JobFailure? = nil)
}

public struct JobFailure: Error, Sendable, Equatable, Codable {
    public enum Reason: String, Sendable, Codable, CaseIterable {
        case failed        // the job's status is failed
        case skipped       // the job's status is skipped
        case refused       // the submit answered 413, 415 or 422, or 503 summaries not configured
        case lost          // 404/410 again after maxResubmits resubmissions
        case emptySummary  // a done summary job whose text is blank
    }
    public let reason: Reason      // "reason"
    /// earmark's text, verbatim and untrusted (job error, or job status when the
    /// error is null, or the submit error's detail), or a fixed text for .lost
    /// and .emptySummary.
    public let detail: String      // "detail"
    public let status: Int?        // "status": the HTTP status, for .refused only
    public init(reason: Reason, detail: String, status: Int? = nil)
    /// The reason the summary screen shows (steps 15, 21).
    public var summaryFailure: SummaryFailure { get }
}
```

Fixed details: `.lost` is `earmark no longer has the job`; `.emptySummary` is
`earmark returned an empty summary`.

`summaryFailure`:

| reason | result |
|---|---|
| `.failed`, `.skipped` | `SummaryFailure(reason: SummaryFailureReason.classify(jobError: detail), detail: detail)` |
| `.refused`, status 503 | `.notConfigured` |
| `.refused`, status 413 | `.transcriptTooLong` |
| `.refused`, status 422 and detail starts (UTF-8 bytes) with `transcript is too long` | `.transcriptTooLong` |
| `.refused`, anything else | `.other` |
| `.lost`, `.emptySummary` | `.other` |

The detail is always the failure's `detail`. Build the refused cases with the
existing `SummaryFailure(submitError:)` on
`EarmarkError(status:detail:reason:)` (reason `.summariesNotConfigured` for 503),
falling back to `.other`.

**JSON.** `JobState` encodes keys `key`, `phase`, `job_id` (when non-nil),
`started_at` and `submitted_at` (when non-nil, `ISO8601DateFormatter` with
`.withInternetDateTime`, UTC, e.g. `2026-11-28T09:00:00Z`), `resubmits`
(always), `failure` (when non-nil). `JobFailure` encodes `reason`, `detail`,
`status` (when non-nil). Decoding:

- `key`: required non-empty string.
- `job_id`: optional; `null` is absent; an invalid id fails decoding.
- `phase`: optional. Absent: `.waiting` when `job_id` is present (a CLI entry),
  otherwise decoding fails. An unknown value fails decoding.
- Invariants: `waiting`, `done`, `deleting` need `job_id`; `submitting` and
  `failed` must not have one; `failed` needs `failure`; other phases must not
  have one. A violation fails decoding.
- `resubmits`: optional, default 0; negative fails decoding.
- `started_at`, `submitted_at`: optional strings read with `parseEarmarkDate`;
  an unreadable string gives nil (not an error). A non-string fails decoding.
- `failure.reason`: unknown value fails decoding. `failure.status` optional.
- Unknown keys are ignored.

A state that fails decoding is "no state" to a store (section 4.4).

### 4.4 JobStateStore and MeetingJobStateFile

```swift
/// Where a runner keeps its state. One runner at a time per store.
public protocol JobStateStore: Sendable {
    /// nil when there is no state, or it cannot be read or decoded.
    func load() throws -> JobState?
    func save(_ state: JobState) throws
    func clear() throws
}

/// The job state files of a meeting folder (DESIGN 4.2).
public struct MeetingJobStateFile: JobStateStore {
    public enum Slot: Sendable, Equatable {
        case transcription(channel: String)   // .earmark.json, jobs[channel]; channels "far" and "near"
        case summary                          // .earmark-summary.json, the whole object
    }
    public static let transcriptionFileName = ".earmark.json"
    public static let summaryFileName = ".earmark-summary.json"
    public static let farChannel = "far"
    public static let nearChannel = "near"
    public let folder: URL
    public let slot: Slot
    public init(folder: URL, slot: Slot)
    public var fileURL: URL { get }
    public func load() throws -> JobState?
    public func save(_ state: JobState) throws
    public func clear() throws
}
```

Transcription slot (`.earmark.json`):

- `load`: read the file (missing or unreadable: nil); `JSONSerialization` to a
  top-level dictionary; `jobs` must be a dictionary; take `jobs[channel]`,
  serialize it back to `Data` and decode `JobState`. Any failure gives nil.
  `load` never throws for content; it throws nothing in practice.
- `save`: read the existing top-level dictionary (missing, unreadable, not a
  dictionary: start from `[:]`; `jobs` not a dictionary: replace it with
  `[:]`), encode the state with `JSONEncoder` (`[.sortedKeys,
  .withoutEscapingSlashes]`), turn it into a dictionary with
  `JSONSerialization`, set `jobs[channel]`, and write the whole object with
  `JSONSerialization` options `[.prettyPrinted, .sortedKeys,
  .withoutEscapingSlashes]` via `Data.write(to:options: [.atomic])`. Every other
  channel and every other top-level key is kept as it was.
- `clear`: remove `jobs[channel]`; when `jobs` is then empty, remove the file;
  otherwise write the rest back (atomically). A missing file is fine.

Summary slot (`.earmark-summary.json`): `load` decodes the whole file as
`JobState` (any failure: nil); `save` writes the encoded state with
`JSONEncoder` `[.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]`
atomically; `clear` removes the file (missing is fine).

`save` and `clear` throw the underlying file error. Neither file ever holds
the token, the transcript or the summary text.

The shape the transcription slot writes for a waiting job (compared as parsed
JSON by a test, and read by Python in Verification step 4):

```json
{
  "jobs": {
    "far": {
      "job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01",
      "key": "ddb7cfc0ce7f9260",
      "phase": "waiting",
      "resubmits": 0,
      "started_at": "2026-11-28T09:00:00Z",
      "submitted_at": "2026-11-28T09:00:00Z"
    }
  }
}
```

### 4.5 JobSpec, TranscriptionJob, SummaryJob

```swift
/// One kind of earmark job the runner can drive.
public protocol JobSpec: Sendable {
    associatedtype Output: Sendable
    /// The request key for these inputs. Also refuses, before anything is
    /// saved or sent, what the client would refuse on the device
    /// (EarmarkRequestError).
    func requestKey() throws -> String
    func submit(using client: EarmarkClient) async throws -> AcceptedJob
    func fetch(_ id: JobID, using client: EarmarkClient) async throws -> Output
    /// A fetched result that still counts as a failure, else nil.
    func failure(for output: Output) -> JobFailure?
}

public struct TranscriptionJob: JobSpec {
    public typealias Output = EarmarkTranscript
    public let audio: URL
    public let options: TranscriptionOptions
    public let stagingDirectory: URL
    public init(audio: URL, options: TranscriptionOptions = TranscriptionOptions(), stagingDirectory: URL)
    /// Whether the glossary is cut to fit (InitialPrompt.trim(options.initialPrompt).wasTrimmed).
    public var promptWasTrimmed: Bool { get }
}

public struct SummaryJob: JobSpec {
    public typealias Output = EarmarkSummary
    public let transcript: String
    public let instructions: String
    public init(transcript: String, instructions: String = SummaryInstructions.default)
}
```

- `TranscriptionJob.requestKey()`: `let language = try WhisperLanguage.normalize(options.language)`
  (throws `.unknownLanguage`); `let identity = try AudioIdentity(of: audio)`;
  size 0 throws `.fileEmpty(field: "file")`; returns
  `RequestKey.transcription(audio: identity, prompt: InitialPrompt.trim(options.initialPrompt).text, language: language)`.
- `TranscriptionJob.submit`: `client.submitTranscription(audio:options:stagingDirectory:).job`.
  `fetch`: `client.transcript(id)`. `failure(for:)`: always nil (an empty
  segment list is a valid, silent transcript).
- `SummaryJob.requestKey()`: the same checks as `submitSummary`, in its order:
  blank instructions throws `.emptyInstructions`; more than
  `SummaryInstructions.maxCharacters` scalars throws
  `.instructionsTooLong(characters:limit:)`; blank transcript throws
  `.emptyTranscript`. Then `RequestKey.summary(transcript:instructions:)`.
  Blank is empty or every scalar Python whitespace.
- `SummaryJob.submit`: `client.submitSummary(transcript:instructions:)`.
  `fetch`: `client.summary(id)`. `failure(for:)`: `.emptySummary` when every
  scalar of `output.text` is Python whitespace (or it is empty), else nil.
  The text itself is returned verbatim, never trimmed.

### 4.6 JobRunner and its values

```swift
public struct JobRunnerPolicy: Sendable, Equatable {
    public var pollInterval: TimeInterval      // 10
    public var maxPollRetries: Int             // 30: consecutive transient failures of GET job and GET result
    public var maxRequestRetries: Int          // 2: consecutive transient failures of one submit or DELETE
    public var maxResubmits: Int               // 3
    public var maxRetryAfter: TimeInterval     // 60: the most a Retry-After may stretch one wait
    public init(pollInterval: TimeInterval = 10, maxPollRetries: Int = 30, maxRequestRetries: Int = 2,
                maxResubmits: Int = 3, maxRetryAfter: TimeInterval = 60)
}

public struct JobProgress: Sendable, Equatable {
    public let phase: JobPhase          // submitting, waiting, done (fetching) or deleting
    public let jobID: JobID?
    public let status: JobStatus?       // the last status earmark reported in this run
    public let stage: String?           // informational, untrusted
    public let elapsed: TimeInterval    // seconds since the state's startedAt (section 5), never negative
    public let retries: Int             // consecutive transient failures so far; 0 when the last request succeeded
    public let retrying: EarmarkError?  // the transient failure about to be retried, else nil
    public let resubmits: Int
    public init(...)                    // memberwise, all parameters, for tests
}

public enum DeleteReport: Sendable, Equatable {
    case deleted              // 200, 202 or 204
    case alreadyGone          // 404 or 410
    case failed(EarmarkError) // any other answer, or transient failures past the limit
}

public enum JobOutcome<Value: Sendable>: Sendable {
    /// The result. The state (also saved) is in phase .done. Store the result,
    /// then call finish(_:) with this state.
    case finished(Value, JobState)
    /// Ended without a result; the saved state is .failed with no job id.
    /// cleanup is the best-effort DELETE of the failed job, nil when there was
    /// no job to delete (refused, lost, or a failure replayed from the saved state).
    case failed(JobFailure, cleanup: DeleteReport?)
    /// The saved state was .deleting: only the DELETE was left, and it ran.
    case cleanedUp(DeleteReport)
}
extension JobOutcome: Equatable where Value: Equatable {}

public enum JobRunnerError: Error, Sendable, Equatable {
    case notFinished(JobPhase)   // finish(_:) on a state that is not done or deleting
}

public struct JobRunner<Spec: JobSpec>: Sendable {
    public let spec: Spec
    public let policy: JobRunnerPolicy
    public init(spec: Spec, client: EarmarkClient, clock: any Clock, store: any JobStateStore,
                policy: JobRunnerPolicy = JobRunnerPolicy())

    /// Drives the job until it has a result, ends, or stops. Throws (leaving the
    /// saved state to resume from) on CancellationError, EarmarkRequestError,
    /// a store error, or an EarmarkError that is not retried or that outlasted
    /// its retry limit (401 included: the caller sends the user to the token).
    /// startOver ignores the saved state (a Retry after a failure).
    public func run(startOver: Bool = false,
                    progress: @escaping @Sendable (JobProgress) -> Void = { _ in }) async throws -> JobOutcome<Spec.Output>

    /// After the caller stored the result: saves .deleting, deletes the job on
    /// earmark, clears the store. A failed DELETE is reported, not thrown.
    /// Throws CancellationError (state stays .deleting), a store error, or
    /// JobRunnerError.notFinished.
    public func finish(_ state: JobState,
                       progress: @escaping @Sendable (JobProgress) -> Void = { _ in }) async throws -> DeleteReport

    /// No response, 502, 504, and 503 other than summaries-not-configured.
    public static func isTransient(_ error: EarmarkError) -> Bool
    /// max(policy.pollInterval, min(error.retryAfter ?? 0, policy.maxRetryAfter)).
    public func retryDelay(after error: EarmarkError) -> TimeInterval
}
```

### 4.7 Test fakes and helpers

```swift
// Fakes/FakeJobStateStore.swift
final class FakeJobStateStore: JobStateStore, @unchecked Sendable {
    struct Killed: Error {}
    init(_ initial: JobState? = nil)
    var current: JobState? { get }          // what load() returns
    var saves: [JobState] { get }           // every successful save, in order
    var clearCount: Int { get }
    var loadCount: Int { get }
    /// The nth save call from now (1-based, counting failed ones) throws `error`
    /// without changing `current`.
    func failSave(atCall n: Int, with error: any Error = Killed())
}

// Support/ProgressLog.swift
final class ProgressLog: @unchecked Sendable {
    func record(_ p: JobProgress)
    var events: [JobProgress] { get }
    var phases: [JobPhase] { get }           // consecutive duplicates kept
}

// Support/JobScript.swift
enum JobScript {
    static let otherID: JobID                // "8d2e6b0c4a9f4e1d8c7b6a5f4e3d2c1b"
    static func accepted(_ id: JobID = TestEnv.jobID, status: String = "queued") -> HTTPResponse   // 202
    static func job(_ id: JobID = TestEnv.jobID, _ status: String, kind: String = "transcription",
                    stage: String? = nil, error: String? = nil) -> HTTPResponse                    // 200
    static func transcript(_ id: JobID = TestEnv.jobID, texts: [String] = ["hello"]) -> HTTPResponse
    static func summary(_ id: JobID = TestEnv.jobID, text: String) -> HTTPResponse
    static func deleted(_ id: JobID = TestEnv.jobID) -> HTTPResponse        // 200, purged_at set
    static func error(_ status: Int, _ detail: String, retryAfter: String? = nil) -> HTTPResponse
}

// Support/RunnerHarness.swift: a temp folder with far_remote.flac (non-empty
// bytes, mtime set to a fixed date), a staging dir, FakeTransport, FakeClock,
// FakeJobStateStore, and runner builders:
//   func transcriptionRunner(options:policy:) -> JobRunner<TranscriptionJob>
//   func summaryRunner(transcript:instructions:policy:) -> JobRunner<SummaryJob>
//   var uploads: Int   // POST requests sent
// and a cleanup method each test calls in defer.
```

`RequestKeyCases` loads the fixture (section 4.8) into Decodable structs
mirroring its keys (`snake_case` mapped by CodingKeys).

### 4.8 Key fixture and its check

`apps/EarshotCore/Tests/Fixtures/request-key-cases.json`, written by
`json.dumps(obj, ensure_ascii=True, indent=1, sort_keys=True) + "\n"`:

```json
{
 "sha256": [{"name": "...", "hex": "616263", "digest": "ba78..."},
            {"name": "million-a", "repeat_hex": "61", "count": 1000000, "digest": "cdc7..."}],
 "summary": [{"name": "...", "instructions": "...", "transcript": "...", "key": "3467c0f2e22c795a"},
             {"name": "long", "instructions": "...", "transcript_repeat": "...", "transcript_count": 100000, "key": "..."}],
 "transcription": [{"name": "...", "file_name": "far_remote.flac", "size": 2048,
                    "mtime_ns": 1795856400750000000, "modified_seconds": 1795856400,
                    "prompt": "Kong Kafka", "language": "en", "key": "ddb7cfc0ce7f9260"}]
}
```

Each entry has either `hex` or `repeat_hex` + `count` (sha256), or
`transcript` or `transcript_repeat` + `transcript_count` (summary).

`apps/ci/request_key_cases.py`, stdlib only, run as `python3 -I`, shaped like
`apps/ci/summary_reference.py`: inserts `Path(__file__).resolve().parents[2] /
"python"` at the front of `sys.path`, imports `transcribe`, `summarize` and
`hashlib`. Cases:

- **sha256**, digest from `hashlib.sha256`: `""`, `"abc"`,
  `"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"` (digest
  `248d6a61...19db06c1`), the 896-bit NIST message
  `"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"`,
  the UTF-8 of `"café 日本 😀 é"`, every length 0 through 130 of bytes
  `(i * 31 + 7) % 256` (covers the 55, 56, 63, 64, 119, 120 and 128 padding
  edges), 1000 bytes of `0xff`, and one million `a` (`repeat_hex` `"61"`).
- **summary**, key from `summarize._summary_key(transcript, instructions)`:
  (`"i"`, `"t"`); (`SYSTEM_PROMPT`, `"[00:00:01] YOU: hello\n"`); empty
  transcript and empty instructions (the pure function accepts them); text
  with NUL, `\r\n`, `é`, `é`, U+2028, 😀 and 👍🏽 in both fields;
  instructions holding a NUL so that moving the separator would collide
  (`("a\0b", "c")` and `("a", "b\0c")` give different keys, both recorded);
  a long transcript: `transcript_repeat` `"日a "` with `transcript_count`
  100000 and `SYSTEM_PROMPT`.
- **transcription**, key from `transcribe.request_key(path, prompt, language)`
  on a real file in a `tempfile.TemporaryDirectory()`, sized with
  `os.truncate` (sparse) and dated with `os.utime(path, ns=(mtime_ns, mtime_ns))`;
  `modified_seconds` is `int(os.stat(path).st_mtime)`. At least: file names
  `far_remote.flac`, `near_me.wav`, `café 日本.flac`; sizes 1, 2048 and
  115000000; `mtime_ns` 1795856400000000000, 1795856400750000000 and
  1700000000123456789; prompts None, `"Kong Kafka"`,
  `"café 日本 😀 é a|b"` and a 1000-character word list; languages None,
  `"en"`, `"pt"`. Twelve or more cases, each name unique, including the
  `ddb7cfc0ce7f9260` case above. No mtime within a microsecond of a whole
  second (section 2).

`--write` writes the file (creating `Tests/Fixtures` if needed). `--check` (the
default) compares the committed text with a fresh render and on a difference
prints
`request-key-cases.json is out of date; run python3 -I apps/ci/request_key_cases.py --write`
and exits 1. Unknown arguments print usage to stderr and exit 2.

`Makefile`, in `lint`, directly after the summary reference line:

```make
	@python3 -I apps/ci/request_key_cases.py --check && echo "request keys match python/transcribe.py and python/summarize.py"
```

## 5. Behaviour and edge cases

### run(startOver:progress:)

1. `try Task.checkCancellation()`. `let key = try spec.requestKey()`. A refusal
   here throws before anything is loaded, saved or sent.
2. `let saved = try store.load()`.
3. **Resume** when `saved != nil`, `saved.key == key` and `!startOver`:
   - `.failed`: return `.failed(saved.failure!, cleanup: nil)`. No request.
   - `.deleting`: run the finish delete (section below) and return
     `.cleanedUp(report)`.
   - `.submitting`, `.waiting`, `.done`: continue from that phase with the
     saved state (keeping `startedAt`, `submittedAt`, `resubmits`).
4. **Fresh** otherwise. If `saved?.jobID` is non-nil (a changed input, or
   startOver), send one best-effort DELETE for that old job: any `EarmarkError`
   is ignored; `CancellationError` is thrown. Then
   `state = JobState(key: key, phase: .submitting, startedAt: now)` and save it.
   A saved `.failed` state or a `.submitting` one has no job id: nothing to
   delete.
5. Loop on `state.phase`:
   - **submitting**: report progress. `try await spec.submit(using: client)`.
     - Transient: `retries += 1`; if `retries > policy.maxRequestRetries`
       throw the error (state stays `.submitting`). Else report progress with
       `retrying`, `try await clock.sleep(seconds: retryDelay(after:))`, retry.
     - Refused (status 413, 415, 422, or reason `.summariesNotConfigured`):
       save `.failed` with `JobFailure(reason: .refused, detail: error.detail,
       status: error.status)`, no job id; return `.failed(f, cleanup: nil)`.
     - Any other `EarmarkError` (401, 404, 500, `.unexpectedResponse`, ...) or
       `EarmarkRequestError` (file changed during staging, staging failed):
       throw; state stays `.submitting`.
     - Accepted: `retries = 0`; `state.phase = .waiting`, `jobID`,
       `submittedAt = now`; **save before any further request**; `status =
       accepted.status`; report progress.
   - **waiting**: `try await client.job(id)`.
     - Transient: as above against `policy.maxPollRetries`.
     - 404 or 410 (reason `.notFound` or `.gone`): resubmit (below).
     - Any other error: throw; state stays `.waiting`.
     - Answer: `retries = 0`; remember `status` and `stage`; report progress.
       `.done`: `state.phase = .done`, save, go on to fetch.
       `.failed` / `.skipped`: end the job (below).
       Anything else (`queued`, `running`, `.unknown`): `try await
       clock.sleep(seconds: policy.pollInterval)` and poll again.
     The first poll is sent at once, with no sleep before it.
   - **done**: report progress. `try await spec.fetch(id, using: client)`.
     - Transient: as above against `policy.maxPollRetries`.
     - 404 or 410: resubmit.
     - Any other error (409, 500, `.unexpectedResponse`): throw; state stays
       `.done`, so the next run fetches again without polling.
     - Result: if `spec.failure(for:)` gives a failure, end the job with it
       (below); else return `.finished(result, state)`. **No DELETE here.**
6. **Resubmit**: if `state.resubmits >= policy.maxResubmits`, save `.failed`
   with `JobFailure(reason: .lost, detail: "earmark no longer has the job")`
   and return `.failed(f, cleanup: nil)`. Else `state = submitting`,
   `jobID = nil`, `submittedAt = nil`, `resubmits += 1`, save, then submit. No
   sleep before a resubmit. With the default policy: four submissions, and the
   fourth loss fails.
7. **End the job** (`failed`, `skipped`, or a result failure such as a blank
   summary): failure detail is `job.error ?? job.status.rawValue` for a job
   view (verbatim). Send one best-effort DELETE of the job (`.deleted`,
   `.alreadyGone` on 404/410, `.failed(error)` on any other `EarmarkError`;
   `CancellationError` is thrown, leaving the state as it was, so the next run
   ends the job again). Then save `JobState(key:, phase: .failed, startedAt:,
   resubmits:, failure:)` with no job id, and return `.failed(f, cleanup: report)`.

`retries` is one counter for the run, reset by any HTTP answer that is not
transient (a 404 included). A transient failure is `JobRunner.isTransient`:
reason `.noResponse`, status 502 or 504, or status 503 whose reason is not
`.summariesNotConfigured`. `.unexpectedResponse` is not transient.

The limit semantics match Python's `misses < POLL_RETRIES`: with
`maxPollRetries` 30, thirty consecutive failures are retried and the 31st is
thrown, after 30 sleeps.

`retryDelay(after:)`: `max(pollInterval, min(retryAfter ?? 0, maxRetryAfter))`.
With the defaults: no header waits 10 s; `Retry-After: 5` waits 10 s;
`Retry-After: 30` waits 30 s; `Retry-After: 500` waits 60 s.

### finish(_:progress:)

- `state.phase` must be `.done` or `.deleting` with a job id, else throw
  `JobRunnerError.notFinished(state.phase)` and send nothing.
- From `.done`: set `.deleting` and **save before the DELETE**. Report
  progress (phase `.deleting`).
- `client.deleteJob(id)`: success is `.deleted`; 404 or 410 is `.alreadyGone`;
  transient failures are retried against `policy.maxRequestRetries` with
  `retryDelay`, and past the limit give `.failed(error)`; any other
  `EarmarkError` (409, 500, 401) gives `.failed(error)`. `CancellationError` is
  thrown with the state left `.deleting`.
- Then `store.clear()` (whatever the report) and return the report. A failed
  delete never throws and never keeps the state: the result is stored, and the
  meeting must not look pending.

### Persistence order (what makes a kill safe)

| Moment | Saved state | A new run after a kill there |
|---|---|---|
| Before the upload | `submitting` | uploads again (the only phase that does) |
| During the upload, or after its answer but before the save | `submitting` | uploads again; earmark's dedupe returns the same job within 600 s |
| After the accept | `waiting` + id | polls the same id; no upload |
| Status `done` seen | `done` + id | fetches; no poll, no upload |
| Result returned, caller storing | `done` + id | fetches again; the caller writes again (writes are atomic) |
| `finish` started | `deleting` + id | deletes only; returns `.cleanedUp` |
| After the delete, before clear | `deleting` + id | DELETE again (repeat 200, or 404): `.cleanedUp` |
| Failure saved | `failed` | replays the failure; no request |

### Elapsed and progress

- `elapsed = max(0, now - (state.startedAt ?? state.submittedAt ?? runStart))`,
  where `runStart` is `clock.now()` when `run` or `finish` began. A CLI-written
  state has no `started_at`, so elapsed counts from its `submitted_at`.
- Dates are taken from `clock.now()` and truncated to whole seconds
  (`Date(timeIntervalSince1970: floor(t))`) before they go into a state, so a
  saved state reloads equal.
- Progress is reported, synchronously on the runner's task: entering
  `submitting` (before each upload attempt), after the accept (phase
  `waiting`, status from the 202), after every poll answer, before every
  transient-retry sleep (with `retrying` set and `retries` counting), entering
  `done` (before each fetch attempt), and entering `deleting`. Nothing is
  reported for the best-effort cleanup DELETEs.

### Cancellation

- The runner never catches `CancellationError` except to rethrow it. It is not
  transient, does not count as a retry, and never leads to a save, a failure
  or a cleared id. Whatever was saved last is the state to resume from.
- Cancelling the task during the sleep between polls (`FakeClock` throws)
  leaves `waiting` with the id; during an upload leaves `submitting`; during
  `finish` leaves `deleting`.

### Changed inputs

- The key covers: the audio file's name, size and whole-second mtime; the
  glossary as sent (trimmed); the language as sent (lowercased); or the
  transcript and the instructions. A glossary differing only in surrounding
  whitespace, or a language differing only in case, gives the same key, as
  the request earmark sees is the same.
- A different key starts fresh (section run, step 4), after one best-effort
  DELETE of the saved job id. A queued or running old job answers 409 and is
  left; it cannot be cancelled (contract section 9).
- Python's key hashes the language as typed, so a CLI run with `--language EN`
  and an app run with `en` do not share a job. Accepted; each resumes its own.

### Untrusted text and privacy

- `detail`, `stage`, `error` and result text are carried as `String` and never
  interpreted. No log calls.
- The state files hold the key (a truncated hash), ids, dates, counters and
  earmark's error text. Never the token, the transcript, the summary or the
  glossary. A test checks the summary state file does not contain the
  transcript or instructions, and neither file contains the token.

## 6. Tests

Swift Testing, `import EarshotCore` (not `@testable`). No sockets, no sleeps:
every network call goes through a per-test `FakeTransport`, time through a
per-test `FakeClock`. Fixed token `TestEnv.tokenText`, host
`earmark.example.invalid`. Unless a test says otherwise the policy is the
default (poll 10 s). "Uploads" means POST requests sent.

| Acceptance criterion | Tests |
|---|---|
| State is a Codable value the caller persists in `.earmark.json` / `.earmark-summary.json` | `JobStateCodingTests.roundTripsEveryPhase` (one valid state per `JobPhase` encodes and decodes equal); `readsCLITranscriptionEntry` (`{"job_id": <id>, "key": "ddb7cfc0ce7f9260", "submitted_at": "2026-11-28T10:00:00+01:00"}`: phase `.waiting`, `submittedAt` 1795856400, `resubmits` 0, `startedAt` nil); `readsCLISummaryFile` (`{"key": "...", "job_id": "..."}`: `.waiting`); `entryWithoutJobIDOrPhaseIsInvalid`; `invalidJobIDIsInvalid` (`"../x"`); `unknownPhaseIsInvalid`; `invariantsAreEnforced` (waiting without id, submitting with id, failed without failure, done with failure, negative resubmits: each fails); `unreadableDateIsNil`; `omitsNilFields` (a submitting state's JSON has no `job_id`, `submitted_at`, `failure` keys); `datesAreWholeSecondsUTC` (`started_at` is `2026-11-28T09:00:00Z`); `failureRoundTrips` (each `Reason`, with and without `status`); `unknownKeysIgnored`. `MeetingJobStateFileTests.transcriptionShapeMatchesDesign` (save the section 4.4 state, parse the file with `JSONSerialization`, equal as `NSDictionary` to the section 4.4 literal); `preservesOtherChannelsAndKeys` (a file with a CLI `near` entry and a top-level `"x": 1`: saving `far` keeps both unchanged); `clearRemovesChannelThenFile` (two channels: clear `far` keeps `near`; clear `near` removes the file); `summaryShapeAndClear`; `missingFileIsNil`; `unreadableFileIsNil` (`not json`, `[]`, `{"jobs": []}`, an invalid entry); `saveReplacesUnreadableFile`; `saveLeavesNoTempFile` (folder listing after saves is exactly the file); `loadReturnsWhatWasSaved` (both slots, every phase); `runnerWorksOnMeetingFolder` (a full transcription run and finish with this store in a temp folder: the file exists with `phase: waiting` mid-run (checked via a progress callback that loads the store), and is gone at the end). |
| Reloading a saved state at any phase continues without uploading again | `JobRunnerResumeTests.resumesWaitingWithoutUpload` (saved `.waiting`: first request is `GET /v1/jobs/<id>`, 0 uploads, `.finished`); `resumesDoneWithoutPolling` (saved `.done`: only `GET .../transcript` sent, then `.finished`); `resumesDeletingOnlyDeletes` (saved `.deleting`: one DELETE, `.cleanedUp(.deleted)`, store cleared); `replaysFailedWithoutRequest` (saved `.failed`: `.failed(f, cleanup: nil)`, 0 requests); `resumesSubmittingUploadsAgain` (saved `.submitting`: 1 upload, keeps `startedAt` and `resubmits`); `resumesCLIWrittenEntry` (a `MeetingJobStateFile` with a Python-shaped `far` entry whose key is the harness audio's real key: 0 uploads, polls that id); `killedAtEveryRequest` (parameterized over k = 0...5 of the happy path submit, poll queued, poll running, poll done, fetch, delete: the first run hits `CancellationError` at request k and throws it; a second runner on the same store completes (run, then finish when run returns `.finished`; for k = 5 run itself returns `.cleanedUp(.deleted)`); total uploads is 2 when k = 0 and 1 otherwise; the job id polled after the kill is the saved one); `killedAtEverySave` (parameterized over every save of the happy path, via `failSave(atCall:)`: the first run throws `Killed`; a second run completes; uploads is 2 only when the killed save is the one after the accept, else 1); `summaryResumesWithoutResubmitting` (saved summary `.waiting`: 0 POSTs, `GET .../summary` fetched). |
| A request key covers the inputs; changed inputs submit a new job | `PortableSHA256Tests.matchesHashlib` (every `sha256` case of the fixture, including the million-a case); `nistVectors` (`""`, `"abc"`, the 448-bit and 896-bit messages, hard-coded digests, independent of the fixture); `fixtureIsNotVacuous` (at least 131 sha256 cases, 12 transcription, 6 summary). `RequestKeyTests.transcriptionMatchesPython` (every fixture case through `RequestKey.transcription(audio: AudioIdentity(fileName:size:modifiedSeconds:), ...)`); `summaryMatchesPython` (every summary case, long one built from `transcript_repeat`); `audioIdentityMatchesPythonMtime` (for each fixture case with size <= 2048: write a file of that size, set `.modificationDate` to `mtime_ns / 1e9`, `AudioIdentity(of:)` gives the fixture's `modified_seconds`); `wholeSecondsTruncatesTowardZero` (1.75 gives 1, -1.5 gives -1, 0.999 gives 0); `keyIsSixteenLowercaseHex`; `everyInputChangesTheKey` (name, size, mtime, prompt, language; transcript, instructions; each changed alone gives a different key); `separatorPositionMatters` (`("a\0b","c")` vs `("a","b\0c")`); `missingAudioIsRefused` (`.fileMissing(field: "file")`). `JobRunnerResumeTests.changedGlossaryStartsFresh` (saved `.waiting` with the old key: one DELETE of the old id, then 1 upload; saved state has the new key, `resubmits` 0); `changedLanguageStartsFresh`; `replacedAudioStartsFresh` (mtime moved by 1 s); `changedTranscriptStartsFresh` and `changedInstructionsStartsFresh` (summary); `sameInputsResume` (glossary with extra surrounding spaces and language `EN` vs `en`: no upload); `startOverIgnoresSavedState` (same key, `.waiting`: old id DELETEd, 1 upload); `supersededDeleteFailureDoesNotStop` (that DELETE answers 409, then no response: the run still uploads and finishes); `freshStateSavedBeforeUpload` (`store.saves[0].phase == .submitting` and was recorded before the POST, checked by the transport handler reading `store.current`); `requestRefusalSendsAndSavesNothing` (unknown language, empty audio, blank transcript, instructions over the cap: throws the `EarmarkRequestError`, 0 requests, 0 saves). |
| Polling uses the injected clock | `JobRunnerRetryTests.pollsOnTheClock` (queued, running, done: `clock.sleeps == [10, 10]`, no sleep before the first poll, `clock.now()` advanced 20 s); `customPollInterval` (2.5 s); `unknownStatusKeepsPolling` (`paused`, then done); `acceptedDoneStillPolls` (202 with status `done`: one poll, no sleep). |
| No response, 502, 503 and 504 are retried up to a limit | `transientPollErrorsRetried` (parameterized: no response, 502, 503, 504 HTML body, 503 job store with `Retry-After: 5`: retried, then `.finished`); `thirtyRetriesThenSuccess` (30 failures then done: finished, 30 sleeps); `thirtyFirstFailureStops` (31 failures: throws that `EarmarkError`, 31 polls, 30 sleeps, store still `.waiting` with the id); `counterResetsOnSuccess` (20 failures, running, 20 failures, done: finished); `transientFetchRetried` (502 then the transcript); `submitTransientRetried` (no response, 503, then 202: 3 uploads, finished); `submitStopsAfterRequestLimit` (3 failures: throws, state `.submitting`); `retryAfterStretchesTheWait` (no header: 10; 5: 10; 30: 30; 500: 60, via `retryDelay` and via `clock.sleeps`); `nonTransientErrorsStop` (401 on poll: throws `.unauthorized`, state kept, 1 request; 500 on poll; `.unexpectedResponse` on poll (200 with `{}`); 409 on fetch: throws, state `.done`); `isTransientTable` (each reason and status, `.summariesNotConfigured` false). |
| 404 and 410 on the job or its result resubmit, at most three times, then fail | `JobRunnerResubmitTests.job404Resubmits`, `job410Resubmits`, `transcript404Resubmits`, `transcript410Resubmits`, `summary410Resubmits` (each: 2 uploads, then finished with `resubmits` 1 in the state); `resubmitSavesBeforeUpload` (the save before the second POST is `.submitting`, no id, `resubmits` 1); `atMostThreeResubmits` (the job answers 404 after every submit: 4 uploads, then `.failed(.lost)`, `cleanup: nil`, saved `.failed` without id); `resubmitCountSurvivesReload` (saved `.waiting` with `resubmits` 3, job 404: no upload, `.failed(.lost)`); `customResubmitLimit` (`maxResubmits` 0: first loss fails). |
| A `failed` or `skipped` job ends with its error and clears its saved id | `JobRunnerFlowTests.failedJobEnds` (job `failed` with error `the audio could not be decoded`: `.failed(JobFailure(reason: .failed, detail: <verbatim>), cleanup: .deleted)`, one DELETE, saved state `.failed` with `jobID == nil`); `skippedJobEnds` (`skipped`, error `the audio is silent`); `failedWithoutErrorUsesStatus` (detail `failed`); `cleanupFailureIsReported` (that DELETE answers 500: `cleanup: .failed(...)`, still `.failed`, not thrown); `failedSummaryMapsReason` (each contract section 8 text: `failure.summaryFailure.reason` is `.doesNotFit`, `.cutOff`, `.notConfigured`); `blankSummaryFails` (text `" \n\u{3000}"`: `.failed(.emptySummary)`, DELETE sent, `summaryFailure.reason == .other`); `nonBlankSummaryIsVerbatim` (text `"  ## Notes\n"`: finished, scalars equal); `refusedTranscriptionFails` (413, 415, 422: `.failed(.refused, status:)`, `cleanup: nil`, saved `.failed`); `refusedSummaryFails` (503 not configured: `summaryFailure.reason == .notConfigured`; 422 `transcript is too long ...`: `.transcriptTooLong`; 413: `.transcriptTooLong`); `jobStore503OnSubmitIsTransient` (503 `the job store is unavailable; try again shortly`: retried, not refused); `errorTextIsVerbatim` (an error with `<b>`, `\u{e9}e\u{301}`, a URL: detail scalars equal). |
| The remote job is deleted only after the caller confirms; a failed delete is reported and does not fail the run | `JobRunnerFinishTests.runDoesNotDelete` (happy path: `.finished`, no DELETE among the requests, state `.done`); `finishDeletesAndClears` (DELETE `/v1/jobs/<id>` sent, `.deleted`, `clearCount == 1`, `current == nil`); `finishSavesDeletingFirst` (the store holds `.deleting` when the DELETE arrives, read by the transport handler); `finishReportsFailure` (500: `.failed(error)` with status 500, store cleared, no throw); `finishRetriesTransient` (503, no response, then 200: `.deleted`, sleeps `[10, 10]`); `finishTransientPastLimit` (3 no-responses: `.failed(.noResponse)`, store cleared); `finishGoneIsAlreadyGone` (404 and 410); `finishOnWrongPhaseThrows` (`.waiting` and `.failed`: `notFinished`, no request); `finishCancelledKeepsDeleting` (DELETE throws `CancellationError`: thrown, state `.deleting`; a new `run` deletes and returns `.cleanedUp(.deleted)`). |
| Progress (phase, status, elapsed) through a callback | `JobRunnerProgressTests.happyPathEvents` (phases `[submitting, waiting, waiting, waiting, waiting, done]` with statuses `[nil, queued, queued, running, done, done]` for a 202, queued, running, done script; elapsed `[0, 0, 0, 10, 20, 20]`); `elapsedCountsFromSavedStart` (saved `startedAt` 100 s ago: first event elapsed 100); `elapsedFromCLISubmittedAt` (no `started_at`); `stageIsReported` (`running` with stage `transcribe`); `retryEventsCarryTheError` (one 503: an event with `retries == 1` and `retrying` set, then `retries == 0`); `resubmitsReported`; `finishReportsDeleting`. |
| Can be cancelled between polls leaving a resumable state | `cancelDuringPollWaitLeavesWaiting` (`clock.failNextSleep(with: CancellationError())` after `queued`: throws `CancellationError`, store `.waiting` with the id, no DELETE; a second runner on the store: 0 uploads, finishes); `cancelledTaskSendsNothing` (run inside a `Task` cancelled before it starts: `CancellationError`, 0 requests, 0 saves); `cancellationIsNotRetried` (transport throws `CancellationError` on a poll: thrown at once, no sleep, `retries` never reported above 0); `cancelDuringUploadLeavesSubmitting`. |
| Tests cover every branch with the fake transport and clock | All of the above. The verifier's mutation checks (section 7, step 6) show the tests bite. |
| Key parity cannot drift (own) | Python side: `make lint` runs `request_key_cases.py --check`, which fails when `request_key` or `_summary_key` changes and the fixture is not regenerated. Swift side: `transcriptionMatchesPython` and `summaryMatchesPython`. |
| No token, transcript or instructions in state files (own) | `MeetingJobStateFileTests.stateFilesHoldNoSecretsOrText` (after a summary run with a distinctive transcript and custom instructions, and a transcription run with a glossary: neither file's bytes contain `TestEnv.tokenText`, the transcript, the instructions or the glossary). |
| Existing tests pass unchanged (own) | The whole suite; the verifier checks no existing test file is modified. |

Fakes: `FakeJobStateStore` is new, in `Tests/EarshotCoreTests/Fakes/` beside
`FakeTransport` and `FakeClock`. `ProgressLog`, `JobScript`, `RunnerHarness`
and `RequestKeyCases` are helpers in `Support/`, not fakes. To check what was
saved at the moment of a request, a test uses `FakeTransport.setHandler` with a
closure that reads `store.current` (both are `@unchecked Sendable` classes).

## 7. Verification

In the sandbox, from `/home/sandy/dev/earshot`:

1. `make check`: passes. Lint prints `request keys match python/transcribe.py
   and python/summarize.py` after the summary reference line. The Swift
   Testing run ends with every test passed, none skipped.
2. `swift test --package-path apps/EarshotCore 2>&1 | grep -E '✘|failed'`: no
   output.
3. `python3 -I apps/ci/request_key_cases.py --check; echo $?`: `0`. Then
   `python3 -I -c "import json; d=json.load(open('apps/EarshotCore/Tests/Fixtures/request-key-cases.json')); print(len(d['sha256']), len(d['transcription']), len(d['summary']), any(c['key']=='ddb7cfc0ce7f9260' for c in d['transcription']))"`:
   at least `131 12 6 True`.
4. Python reads the Swift shape and resumes it. Run:
   ```sh
   python3 -I - <<'EOF'
   import json, os, sys, tempfile
   sys.path.insert(0, "python"); import transcribe
   d = tempfile.mkdtemp(); p = os.path.join(d, "far_remote.flac")
   open(p, "wb").write(b"\0" * 2048); os.utime(p, ns=(1795856400750000000,) * 2)
   json.dump({"jobs": {"far": {"job_id": "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01", "key": "ddb7cfc0ce7f9260",
              "phase": "waiting", "resubmits": 0, "started_at": "2026-11-28T09:00:00Z",
              "submitted_at": "2026-11-28T09:00:00Z"}}}, open(os.path.join(d, ".earmark.json"), "w"))
   s = transcribe.load_state(d)["jobs"]["far"]
   print(bool(s.get("job_id")) and s.get("key") == transcribe.request_key(p, "Kong Kafka", "en"))
   EOF
   ```
   prints `True` (the condition `submit_jobs` uses to resume).
5. Drift bites: copy `python/transcribe.py` aside, change `"|"` to `":"` in
   `request_key`, run `python3 -I apps/ci/request_key_cases.py --check`: exits
   1 with the out-of-date message. Restore; `git diff --quiet python/`
   succeeds. Then back up the fixture, change one hex digit of a `key`, run
   `swift test --package-path apps/EarshotCore --filter RequestKeyTests`:
   fails. Restore.
6. Behaviour bites (revert each after): change one round constant in
   `PortableSHA256`: `nistVectors` fails. Drop 504 from `isTransient`:
   `transientPollErrorsRetried` fails. Compare `resubmits > maxResubmits`
   instead of `>=`: `atMostThreeResubmits` fails. Delete the job inside `run`
   before returning `.finished`: `runDoesNotDelete` fails. Skip the save after
   the accept: `killedAtEveryRequest` fails. Catch `CancellationError` as
   transient: `cancellationIsNotRetried` fails. Keep the job id when saving a
   failure: `failedJobEnds` fails. Sleep before the first poll:
   `pollsOnTheClock` fails. Use `rounded()` instead of `.towardZero`:
   `wholeSecondsTruncatesTowardZero` fails.
7. `git diff --name-status apps -- apps/EarshotCore/Tests apps/EarshotCore/Package.swift`
   (against the `apps` branch): every line starts with `A`.
8. `grep -rn '^ *\(@[A-Za-z_]* \)*import ' apps/EarshotCore/Sources`: only
   Foundation and FoundationNetworking.
9. Privacy: `grep -rnE 'https?://' apps/EarshotCore apps/ci/request_key_cases.py`
   shows only `earmark.example.invalid` and `192.0.2.x`; no logging calls
   (`print(`, `NSLog`, `os_log`, `Logger`) in `apps/EarshotCore/Sources`; no
   em-dash in the new sources (`grep -rn $'—' apps/EarshotCore/Sources`
   prints nothing).
10. `git status --porcelain`: changes only under `apps/EarshotCore/`,
    `apps/ci/request_key_cases.py`, `Makefile`, `apps/DESIGN.md` and
    `apps/steps/`.

CI:

- `lint` (ubuntu-latest) runs `make lint`, now including the request key check
  against `python/transcribe.py` and `python/summarize.py`.
- `core` (swift:6.0.3 container) runs the package tests.
- `apple` (macos-26) runs the package tests with Xcode 26's toolchain, which
  proves `JSONSerialization`, atomic writes, `setAttributes` mtimes and the
  generic runner compile and behave the same on macOS.

Device checks: none. This step has no app-layer code.

## 8. Deviations

- **Up to three resubmits, not Python's two.** The brief says "resubmit, at
  most three times, then fail". Python allows three submissions in total. The
  plan follows the brief (four submissions), and `maxResubmits` is a policy
  value if the operator prefers Python's count.
- **Transient retries also on submit, fetch and delete.** The brief names
  polling; Python retries only polls. A submit or delete gets two retries
  (`maxRequestRetries`), a fetch the poll limit. The phone uploads "on any
  network" (DESIGN 2.13), where a short drop is common.
- **`Retry-After` stretches a wait** up to 60 s. Python ignores it. A wait is
  never shorter than the poll interval.
- **Failed, skipped and superseded jobs are deleted best effort.** Python
  leaves them. Contract section 9 says a job's staged upload and
  `initial_prompt` stay until DELETE, and DESIGN 7 says the apps delete each
  job from earmark. The success path still deletes only after the caller
  confirms the result is stored, as the brief requires.
- **Resuming from `submitting` uploads again.** There is no job id yet, so
  nothing else is possible; earmark's dedupe window returns the same job when
  the first upload did land. Every later phase resumes without uploading.
- **A failure is saved, not just cleared.** Python pops the entry. The apps
  save a `failed` state without a job id, so the meeting can show the reason
  and Retry after a relaunch (steps 14, 20) and does not upload again on every
  launch. The CLI reads it as "no job" and submits again, as before.
- **A skipped job ends the run.** The brief says so; Python continues with a
  warning for a skipped channel. Step 08 turns a skipped call channel into the
  "call channel was silent" warning.
- **`Makefile` `lint`** runs the new Python check, as steps 02 and 03 did for
  their parity tables; CI's `lint` job is the one with Python.
- **`apps/DESIGN.md` 4.2** gains one paragraph: the state files keep the
  CLI's shape plus the apps' fields, the request keys are the CLI's (pure
  Swift SHA-256), and an unreadable state means submit again. A clarification;
  no operator decision changes.

## 9. Out of scope

- Writing `transcript.json`, `transcript.md` and `notes.md`, speaker labels,
  and building the summary input from a transcript: step 05. The caller of
  this runner stores the result.
- Two-channel call jobs (`POST /v1/calls`) and a skipped call channel as a
  warning: step 08, as a third `JobSpec`. Which slot a call job uses in
  `.earmark.json` is step 08's decision.
- The iOS background upload: step 11 builds the wrapper and step 14 wires it.
  They need a way to hand a prepared body (`EarmarkClient.prepareTranscriptionUpload`)
  to a background session and give the runner the answer after a relaunch
  (`EarmarkClient.acceptedJob(from:)` decodes it). That hook, which moves a
  `submitting` state to `waiting` from an outside answer, belongs in
  EarshotCore and is left for step 11's plan to add next to `run`. Until then,
  a caller whose background upload is still in flight must not call `run`.
- Upload byte progress: the transport has none; step 11.
- Making sure only one runner works on a meeting at a time, scheduling runs
  when the app becomes active, notifications: steps 14 and 20.
- Messages for transcription failures shown to the user: steps 14 and 20
  (`JobFailure.detail` is earmark's text; summary failures already map through
  `summaryFailure`).
