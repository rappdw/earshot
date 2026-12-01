# Step 09: Settings, connection check, retention

No operator decision is needed for this step. `apps/DESIGN.md` section 4.5
gains a "Pinned by step 09" block (the URL rule, the connection check, the
preference keys and defaults, the retention rule). Section 8 lists the changes.

## 1. Outcome

EarshotCore holds the rules behind the setup screen, the settings screen and
the iPhone's audio retention sweep, each tested on Linux:

- `ServerAddress.parse` turns typed text into an `EarmarkEndpoint` or a
  reason the address is refused, with a plain message for each reason.
- `ConnectionCheck` proves a URL and a token against earmark with `GET`
  requests only (`/healthz`, then `/v1/whoami`, then the pre-1.2 fallback) and
  returns either "accepted" with the token's label and API version, or one
  failure: cannot reach, TLS failure, not earmark, earmark unavailable, token
  rejected.
- `EarshotSettings` is the Codable settings value (name, glossary, language,
  default context, audio retention days defaulting to 14), with validation and
  a lenient reader, plus the preference key names.
- `AudioRetention.expiredAudio` is a pure function from library entries and
  the current time to the audio files due for deletion.

No app-layer file changes. Steps 12 and 16 wire these into screens and the
sweep.

## 2. Findings

What was checked, and how:

- **Contract 1.3** (`apps/contract/api-v1.md`, sections 1, 10, 11, 16, 17).
  `/healthz` needs no token and answers `{"status": "ok"}` and nothing else.
  A missing, wrong or revoked token is 401 on every route. `whoami` answers
  `{"label","api_version"}` and creates nothing; a client must not assume the
  label's form. 404 is an unknown job or another holder's job. 403 is a
  person's token outside `/v1` except `/healthz`; the check only calls
  `/healthz` and `/v1`, so earmark never answers it 403, and a 403 means
  something other than earmark answered. Section 11 has the 100 language
  codes; `WhisperLanguage.codes` already equals them (pinned by
  `WhisperLanguageTests`).
- **Existing code** (read): `EarmarkEndpoint` (step 02) already enforces the
  URL rule and normalizes trailing slashes, but answers only nil, so the setup
  screen cannot say why. Its `url(path:query:)` is internal and works for any
  path, so `/healthz` goes under a path prefix the same way `/v1/...` does.
  `EarmarkClient.whoami()` and `job(_:)` (steps 02, 08) map statuses to
  `EarmarkError.Reason`; `send` turns any transport throw into
  `EarmarkError(.noResponse)`, which loses the URL error code. So the TLS test
  must be made on a request the check sends through the transport itself:
  `/healthz`. Once `/healthz` answered, TLS works, and a later no-response is
  "cannot reach". `HTTPTransport` documents that it throws only when no
  response arrived, TLS failure included. `LibraryEntry` (step 06) has a public
  memberwise init, `startedAt` (meeting.json, else the folder name),
  `hasTranscript` (`transcript.json` is a file), `hasTranscriptionJob`
  (`.earmark.json` is a file) and `audioFiles` (every `far_remote`, `near_me`,
  `monitor_stereo`, `.wav`/`.flac`, with `modifiedAt`). `JobRunner` clears
  `.earmark.json` after storing the result, so a lingering one means work the
  next run resumes.
- **The CLI.** `python/earmark.py` `healthy()` sends `GET /healthz` (with the
  token, which earmark ignores there) and treats any 200 as healthy;
  `wait_healthy` polls because of the SSH tunnel. The apps have no tunnel
  (decision 4) and do not poll. `python/meetings.py` `cmd_clean --purge-audio`
  deletes channel audio whose file mtime is at least `days * 86400` seconds
  old and only when `transcript.json` exists, and always removes
  `monitor_stereo`; default 14 days. `etc/earshot.conf` ships
  `EARSHOT_DEFAULT_CONTEXT="business"`; `EARSHOT_MY_NAME` and
  `EARSHOT_LANGUAGE` are unset by default (`YOU`, detect).
- **URL errors on Linux**, probed with `swiftc -swift-version 6` (Swift
  6.0.3, FoundationNetworking): `URLError.Code` raw values are
  `secureConnectionFailed` -1200, `serverCertificateHasBadDate` -1201,
  `serverCertificateUntrusted` -1202, `serverCertificateHasUnknownRoot` -1203,
  `serverCertificateNotYetValid` -1204, `clientCertificateRejected` -1205,
  `clientCertificateRequired` -1206; `cannotFindHost` -1003,
  `cannotConnectToHost` -1004, `timedOut` -1001, `notConnectedToInternet`
  -1009, `cancelled` -999. `error as? URLError` works for a `URLError`; an
  `NSError(domain: NSURLErrorDomain, code: -1202)` does **not** cast to
  `URLError` on Linux (it does on Apple), but `(error as NSError).domain` and
  `.code` read it on both. So the classifier checks `as? URLError` first, then
  `as NSError` with `NSURLErrorDomain`. `(SomeSwiftError() as NSError)`
  compiles and gives a non-URL domain. These are the same constants as
  Apple's `NSURLError.h`; the Apple side was not run here (the macOS CI job
  runs these tests there, see section 7).
- **URLComponents on Linux**, probed by compiling `EarmarkEndpoint.swift`
  with a driver: `https://earmark.example.invalid/` gives
  `https://earmark.example.invalid`; `  HTTPS://earmark.example.invalid:8443/earmark///  `
  gives `https://earmark.example.invalid:8443/earmark`; `https://192.0.2.10`
  and `https://[2001:db8::1]:8443/` are accepted. `earmark.example.invalid`
  parses with no scheme and no host; `http://`, `ftp://` parse with their
  scheme; `https://` and `https:///x` parse with host `""`; a user or
  user:password parses into `user`/`password`; `?`, `?a=1`, `#` are refused by
  the endpoint. A space in the host makes `URLComponents(string:)` nil on
  Linux. **Dead end:** do not test inputs whose parse may differ between
  Linux's and Apple's Foundation (a space in the host, which newer Apple
  parsers may percent-encode; `https:host` with no slashes;
  `host:8443` with no scheme). The test tables in section 6 use only inputs
  whose outcome does not depend on that.
- **Lenient Codable**, probed: with a custom `init(from:)`,
  `container.contains(key)` false (absent) and `decodeNil(forKey:)` true
  (explicit `null`) are told apart; `try? decode(String.self, ...)` on a
  number gives nil; encoding an optional with `encode(_:forKey:)` writes
  `null`; decoding `[1]` into a keyed struct throws (so the top-level reader
  wraps it). Step 08 found `1.0` decodes into `Int` on Linux.

Nothing here needs Xcode, a simulator or a device. The TLS classification
against a real `URLSession` failure is a device check for step 12 (section 7).

## 3. Files

All under `apps/EarshotCore/` unless noted.

| File | Change |
|---|---|
| `Sources/EarshotCore/ServerAddress.swift` (new) | `ServerAddress.parse`, `ServerAddressProblem`. |
| `Sources/EarshotCore/ConnectionCheck.swift` (new) | `ConnectionCheck`, `ConnectionCheckResult`, `ConnectionInfo`, `ConnectionFailure`, the TLS classifier. |
| `Sources/EarshotCore/EarshotSettings.swift` (new) | `EarshotSettings`, `SettingsProblem`, `PreferenceKey`. |
| `Sources/EarshotCore/AudioRetention.swift` (new) | `AudioRetention`. |
| `Sources/EarshotCore/EarmarkEndpoint.swift` | Doc comment of `url(path:query:)` only: `path` starts with `/` (`/v1/...` or `/healthz`). No behaviour change. |
| `Tests/EarshotCoreTests/Support/ConnectionScript.swift` (new) | Builders for `/healthz` answers and a check over a `FakeTransport`. |
| `Tests/EarshotCoreTests/Support/RetentionFixtures.swift` (new) | Builds `LibraryEntry` values in memory. |
| `Tests/EarshotCoreTests/ServerAddressTests.swift` (new) | URL rule. |
| `Tests/EarshotCoreTests/ConnectionCheckTests.swift` (new) | The check. |
| `Tests/EarshotCoreTests/EarshotSettingsTests.swift` (new) | Settings value, validation, reading, keys. |
| `Tests/EarshotCoreTests/AudioRetentionTests.swift` (new) | Retention rule. |
| `apps/DESIGN.md` | Already edited by this plan (section 8). |

No existing test or fake is edited. `FakeTransport`, `TestEnv`, `CallScript`,
`JobScript`, `LibraryFixtures` and `ContractExamples` are reused as they are.

## 4. Interfaces

### 4.1 Server address (`ServerAddress.swift`)

```swift
public enum ServerAddressProblem: Error, Sendable, Equatable, CaseIterable {
    case empty              // blank after trimming whitespace and newlines
    case malformed          // URLComponents cannot parse it, or the endpoint refuses it for another reason
    case notHTTPS           // no scheme, or a scheme other than https (any case)
    case noHost             // no host, or an empty one
    case hasCredentials     // a user or a password
    case hasQueryOrFragment // a query or fragment, an empty "?" or "#" included

    /// One plain sentence for the setup screen. No input text in it.
    public var message: String { get }
}

public enum ServerAddress {
    /// Trims whitespace and newlines, then checks in this order: empty,
    /// malformed (URLComponents nil), notHTTPS, noHost, hasCredentials,
    /// hasQueryOrFragment (components' query or fragment non-nil, or the
    /// trimmed text contains "?" or "#"). If none applies, returns
    /// EarmarkEndpoint(string:) or, when that is nil, .malformed.
    public static func parse(_ text: String) -> Result<EarmarkEndpoint, ServerAddressProblem>
}
```

Messages (exact text):

| Case | `message` |
|---|---|
| `empty` | `Enter earmark's address.` |
| `malformed` | `This is not a web address.` |
| `notHTTPS` | `The address must start with https://.` |
| `noHost` | `The address needs a server name after https://.` |
| `hasCredentials` | `Leave the user name and password out of the address. The token goes in its own field.` |
| `hasQueryOrFragment` | `Leave anything after ? or # out of the address.` |

The stored form is `endpoint.description` (the normalized URL text), and
`EarmarkEndpoint(string:)` reads it back.

### 4.2 Connection check (`ConnectionCheck.swift`)

```swift
public struct ConnectionInfo: Sendable, Equatable {
    /// whoami's label as sent (untrusted: show as text). nil from the fallback or when absent.
    public let label: String?
    /// whoami's api_version parsed; nil from the fallback, when absent, or not a version.
    public let apiVersion: EarmarkAPIVersion?
    /// false when whoami was 404 and the fallback proved the token.
    public let hasWhoami: Bool
    /// apiVersion?.supportsCalls ?? false
    public var supportsCalls: Bool { get }
    public init(label: String?, apiVersion: EarmarkAPIVersion?, hasWhoami: Bool)
}

public enum ConnectionFailure: Sendable, Equatable {
    case cannotReach               // no response
    case tlsFailure                // /healthz threw a TLS error
    case notEarmark                // an answer earmark would not give
    case unavailable(status: Int)  // a 5xx
    case tokenRejected             // 401 on the token request

    /// One or two plain sentences. Never earmark's detail, the URL or the token.
    public var message: String { get }
}

public enum ConnectionCheckResult: Sendable, Equatable {
    case accepted(ConnectionInfo)
    case failed(ConnectionFailure)
}

public struct ConnectionCheck: Sendable {
    public static let healthTimeout: TimeInterval = 20

    /// makeProbeID is the random job id of the pre-1.2 fallback.
    public init(transport: any HTTPTransport,
                makeProbeID: @escaping @Sendable () -> JobID = ConnectionCheck.randomProbeID)

    /// Throws only CancellationError. Every other outcome is a result.
    public func run(endpoint: EarmarkEndpoint, token: EarmarkToken) async throws -> ConnectionCheckResult

    /// 32 lowercase hex digits from a fresh UUID (the UUID text, lowercased, dashes removed).
    public static func randomProbeID() -> JobID

    /// URLError, or NSError in NSURLErrorDomain, with code -1206...-1200.
    public static func isTLSFailure(_ error: any Error) -> Bool
}
```

Messages (exact text; `<status>` is the number):

| Case | `message` |
|---|---|
| `cannotReach` | `Could not reach earmark at this address. Check the address, and that WireGuard or the home network is connected.` |
| `tlsFailure` | `The secure connection failed. Check that the certificate profile from the operator is installed and trusted on this device.` |
| `notEarmark` | `Something answered at this address, but it is not earmark. Check the address.` |
| `unavailable` | `earmark is not answering right now (HTTP <status>). Try again in a moment.` |
| `tokenRejected` | `earmark did not accept this token. Check it, or ask the operator for a new one.` |

Requests, in order, each only when the previous one passed:

1. `GET <prefix>/healthz`, headers exactly `Accept: application/json` (no
   `Authorization`), no body, `timeout` = `healthTimeout`, sent with
   `transport.send` directly.
2. `GET <prefix>/v1/whoami` through `EarmarkClient(endpoint:token:transport:).whoami()`.
3. Only when step 2 is a 404: `GET <prefix>/v1/jobs/<probe id>` through
   `EarmarkClient.job(_:)`.

### 4.3 Settings (`EarshotSettings.swift`)

```swift
public enum SettingsProblem: Error, Sendable, Equatable {
    case unknownLanguage(String)          // the text as given
    case retentionDaysOutOfRange(Int)
    public var message: String { get }
}

public struct EarshotSettings: Sendable, Equatable, Codable {
    public static let defaultRetentionDays = 14
    public static let retentionDaysRange: ClosedRange<Int> = 0...3650
    public static let defaultContext: MeetingContext? = .business

    /// "" means the near channel is labelled YOU.
    public var userName: String
    /// Raw; InitialPrompt.trim cuts it when sent.
    public var glossary: String
    /// A lowercase section 11 code; nil means detect.
    public var language: String?
    /// nil means the meetings folder itself (no context).
    public var defaultContext: MeetingContext?
    /// 0 means never delete.
    public var audioRetentionDays: Int

    /// The defaults: "", "", nil, .business, 14.
    public init(userName: String = "", glossary: String = "", language: String? = nil,
                defaultContext: MeetingContext? = EarshotSettings.defaultContext,
                audioRetentionDays: Int = EarshotSettings.defaultRetentionDays)

    /// userName stripped of Python whitespace (PythonText.strip), glossary
    /// unchanged, language through WhisperLanguage.normalize (blank -> nil,
    /// unknown -> .unknownLanguage(original)), days checked against the range.
    /// Language is checked before days.
    public func validated() throws -> EarshotSettings   // throws SettingsProblem

    /// JSON object, keys sorted, exactly these five keys:
    /// "audio_retention_days", "default_context", "glossary", "language", "user_name".
    /// nil language and nil context are written as null.
    public func encoded() -> Data

    /// Never throws: nil, non-JSON or a non-object gives the defaults; each
    /// field is read as in init(from:).
    public static func decode(_ data: Data?) -> EarshotSettings

    /// Lenient per field (absent or wrong type -> the field's default):
    /// user_name, glossary: a string, else "".
    /// language: a string that WhisperLanguage.normalize accepts -> the code; anything else -> nil.
    /// default_context: absent -> .business; null -> nil; "business"/"personal" -> that; anything else -> .business.
    /// audio_retention_days: an Int clamped into 0...3650; anything else -> 14.
    /// Unknown keys are ignored. Throws only when the top level is not an object.
    public init(from decoder: any Decoder) throws
    public func encode(to encoder: any Encoder) throws
}

public enum PreferenceKey {
    public static let serverURL = "earshot.server-url"                           // String: EarmarkEndpoint.description
    public static let settings = "earshot.settings"                              // Data: EarshotSettings.encoded()
    public static let meetingsFolderBookmark = "earshot.meetings-folder-bookmark" // Data: security-scoped bookmark, Mac only
    public static let all: [String]                                              // the three, in this order
}
```

`SettingsProblem` messages (exact text; `<n>` is the number):

| Case | `message` |
|---|---|
| `unknownLanguage` | `Choose a language from the list, or leave it empty to detect it.` |
| `retentionDaysOutOfRange` | `Keep audio for 0 to 3650 days. 0 keeps it forever.` |

The language text is not echoed into the message (it is the user's own text,
but the message stays fixed so a view can show it without quoting).

### 4.4 Retention (`AudioRetention.swift`)

```swift
public enum AudioRetention {
    public static let secondsPerDay: TimeInterval = 86_400

    /// The date a meeting's age is counted from: entry.startedAt, else the
    /// newest modifiedAt of entry.audioFiles, else nil.
    public static func referenceDate(of entry: LibraryEntry) -> Date?

    /// The audio files due for deletion, in entry order and, within an
    /// entry, in entry.audioFiles order. Pure: reads no file, deletes nothing.
    public static func expiredAudio(in entries: [LibraryEntry], now: Date, days: Int) -> [LibraryAudioFile]
}
```

An entry's files are returned, all of `entry.audioFiles` (channel audio of
any size and `monitor_stereo`), when every one of these holds:

1. `days > 0` (0 and any negative value return `[]`);
2. `entry.hasTranscript`;
3. `!entry.hasTranscriptionJob`;
4. `referenceDate(of: entry)` is non-nil and
   `now.timeIntervalSince(reference) >= Double(days) * secondsPerDay`.

## 5. Behaviour and edge cases

### 5.1 Connection check

| Step | Answer | Result |
|---|---|---|
| `/healthz` | transport throws `CancellationError`, or throws anything while `Task.isCancelled` | throw `CancellationError` |
| `/healthz` | throws an error `isTLSFailure` accepts | `.failed(.tlsFailure)` |
| `/healthz` | throws anything else (URLError `-999` with the task not cancelled included) | `.failed(.cannotReach)` |
| `/healthz` | 200, body a JSON object whose `status` is the string `ok` (other keys ignored) | go on |
| `/healthz` | 200 with any other body (HTML, `[]`, `{"status":"down"}`, empty) | `.failed(.notEarmark)` |
| `/healthz` | 500 to 599 | `.failed(.unavailable(status:))` |
| `/healthz` | any other status (301, 401, 403, 404, ...) | `.failed(.notEarmark)` |
| whoami | 200 that decodes (`EarmarkIdentity`) | `.accepted(label, apiVersion, hasWhoami: true)` |
| whoami | `.unauthorized` | `.failed(.tokenRejected)` |
| whoami | `.notFound` | the fallback |
| whoami | `.noResponse` | `.failed(.cannotReach)` |
| whoami | status 500 to 599 (`.unavailable` or `.other`) | `.failed(.unavailable(status:))` |
| whoami | `.unexpectedResponse` (200 not an object) or any other status | `.failed(.notEarmark)` |
| fallback | `.notFound` | `.accepted(label: nil, apiVersion: nil, hasWhoami: false)` |
| fallback | `.unauthorized` | `.failed(.tokenRejected)` |
| fallback | `.noResponse` | `.failed(.cannotReach)` |
| fallback | status 500 to 599 | `.failed(.unavailable(status:))` |
| fallback | 200 (a job, or `unexpectedResponse`) or any other status | `.failed(.notEarmark)` |
| whoami, fallback | `CancellationError` | rethrown |

- `Task.checkCancellation()` before each request.
- Only `GET` is ever sent, never a body: this is what "creates nothing" means,
  and a test asserts it on every scenario.
- `/healthz` carries no token. The token goes only to `/v1/...`.
- A whoami 200 of `{}` or with a bad `api_version` is accepted with nil fields:
  the token was accepted, and the version only matters to calls, which step
  08 gates separately.
- No retry and no wait: the user taps Check again. The check needs no clock.
- A failure's message never contains earmark's `detail`, the URL, the label
  or the token. A test scripts a 401 and a 503 whose `detail` holds
  `SECRET-DETAIL` and the token text and asserts neither appears in the result
  or the message.
- The label is kept as earmark sent it. It is untrusted text (DESIGN 5.5);
  step 24 shows it as text.
- Redirects are the transport's business (step 11). The check judges the
  final answer.

### 5.2 Server address

- `ServerAddress.parse(x)` succeeds exactly when `EarmarkEndpoint(string: x)`
  is non-nil, with the same endpoint. The problem cases only explain a
  refusal; they never accept something the endpoint refuses or refuse
  something it accepts.
- No scheme is added for the user: `earmark.example.invalid` is refused with
  `notHTTPS`, whose message tells them what to type.

### 5.3 Settings

- `validated()` is what the settings screen calls before saving; `decode` is
  what launch calls. A stored value that `validated()` would refuse (an
  unknown language, 9999 days) still reads, as the field's fallback, so the
  app always starts. Out-of-range days are clamped, not reset, so a large
  stored value never turns into a shorter retention than intended except at
  the 3650 cap.
- Absent `default_context` reads as `.business`; an explicit `null` reads as
  no context. `encoded()` always writes the key, so a saved "no context"
  survives.
- The settings value has no URL and no token. The URL has its own key; the
  token is only in the Keychain (step 11). A test pins the five encoded keys,
  so a sixth field cannot slip in unnoticed.
- The glossary is stored raw. `InitialPrompt.trim` already cuts it when a job
  is sent.

### 5.4 Retention

- Untranscribed audio is never returned, whatever its age, ignored or not.
  So retention and pending never disagree: a meeting retention touches has a
  transcript and is never pending.
- A meeting with `.earmark.json` keeps its audio, because a job may still be
  resuming. This errs toward keeping audio.
- Age counts from the meeting's start (`meeting.json` `started_at`, else the
  folder name's stamp, as the library computes it). This differs from the
  CLI's `clean`, which used file mtime: the start does not move when a file is
  touched, and it is the date the user sees. The newest audio mtime is used
  only when there is no start at all. No date at all keeps the audio.
- A start in the future (clock change) has negative age and is kept.
- The boundary is inclusive, as in `cmd_clean`: exactly `days * 86400`
  seconds old is due.
- The function deletes nothing; step 16 deletes the returned files and shows
  "audio removed". After deletion the folder is still a meeting, because
  `transcript.json` is one of the library's marker files.

## 6. Tests

Swift Testing, in `Tests/EarshotCoreTests`. No socket, no sleep. Fakes: the
existing `FakeTransport` (scripted responses and thrown errors) and
`TestEnv.token`/`TestEnv.endpoint`. New support:

- `Support/ConnectionScript.swift`: `healthy()` (200
  `{"status": "ok"}`), `health(_ status:, body:)`, `probeID` (a fixed
  `JobID("0123456789abcdef0123456789abcdef")!`), `check(_ transport:)`
  (a `ConnectionCheck` with `makeProbeID` returning `probeID`), and
  `assertOnlyGets(_ transport:)` (every request `GET`, body `.none`).
- `Support/RetentionFixtures.swift`: `entry(name:startedAt:hasTranscript:hasJob:audio:)`
  building a `LibraryEntry` in memory (no files) with `LibraryAudioFile`
  values at `/nonexistent/<name>/<file>`; `day = 86_400`;
  `now = LibraryFixtures.now`.

### 6.1 Brief criteria

| Criterion | Tests |
|---|---|
| URL: `https` only, a host, no credentials, no query or fragment | `ServerAddressTests.refusesWithReason` (arguments: `""` and `"   "` → `empty`; `http://earmark.example.invalid`, `ftp://earmark.example.invalid`, `earmark.example.invalid` → `notHTTPS`; `https://` → `noHost`; `https://alex@earmark.example.invalid`, `https://alex:pw@earmark.example.invalid` → `hasCredentials`; `https://earmark.example.invalid/?a=1`, `https://earmark.example.invalid/?`, `https://earmark.example.invalid/#top`, `https://earmark.example.invalid/#` → `hasQueryOrFragment`) |
| A trailing slash is normalized | `ServerAddressTests.acceptsAndNormalizes` (`https://earmark.example.invalid/` → `https://earmark.example.invalid`; `  HTTPS://earmark.example.invalid:8443/earmark///  ` → `https://earmark.example.invalid:8443/earmark`; `https://192.0.2.10` unchanged), `ServerAddressTests.storedFormReadsBack` (`EarmarkEndpoint(string: e.description) == e` for each accepted input) |
| `/healthz` answers, then an authenticated request proves the token | `ConnectionCheckTests.acceptedWithWhoami` (requests exactly `GET /healthz`, `GET /v1/whoami`; result `.accepted(label "alex", apiVersion 1.3, hasWhoami true)`), `ConnectionCheckTests.healthzCarriesNoToken` (first request has no `Authorization`; the second has `Bearer <token>`), `ConnectionCheckTests.routesUnderPathPrefix` (endpoint `https://earmark.example.invalid/earmark` → paths `/earmark/healthz`, `/earmark/v1/whoami`) |
| Failure: cannot reach | `ConnectionCheckTests.cannotReach` (arguments: `/healthz` throws `URLError(.cannotFindHost)`, `URLError(.timedOut)`, `URLError(.notConnectedToInternet)`, `URLError(.cancelled)` with the task not cancelled, a plain Swift error; exactly one request each), `ConnectionCheckTests.noResponseAfterHealthIsCannotReach` (whoami throws `URLError(.serverCertificateUntrusted)` → `cannotReach`, not `tlsFailure`) |
| Failure: TLS | `ConnectionCheckTests.tlsFailure` (arguments: `URLError` codes -1200 to -1206, and `NSError(domain: NSURLErrorDomain, code: -1202)`), `ConnectionCheckTests.tlsClassifier` (`isTLSFailure` false for -1001, -1003, -1004, -999, `CancellationError()`, an `NSError` in another domain with code -1202) |
| Failure: not earmark | `ConnectionCheckTests.notEarmark` (arguments: healthz 200 HTML; 200 `[]`; 200 `{"status":"down"}`; 200 empty; 404; 401; 403; 301; then healthy plus whoami 200 `[1]`; whoami 403; whoami 404 plus fallback 200 job; fallback 403) |
| Failure: token rejected | `ConnectionCheckTests.tokenRejected` (whoami 401 → `tokenRejected`, two requests only), `ConnectionCheckTests.fallbackTokenRejected` (whoami 404, fallback 401) |
| Fallback to `GET /v1/jobs/<random id>` when whoami is 404 | `ConnectionCheckTests.fallbackAccepts` (requests `GET /healthz`, `GET /v1/whoami`, `GET /v1/jobs/0123456789abcdef0123456789abcdef`; result `.accepted(nil, nil, hasWhoami: false)`), `ConnectionCheckTests.randomProbeIDs` (default ID is 32 lowercase hex digits; two calls differ) |
| Neither request creates anything | `ConnectionCheckTests.createsNothing` (runs the accepted, fallback-accepted and every failure script; `assertOnlyGets` on each: only `GET`, no body) |
| Result carries the label and the API version when given | `ConnectionCheckTests.acceptedWithWhoami`, `ConnectionCheckTests.partialWhoamiAccepted` (`{"label":"operator"}` → label `operator`, version nil; `{"label":"alex","api_version":"1.3-beta"}` → version nil; `{}` → both nil; all `hasWhoami: true`), `ConnectionCheckTests.supportsCalls` (`1.2` true, `1.1` false, nil false) |
| Settings value is Codable | `EarshotSettingsTests.defaults` (`""`, `""`, nil, `.business`, 14), `EarshotSettingsTests.roundTrips` (a value with every field set, and one with nil language and nil context, survives `encoded()` then `decode`), `EarshotSettingsTests.encodedKeys` (the JSON object's keys are exactly the five names) |
| Language validated against section 11 | `EarshotSettingsTests.languageValidated` (`"EN "` → `"en"`, `"yue"` → `"yue"`, `""` and `"  "` → nil; `"english"`, `"xx"`, `"e n"` → `.unknownLanguage` with the text as given), `EarshotSettingsTests.everyContractCodeValidates` (each of `ContractExamples.languageCodes()`, uppercased, validates to its lowercase form) |
| Retention days default 14 | `EarshotSettingsTests.defaults`, `EarshotSettingsTests.retentionRange` (0 and 3650 pass; -1 and 3651 throw `.retentionDaysOutOfRange`) |
| Retention: older than N days and transcribed | `AudioRetentionTests.returnsOldTranscribedAudio` (started 15 days before now, transcript, `far_remote.flac`, `near_me.flac`, `monitor_stereo.wav` → all three, in order), `AudioRetentionTests.boundaryIsInclusive` (exactly 14 days → returned; 14 days less 1 second → not) |
| Untranscribed audio is never returned | `AudioRetentionTests.untranscribedNeverReturned` (1000 days old, no transcript, ignored and not ignored, days 1 → `[]`) |
| Zero days means never delete | `AudioRetentionTests.zeroDaysNeverDeletes` (days 0 and -3 on an entry that is due at 1 day → `[]`) |

### 6.2 Criteria added by this plan

| Criterion | Tests |
|---|---|
| The URL problems only explain; parse agrees with `EarmarkEndpoint` | `ServerAddressTests.agreesWithEndpoint` (every input of `refusesWithReason` and `acceptsAndNormalizes`: success iff `EarmarkEndpoint(string:)` is non-nil, with equal endpoints) |
| Earmark unavailable is its own result | `ConnectionCheckTests.unavailable` (healthz 502; healthy then whoami 503 with `Retry-After: 5`; whoami 404 then fallback 500 → `.unavailable(status:)` with that status) |
| Cancellation is not a result | `ConnectionCheckTests.cancellationPropagates` (a cancelled task throws `CancellationError` before any request; the transport throwing `CancellationError` on whoami is rethrown) |
| Messages are plain, distinct, and carry no server text or token | `ConnectionCheckTests.messagesCarryNoServerText` (401 and 503 bodies with `detail` holding `SECRET-DETAIL` and `TestEnv.tokenText`; neither appears in `"\(result)"` or the message), `ConnectionCheckTests.messagesDistinct` (the five messages differ, are non-empty, contain no `—`), `ServerAddressTests.messagesDistinct` (same for the six) |
| A stored value never blocks launch | `EarshotSettingsTests.lenientRead` (arguments: nil, `not json`, `[1]`, `{}` → defaults; `{"default_context": null}` → nil context; `{"default_context": "moon"}` → `.business`; `{"language": "xx"}` → nil; `{"language": "EN"}` → `"en"`; `{"audio_retention_days": -5}` → 0; `99999` → 3650; `"30"` → 14; `{"user_name": 5}` → `""`; an unknown key is ignored) |
| Name is stripped on save | `EarshotSettingsTests.nameStripped` (`"  Alex\n"` → `"Alex"`; glossary `"  a, b  "` unchanged) |
| Preference keys are fixed and hold no token | `EarshotSettingsTests.preferenceKeys` (`PreferenceKey.all` equals the three exact strings, distinct; none contains `token`) |
| Retention keeps audio while a job state exists | `AudioRetentionTests.keepsAudioWithJobState` |
| Retention date falls back, and no date keeps audio | `AudioRetentionTests.fallsBackToAudioDate` (no start; newest audio mtime 20 days old with days 14 → returned; one file 20 days and one 2 days old → not), `AudioRetentionTests.noDateKeepsAudio`, `AudioRetentionTests.futureStartKept` |
| Retention works on a scanned library and deletes nothing | `AudioRetentionTests.scannedLibrary` (with `LibraryFixtures.withDirectory`: one transcribed meeting folder named 20 days before `LibraryFixtures.now`, one untranscribed of the same age, one transcribed 2 days old; scan with `library(...)`; only the first folder's audio URLs come back, and every file still exists afterwards) |

`make check` must pass with every existing test unchanged.

## 7. Verification

In the sandbox:

```sh
make check
swift test --package-path apps/EarshotCore --filter 'ServerAddressTests|ConnectionCheckTests|EarshotSettingsTests|AudioRetentionTests'
git diff --stat apps..HEAD -- . ':!apps/EarshotCore' ':!apps/DESIGN.md' ':!apps/steps'   # empty
grep -rn '^import' apps/EarshotCore/Sources/EarshotCore/ServerAddress.swift apps/EarshotCore/Sources/EarshotCore/ConnectionCheck.swift apps/EarshotCore/Sources/EarshotCore/EarshotSettings.swift apps/EarshotCore/Sources/EarshotCore/AudioRetention.swift   # Foundation, and FoundationNetworking under #if canImport only
grep -rnE 'Date\(\)|Task\.sleep|URLSession' apps/EarshotCore/Sources/EarshotCore/ConnectionCheck.swift apps/EarshotCore/Sources/EarshotCore/AudioRetention.swift   # empty
```

The verifier also reads `ConnectionCheck.swift` to confirm the `/healthz`
request is built without `Authorization`, and checks that no new test uses a
live hostname, address or token (DESIGN 5.6).

CI: the Linux `core` job runs the same tests. The macOS `apple` job runs
`swift test` on EarshotCore too (`apps/ci/check-apple.sh`), which proves the
URL tables and the `NSURLErrorDomain` classifier on Apple's Foundation. No app
code changes, so the app builds prove nothing new here. No host action.

On a device: nothing in this step. For step 12's checklist (the verifier lists
it as UNVERIFIED for that step, not this one): on an iPhone without the
operator's certificate profile, enter the earmark URL and a token and tap
Check; expect the TLS message, not "could not reach". With WireGuard off and
off the home network, expect the "could not reach" message.

## 8. Deviations

- **A fifth failure, `unavailable(status:)`.** The brief lists four failures.
  A 5xx (a proxy's 502 while earmark is down, or earmark's 503) is neither
  "cannot reach" nor "not earmark", and telling the user to check the address
  would be wrong. Added as its own result.
- **`/healthz` is sent without the token.** The CLI sends it. The contract
  says the route needs none, and the token should go only where it is needed.
- **Retention counts from the meeting's start, not file mtime**, and also
  keeps audio while `.earmark.json` exists or when no date is known. The CLI's
  `clean --purge-audio` used mtime; see 5.4. This only keeps audio longer.
- **Default context is `business`**, as `etc/earshot.conf` ships, rather than
  none (the CLI's built-in default when the config is empty).
- **`apps/DESIGN.md` 4.5** gains the "Pinned by step 09" block: the URL rule,
  the connection check's requests and outcomes, the three preference keys and
  the settings JSON keys, defaults and ranges (retention 0 to 3650 days), and
  the retention rule, including that it runs on the iPhone.

None of these touches an operator decision in DESIGN section 2. Decision 14
(14 days, changeable) is the default and the range.

## 9. Out of scope

- Storing anything: the Keychain token store (step 11), reading and writing
  `UserDefaults`, and the security-scoped bookmark (step 12). Step 12 calls
  `PreferenceKey`, `EarshotSettings.decode`/`encoded`/`validated`,
  `ServerAddress.parse` and `ConnectionCheck.run`.
- Deciding when setup is needed, and routing a later 401 to the token screen
  (step 12, step 24).
- Deleting the returned files, the daily sweep and "audio removed" (step 16).
  Whether the Mac also sweeps is not decided here; decision 14 names the
  iPhone.
- Showing whoami's label in settings, and taking the URL from a link or QR
  code (step 24).
- Any app-layer, CI or CLI change.
