# Step 02: earmark client: transcriptions

No operator decision is needed for this step. `apps/DESIGN.md` section 4.1 gains
two clarifying bullets (section 8 below).

## 1. Outcome

EarshotCore has an `EarmarkClient` that, through `HTTPTransport`, submits one
audio file to `POST /v1/transcriptions`, reads `GET /v1/jobs/{id}`, fetches
`GET /v1/jobs/{id}/transcript?format=json` and sends `DELETE /v1/jobs/{id}`, per
contract sections 1, 2, 5, 6, 9 and 10. The multipart body is built by a
general `MultipartForm` (step 08 reuses it for `near` and `far`) and is always
written to a staging file, so a platform uploader can stream it; the request
carries the exact Content-Length. The glossary is trimmed by
`InitialPrompt.trim`, which matches `trim_prompt` in `python/earmark.py` on a
committed table of cases that a Python check regenerates in `make lint`.
Responses decode into `EarmarkJob`, `AcceptedJob` and `EarmarkTranscript`,
tolerant of unknown fields and of unknown `kind`, `stage` and `status` values.
`EarmarkError` gains a stored `reason` a caller can switch on (401, 404, 409,
410, 413, 415, 422, 503 with Retry-After, no response, unreadable answer,
other), and the bearer token is redacted from every error, header dump and
client description. The client does no polling and no retrying; that is
step 04.

## 2. Findings

All probes ran in a scratch package with `Swift version 6.0.3
(swift-6.0.3-RELEASE)`, `aarch64-unknown-linux-gnu`, and Python 3.13.5.

- **Python's whitespace is not Foundation's.** `trim_prompt` uses
  `str.strip()`, whose set is exactly these 29 scalars (enumerated with
  `chr(c).isspace()` over all code points): U+0009 to U+000D, U+001C to
  U+001F, U+0020, U+0085, U+00A0, U+1680, U+2000 to U+200A, U+2028, U+2029,
  U+202F, U+205F, U+3000. Compared on Linux over every scalar:
  `CharacterSet.whitespacesAndNewlines` lacks U+001C to U+001F and includes
  U+200B; `Unicode.Scalar.Properties.isWhitespace` lacks U+001C to U+001F.
  So the Swift trim must use an explicit table of those 29 values. (Apple's
  Foundation may differ again; the explicit table makes the result the same on
  both.)
- **Python counts code points.** `len(text)`, `text[-cap:]` and slicing are on
  code points. Swift must work on `unicodeScalars`, not `Character`s: probed
  `trim_prompt("é" * 8, cap=5)` gives `"́éé"`
  (a leading lone combining mark), which only a scalar-level cut reproduces.
- **Swift `String ==` is canonical equivalence.** Probed:
  `"\u{e9}" == "e\u{301}"` is `true`, while their `unicodeScalars` arrays
  differ. Every parity assertion must compare
  `Array(a.unicodeScalars) == Array(b.unicodeScalars)`, or a wrong trim of a
  combining sequence passes. `JSONDecoder` keeps scalars as written (no
  normalisation), decodes surrogate-pair escapes (`😀`) to one
  scalar, and decodes `\u001c`, `\u0085`, ` `, `\r\n` exactly.
- **Reference values** from `python3 -I` with `python/earmark.py` (these become
  named tests besides the table):

  | input | cap | result |
  |---|---|---|
  | `"  short "` | 100 | `("short", False)` |
  | `"alpha beta gamma delta"` | 13 | `("gamma delta", True)` |
  | `None`, `""`, `"   "` | 1000 | `(None, False)` |
  | `"a" + ";" * 20` | 10 | `("", True)` |
  | `"x" * 20` | 10 | `("xxxxxxxxxx", True)` |
  | `"ab cdefghij"` | 10 | `("cdefghij", True)` |
  | `"\x1c hello \x1f"` | 100 | `("hello", False)` |
  | `"​ hi ​"` | 100 | unchanged, `False` |
  | `"\xa0word　"` | 100 | `("word", False)` |
  | `"one,two;three four"` | 12 | `("o;three four", True)` |
  | `"a\r\nb c d e f"` | 9 | `("c d e f", True)` |

  Note `("", True)`: a trim can produce an empty string, which must then be
  left out of the form (Python's `submit_transcription` sends the field only
  `if initial_prompt:`).
- **Python framing** (`submit_transcription`): each text field is
  `--B\r\nContent-Disposition: form-data; name="N"\r\n\r\n<utf-8 value>\r\n`,
  text fields first (`initial_prompt`, then `language`), then
  `--B\r\nContent-Disposition: form-data; name="file"; filename="F"\r\nContent-Type: audio/flac\r\n\r\n`,
  the bytes, and `\r\n--B--\r\n`. Content-Length is head + file + tail. The
  boundary is `earshot-` + 32 hex digits. Accepted statuses: submit 200, 201,
  202; job and transcript 200; delete 200, 202, 204. Headers on every request:
  `Accept: application/json` and `Authorization: Bearer <token>`. Upload
  timeout `max(60, 600)`, other requests 60 s. The reference retries polls on
  no response, 502, 503, 504, and treats 404 and 410 as "send again"
  (`wait_jobs`, `run` in `python/transcribe.py`); that policy is step 04's.
- **Redaction through reflection works.** A struct holding a token type that
  conforms to `CustomStringConvertible`, `CustomDebugStringConvertible` and
  `CustomReflectable` (empty `Mirror`) prints the token's redacted text under
  `"\(x)"`, `String(reflecting:)` and `dump(_:to:)`. Without
  `CustomReflectable`, `dump` walks the stored properties and prints the raw
  string. The same applies to `HTTPHeaders`, whose `fields` array would
  otherwise dump the `Authorization` value.
- **URL handling on Linux Foundation.** `URL(string: "https://")` is non-nil
  with an empty host, so the endpoint check must require a non-empty `host`.
  `URLComponents` exposes `user`, `password`, `query`, `fragment` and `port`;
  setting `percentEncodedPath = prefix + "/v1/jobs/abc/transcript"` and
  `queryItems = [format=json]` on
  `https://earmark.example.invalid:8443/pre/` gives
  `https://earmark.example.invalid:8443/pre/v1/jobs/abc/transcript?format=json`.
- **JSON numbers.** `JSONDecoder` decodes an integer `5` into a `Double`
  field, and ignores unknown keys at any depth by default.
- **Dates.** `ISO8601DateFormatter()` (default options) parses
  `2026-11-28T09:00:00Z` and `...+00:00` but not fractional seconds; with
  `[.withInternetDateTime, .withFractionalSeconds]` it parses fractional
  seconds but not the plain form. A tolerant parser tries both.
- **Streaming copy.** `FileHandle(forReadingFrom:)`, `read(upToCount:)` (loop
  until nil or empty), `FileHandle(forWritingTo:)` (file must exist first;
  create it with `FileManager.createFile`), `write(contentsOf:)`, `close()`
  copy a 3 MB file in 1 MiB chunks on Linux; `attributesOfItem(atPath:)[.size]`
  and `resourceValues(forKeys: [.fileSizeKey])` both report the size.
- **Fixture placement.** A directory `Tests/Fixtures/` holding `.json` and `.py`
  files next to (not inside) the test target's directory produces no
  "unhandled file" warning from SwiftPM 6.0.3. Files inside
  `Tests/EarshotCoreTests/` would need `exclude:` or `resources:` in the
  manifest; avoid that so `PackageManifestTests` stays as is. Tests find files
  from `#filePath`, as step 01's import scan does.
- **Python in CI.** CI's `core` job runs in the `swift:6.0.3` container, which
  is not guaranteed to have a `python3` binary. CI's `lint` job
  (`ubuntu-latest`, `make lint`) does. So the Python parity check goes in
  `make lint`, which `make check` also runs in the sandbox.
- **Not checked here:** anything under Xcode. The package code is plain
  Foundation; CI's macOS job (`check-apple.sh` runs `swift test` on the
  package) is the check that Apple's Foundation agrees on the URL, date and
  JSON behaviour above.

## 3. Files

Create, under `apps/EarshotCore/Sources/EarshotCore/`:

| File | Purpose |
|---|---|
| `EarmarkEndpoint.swift` | `EarmarkEndpoint` (validated https base URL and path prefix) and `EarmarkToken` (redacted secret). |
| `EarmarkModels.swift` | `JobID`, `JobStatus`, `JobKind`, `AcceptedJob`, `EarmarkJob`, `EarmarkTranscript`, and the internal tolerant date parser. |
| `EarmarkClient.swift` | `EarmarkClient`, `TranscriptionOptions`, `PreparedTranscriptionUpload`, `TranscriptionSubmission`. |
| `EarmarkRequestError.swift` | `EarmarkRequestError`, local failures before any request. |
| `MultipartForm.swift` | `MultipartForm`: parts, boundary, streaming write to a file. |
| `InitialPrompt.swift` | `InitialPrompt.trim` and the Python whitespace table. |
| `WhisperLanguage.swift` | The 100 codes of contract section 11 and normalisation. |

Change:

| File | Change |
|---|---|
| `Sources/EarshotCore/EarmarkError.swift` | Add `Reason`, stored `reason`, `retryAfter`, the redacting initialisers and `unexpectedResponse(_:route:)`. Existing initialisers and `description` keep their behaviour (section 4.4). |
| `Sources/EarshotCore/HTTPTransport.swift` | `HTTPHeaders` gains redacting `description`, `debugDescription` and `customMirror`. Nothing else changes. |
| `Makefile` | One line in `lint`: run the trim parity check (section 4.9). |
| `apps/DESIGN.md` | Section 4.1, two bullets (section 8). Already made by the planner. |

Create, test side:

| File | Purpose |
|---|---|
| `apps/EarshotCore/Tests/Fixtures/trim-prompt-cases.json` | Generated table of `trim_prompt` inputs and outputs. Written by the script below, never by hand. |
| `apps/ci/trim_prompt_cases.py` | Generates the table from `python/earmark.py` (`--write`) or checks the committed copy (`--check`, the default). |
| `Tests/EarshotCoreTests/Support/RepoFiles.swift` | Paths from `#filePath`: package root, `Tests/Fixtures`, `apps/contract/api-v1.md`; a fresh temp directory helper. |
| `Tests/EarshotCoreTests/Support/ContractExamples.swift` | Reads a named section 12 example block and the section 11 language block out of `apps/contract/api-v1.md`. |
| `Tests/EarshotCoreTests/Support/MultipartParser.swift` | A strict test-side `multipart/form-data` parser. |
| `Tests/EarshotCoreTests/InitialPromptTests.swift` | Trim behaviour and Python parity. |
| `Tests/EarshotCoreTests/WhisperLanguageTests.swift` | Codes match the contract; normalisation. |
| `Tests/EarshotCoreTests/MultipartFormTests.swift` | Framing, Content-Length, file writing, validation. |
| `Tests/EarshotCoreTests/EarmarkEndpointTests.swift` | Endpoint and token validation, URL building. |
| `Tests/EarshotCoreTests/EarmarkModelsTests.swift` | Decoding the contract examples, unknown fields and values. |
| `Tests/EarshotCoreTests/EarmarkSubmitTests.swift` | Prepare and submit through `FakeTransport`. |
| `Tests/EarshotCoreTests/EarmarkJobRoutesTests.swift` | Job, transcript, delete through `FakeTransport`. |
| `Tests/EarshotCoreTests/EarmarkErrorReasonTests.swift` | Status to reason mapping, Retry-After, unexpected answers. |
| `Tests/EarshotCoreTests/TokenSecrecyTests.swift` | The token in no error text, description or dump. |

Do not edit the existing test files (`EarmarkErrorTests.swift` and the rest);
they must pass unchanged. Fakes stay in `Tests/EarshotCoreTests/Fakes/` and are
not changed; helpers that are not fakes go in `Support/`. No change to
`Package.swift`, `apps/ci/check-core.sh`, `apps/ci/check-apple.sh`,
`apps/ci/ci.yml` or `.github/`. No host action is needed.

## 4. Interfaces

All public types are `Sendable`. Only Foundation (and FoundationNetworking
under `#if canImport`) is imported.

### 4.1 EarmarkEndpoint and EarmarkToken

```swift
/// The earmark base URL: https, a host, an optional port and path prefix.
public struct EarmarkEndpoint: Sendable, Equatable, CustomStringConvertible {
    /// Normalised: scheme "https", host, port if given, path prefix with
    /// trailing slashes removed ("" for none). No user, password, query, fragment.
    public let baseURL: URL
    /// Trims surrounding whitespace first. nil when the scheme is not https
    /// (case-insensitive), the host is empty, or a user, password, query or
    /// fragment is present (an empty "?" or "#" counts as present).
    public init?(string: String)
    public init?(url: URL)
    public var description: String          // baseURL.absoluteString
    /// prefix + path, with query items; `path` starts with "/v1/".
    func url(path: String, query: [URLQueryItem] = []) -> URL   // internal
}

/// The bearer token. Never printed: description, debugDescription and dump
/// all show "EarmarkToken(redacted)".
public struct EarmarkToken: Sendable, Equatable, CustomStringConvertible,
                            CustomDebugStringConvertible, CustomReflectable {
    /// Trims surrounding whitespace and newlines. nil when the result is empty
    /// or holds any scalar outside U+0021...U+007E (no spaces, no CR/LF, so it
    /// cannot inject a header).
    public init?(_ raw: String)
    /// For writing to the Keychain (step 11) only.
    public func withSecret<R>(_ body: (String) throws -> R) rethrows -> R
    public var description: String         // "EarmarkToken(redacted)"
    public var debugDescription: String    // same
    public var customMirror: Mirror        // Mirror(self, children: [])
    let value: String                      // internal
}
```

### 4.2 Models

```swift
/// A job id as earmark issues it. Checked before it goes into a URL path.
public struct JobID: Sendable, Hashable, Codable, CustomStringConvertible {
    public let rawValue: String
    /// nil unless 1...128 scalars, each ASCII letter, digit, "-" or "_".
    public init?(_ raw: String)
    // Codable as a single JSON string; decoding an invalid id throws
    // DecodingError.dataCorrupted.
}

public enum JobStatus: Sendable, Hashable, Codable {
    case queued, running, done, failed, skipped
    case unknown(String)                 // any other string, kept as sent
    public init(rawValue: String)        // exact, lowercase match; else .unknown
    public var rawValue: String
    public var isTerminal: Bool          // done, failed, skipped; unknown is false
}

public enum JobKind: Sendable, Hashable, Codable {
    case transcription, summary
    case unknown(String)
    public init(rawValue: String)
    public var rawValue: String
}

/// The 202 answer to a submit: {"job_id", "status"}.
public struct AcceptedJob: Sendable, Equatable, Decodable {
    public let jobID: JobID                 // "job_id", required
    public let status: JobStatus?           // "status", optional
}

/// GET /v1/jobs/{id} and the DELETE answer (contract section 5).
public struct EarmarkJob: Sendable, Equatable, Decodable {
    public let jobID: JobID                 // "job_id", required
    public let kind: JobKind?               // "kind"; nil when absent or null (1.0 servers)
    public let status: JobStatus            // "status", required
    public let stage: String?               // "stage", any string, informational
    public let error: String?               // "error", untrusted text, verbatim
    public let createdAt: Date?             // "created_at"; nil if absent, null or unparseable
    public let updatedAt: Date?             // "updated_at"; same
    public let language: String?            // "language"
    public let durationSeconds: Double?     // "duration_s"
    public let purgedAt: Date?              // "purged_at"; nil if absent, null or unparseable
    public let isPurged: Bool               // true when "purged_at" is present and not null
}

/// GET /v1/jobs/{id}/transcript?format=json (contract section 6).
public struct EarmarkTranscript: Sendable, Equatable, Decodable {
    public struct Segment: Sendable, Equatable, Decodable {
        public let start: Double            // required
        public let end: Double              // required
        public let text: String             // required, verbatim (not trimmed)
    }
    public let jobID: JobID?                // "job_id", optional
    public let language: String?
    public let durationSeconds: Double?     // "duration_s"
    public let segments: [Segment]          // required
    public let warnings: [String]           // absent or null gives []
}
```

Each Decodable type has public memberwise inits too, so later steps and tests
can build values. Dates: decode the field as `String?`; parse with
`ISO8601DateFormatter` options `[.withInternetDateTime, .withFractionalSeconds]`,
then `[.withInternetDateTime]`; a formatter is created per call (no shared
non-Sendable static).

### 4.3 EarmarkClient

```swift
public struct TranscriptionOptions: Sendable, Equatable {
    public var initialPrompt: String?       // the raw glossary; trimmed by the client
    public var language: String?            // any case; blank means detect
    public var filename: String?            // name sent in the form; default: the audio's last path component
    public init(initialPrompt: String? = nil, language: String? = nil, filename: String? = nil)
}

public struct PreparedTranscriptionUpload: Sendable, Equatable {
    public let request: HTTPRequest         // POST, body .file(bodyURL), headers set
    public let bodyURL: URL                 // the staged multipart body; the caller deletes it
    public let contentLength: Int64         // equals the Content-Length header and the file size
    public let initialPrompt: String?       // what initial_prompt carries; nil when the field is left out
    public let language: String?            // what language carries (lowercased); nil when left out
    public let promptWasTrimmed: Bool
}

public struct TranscriptionSubmission: Sendable, Equatable {
    public let job: AcceptedJob
    public let promptWasTrimmed: Bool
}

public struct EarmarkClient: Sendable {
    public static let requestTimeout: TimeInterval = 60
    public static let uploadTimeout: TimeInterval = 600

    public let endpoint: EarmarkEndpoint
    public init(endpoint: EarmarkEndpoint, token: EarmarkToken, transport: any HTTPTransport)

    /// Validates, trims the prompt, writes the multipart body into
    /// `stagingDirectory` (created if missing) and returns the request.
    /// Sends nothing.
    public func prepareTranscriptionUpload(
        audio: URL, options: TranscriptionOptions = TranscriptionOptions(),
        stagingDirectory: URL, boundary: String = MultipartForm.makeBoundary()
    ) async throws -> PreparedTranscriptionUpload

    /// Reads a submit answer, for a caller that sent the prepared request
    /// itself (a background upload). Non-accepted status: EarmarkError from
    /// the response; accepted status with a bad body: unexpectedResponse.
    public func acceptedJob(from response: HTTPResponse) throws -> AcceptedJob

    /// prepare + send + acceptedJob(from:). Deletes the staged body file
    /// afterwards whatever happened.
    public func submitTranscription(
        audio: URL, options: TranscriptionOptions = TranscriptionOptions(),
        stagingDirectory: URL
    ) async throws -> TranscriptionSubmission

    public func job(_ id: JobID) async throws -> EarmarkJob
    public func transcript(_ id: JobID) async throws -> EarmarkTranscript
    /// nil when earmark answered 202 or 204 with an empty body.
    @discardableResult
    public func deleteJob(_ id: JobID) async throws -> EarmarkJob?
}
```

Requests:

| Call | Method and path (after the prefix) | Accepted statuses | Timeout |
|---|---|---|---|
| submit | `POST /v1/transcriptions` | 200, 201, 202 | `uploadTimeout` |
| job | `GET /v1/jobs/{id}` | 200 | `requestTimeout` |
| transcript | `GET /v1/jobs/{id}/transcript?format=json` | 200 | `requestTimeout` |
| delete | `DELETE /v1/jobs/{id}` | 200, 202, 204 | `requestTimeout` |

Headers, in this order: `Authorization: Bearer <token>`, `Accept:
application/json`; submit adds `Content-Type: multipart/form-data;
boundary=<b>` and `Content-Length: <decimal>`. Nothing else (no User-Agent,
no client identifier).

### 4.4 EarmarkError additions

```swift
extension EarmarkError {
    public enum Reason: Sendable, Equatable {
        case unauthorized                         // 401
        case notFound                             // 404
        case conflict                             // 409: not ready, failed, skipped, still running on DELETE
        case gone                                 // 410
        case tooLarge                             // 413
        case unsupportedMediaType                 // 415
        case rejected                             // 422
        case unavailable(retryAfter: TimeInterval?) // 503
        case noResponse                           // status nil
        case unexpectedResponse                   // an accepted status whose body could not be read
        case other(status: Int)                   // any other status (500, 502, 504, 3xx, ...)
    }
}

public struct EarmarkError {   // existing type; additions only
    public let reason: Reason                     // new stored property
    public var retryAfter: TimeInterval? { get }  // from .unavailable, else nil

    public init(status: Int?, detail: String)                 // existing; reason from status, 503 -> .unavailable(retryAfter: nil)
    public init(status: Int?, detail: String, reason: Reason) // new
    public init(response: HTTPResponse)                       // existing; now reads Retry-After for 503
    public init(response: HTTPResponse, redacting secrets: [String])
    public init(noResponse error: any Error)                  // existing
    public init(noResponse error: any Error, redacting secrets: [String])
    /// status = response.status, reason .unexpectedResponse,
    /// detail "earmark's answer to <route> could not be read" (route like
    /// "GET /v1/jobs/{id}", a template: no id, no body text).
    public static func unexpectedResponse(_ response: HTTPResponse, route: String) -> EarmarkError
    public static let redactedMarker = "[redacted]"
}
```

`Equatable` stays synthesized and now includes `reason`. `description` is
unchanged.

### 4.5 EarmarkRequestError

```swift
/// A request refused on the device, before anything was sent.
public enum EarmarkRequestError: Error, Sendable, Equatable {
    case unknownLanguage(String)       // not one of the section 11 codes
    case fileMissing(field: String)    // the audio for a form field cannot be read
    case fileEmpty(field: String)      // zero bytes (earmark would answer 422)
    case fileChanged(field: String)    // its size changed while the body was written
    case invalidForm(String)           // bad boundary, field name or content type; boundary inside a text value
    case stagingFailed(String)         // the body file could not be created or written
}
```

### 4.6 MultipartForm

```swift
public struct MultipartForm: Sendable {
    public enum Part: Sendable, Equatable {
        case text(name: String, value: String)
        case file(name: String, filename: String, contentType: String, url: URL)
    }
    /// "earshot-" + 32 lowercase hex digits from a random UUID.
    public static func makeBoundary() -> String
    public let boundary: String
    public private(set) var parts: [Part]
    /// Throws invalidForm unless 1...70 ASCII letters, digits, "-" or "_".
    public init(boundary: String = MultipartForm.makeBoundary()) throws
    public mutating func append(_ part: Part)
    public var contentType: String           // "multipart/form-data; boundary=<boundary>"
    /// Writes the whole body to `destination` (replacing it), streaming each
    /// file in 1 MiB chunks, checking cancellation between chunks. Returns the
    /// bytes written. Deletes the partial file on any failure.
    public func write(to destination: URL) async throws -> Int64
}
```

Bytes, exactly (`B` the boundary):

```
for each part, in order:
  "--B\r\n"
  text: "Content-Disposition: form-data; name=\"<name>\"\r\n\r\n" + utf8(value) + "\r\n"
  file: "Content-Disposition: form-data; name=\"<name>\"; filename=\"<filename>\"\r\n"
        + "Content-Type: <contentType>\r\n\r\n" + file bytes + "\r\n"
then "--B--\r\n"
```

This is byte-identical to Python's body for the same boundary, fields and
file. Validation at `write`: names are 1...64 ASCII letters, digits or `_`;
content types are 1...100 ASCII letters, digits or `/.+-`; a text value that
contains the boundary string is `invalidForm`. The filename is sanitised, not
refused: each scalar outside ASCII letters, digits, `.`, `-` and `_` becomes
`_`, and an empty result becomes `audio`.

### 4.7 InitialPrompt

```swift
public enum InitialPrompt {
    public static let maxCharacters = 1000      // contract section 2
    public struct Trimmed: Sendable, Equatable {
        public let text: String?                // nil for no prompt
        public let wasTrimmed: Bool
    }
    /// trim_prompt in python/earmark.py, on Unicode scalars. cap >= 1.
    public static func trim(_ text: String?, cap: Int = maxCharacters) -> Trimmed
    /// The 29 scalars of Python's str.isspace.
    static func isPythonWhitespace(_ scalar: Unicode.Scalar) -> Bool   // internal
}
```

Algorithm, on `Array(text.unicodeScalars)`, mirroring Python line by line:

1. nil, or empty after stripping Python whitespace from both ends: `(nil, false)`.
2. Count of scalars `<= cap`: `(stripped, false)`.
3. `cut` = last `cap` scalars. `sp` = index of the first U+0020 in `cut`.
   If `sp` exists and `sp < cap / 2` (integer division), drop `cut[0...sp]`.
4. Drop leading scalars that are U+0020, `,` or `;`. Return `(cut, true)`,
   which may be `""`.

`cap < 1` is a precondition failure (Python's `text[-0:]` is the whole string;
never needed).

### 4.8 WhisperLanguage

```swift
public enum WhisperLanguage {
    public static let codes: Set<String>        // the 100 codes of section 11
    /// Trims whitespace and newlines and lowercases. nil when blank (detect).
    /// Throws EarmarkRequestError.unknownLanguage(original) when not a code.
    public static func normalize(_ raw: String?) throws -> String?
}
```

### 4.9 Trim parity table and its check

`apps/EarshotCore/Tests/Fixtures/trim-prompt-cases.json` is a JSON array of
objects `{"cap": Int, "input": String|null, "name": String, "text":
String|null, "trimmed": Bool}`, written by
`json.dumps(cases, ensure_ascii=True, indent=1, sort_keys=True) + "\n"`.

`apps/ci/trim_prompt_cases.py` (stdlib only, run as `python3 -I`):

- Imports `earmark` from `Path(__file__).resolve().parents[2] / "python"`
  inserted at the front of `sys.path`. Always passes `cap=` explicitly so
  `EARSHOT_EARMARK_PROMPT_MAX` never changes the result.
- Cases: every row of the table in section 2, plus edge cases: lengths
  exactly `cap`, `cap + 1`; a space at index `cap // 2 - 1` and at
  `cap // 2` of the cut; leading `,`, `;` and spaces after the cut; a
  newline-separated glossary with no spaces; tabs; U+0085, U+2028, U+00A0,
  U+3000, U+1680, U+001C, U+001F, U+200B at both ends; emoji with a skin-tone
  modifier; `e` + U+0301 straddling the cut; CJK text; `\r\n`. Then 150
  pseudo-random cases from `random.Random(20261129)`: 0 to 60 pieces drawn
  from `["a", "b", "Z", "0", " ", ",", ";", "\t", "\n", "\r\n", " ",
  "　", " ", "\x1c", "\x1f", "\x85", " ", "​", "é",
  "é", "日", "\U0001F600", "\U0001F44D\U0001F3FD", "-", "."]`, cap
  from `[1, 2, 3, 5, 8, 13, 21, 40]`; and 20 cases at cap 1000 built from a
  fixed word list joined by `" "`, `", "` or `"\n"` to 900 to 1300 code
  points. No NUL and no lone surrogate. Names are unique (`"random-017"`).
- `--write` writes the file; `--check` (default) regenerates in memory and
  compares with the file's text, printing
  `trim-prompt-cases.json is out of date; run python3 -I apps/ci/trim_prompt_cases.py --write`
  and exiting 1 when they differ.

`Makefile`, in `lint`, after the `py_compile` line:

```make
	@python3 -I apps/ci/trim_prompt_cases.py --check && echo "trim_prompt table matches python/earmark.py"
```

### 4.10 Test support (test target only)

```swift
enum RepoFiles {
    static var packageRoot: URL       // from #filePath
    static var fixtures: URL          // packageRoot/Tests/Fixtures
    static var contract: URL          // packageRoot/../contract/api-v1.md
    static func temporaryDirectory() throws -> URL   // new unique dir under FileManager temp
}
enum ContractExamples {
    /// The fenced block after "<!-- api-v1-example:<name> -->". Throws if absent.
    static func text(_ name: String) throws -> String
    static func data(_ name: String) throws -> Data
    /// The codes in the fenced block after "<!-- api-v1-languages -->".
    static func languageCodes() throws -> [String]
}
struct MultipartParser {
    struct Part { let headers: [String: String]; let name: String; let filename: String?; let body: Data }
    /// Strict: the body must start with "--B\r\n", end with exactly
    /// "--B--\r\n", and have no preamble or epilogue; throws otherwise.
    static func parse(_ body: Data, contentType: String) throws -> [Part]
}
```

## 5. Behaviour and edge cases

- **Order inside `prepareTranscriptionUpload`:** `Task.checkCancellation()`;
  normalise the language (throws before touching files); trim the prompt; stat
  the audio (`fileMissing(field: "file")` if it cannot be read,
  `fileEmpty` if zero bytes); build the form (`initial_prompt` only when the
  trimmed text is non-nil and non-empty, then `language` when non-nil, then
  `file`); write it to `stagingDirectory/earmark-upload-<UUID>.multipart`;
  the written byte count is the Content-Length. Nothing is sent.
- **Content type of the file part** from the lowercased extension: `flac`
  `audio/flac`, `wav` `audio/wav`, `m4a` `audio/mp4`, `mp3` `audio/mpeg`,
  anything else `application/octet-stream` (earmark then decides by name and
  may answer 415).
- **Size check while writing.** `write(to:)` stats each file, copies exactly
  that many bytes in 1 MiB chunks, then reads once more. Reaching end of file
  early, or finding a byte after the stat size, is `fileChanged` (a recording
  still being written) and the partial body file is removed. The returned
  count is what was written.
- **`submitTranscription` cleans up.** It removes the staged body with
  `defer`, after the send returns or throws, and after a decode failure. The
  caller of `prepareTranscriptionUpload` owns the file instead.
- **Sending, for every route:** `try Task.checkCancellation()` first. Then
  `transport.send`. If it throws: `CancellationError` is rethrown unchanged;
  an `EarmarkError` is rethrown unchanged; any other error is rethrown as
  `CancellationError` if `Task.isCancelled`, else wrapped as
  `EarmarkError(noResponse:redacting: [token])`. A status outside the
  route's accepted set becomes `EarmarkError(response:redacting: [token])`.
  An accepted status whose body fails to decode becomes
  `EarmarkError.unexpectedResponse(response, route:)`.
- **Reason mapping** (`init(status:detail:)` and `init(response:)`): nil to
  `.noResponse`; 401, 404, 409, 410, 413, 415, 422 to their cases; 503 to
  `.unavailable(retryAfter:)`; anything else to `.other(status:)`. Only 503
  reads `Retry-After` (header lookup ignores case). Retry-After: trim
  whitespace; 1 to 9 ASCII digits gives that many seconds; anything else
  (HTTP-date, negative, decimal, empty, too long) gives nil. Capping long
  waits is step 04's job.
- **Redaction.** Each non-empty secret is replaced by `[redacted]` in the
  extracted `detail`, in the raw-body fallback text, and in a no-response
  error's `localizedDescription`, always before the 500 or 200 character cut,
  so a token cannot survive half-cut at the end. The client passes the token
  value; the existing `init(response:)` and `init(noResponse:)` redact nothing
  and so behave as in step 01.
- **Headers never print the token.** `HTTPHeaders.description` is
  `[Name: value, ...]` in field order, with the value of `Authorization` and
  `Proxy-Authorization` (any case) shown as `[redacted]`; `debugDescription`
  is the same; `customMirror` has one child per field, labelled by name, with
  the same redaction. `HTTPRequest` and `HTTPResponse` print their headers
  through this, so `"\(request)"` and `dump(request)` are safe. Lookup and
  equality are unchanged.
- **Job ids.** Every id that comes from earmark is decoded as `JobID`, so an id
  like `../x`, `a/b`, `a?b` or one with `%` can never shape a request path;
  such an answer is `unexpectedResponse`. The id is inserted into
  `percentEncodedPath` as is (its characters need no encoding).
- **Endpoint prefix.** `https://earmark.example.invalid/earmark/` gives
  requests to `/earmark/v1/...`; `https://earmark.example.invalid` and
  `https://earmark.example.invalid/` give `/v1/...`. The port is kept.
- **DELETE is idempotent.** Two DELETEs of the same job, each answered 200 with
  the `deleted` example, both return the job with `isPurged == true`. A 409
  (still running) throws `.conflict`; a 404 throws `.notFound` (step 04
  decides whether that counts as done).
- **Unknown values.** An unknown `kind` (`"diarization"`) is
  `.unknown("diarization")`; an unknown `status` is `.unknown(...)` and not
  terminal; `stage` is any string or null. An unknown field anywhere, a
  segment included, is ignored. A missing `kind` is nil. A wrong JSON type on
  a known field (for example `"status": 3`) is a decode failure, so
  `unexpectedResponse`.
- **Untrusted text** (`error`, `detail`, segment `text`, `warnings`, `stage`)
  is stored verbatim as `String` and never interpreted. No logging anywhere in
  this step.
- **No polling, retrying or resubmitting** in the client. Retrying a submit is
  safe within earmark's dedupe window (section 2), which step 04 relies on.
- **Blocking work.** `prepareTranscriptionUpload` and `MultipartForm.write` are
  `async` and nonisolated, so under Swift 6.0 semantics (tools version 6.0, no
  `NonisolatedNonsendingByDefault`) the copy runs off the caller's actor.

## 6. Tests

Swift Testing, `import EarshotCore` (not `@testable`; internal helpers are
reached through public API). Every network test uses its own `FakeTransport`;
file tests use `RepoFiles.temporaryDirectory()` and remove it. No sockets, no
sleeps. Fake tokens look fake: `test-token-not-real-0001`. Hosts are
`earmark.example.invalid`.

| Acceptance criterion | Tests |
|---|---|
| Submit builds `multipart/form-data` with exactly `file`, `initial_prompt` (when given), `language` (when given); a test parses the body | `EarmarkSubmitTests.formHasOnlyFileWhenNoOptions`; `formHasPromptAndLanguageWhenGiven` (names exactly `["initial_prompt", "language", "file"]` in that order; values as sent); `formHasPromptOnly`; `formHasLanguageOnly`; `blankLanguageIsLeftOut`; `languageIsLowercased` (`"EN"` sent as `en`); `promptTrimmedToEmptyIsLeftOut` (`"a" + ";"*1500` gives no `initial_prompt` and `promptWasTrimmed`); `filePartCarriesAudioBytesNameAndType` (bytes equal, including `\r\n--` sequences inside; `filename="far_remote.flac"`; `Content-Type: audio/flac`; `.wav` gives `audio/wav`; `.xyz` gives `application/octet-stream`); `filenameIsSanitized` (`a"b\r\n.flac` gives `a_b__.flac`); `requestIsPostToTranscriptions` (method, URL, headers, `uploadTimeout`). All parse with `MultipartParser`, which is strict about framing. |
| Correct Content-Length | `MultipartFormTests.contentLengthMatchesBytes` (header value equals the written file's size and the parser consumed exactly that many bytes); `EarmarkSubmitTests.contentLengthHeaderMatchesSentBody` (through `submitTranscription`: header equals `FakeTransport.sent[0].body!.count`). |
| Body can be written to a file for streaming | `EarmarkSubmitTests.preparedRequestStreamsFromStagedFile` (`request.body == .file(bodyURL)`, file exists, parses; nothing was sent: `transport.sent.isEmpty`); `MultipartFormTests.writesLargeFileInChunks` (a 3 MiB file round-trips); `MultipartFormTests.bodyMatchesPythonFraming` (fixed boundary, two text fields and a small file: the bytes equal a literal built from section 4.6, which is Python's framing); `EarmarkSubmitTests.submitDeletesStagedBody` (after success, after a 413, after a thrown transport error: staging directory empty); `EarmarkSubmitTests.acceptedJobFromResponseDecodes` (the `accepted` example). |
| Form validation and failures (own) | `MultipartFormTests.rejectsBadBoundary`; `rejectsBoundaryInsideText`; `rejectsBadFieldName`; `fileMissingIsReported`; `partialFileRemovedOnFailure`; `EarmarkSubmitTests.emptyAudioIsRefusedBeforeSending`; `unknownLanguageIsRefusedBeforeStaging` (staging directory not created, nothing sent); `cancelledBeforeStagingWritesNothing`. |
| Bearer token on every request | `EarmarkJobRoutesTests.everyRouteSendsBearerOnce` (submit, job, transcript, delete: exactly one field named `authorization` in any case, value `Bearer test-token-not-real-0001`, and `Accept: application/json`). |
| Token in no error text | `TokenSecrecyTests.errorDetailEchoingTokenIsRedacted` (401 with `{"detail": "bad token test-token-not-real-0001"}`); `rawBodyEchoingTokenIsRedacted` (502 HTML containing the token past character 190, so the 200 cut would otherwise keep a part); `noResponseErrorEchoingTokenIsRedacted` (transport throws a `LocalizedError` whose description contains the token); `unexpectedResponseHasNoBodyText` (200 HTML with the token); for each: the token is absent from `detail`, `description`, `String(reflecting:)`, `localizedDescription` and `dump`. `clientDescriptionHidesToken` (`"\(client)"`, `String(reflecting:)`, `dump`); `tokenDescriptionIsRedacted`; `headersDescriptionAndDumpHideAuthorization` (`"\(request)"` and `dump(request)` of a request with the header; `Proxy-Authorization` too; other headers shown). |
| Glossary trimmed to 1000 after stripping, keeping the tail at a word boundary, matching `trim_prompt` on the same inputs | `InitialPromptTests.matchesPythonTable` (loads `trim-prompt-cases.json`, requires at least 150 cases and at least one at cap 1000 with `trimmed == true`, compares `wasTrimmed` and the text's scalars exactly; the failure message names the case); named cases from section 2's table: `stripsAndKeepsShortText`, `keepsTailAtWordBoundary`, `nilEmptyAndBlankAreNone`, `separatorsOnlyTailBecomesEmpty`, `noSpaceCutsMidWord`, `stripsPythonOnlyWhitespace` (U+001C, U+001F), `keepsZeroWidthSpace` (U+200B), `cutsByScalarsNotCharacters` (`e\u{301}` repeated, compares scalars), `defaultCapIsOneThousand` (1500 scalars give at most 1000 and `true`); `InitialPromptTests.whitespaceTableIsPythons` (exactly the 29 scalars: each listed one is stripped from both ends of `"x"`, and U+200B, U+FEFF, U+180E are not). Drift in Python: `make lint` runs `trim_prompt_cases.py --check`. |
| Job view, transcript and delete decode the section 12 examples as fixtures | `EarmarkModelsTests.decodesJobQueued`, `decodesJobDone`, `decodesDeleted` (`isPurged`, `purgedAt` 2026-11-28T09:11:05Z), `decodesSummaryJobDone` (kind `.summary`, null language and duration), `decodesTranscriptJSON` (two segments, values exact), `decodesAccepted`, `contractErrorExampleMapsToConflict`; `ContractExamples` is non-vacuous: `EarmarkModelsTests.allExamplesArePresent` (each name used above is found). Through the client: `EarmarkJobRoutesTests.jobReturnsDecodedView`, `transcriptRequestsJSONFormat` (URL has `format=json`), `deleteReturnsPurgedJob`. |
| Unknown fields ignored | `EarmarkModelsTests.ignoresUnknownFields` (each example with added top-level fields, an added field inside a segment, and a nested object value). |
| Unknown `kind` or `stage` decodes without error | `EarmarkModelsTests.unknownKindDecodes`; `unknownStageDecodes`; `unknownStatusIsNotTerminal` (own); `missingKindIsNil` (own, 1.0 servers); `wrongTypeIsUnexpectedResponse` (own, through the client); `fractionalAndOffsetDatesParse`, `unparseableDateIsNil` (own); `invalidJobIDIsUnexpectedResponse` (own, `"job_id": "../x"`). |
| Errors map to distinct switchable cases: 401, 404, 409, 410, 413, 415, 422, 503 with Retry-After, no response; `detail` kept | `EarmarkErrorReasonTests.mapsEachStatus` (parameterised over the eight statuses with the contract's section 10 detail for each; reason and detail asserted); `reasonsAreDistinct` (the nine reasons plus `.unexpectedResponse` and `.other(500)` are pairwise unequal); `retryAfterIsRead` (`Retry-After: 5` and `retry-after:  5 ` give 5); `retryAfterAbsentOrInvalidIsNil` (missing, `-1`, `1.5`, an HTTP-date, `abc`, ten digits); `retryAfterOnlyFor503`; `noResponseReason`; `otherStatuses` (500, 502, 504, 302); `existingInitDerivesReason` (`EarmarkError(status: 404, detail:)` has `.notFound`). Through the client: `EarmarkJobRoutesTests.httpErrorsThrowEarmarkError` (409 on transcript, 410 on transcript, 404 on job, 401 on delete, 503 with Retry-After on submit); `transportFailureIsNoResponse`; `cancellationPassesThrough` (fake throws `CancellationError`: caught as `CancellationError`, not `EarmarkError`); `failureAfterCancelIsCancellation` (task cancelled with `withUnsafeCurrentTask`, fake throws a plain error: `CancellationError`); `cancelledBeforeSendSendsNothing`. |
| DELETE treats a repeated 200 as success | `EarmarkJobRoutesTests.repeatedDeleteSucceeds` (two 200s with the `deleted` example: both return equal jobs, two requests sent); `deleteAccepts202And204WithEmptyBody` (nil); `deleteOfRunningJobIsConflict`. |
| Endpoint and URLs (own) | `EarmarkEndpointTests.acceptsHTTPS`, `refusesHTTP`, `refusesEmptyHost`, `refusesUserPasswordQueryFragment`, `keepsPortAndPrefix`, `stripsTrailingSlashes`, `routesUnderPrefix` (through the client, all four URLs), `tokenRefusesEmptySpacesAndControl`, `tokenTrimsSurroundingWhitespace`. |
| Language codes match the contract (own) | `WhisperLanguageTests.codesMatchContract` (equal to `ContractExamples.languageCodes()`, count 100); `normalizeLowercasesAndTrims`; `blankIsNil`; `unknownThrows`. |
| Existing step 01 tests pass unchanged (own) | The whole suite; the verifier checks `git diff` shows no change to existing test files. |

The only fakes are the existing `FakeTransport` (and `FakeClock`, unused here).
`MultipartParser`, `ContractExamples` and `RepoFiles` are helpers in
`Tests/EarshotCoreTests/Support/`; they are not fakes, so they do not go in
`Fakes/`.

`fileChanged` cannot be provoked without racing a writer against the copy,
which needs timing, so it has no test. Keep it simple enough to be right by
reading: `write` copies exactly the stat size in chunks, then reads once more;
fewer bytes than the stat, or any byte after it, is `fileChanged`. The
verifier checks this by reading and lists it as such.

## 7. Verification

In the sandbox, from `/home/sandy/dev/earshot`:

1. `make check`: passes. The lint part prints
   `trim_prompt table matches python/earmark.py`; the Swift Testing run ends
   with every test passed, none skipped.
2. `swift test --package-path apps/EarshotCore 2>&1 | grep -E '✘|failed'`: no
   output.
3. `python3 -I apps/ci/trim_prompt_cases.py --check; echo $?`: `0`. Then
   `python3 -I -c "import json;print(len(json.load(open('apps/EarshotCore/Tests/Fixtures/trim-prompt-cases.json'))))"`:
   at least 150.
4. Drift bites, Swift side: in a scratch copy of the JSON change one case's
   `text` (keep a backup), run `swift test --package-path apps/EarshotCore
   --filter InitialPromptTests`: fails naming the case; then
   `python3 -I apps/ci/trim_prompt_cases.py --check`: exits 1. Restore the
   file; both pass.
5. Behaviour bites: temporarily change `InitialPrompt.isPythonWhitespace` to
   use `CharacterSet.whitespacesAndNewlines`, run the filter above: fails.
   Revert. Temporarily remove the `redacting:` argument in the client's error
   path: `TokenSecrecyTests` fails. Revert.
6. `git diff --name-status apps -- apps/EarshotCore/Tests apps/EarshotCore/Package.swift`
   (against the `apps` branch): every line starts with `A`; no existing test
   file, fake or the manifest is modified.
7. `grep -rn '^ *\(@[A-Za-z_]* \)*import ' apps/EarshotCore/Sources`: only
   Foundation and FoundationNetworking (the step 01 scan test also enforces it).
8. Privacy: `grep -rnE 'https?://' apps/EarshotCore apps/ci/trim_prompt_cases.py`
   shows only `earmark.example.invalid`; `grep -rn 'Bearer ' apps/EarshotCore/Tests`
   shows only the obvious fake token; no logging calls (`print(`, `NSLog`,
   `os_log`, `Logger`) in `apps/EarshotCore/Sources`.
9. `git status --porcelain`: changes only under `apps/EarshotCore/`,
   `apps/ci/trim_prompt_cases.py`, `Makefile`, `apps/DESIGN.md` and
   `apps/steps/`. Nothing under `bin/`, `python/`, `tests/`, `etc/`,
   `install.sh`, `.github/`.
10. `make lint` also passes with shellcheck (no shell changes in this step).

CI:

- `lint` (ubuntu-latest) runs `make lint`, which now runs the trim parity
  check against `python/earmark.py`.
- `core` (swift:6.0.3 container) runs the package tests, as step 1.
- `apple` (macos-26) runs `swift test` on the package with Xcode 26's
  toolchain via `check-apple.sh`. This proves Apple's Foundation agrees on
  URL building, ISO 8601 parsing, `JSONDecoder` and `FileHandle`, and that the
  explicit whitespace table gives the same trims.

Device checks: none. This step has no app-layer code.

## 8. Deviations

- **`apps/DESIGN.md` 4.1** gains two bullets: the glossary counts code points
  with Python's whitespace (so later steps and the verifier know what
  "1000 characters" means), and job ids are checked before entering a URL and
  the client refuses non-https or credentialed base URLs. Clarifications of
  existing rules (section 4.5 already says https), no change to an operator
  decision.
- **`Makefile` `lint`** runs the Python parity check. The brief names only
  EarshotCore sources and tests, but parity with Python cannot be checked from
  Swift alone, and `lint` is the one CI job guaranteed to have Python. The
  Makefile is not in the protected list; no workflow file changes.
- **`HTTPHeaders` gains redacting descriptions** (a step 01 type). Additive;
  without it a printed or dumped request shows the token, which the brief and
  DESIGN 5.3 forbid.
- **The client always stages the body to a file**, even for the in-process
  transport. One path for both the foreground and a background uploader, and
  no 100 MB `Data` in memory.
- **The client refuses `http://`**, unlike the Python client, per DESIGN 4.5
  and 8 (HTTPS only).
- **Language is validated on the device** against section 11, so a typo does
  not cost an upload. Python sends it as given.
- **Accepted statuses follow Python** (submit 200/201/202, delete
  200/202/204), wider than the contract's 202 and 200, to match the reference.

## 9. Out of scope

- Summaries (`POST /v1/summaries`, `/summary`, section 8 failure reasons,
  `SYSTEM_PROMPT`): step 03.
- Polling, Retry-After waits, retry on 502/503/504/no response, resubmitting
  after 404 or 410, deleting after storing, job state files: step 04.
- Writing `transcript.json` and `transcript.md`, speaker labels, segment text
  stripping: step 05 and the runner.
- `POST /v1/calls`, `whoami`, `/healthz`, the setup check: steps 08 and 09.
- `?format=text` transcripts: not used by the apps.
- User-facing wording and hints for each reason: steps 09 and 12.
- The URLSession transport (it must not follow a redirect to another host with
  the token, must map cancellation to `CancellationError`, and must stream
  `.file` bodies), background uploads, file protection and backup exclusion of
  the staging directory, Keychain: step 11 and step 14.
