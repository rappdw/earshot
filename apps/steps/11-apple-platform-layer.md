# Step 11: Apple platform layer: transport, Keychain, file protection

No operator decision blocks this step. Two things the operator should know:

- **No new entitlement.** Neither app's `.entitlements` file changes, and the
  allowlist in `apps/ci/apple_config.py` keeps its keys. The scanner in that
  file gains two rules (direct logging, synchronizable Keychain items).
- **One open risk for step 12, checked on the Mac by the operator.** On macOS
  the device-only Keychain (the "data protection keychain") needs the
  `com.apple.application-identifier` entitlement, which only a provisioning
  profile grants. TestFlight builds have one. A build run from Xcode with the
  operator's team may or may not (Apple's docs do not say, and it cannot be
  checked here). Device check D2 below finds out. If it is missing, step 12
  needs a decision: add the `keychain-access-groups` entitlement to the Mac
  app (a new entitlement, which forces Xcode to make a profile), or test the
  Mac setup screen only on TestFlight builds. Recommended: add the
  entitlement, if D2 shows it is needed.

`apps/DESIGN.md` changes are listed in section 8.

## 1. Outcome

Both apps have the platform pieces they share, in `apps/Shared/Sources`, with
every decision that does not need a platform API in EarshotCore:

- `URLSessionTransport`, EarshotCore's `HTTPTransport` over an ephemeral
  `URLSession`: no cache, no cookies, no credential store, every redirect
  refused, `.file` bodies streamed from disk, cancellation as
  `CancellationError`, URL errors passed through unchanged (so the step 09
  TLS check works).
- `BackgroundUploader`, one background `URLSession` that uploads a prepared
  body file on any network and hands each finished upload (its ticket and
  earmark's answer) to a handler, including after the system relaunches the
  app. `BackgroundUploads` connects it to EarshotCore's `UploadTicket`, and
  EarshotCore's `JobRunner.prepareUpload` and `JobRunner.recordUpload` turn a
  prepared body and an outside answer into job state, so `run` continues by
  polling instead of uploading again.
- `KeychainItem` and `KeychainTokenStore` (EarshotCore's new `TokenStore`
  seam): save (adds or replaces), read, delete. One generic password item,
  `AfterFirstUnlockThisDeviceOnly`, not synchronizable, in the data
  protection keychain on both platforms.
- `DeviceFileProtection` (iPhone only): excludes a folder from backup and sets
  its data protection class to "until first unlock".
- Logging: EarshotCore's `AppLogger` takes a `LogMessage` that accepts only
  literals, integers, doubles, booleans and fixed enum names, so a token, a
  path or meeting text cannot be interpolated. `OSLogSink` is the one file
  that talks to `os.Logger`. The Mac capture code moves onto it, and
  `make check` refuses any other logging call.
- CI runs the iOS simulator tests ad-hoc signed, so the simulator Keychain
  works there.

## 2. Findings

What was checked, and how.

### Security framework (developer.apple.com, fetched as JSON)

- `kSecUseDataProtectionKeychain`: "Set the value for this key to `true` ...
  when accessing a macOS keychain item that behaves like an iOS keychain item
  ... use the data protection key when adding, searching for, or deleting an
  item to which the `kSecAttrAccessible` or `kSecAttrAccessGroup` attributes
  apply." Other platforms ignore it; Apple recommends setting it everywhere.
  So `kSecAttrAccessible` only means something on the Mac with this key set.
- TN3137 "On Mac keychains": the data protection keychain's access groups come
  from code-signing entitlements, "These entitlements must be authorized by a
  provisioning profile." The file-based keychain is the macOS default.
- "Sharing access to keychain items among a collection of apps": Xcode adds
  `application-identifier` (`com.apple.application-identifier` on macOS) "to
  every app during code signing" as team ID plus bundle ID; with no
  `keychain-access-groups`, that app ID is the default access group. So no
  entitlement needs to be added for the default group. Whether an Xcode
  development build of a Mac app with no special capability gets the app ID
  entitlement is not stated anywhere I could find (searched the developer
  forums; answers conflict). Hence device check D2.
- `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: readable after the first
  unlock until restart, "recommended for items that need to be accessed by
  background applications", does not migrate to a new device or restore from
  another device's backup. macOS 10.9+, iOS 4+.
- `kSecAttrSynchronizable`: "If the key is not supplied, or has a value of
  `kCFBooleanFalse`, then no synchronizable items are added or returned."
  `kSecAttrSynchronizableAny` returns both. The plan sets it to false
  explicitly on add and on every query.
- `SecItemUpdate(_:_:)`: the query may not hold return keys; it blocks the
  calling thread, so call it off the main thread. Same for the other SecItem
  calls.
- `SecTaskCopyValueForEntitlement(_:_:_:)` is macOS (and Catalyst) only; nil
  means absent or error. Used by a test helper to decide whether the Mac test
  host can reach the data protection keychain.
- **Unsigned hosts and -34018.** An unsigned simulator app carries no
  entitlements, and every Keychain call answers `errSecMissingEntitlement`
  (-34018). Several public CI fixes (GitHub PRs found by search) sign the
  simulator test build ad hoc (`CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=-`,
  no team, no profile): Xcode then links simulated entitlements, including the
  app identifier from the bundle id, and the Keychain works. CI's
  `check-apple.sh` currently tests with `CODE_SIGNING_ALLOWED=NO`, so the iOS
  test run must change. For the Mac test host (also unsigned in CI) ad-hoc
  signing does not help: the app ID entitlement on macOS needs a profile. The
  Mac Keychain round trip therefore runs only when the host has the
  entitlement (a team-signed run), and is skipped with a stated reason in CI.
  None of this can be run here; CI's first run is the proof.

### URLSession (developer.apple.com, fetched as JSON)

- `upload(for:fromFile:delegate:) async throws -> (Data, URLResponse)`,
  iOS 15+, macOS 12+. `upload(for:from:)` and `data(for:)` likewise. The file
  form streams from disk.
- `urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)`:
  pass nil "to refuse the redirect and return the body of the redirect
  response". "This method is called only for tasks in default and ephemeral
  sessions. Tasks in background sessions automatically follow redirects."
  So the foreground transport refuses every redirect, and the background
  session cannot. Accepted: background sessions carry only `POST` uploads to
  the validated earmark URL, earmark never redirects, and TLS stops a
  network attacker from injecting one. Recorded in DESIGN 4.7.
- `URLSessionConfiguration.ephemeral`: "uses no persistent storage for
  caches, cookies, or credentials". The plan also sets `urlCache`,
  `httpCookieStorage` and `urlCredentialStorage` to nil, so nothing is kept
  in memory either.
- Reserved headers (NSURLRequest, "Reserved HTTP headers"): `Content-Length`,
  `Authorization`, `Connection`, `Host`, `Proxy-Authenticate`,
  `Proxy-Authorization`, `WWW-Authenticate`. "If you set a value for one of
  these ... the system may ignore the value you set, or overwrite it". The
  system sets `Content-Length` from a known body length (file or data). So
  the transport drops the caller's `Content-Length`. `Authorization` has no
  other route for a bearer token (auth challenges cover Basic and Digest),
  and setting it on the request is what everyone does; the connection check
  on a device (D3) proves earmark receives it.
- `URLSessionConfiguration.background(withIdentifier:)`: the system runs the
  transfer in another process; after the system terminates the app, a session
  recreated with the same identifier receives the pending events. "If the user
  terminates the app from the multitasking screen, the system cancels all of
  the session's background transfers" and does not relaunch the app.
- "Downloading files in the background": the app delegate's
  `application(_:handleEventsForBackgroundURLSession:completionHandler:)`
  receives the identifier and a completion handler to store; the session
  delegate's `urlSessionDidFinishEvents(forBackgroundURLSession:)` comes
  after all events, "may be called on a secondary queue", and the stored
  handler must then run on the main queue. Use one background session. A
  transfer started while the app is in the background is treated as
  discretionary; set `isDiscretionary = false` for uploads started in the
  foreground (decision 13: any network, no waiting).
- `URLSessionTask.taskDescription`: "The system doesn't interpret this value
  ... a key to track the task in your own data structures." The docs do not
  say it survives a relaunch; Apple's sample guidance and common practice rely
  on it. The plan carries the upload ticket there; step 14's device check
  confirms delivery after a relaunch.

### Data protection and backup exclusion

- swift-foundation `FileManager+Files.swift` (fetched from GitHub):
  `attributesOfItem` reports `.protectionKey` and `setAttributes` sets it, for
  regular files and directories, only under
  `#if !targetEnvironment(simulator) && FOUNDATION_FRAMEWORK`. In the
  simulator both are silently skipped. An Apple DTS answer on the developer
  forums (thread 780632) confirms the simulator special case. So **a
  simulator test cannot read a protection class back**; that part of the
  brief's simulator test runs on a device only (section 8). The value read is
  a `FileProtectionType` (stored as `NSString`, castable to either).
- `URLResourceValues.isExcludedFromBackup` is an extended attribute and reads
  back in the simulator. Excluding a directory excludes what it holds. A
  re-read needs `removeAllCachedResourceValues()` or a fresh `URL`.

### The repository

- `apps/Shared/Sources` and `apps/Shared/Tests` are already in both app and
  test targets (`project.yml`); new files and subfolders join automatically.
  No `project.yml` change.
- **App test code must not `import EarshotCore` or name its types** (step 10,
  section 5; repeated by step 18). The test bundles reach EarshotCore only
  through the host app, to avoid linking a second static copy, so a test that
  calls an EarshotCore initializer or names an EarshotCore type would not
  build or link. This shapes every Shared API below: each app-layer type
  exposes a Foundation-typed seam that tests drive, and the EarshotCore-typed
  surface is a few lines on top, right by reading. Everything that decides
  behaviour on EarshotCore types is in EarshotCore and tested on Linux.
- `HTTPTransport` (step 01) says a transport throws only when no response
  arrived. `ConnectionCheck.isTLSFailure` reads `URLError.errorCode` or
  `NSURLErrorDomain` codes -1206 to -1200, so the transport must rethrow URL
  errors as they are.
- Step 04's out-of-scope note asks step 11 for the hook that moves a
  `submitting` state to `waiting` from an outside answer, next to `run`.
  `EarmarkClient.prepareTranscriptionUpload` and `acceptedJob(from:)` exist
  (step 02) and redact the token in errors. `JobRunner.deleteOnce`, `stamp`
  and `isRefusal` are `private` in `JobRunner.swift`.
- `EarmarkToken` keeps its value internal and offers `withSecret` "for
  writing to the Keychain (step 11) only". `EarmarkToken.init?(_:)` trims and
  accepts printable ASCII only.
- Logging today: five Mac capture files build `os.Logger` directly and log
  only `OSStatus` values, a count and `CaptureMode`'s raw value
  (`CaptureMode: String, CaseIterable`). `import os` is also needed there for
  `OSAllocatedUnfairLock` (in `DeviceIO`, `TestTonePlayer`, `AudioCapture`).
  No `print`, `NSLog` or `os_log` anywhere under `apps/`.
- `apple_config.py --check` already scans Swift under `Shared`, `iOS`,
  `macOS` and `EarshotCore/Sources` for forbidden APIs.

### Probes compiled here (Swift 6.0.3, Linux, Swift 6 mode)

- A `LogMessage: ExpressibleByStringInterpolation` whose interpolation has only
  `appendLiteral(StaticString)` and `appendInterpolation` for
  `BinaryInteger`, `Double`, `Bool` and
  `RawRepresentable & CaseIterable where RawValue == String`: `Int32(-50)`,
  `UInt32`, `Int`, integer literals, `1.5`, `true` and an enum render as
  expected. Interpolating a `String`, a `Substring`, an `Int?` or
  `String(describing:)` is a compile error. The guarantee is compile-time.
- `Synchronization.Mutex` in a `final class ...: Sendable` holding a
  non-Sendable value compiles and works (Mutex is unconditionally Sendable).
  EarshotCore may not import Synchronization (Foundation only), so EarshotCore
  uses `NSLock`; Shared uses `Mutex`.
- A Codable ticket encoded with sorted keys and seconds-since-1970 dates is
  140 bytes; `taskDescription` has no documented limit.

### Not checkable here

Everything under `apps/Shared`, `apps/iOS`, `apps/macOS`: CI's macOS job is
the first compiler. The Keychain and file-protection behaviour on devices,
background relaunch, and whether a Mac development build carries the app ID
entitlement are device checks (section 7).

## 3. Files

EarshotCore (sandbox-tested):

| File | Purpose |
|---|---|
| `Sources/EarshotCore/UploadJob.swift` (new) | `UploadJobSpec`, `PreparedUpload`, `UploadPreparation`, `UploadResult`, `UploadRecord`; `TranscriptionJob: UploadJobSpec`; `JobRunner.prepareUpload` and `recordUpload`. |
| `Sources/EarshotCore/UploadTicket.swift` (new) | The ticket a background upload carries in `taskDescription`, its encoding and validation. |
| `Sources/EarshotCore/TokenStore.swift` (new) | `TokenStore` protocol and `TokenStoreError`. |
| `Sources/EarshotCore/AppLogger.swift` (new) | `LogLevel`, `LogMessage`, `LogEntry`, `LogSink`, `AppLogger`, `MemoryLogSink`. |
| `Sources/EarshotCore/JobRunner.swift` | `stamp()`, `deleteOnce(_:)` and `isRefusal(_:)` go from `private` to internal. Nothing else. |
| `Sources/EarshotCore/EarmarkClient.swift` | Adds internal `noResponseError(_:)`. |
| `Tests/EarshotCoreTests/JobRunnerUploadTests.swift` (new) | Prepare and record. |
| `Tests/EarshotCoreTests/UploadTicketTests.swift` (new) | Ticket round trip and refusals. |
| `Tests/EarshotCoreTests/AppLoggerTests.swift` (new) | Message rendering, sink, memory limit. |
| `Tests/EarshotCoreTests/TokenStoreErrorTests.swift` (new) | Messages. |

Shared (compiled into both apps; CI compiles):

| File | Purpose |
|---|---|
| `Shared/Sources/URLSessionTransport.swift` (new) | `HTTPAnswer`, `TransportBody`, `NoRedirectDelegate`, `URLSessionTransport`. |
| `Shared/Sources/BackgroundUploader.swift` (new) | The background session and its delegate, Foundation types only. |
| `Shared/Sources/BackgroundUploads.swift` (new) | Thin adapter from `BackgroundUploader` to `UploadTicket`, `PreparedUpload`, `UploadResult`. |
| `Shared/Sources/KeychainItem.swift` (new) | `KeychainItem`, `KeychainError`, `KeychainTokenStore`. |
| `Shared/Sources/DeviceFileProtection.swift` (new) | Whole file under `#if os(iOS)`. |
| `Shared/Sources/OSLogSink.swift` (new) | The only file that uses `os.Logger`; `AppLogger.app(_:)`. |
| `Shared/Tests/Fakes/StubURLProtocol.swift` (new) | `URLProtocol` stub keyed by host; no sockets. |
| `Shared/Tests/Support/KeychainHost.swift` (new) | Whether this test host can use the data protection keychain. |
| `Shared/Tests/URLSessionTransportTests.swift` (new) | Transport tests. |
| `Shared/Tests/BackgroundUploaderTests.swift` (new) | Uploader tests. |
| `Shared/Tests/KeychainItemTests.swift` (new) | Keychain tests. |
| `iOS/Tests/DeviceFileProtectionTests.swift` (new) | Backup exclusion (simulator and device), protection class (device). |

Mac capture code (mechanical logging change only):

| File | Change |
|---|---|
| `macOS/App/Capture/AudioCapture.swift`, `AudioDeviceObserver.swift`, `SystemAudioTap.swift`, `DeviceIO.swift`, `macOS/App/CaptureSpike/TestTonePlayer.swift` | `private static let logger = AppLogger.app("capture")` replaces the `Logger(...)`. The call sites keep their text; `\(self.configuration.mode.rawValue, privacy: .public)` becomes `\(self.configuration.mode)`. Drop `import os` only where nothing else from `os` is used (`AudioDeviceObserver`, `SystemAudioTap`); add `import EarshotCore` where missing. |

CI and docs:

| File | Change |
|---|---|
| `apps/ci/check-apple.sh` | iOS simulator tests signed ad hoc (section 4.8). |
| `apps/ci/apple_config.py` | Direct-logging rule and synchronizable-Keychain rule (section 4.9). Allowlist unchanged. |
| `apps/ci/test_apple_config.py` | Tests for both rules. |
| `apps/README.md` | Two lines under "Rules": logging goes through `AppLogger`; app test code does not import EarshotCore. |
| `apps/DESIGN.md` | Section 8. |

No change to `project.yml`, any `.entitlements` file, `Info.plist`, privacy
manifests, `Makefile`, `apps/ci/ci.yml` or `.github/`.

## 4. Interfaces

### 4.1 EarshotCore: uploads outside `run`

```swift
/// A job whose submit is one prepared body file, so it can go through a
/// background session.
public protocol UploadJobSpec: JobSpec {
    /// Stages the body under the spec's staging directory. Sends nothing.
    func prepareUpload(using client: EarmarkClient) async throws -> PreparedUpload
    /// Reads earmark's answer to that upload: the job, or the EarmarkError
    /// (token redacted) for any other answer.
    func acceptedJob(from response: HTTPResponse, using client: EarmarkClient) throws -> AcceptedJob
}

public struct PreparedUpload: Sendable, Equatable {
    public let request: HTTPRequest   // POST, headers include Authorization, Content-Type, Content-Length; body .file(bodyURL)
    public let bodyURL: URL
    public let contentLength: Int64
    public init(request: HTTPRequest, bodyURL: URL, contentLength: Int64)
}

extension TranscriptionJob: UploadJobSpec {}
// prepareUpload: client.prepareTranscriptionUpload(audio:options:stagingDirectory:) mapped field by field.
// acceptedJob:   client.acceptedJob(from:).
// CallJob does not conform in this step (section 9).

public enum UploadPreparation: Sendable, Equatable {
    /// Send this body; `state` is the saved .submitting state.
    case upload(PreparedUpload, state: JobState)
    /// Nothing to upload: the saved state already has a job, a stored
    /// failure, or only its DELETE left. Call run() (or finish) instead.
    case noUploadNeeded(JobState)
}

public enum UploadResult: Sendable {
    case response(HTTPResponse)   // any status
    case noResponse(any Error)    // no answer arrived (offline, cancelled, force-quit)
}

public enum UploadRecord: Sendable, Equatable {
    /// Saved: phase .waiting with the job id and submittedAt. run() now polls.
    case accepted(JobState)
    /// Saved: phase .failed, reason .refused (413, 415, 422).
    case refused(JobFailure)
    /// Nothing saved; the state is still .submitting. 401, 5xx, any other
    /// status, an unreadable 2xx body, or no response.
    case notAccepted(EarmarkError)
    /// The saved state is not this upload's (none, another key, or past
    /// .submitting). Nothing saved. `orphan` is a job earmark accepted for
    /// this upload that the saved state does not hold: delete it.
    case superseded(orphan: JobID?)
}

extension JobRunner where Spec: UploadJobSpec {
    public func prepareUpload(startOver: Bool = false) async throws -> UploadPreparation
    public func recordUpload(_ result: UploadResult) throws -> UploadRecord
}
```

`EarmarkClient` gains `func noResponseError(_ error: any Error) -> EarmarkError`
(internal): `EarmarkError(noResponse: error, redacting: [token.value])`.

Put the `JobRunner` extension in `UploadJob.swift`; it calls the now-internal
`stamp()`, `deleteOnce(_:)` and `isRefusal(_:)`.

### 4.2 EarshotCore: `UploadTicket`

```swift
public struct UploadTicket: Sendable, Equatable, Codable {
    public static let prefix = "earshot-upload/1 "
    public let id: UUID
    /// The caller's reference to the meeting (step 14 decides; for example a
    /// folder name relative to the meetings root). Opaque here, non-empty.
    public let meeting: String
    /// The job state slot, for example "far". Opaque here, non-empty.
    public let slot: String
    /// The body's file name inside the staging directory.
    public let bodyFileName: String
    public let createdAt: Date

    /// nil unless `upload.bodyURL` sits directly in `stagingDirectory`
    /// (compared after `standardizedFileURL`), `meeting` and `slot` are
    /// non-empty, and the file name is valid (below).
    public init?(upload: PreparedUpload, meeting: String, slot: String,
                 stagingDirectory: URL, createdAt: Date, id: UUID = UUID())

    /// `prefix` + JSON (sorted keys, dates as whole seconds since 1970).
    public var taskDescription: String { get }
    /// nil for nil, a missing prefix, bad JSON, or any field that fails validation.
    public init?(taskDescription: String?)

    /// stagingDirectory/bodyFileName.
    public func bodyURL(in stagingDirectory: URL) -> URL
}
```

A valid `bodyFileName` is non-empty, not `.` or `..`, holds no `/`, `\` or
NUL, and is at most 255 UTF-8 bytes. Use explicit `CodingKeys`
(`id`, `meeting`, `slot`, `body_file`, `created_at`) and a custom
`init(from:)` that runs the same validation.

### 4.3 EarshotCore: `TokenStore`

```swift
/// Where the earmark token lives. Calls block; make them off the main actor.
public protocol TokenStore: Sendable {
    /// nil when nothing is stored, or what is stored is not a valid token.
    func read() throws -> EarmarkToken?
    /// Adds the token, or replaces the stored one.
    func save(_ token: EarmarkToken) throws
    /// Removes the token. Nothing stored is not an error.
    func delete() throws
}

public struct TokenStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Operation: String, Sendable { case read, save, delete }
    public let operation: Operation
    public let status: Int32           // the OSStatus
    public init(operation: Operation, status: Int32)
    /// "earshot could not read the token from the Keychain (error -25308)."
    /// "earshot could not save the token in the Keychain (error N)."
    /// "earshot could not remove the token from the Keychain (error N)."
    public var message: String { get }
    public var description: String { get }   // "TokenStoreError(save, -34018)"
}
```

### 4.4 EarshotCore: logging

```swift
public enum LogLevel: String, Sendable, CaseIterable { case debug, info, error }

/// Only literals, integers, doubles, booleans and String-backed CaseIterable
/// enums can be interpolated. A String cannot, so a token, a path, a title or
/// any earmark text cannot reach a log line.
public struct LogMessage: ExpressibleByStringInterpolation, Sendable, Equatable {
    public let text: String
    public init(stringLiteral value: StaticString)
    public init(stringInterpolation: Interpolation)
    public struct Interpolation: StringInterpolationProtocol {
        public init(literalCapacity: Int, interpolationCount: Int)
        public mutating func appendLiteral(_ literal: StaticString)
        public mutating func appendInterpolation<T: BinaryInteger>(_ value: T)       // String(value)
        public mutating func appendInterpolation(_ value: Double)                    // String(value)
        public mutating func appendInterpolation(_ value: Bool)                      // "true"/"false"
        public mutating func appendInterpolation<T: RawRepresentable & CaseIterable>(_ value: T)
            where T.RawValue == String                                               // rawValue
    }
}

public struct LogEntry: Sendable, Equatable {
    public let level: LogLevel
    public let category: String
    public let message: String
}

public protocol LogSink: Sendable { func write(_ entry: LogEntry) }

public struct AppLogger: Sendable {
    public let category: String
    public init(category: String, sink: any LogSink)
    public func debug(_ message: LogMessage)
    public func info(_ message: LogMessage)
    public func error(_ message: LogMessage)
}

/// Keeps the newest `limit` entries in memory (tests, a later diagnostics view).
public final class MemoryLogSink: LogSink, @unchecked Sendable {   // NSLock inside
    public init(limit: Int = 1000)
    public var entries: [LogEntry] { get }
}
```

Shared: `struct OSLogSink: LogSink` with `let subsystem = "earshot"`; `write`
makes `Logger(subsystem:category:)` and logs
`"\(entry.message, privacy: .public)"` at `.debug`, `.info` or `.error`.
`extension AppLogger { static func app(_ category: String) -> AppLogger }`
returns `AppLogger(category: category, sink: OSLogSink())`.

### 4.5 Shared: transport

```swift
struct HTTPAnswer: Sendable, Equatable {
    struct Field: Sendable, Equatable { let name: String; let value: String }
    let status: Int
    let headers: [Field]          // sorted by lowercased name, then value
    let body: Data
}

enum TransportBody: Sendable, Equatable { case none, data(Data), file(URL) }

/// Refuses every redirect: the 3xx comes back as the answer.
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void)   // calls completionHandler(nil)
}

final class URLSessionTransport: HTTPTransport, Sendable {
    static let defaultTimeout: TimeInterval = 60
    let session: URLSession
    /// protocolClasses is for tests (StubURLProtocol); the app passes nothing.
    init(protocolClasses: [AnyClass] = [])
    deinit                         // session.finishTasksAndInvalidate()

    /// .ephemeral with: urlCache nil, requestCachePolicy .reloadIgnoringLocalCacheData,
    /// httpCookieStorage nil, httpShouldSetCookies false, httpCookieAcceptPolicy .never,
    /// urlCredentialStorage nil, waitsForConnectivity false,
    /// tlsMinimumSupportedProtocolVersion .TLSv12; protocolClasses prepended when given.
    static func makeConfiguration(protocolClasses: [AnyClass] = []) -> URLSessionConfiguration

    /// Method, URL, headers in order except Content-Length (any case),
    /// timeoutInterval = timeout ?? defaultTimeout,
    /// cachePolicy .reloadIgnoringLocalCacheData, httpShouldHandleCookies false.
    static func urlRequest(method: String, url: URL,
                           headers: [(name: String, value: String)],
                           timeout: TimeInterval?) -> URLRequest

    /// .none: data(for:); .data: upload(for:from:); .file: upload(for:fromFile:).
    /// Any HTTP status is returned. URLError .cancelled becomes CancellationError;
    /// every other error is rethrown unchanged; a non-HTTP response throws
    /// URLError(.badServerResponse).
    func perform(_ request: URLRequest, body: TransportBody) async throws -> HTTPAnswer

    static func answerHeaders(_ response: HTTPURLResponse) -> [HTTPAnswer.Field]

    // HTTPTransport. Right by reading:
    // perform(Self.urlRequest(method: request.method.rawValue, url: request.url,
    //         headers: request.headers.fields, timeout: request.timeout), body: <mapped>)
    // then HTTPResponse(status:, headers: HTTPHeaders(fields), body:).
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}
```

The session is `URLSession(configuration:delegate: NoRedirectDelegate(), delegateQueue: nil)`.

### 4.6 Shared: background uploads

```swift
/// One background URLSession for uploads. Create exactly one per process,
/// at launch, before the app delegate forwards background events.
final class BackgroundUploader: Sendable {
    static let defaultIdentifier = "earshot.uploads"
    enum Outcome: Sendable { case answer(HTTPAnswer), failure(any Error) }
    typealias Completion = @Sendable (_ taskDescription: String?, _ outcome: Outcome) async -> Void
    typealias Progress = @Sendable (_ taskDescription: String?, _ sent: Int64, _ expected: Int64) -> Void

    let identifier: String
    let session: URLSession
    let delegate: BackgroundUploadDelegate

    /// Tests pass a non-background configuration (URLSessionTransport.makeConfiguration
    /// with StubURLProtocol, so no request leaves the process) and a unique identifier.
    init(identifier: String, configuration: URLSessionConfiguration,
         progress: @escaping Progress, completion: @escaping Completion)

    /// .background(withIdentifier:) with: isDiscretionary false,
    /// sessionSendsLaunchEvents true (iOS only, under #if os(iOS)),
    /// allowsCellularAccess, allowsExpensiveNetworkAccess,
    /// allowsConstrainedNetworkAccess true, urlCache nil, httpCookieStorage nil,
    /// httpShouldSetCookies false, httpCookieAcceptPolicy .never,
    /// urlCredentialStorage nil, requestCachePolicy .reloadIgnoringLocalCacheData.
    static func makeBackgroundConfiguration(identifier: String) -> URLSessionConfiguration

    /// uploadTask(with:fromFile:), taskDescription set, resume(). Returns the task identifier.
    @discardableResult
    func start(_ request: URLRequest, bodyFile: URL, taskDescription: String) -> Int

    /// true and stores the handler when `identifier` is this session's; false otherwise.
    func handleEvents(forSessionIdentifier identifier: String,
                      completionHandler: @escaping @Sendable () -> Void) -> Bool

    /// taskDescription of every task still running or suspended.
    func runningTaskDescriptions() async -> [String]

    /// Waits for every completion handler started so far.
    func drain() async

    /// error != nil: .failure(error). HTTPURLResponse: .answer (body as given).
    /// Otherwise .failure(URLError(.badServerResponse)).
    static func outcome(response: URLResponse?, body: Data, error: (any Error)?) -> Outcome
}

final class BackgroundUploadDelegate: NSObject, URLSessionDataDelegate, Sendable {
    static let maxBodyBytes = 1 << 20
    // State in a Mutex: per task identifier the response (from didReceive response)
    // and body bytes; running completion Tasks; the stored system completion handler.
    // urlSession(_:dataTask:didReceive:completionHandler:)  store response, .allow
    // urlSession(_:dataTask:didReceive:)                    append, up to maxBodyBytes
    // urlSession(_:task:didSendBodyData:totalBytesSent:totalBytesExpectedToSend:)  progress
    // urlSession(_:task:didCompleteWithError:)              outcome, start completion Task
    // urlSessionDidFinishEvents(forBackgroundURLSession:)   drain, then system handler on MainActor
}
```

```swift
/// Connects BackgroundUploader to EarshotCore's tickets. Thin: right by reading.
final class BackgroundUploads: Sendable {
    enum StartError: Error { case invalidTicket }
    init(stagingDirectory: URL, identifier: String = BackgroundUploader.defaultIdentifier,
         onProgress: @escaping @Sendable (UploadTicket, Int64, Int64) -> Void,
         onCompletion: @escaping @Sendable (UploadTicket, UploadResult) async -> Void)
    /// Makes the ticket (UploadTicket.init?(upload:...)), else throws .invalidTicket;
    /// sends upload.request through URLSessionTransport.urlRequest and uploader.start.
    func start(_ upload: PreparedUpload, meeting: String, slot: String, now: Date) throws -> UploadTicket
    func handleEvents(forSessionIdentifier: String, completionHandler: @escaping @Sendable () -> Void) -> Bool
    func inFlightTickets() async -> [UploadTicket]
}
```

Its completion closure: decode `UploadTicket(taskDescription:)`; if nil, log
`"upload finished without a readable ticket"` and stop. Else map `.answer` to
`.response(HTTPResponse(...))` and `.failure(e)` to `.noResponse(e)`, `await
onCompletion(ticket, result)`, then remove `ticket.bodyURL(in: stagingDirectory)`
(ignore a missing file).

### 4.7 Shared: Keychain and file protection

```swift
struct KeychainError: Error, Equatable {
    enum Operation: Equatable { case read, write, delete, attributes }
    let operation: Operation
    let status: OSStatus
}

struct KeychainItem: Sendable {
    static let token = KeychainItem(service: "earshot.earmark", account: "token")
    let service: String
    let account: String
    /// kSecClass generic password, service, account,
    /// kSecAttrSynchronizable false, kSecUseDataProtectionKeychain true.
    func baseQuery() -> [String: Any]
    /// baseQuery + kSecAttrAccessible AfterFirstUnlockThisDeviceOnly + kSecValueData.
    func addQuery(data: Data) -> [String: Any]
    func read() throws -> Data?                    // errSecItemNotFound -> nil
    func write(_ data: Data) throws                // SecItemAdd; on errSecDuplicateItem,
                                                   // SecItemUpdate(baseQuery, [value, accessible])
    func delete() throws                           // errSecItemNotFound is success
    func storedAttributes() throws -> [String: Any]?   // kSecReturnAttributes, match one
}

struct KeychainTokenStore: TokenStore {
    let item: KeychainItem          // .token in the app
    // read:   item.read() -> String(data:encoding:.utf8) -> EarmarkToken(_:), nil when invalid
    // save:   token.withSecret { Data($0.utf8) } -> item.write
    // delete: item.delete
    // KeychainError(op, status) -> TokenStoreError(operation: read/save/delete, status:)
}
```

No `kSecAttrAccessGroup` anywhere (the app ID is the default group).

```swift
#if os(iOS)
/// iPhone only. The Mac must never call these on the meetings folder: backup
/// exclusion would drop the archive from Time Machine.
enum DeviceFileProtection {
    static let protectionClass: FileProtectionType = .completeUntilFirstUserAuthentication
    /// excludeFromBackup(folder), setProtection(protectionClass, folder), and
    /// setProtection on each regular file directly inside it.
    static func protectFolder(_ folder: URL) throws
    static func excludeFromBackup(_ url: URL) throws
    static func setProtection(_ type: FileProtectionType, on url: URL) throws  // FileManager.setAttributes
    static func isExcludedFromBackup(_ url: URL) throws -> Bool               // fresh URL, cache cleared
    static func protection(of url: URL) throws -> FileProtectionType?         // attributesOfItem
}
#endif
```

### 4.8 `apps/ci/check-apple.sh`

`run_tests` takes the signing settings as extra arguments instead of always
appending `CODE_SIGNING_ALLOWED=NO`:

```
run_tests EarshotiOS "id=${UDID}" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
run_tests EarshotMac 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

A comment says why: an unsigned simulator app has no entitlements and the
Keychain answers -34018; the Mac test host stays unsigned, and its Keychain
round trip runs only in a team-signed run. The Release builds are unchanged.

### 4.9 `apps/ci/apple_config.py`

- `FORBIDDEN_LOGGING = re.compile(r"\b(print|debugPrint|NSLog|os_log|Logger|OSLog)\s*\(")`,
  label `"direct logging (use AppLogger)"`, scanned over every Swift file
  already scanned by `FORBIDDEN_SWIFT` (Shared, iOS, macOS, EarshotCore
  Sources) except `LOGGING_EXEMPT = {"apps/Shared/Sources/OSLogSink.swift"}`
  (repo-relative). `AppLogger(` and `fingerprint(` do not match (word
  boundary).
- `FORBIDDEN_SWIFT` gains `kSecAttrSynchronizableAny` and
  `kSecAttrSynchronizable(?:\s+as\s+String)?\s*(?:\]\s*=|:)\s*(?:true|kCFBooleanTrue)\b`
  (dictionary literal or subscript assignment of true).
- The module docstring mentions both rules. `ALLOWED_ENTITLEMENTS` unchanged.

## 5. Behaviour and edge cases

- **prepareUpload** mirrors `run`'s start. Key from `spec.requestKey()`
  (throws as `run` does). With a saved state of the same key and
  `startOver == false`: `.failed` with a failure gives `.noUploadNeeded(saved)`;
  `.failed` without one saves a fresh `.submitting` state (startedAt =
  `stamp()`); `.waiting`, `.done`, `.deleting` give `.noUploadNeeded(saved)`
  with no network call; `.submitting` is kept as it is (startedAt and
  resubmits unchanged, not re-saved). Otherwise: one `deleteOnce` of the old
  job id if the saved state has one, then a fresh `.submitting` state is
  saved. Then `spec.prepareUpload(using:)`; its errors propagate and the
  `.submitting` state stays. No POST is sent.
- **recordUpload** makes no network call. It decodes first: `.response` through
  `spec.acceptedJob(from:using:)` (an `EarmarkError` becomes the error);
  `.noResponse(e)` becomes `client.noResponseError(e)`. Then, unless the
  saved state exists, `try? spec.requestKey()` equals its key, and its phase is
  `.submitting`, it returns `.superseded(orphan:)` with the accepted job id
  when there is one and it differs from `saved?.jobID`, else nil. With a
  matching `.submitting` state: accepted moves to `.waiting` with `jobID`,
  `submittedAt = stamp()`, startedAt and resubmits kept, saved, `.accepted`;
  413, 415, 422 save `.failed` (reason `.refused`, earmark's detail, status)
  exactly as `run`'s `fail` does, `.refused`; anything else returns
  `.notAccepted(error)` and saves nothing. A 401 is `.notAccepted` with reason
  `.unauthorized` (step 12 routes it to the token screen).
- **Only one path at a time.** While a background upload for a meeting is in
  flight, its caller must not call `run` (which would upload again). Step 14
  enforces this with `inFlightTickets()`. Documented on `prepareUpload`.
- **A force-quit** cancels the background task; the completion arrives as a
  failure on the next launch, `recordUpload` returns `.notAccepted`, and the
  state is still `.submitting`, so nothing is lost.
- **Ticket file names** are validated on decode too, because `taskDescription`
  comes back from the system and the adapter deletes the file it names.
- **Body cleanup** happens after the completion handler returns, so the body
  survives until the job state is saved. A ticket that cannot be decoded
  leaves its body (nothing safe to delete); step 14 may sweep stale staged
  bodies.
- **System completion handler** (from `handleEvents`) runs on the main actor
  only after every completion handler started so far has finished.
- **Response bodies** in the background delegate are capped at 1 MiB per task.
  earmark's submit answer is a small JSON object; a truncated body fails to
  decode and is `.notAccepted`.
- **Response for a task** is the one from `dataTask:didReceive response:` when
  it came, else `task.response`.
- **Transport errors.** Only `URLError.cancelled` is mapped (to
  `CancellationError`). TLS errors (-1200 to -1206) reach `ConnectionCheck`
  unchanged. A refused redirect returns the 3xx as the answer, which the
  connection check reads as "not earmark".
- **Content-Length** is never set on a `URLRequest`; URLSession sets it from
  the file or data. `Authorization` is set on the request.
- **Keychain.** Every query carries `kSecAttrSynchronizable: false` and
  `kSecUseDataProtectionKeychain: true`. `write` updates both the value and
  `kSecAttrAccessible`, so an item made with other attributes is brought in
  line. A stored value that is not UTF-8 or not a valid token reads as nil.
  No Keychain call logs or throws the token: `KeychainError` and
  `TokenStoreError` hold only the operation and the status.
- **Tests never touch the app's token item.** Keychain tests use service
  `earshot.tests.<UUID>` and delete it at the end, because on a device the
  test host is the real app and may hold a real token.
- **File protection** is iPhone only (whole file under `#if os(iOS)`). It sets
  exactly "until first unlock": `.complete` would stop a background upload
  from reading its body while the phone is locked. Protection set on the
  folder applies to files created in it later; files already inside are set
  one by one.
- **Logging content.** Only fixed text, numbers, booleans and enum names. No
  `privacy:` argument is needed or allowed at call sites; `OSLogSink` marks
  the whole (already safe) message public so it is readable in Console.

## 6. Tests

Fakes: EarshotCore's existing `FakeTransport`, `FakeClock`,
`FakeJobStateStore` and `RunnerHarness` (`Tests/EarshotCoreTests/Fakes`,
`Support`). Shared's new `StubURLProtocol` in `Shared/Tests/Fakes`: a
`URLProtocol` subclass (`@unchecked Sendable`) whose handlers are registered
per host in a static `Mutex`-guarded table; each test uses its own host
under `earmark.example.invalid` and unregisters at the end. A handler can
answer (status, headers, body), fail with an error, or hang until
`stopLoading`, and the table offers an `AsyncStream` of "started" events so a
test can cancel after loading began without sleeping. It records each request
with its body read from `httpBodyStream` (else `httpBody`). Shared test files
use `@testable import EarshotiOS` / `EarshotMac` under `#if os(...)` as
`AppBundleTests` does, and never import EarshotCore. Suites that use the stub
are `.serialized`.

| Acceptance criterion | Tests |
|---|---|
| URLSession transport streams file bodies | `URLSessionTransportTests.streamsFileBody` (a 3 MiB temp file arrives byte for byte, method POST, Authorization and Content-Type present); `sendsMethodHeadersAndBytes` (`.data` body). |
| Caching off | `configurationHasNoCacheCookiesOrCredentials` (every property in 4.5); `doesNotCacheResponses` (two GETs answered with `Cache-Control: max-age=3600` reach the stub twice); `urlRequestIgnoresLocalCache` (cachePolicy). |
| Cookies off | `doesNotStoreOrSendCookies` (first answer sets `Set-Cookie`, second request has no `Cookie` header); `urlRequestDoesNotHandleCookies`. |
| Transport contract (my criteria) | `errorStatusIsReturnedNotThrown` (401 with body comes back as an answer); `tlsFailurePassesThroughUnchanged` (stub fails with `URLError(.serverCertificateUntrusted)`; the thrown error is a `URLError` with code -1202); `cancellationThrowsCancellationError` (hang, await "started", cancel, expect `CancellationError`); `refusesEveryRedirect` (`NoRedirectDelegate` called directly with a 302 to another host passes nil); `urlRequestDropsContentLength` (any case) and `urlRequestKeepsOtherHeadersInOrder`; `urlRequestTimeoutComesFromRequest` (20 stays 20; nil becomes 60); `answerHeadersAreSorted`. |
| Background upload: hands a prepared body file to a background session | `BackgroundUploaderTests.backgroundConfigurationUploadsOnAnyNetwork` (identifier, not discretionary, cellular, expensive and constrained allowed, launch events on iOS, no cache or cookies); `startSetsTaskDescription` (an uploader built on `URLSessionTransport.makeConfiguration(protocolClasses: [StubURLProtocol.self])` with a hanging stub, so nothing leaves the process: after "started", `runningTaskDescriptions()` holds the description and the stub saw the body file's bytes; then the task is cancelled). Core: `UploadTicketTests.ticketRequiresBodyInStagingDirectory`. |
| ... and reports completion to the job runner after a relaunch | Shared: `completionDeliversAnswerAndBody` (delegate called directly on an unresumed ephemeral task: response 202, two data chunks, no error, handler gets the description and the answer with both chunks); `completionDeliversFailure` (`URLError(.networkConnectionLost)`); `bodyIsCappedAtOneMebibyte`; `systemCompletionRunsAfterHandlers` (handler held open by a continuation; order recorded is handler then system completion); `handleEventsMatchesOnlyOwnIdentifier`; `outcomeMapping` (error wins; non-HTTP response is a failure). Core: `UploadTicketTests.roundTripThroughTaskDescription`, `rejectsForeignOrDamagedDescriptions` (nil, no prefix, bad JSON, empty meeting or slot), `rejectsUnsafeBodyFileNames` (`""`, `.`, `..`, `a/b`, `a\b`, NUL, 256 bytes). Core `JobRunnerUploadTests`: `prepareSavesSubmittingAndStagesBody` (no request sent, body file exists, request is POST /v1/transcriptions), `prepareKeepsSubmittingState`, `prepareSkipsWhenJobExists` (waiting, done, deleting), `prepareReturnsStoredFailure`, `prepareRestartsFailedWithoutFailure`, `prepareDeletesJobOfOtherKey`, `recordAcceptedMovesToWaiting` (then `run()` sends no POST and finishes by polling), `recordRefusalSavesFailure` (413, 415, 422), `recordTransientLeavesSubmitting` (503), `recordUnauthorizedIsNotAccepted`, `recordNoResponseLeavesSubmitting`, `recordUnreadableBodyIsNotAccepted` (202 with HTML), `recordSupersededReportsOrphan` (waiting with another id: orphan; same id: nil; no state: orphan), `recordRedactsToken` (401 detail and a no-response description that echo the token). The relaunch itself: device, step 14. |
| Keychain token store: save, read, replace, delete | `KeychainItemTests.roundTripSaveReadReplaceDelete` (read nil; write A, read A; write B, read B, exactly one matching item via `kSecMatchLimitAll`; delete; read nil; delete again succeeds). Enabled when `KeychainHost.canUseDataProtectionKeychain`: always on iOS; on macOS only when the host has `com.apple.application-identifier` (skipped in CI with that reason). |
| Item is ThisDeviceOnly, not synchronizable, readable after first unlock; a simulator test asserts the attributes | `storedItemIsDeviceOnly` (same enablement): `storedAttributes()` has `kSecAttrAccessible` equal to `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, synchronizable absent or false, service and account as written. `queriesAreDeviceOnly` (runs everywhere, no Keychain call): `baseQuery` and `addQuery` hold the generic-password class, synchronizable false, data protection keychain true, accessible as above, and no access group. Python: `test_apple_config.SynchronizableTests` (true literal, subscript assignment and `Any` refused; false allowed). |
| Backup exclusion and data protection helpers with a test that reads the attributes back | `iOS/Tests/DeviceFileProtectionTests.protectFolderExcludesFromBackup` (simulator and device, fresh read). Device only (`.disabled(if:)` in the simulator, reason quoted from section 2): `protectFolderSetsUntilFirstUnlock` (folder and an existing file), `newFileTakesFolderProtectionClass` (a folder set to `.completeUnlessOpen` through `setProtection`, then `AtomicFile`-style temp-write-and-rename done with Foundation in the test, reads back `.completeUnlessOpen`). |
| No token and no meeting text in any log call; one wrapper a test can inspect | Core `AppLoggerTests.rendersOnlySafeValues` (ints incl. negative `Int32`, `UInt32`, Double, Bool, `CaptureMode`); `writesLevelCategoryAndMessage` (a `MemoryLogSink` receives exactly the entries); `memorySinkKeepsNewest`. Python `test_apple_config.LoggingTests`: `print(`, `NSLog(`, `os_log(`, `Logger(` in a macOS or Shared file are refused; the same in `Shared/Sources/OSLogSink.swift` is allowed; `AppLogger(` and `fingerprint(` are allowed; the real tree passes `--check`. Compile-time: a `String` interpolation does not compile (probe in section 2; not a runtime test). |
| `TokenStoreError` text (my criterion) | `TokenStoreErrorTests.messagesNameOperationAndStatus` (three operations; no em-dash). |

Every new Core test uses only fakes; none sleeps or opens a socket. No existing
test changes.

## 7. Verification

In the sandbox:

```
make check
swift test --package-path apps/EarshotCore --filter 'JobRunnerUploadTests|UploadTicketTests|AppLoggerTests|TokenStoreErrorTests'
python3 -I -m unittest discover -s apps/ci -p 'test_*.py'
python3 -I apps/ci/apple_config.py --check
grep -rn "import EarshotCore" apps/Shared/Tests apps/iOS/Tests apps/macOS/Tests      # expect nothing
grep -rn "CODE_SIGNING_ALLOWED=NO" apps/ci/check-apple.sh                            # Mac tests and the iOS Release build only
grep -rlnE '\bLogger\(' apps/Shared apps/iOS apps/macOS                             # only OSLogSink.swift
git diff --stat origin/apps -- .github apps/project.yml apps/*/Support               # expect nothing
```

The verifier also reads `URLSessionTransport.send`, `BackgroundUploads`,
`KeychainTokenStore` and `OSLogSink` against sections 4 and 5, since only CI
compiles them.

CI's macOS job (`make check-apple`) proves: both apps and both test bundles
compile with the new Shared code and the migrated capture logging; on the iOS
simulator (ad-hoc signed) the Keychain round trip and attribute tests pass and
backup exclusion reads back; on the Mac (unsigned host) the transport and
uploader tests pass and the two Keychain tests are skipped with their reason;
the Release builds and the signed-entitlements comparison are unchanged.

If CI's iOS run still answers -34018 after the signing change, do not gate or
weaken the test: stop and report it with the CI log.

Device checks for the operator (the verifier lists them as UNVERIFIED):

- **D1, iPhone.** With `local.xcconfig` set, select your iPhone and run the
  EarshotiOS tests (Cmd-U). → All pass. `KeychainItemTests` and the three
  `DeviceFileProtectionTests` run (none skipped), including
  `newFileTakesFolderProtectionClass`. This also closes the step 05 item in
  `apps/LIVE-CHECKLIST.md`.
- **D2, Mac.** With `local.xcconfig` set, run the EarshotMac tests (Cmd-U) on
  My Mac. → `roundTripSaveReadReplaceDelete` and `storedItemIsDeviceOnly` run
  and pass. If they are skipped, run
  `codesign -d --entitlements - --xml <the built EarshotMac.app>` and report
  whether `com.apple.application-identifier` is present; step 12 then needs
  the decision at the top of this plan.
- **D3, both.** After step 12 exists: the setup check against your earmark is
  accepted. → proves `Authorization` reaches earmark through
  `URLSessionTransport` and the private CA is trusted.
- Background upload after a system relaunch, on any network with the phone
  locked: step 14's device checks (this step has no caller).

## 8. Deviations

- **Protection class read-back is device-only.** The brief asks for a
  simulator test that reads the attributes back. The simulator neither sets
  nor reports data protection classes (swift-foundation source and Apple
  DTS). Backup exclusion is read back in the simulator; the protection class
  tests run on a device (D1) and are skipped in the simulator with that
  reason.
- **The Mac Keychain round trip is skipped in CI.** The brief's simulator test
  is the iOS one and runs in CI. The Mac test host is unsigned there and
  cannot reach the data protection keychain; the test runs in a team-signed
  run (D2).
- **`apps/ci/check-apple.sh`** signs the iOS simulator test build ad hoc
  instead of not signing it. No workflow change, no host action.
- **The Mac capture code** (steps 18, 18b) changes its five loggers to
  `AppLogger`. The brief's "logging goes through one wrapper" needs it, and it
  is mechanical.
- **EarshotCore gains** `UploadJobSpec` and the runner hook (step 04 left it
  to this step), `UploadTicket`, `TokenStore`, and the logging types. The
  brief names only `apps/Shared`, but the thin-shell rule puts these
  decisions in EarshotCore.
- **`apps/DESIGN.md`** (agent contracts only; section 2 untouched):
  - Section 3: app-layer test code does not import EarshotCore; app types
    expose Foundation-typed seams for tests.
  - Section 4.5: "Pinned by step 11" for the Keychain item (service
    `earshot.earmark`, account `token`, generic password, after first unlock
    this device only, not synchronizable, data protection keychain on both
    platforms, default access group).
  - New section 4.7 "Platform layer": the transport (ephemeral, no cache,
    cookies or credential store, redirects refused, TLS 1.2 minimum,
    Content-Length left to URLSession); the one background session
    `earshot.uploads` (not discretionary, any network; it follows redirects
    because the system does, accepted); the upload ticket and the
    prepare/record hook; file protection and backup exclusion on the iPhone
    only, never on the Mac meetings folder.
  - Section 5, rule 4: all logging goes through `AppLogger`, whose
    messages accept only fixed text, numbers, booleans and enum names; `make
    check` refuses other logging calls and synchronizable Keychain items.
  - Section 6: iOS simulator tests run ad-hoc signed so the Keychain works;
    the Mac Keychain test runs only team-signed; simulator tests cannot read
    data protection classes.
- **`HTTPTransport`'s doc** says the caller sets Content-Length; the URLSession
  transport leaves it to URLSession (Apple reserves the header). The value is
  the same.

## 9. Out of scope

- Wiring `BackgroundUploads` into the iPhone app: creating it at launch, the
  app delegate's `handleEventsForBackgroundURLSession`, choosing the staging
  folder and protecting it, sweeping stale bodies, upload progress in the UI,
  and the relaunch device check: step 14.
- `CallJob` as an `UploadJobSpec` (it also needs `requireCalls()` before
  preparing): when a caller needs a background call upload.
- Upload byte progress for the foreground transport: not needed by any planned
  caller.
- Setup and settings screens, the 401 route to the token screen, a fake token
  store for view-model tests: step 12.
- Applying file protection to meeting folders when recording: step 13.
- The `keychain-access-groups` entitlement on the Mac, if D2 shows it is
  needed: step 12, by operator decision.

## Orchestrator additions

- Trait comments on `.enabled(if:)` and `.disabled(if:)` use
  `Comment(rawValue:)`, not string interpolation: interpolation crashes the
  Swift 6.0.3 compiler while it resolves `@Test` (verifier round 1).
- `protectFolderExcludesFromBackup` asserts the exclusion on the folder only.
  The resource value reads the item's own attribute, and `protectFolder` sets
  it on the folder, whose exclusion covers its contents. The helper is
  unchanged.

## Orchestrator decisions (dark mode, 2026-11-30)

The operator asked the orchestrator to decide and record while away.

- **Accepted after round 2 without further rounds.** The round 2 verifier
  passed the step. Its non-blocking notes are carried forward, not fixed
  here:
  - Step 14 must use an opaque reference in `taskDescription`, not a
    folder name that can contain a meeting title, because the description
    is handed to the system's background transfer service.
  - DESIGN 4.7 should say that a background upload's `Authorization`
    header is held by the system's transfer service while the transfer
    runs. Step 14, which wires the uploader in, adds that sentence.
  - Hardening ideas for a later step: a stub test proving the redirect
    refusal is wired into the session; making `LogEntry`'s initialiser
    internal so a `String` cannot bypass `LogMessage`.

