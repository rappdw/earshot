# Step 01: Core package and transport seam

No operator decision is needed for this step, and nothing in `apps/DESIGN.md`
changes.

## 1. Outcome

`apps/EarshotCore/` is a Swift package (tools version 6.0, Swift 6 language
mode, no dependencies) with one library product `EarshotCore` and one test
target `EarshotCoreTests` written with Swift Testing. The library holds the
two seams every later step uses: `HTTPTransport` (send one request, get status,
headers and body; the body can be bytes or a file to stream) and `Clock` (now,
and waiting), plus a real `SystemClock`. It also holds `EarmarkError`, the typed
error for earmark failures, which carries the HTTP status (nil when there was no
response) and earmark's `detail` text. The test target has documented fakes,
`FakeTransport` and `FakeClock`, that record calls and return scripted answers.
A test scans every source file under `Sources/EarshotCore` and fails on any
import other than Foundation or FoundationNetworking. `make check` now builds
and runs these tests (the existing `apps/ci/check-core.sh` stops skipping once
`Package.swift` exists), and CI's macOS job also runs them with Xcode's
compiler.

## 2. Findings

All probes were compiled in a scratch package with the sandbox toolchain,
`Swift version 6.0.3 (swift-6.0.3-RELEASE)`, `aarch64-unknown-linux-gnu`.

- **Swift Testing works with no dependency on Linux 6.0.3.** `import Testing`
  in a test target with no `dependencies:` builds. `swift test` runs XCTest
  first (it prints `Executed 0 tests`) and then Swift Testing. Do not add a
  `swift-testing` package dependency; the toolchain ships it.
- **A failing Swift Testing test makes `swift test` exit 1.** Probed with an
  `#expect` that failed on an environment variable: exit status 1. Since
  `apps/ci/check-core.sh` runs under `set -euo pipefail` and `make check`
  calls it, a failing test fails `make check`. No change to the Makefile or to
  `check-core.sh` is needed.
- **Manifest.** `// swift-tools-version: 6.0` with
  `swiftLanguageModes: [.v6]` and `platforms: [.macOS("26.0"), .iOS("26.0")]`
  parses and builds on Linux (platforms are ignored there). Tools 6.0 has no
  `.v26` constants, so the string form is required. The platforms entry is
  needed on Apple: without it the deployment target defaults below macOS 10.15
  and any `async` API fails to compile. Whether Xcode 26 accepts `"26.0"` could
  not be checked here; it is planned from PackageDescription's documented
  string initializer, and CI's macOS job (section 7) is the check.
- **The name `Clock` is safe.** The standard library has a generic
  `_Concurrency.Clock`. A protocol named `Clock` declared in the package
  shadows it, both inside the package and in a client module that imports it
  (probed with a second target doing `import Foundation; import Core` and
  conforming a type to unqualified `Clock`: it resolved to the package's
  protocol with no ambiguity). Code that needs the standard one writes
  `_Concurrency.Clock` (`Swift.Clock` does not exist: "no type named 'Clock'
  in module 'Swift'"). This is the compiler's ordinary shadowing rule, not a
  Linux quirk, so it holds under Xcode too; not checked under Xcode.
- **Cancellation.** `Task.checkCancellation()` before a zero-length wait makes
  `sleep` throw `CancellationError` deterministically when the task was
  cancelled. A test can cancel its own task with
  `withUnsafeCurrentTask { $0?.cancel() }` inside a `Task { }` and then await
  `task.value`; probed, passes with no sleep. `Task.sleep(for: .seconds(x))`
  compiles on Linux. `Duration.seconds(Double)` traps on infinity, so guard
  `isFinite` first.
- **Locks.** `NSLock().withLock { }` exists in Linux Foundation 6.0.3. A
  `final class ...: HTTPTransport, @unchecked Sendable` guarded by an `NSLock`
  compiles in Swift 6 mode and lets tests read recorded requests synchronously.
  An actor fake also works but forces `await` on every read; prefer the lock.
- **Headers stored as `[(name: String, value: String)]`** compile as a
  `Sendable` stored property, but a tuple array is not `Equatable`, so
  `HTTPHeaders` needs a hand-written `==`.
- **Parsing `detail`.** `JSONSerialization.jsonObject(with:)` returns nil (with
  `try?`) for an HTML body and gives a non-`String` value for a list-valued
  `detail`; `String(decoding:as: UTF8.self)` replaces invalid bytes with U+FFFD.
  Both behave the same on Linux and Apple Foundation.
- **`localizedDescription` of a plain Swift error on Linux** is
  `The operation could not be completed. (Module.Type error 1.)`. Acceptable
  as the `detail` of a no-response error; step 11's transport throws
  `URLError`, whose description is a readable sentence and carries no headers.
- **Locating sources from a test.** `URL(fileURLWithPath: #filePath)` plus
  `deletingLastPathComponent()` reaches the package root, and
  `FileManager.default.enumerator(at:includingPropertiesForKeys:)` lists
  `Sources/EarshotCore` recursively on Linux. This is how the import scan
  finds the files.
- **Reference behaviour.** `python/earmark.py` `EarmarkError(message, status)`
  uses `status=None` for no response. `_explain` takes `detail` from the JSON
  body, and when the body is not JSON falls back to the first 200 bytes
  decoded with replacement. The contract (section 10) says every error body is
  `{"detail": "<message>"}`.
- **Baseline.** `make check` passes on this branch today in about 10 seconds;
  `check-core` prints that there is no package yet.
- **`.gitignore`** already ignores `apps/**/.build/`. A package with no
  dependencies writes no `Package.resolved`.

## 3. Files

Create:

| File | Purpose |
|---|---|
| `apps/EarshotCore/Package.swift` | The manifest (section 4.1). |
| `apps/EarshotCore/Sources/EarshotCore/HTTPTransport.swift` | `HTTPMethod`, `HTTPHeaders`, `HTTPBody`, `HTTPRequest`, `HTTPResponse`, `HTTPTransport`. |
| `apps/EarshotCore/Sources/EarshotCore/Clock.swift` | `Clock` protocol and `SystemClock`. |
| `apps/EarshotCore/Sources/EarshotCore/EarmarkError.swift` | `EarmarkError`. |
| `apps/EarshotCore/Tests/EarshotCoreTests/Fakes/FakeTransport.swift` | The shared transport fake, plus `HTTPResponse.json(...)` test helper. |
| `apps/EarshotCore/Tests/EarshotCoreTests/Fakes/FakeClock.swift` | The shared clock fake. |
| `apps/EarshotCore/Tests/EarshotCoreTests/HTTPHeadersTests.swift` | Header semantics. |
| `apps/EarshotCore/Tests/EarshotCoreTests/HTTPTransportTests.swift` | Request and response value types, and the transport fake. |
| `apps/EarshotCore/Tests/EarshotCoreTests/ClockTests.swift` | `SystemClock` and the clock fake. |
| `apps/EarshotCore/Tests/EarshotCoreTests/EarmarkErrorTests.swift` | Status and detail parsing. |
| `apps/EarshotCore/Tests/EarshotCoreTests/SourceImportsTests.swift` | The import scan and its parser's own tests. |
| `apps/EarshotCore/Tests/EarshotCoreTests/PackageManifestTests.swift` | Pins tools version, language mode, no dependencies. |

Change:

| File | Change |
|---|---|
| `apps/ci/check-apple.sh` | Before the `apps/project.yml` check, run `swift test --package-path apps/EarshotCore` when `apps/EarshotCore/Package.swift` exists, so the macOS job compiles and tests the package with Xcode's toolchain. The rest of the script is unchanged (it still skips when there is no `project.yml`). |

No change to `Makefile`, `apps/ci/check-core.sh`, `apps/ci/ci.yml` or
`.github/workflows/`. No host action is needed.

Sources have no subfolders in this step; later steps may add them (the import
scan is recursive).

## 4. Interfaces

### 4.1 Package.swift

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EarshotCore",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "EarshotCore", targets: ["EarshotCore"])],
    targets: [
        .target(name: "EarshotCore"),
        .testTarget(name: "EarshotCoreTests", dependencies: ["EarshotCore"]),
    ],
    swiftLanguageModes: [.v6]
)
```

The first line must be exactly `// swift-tools-version: 6.0`. No
`dependencies:` argument on the package, no `.package(` anywhere, no
`unsafeFlags`.

### 4.2 HTTPTransport.swift

Every type is `public`, `Sendable`, and has a public memberwise-style `init`
with the defaults shown.

```swift
public enum HTTPMethod: String, Sendable, Equatable {
    case get = "GET", head = "HEAD", post = "POST", delete = "DELETE"
}

/// HTTP header fields, in the order they were set. Lookup by name ignores case.
public struct HTTPHeaders: Sendable, Equatable, Sequence, ExpressibleByDictionaryLiteral {
    public init()
    public init(dictionaryLiteral elements: (String, String)...)
    public init(_ fields: [(name: String, value: String)])
    /// get: the value of the first field whose name matches, ignoring case.
    /// set: removes every field with that name (ignoring case); a non-nil value
    /// is then appended with the name as given.
    public subscript(name: String) -> String? { get set }
    public var fields: [(name: String, value: String)] { get }
    public var isEmpty: Bool { get }
    public func makeIterator() -> IndexingIterator<[(name: String, value: String)]>
    /// Equal when the fields are the same names (exact case) and values in the same order.
    public static func == (lhs: HTTPHeaders, rhs: HTTPHeaders) -> Bool
}

/// What a request sends as its body.
public enum HTTPBody: Sendable, Equatable {
    case none
    case bytes(Data)
    /// A file the transport streams from disk. The caller sets Content-Length;
    /// the transport does not read the file into memory.
    case file(URL)
}

public struct HTTPRequest: Sendable, Equatable {
    public var method: HTTPMethod
    public var url: URL
    public var headers: HTTPHeaders
    public var body: HTTPBody
    /// Seconds before the transport gives up; nil means the transport's default.
    public var timeout: TimeInterval?
    public init(method: HTTPMethod, url: URL, headers: HTTPHeaders = HTTPHeaders(),
                body: HTTPBody = .none, timeout: TimeInterval? = nil)
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var headers: HTTPHeaders
    public var body: Data
    public init(status: Int, headers: HTTPHeaders = HTTPHeaders(), body: Data = Data())
}

/// Sends one HTTP request. The only way EarshotCore reaches the network.
public protocol HTTPTransport: Sendable {
    /// Returns the response for any HTTP status, 4xx and 5xx included.
    /// Throws only when no response arrived (no connection, timeout, TLS
    /// failure, cancellation).
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}
```

`HTTPHeaders.init(_ fields:)` keeps the fields exactly as given, duplicates
included, so a transport can pass response headers through unchanged. Only
the dictionary literal and the subscript setter replace by name (a dictionary
literal with two keys that differ only in case keeps the later one).

### 4.3 Clock.swift

```swift
/// Wall-clock time and waiting. EarshotCore never calls Date() or Task.sleep
/// directly; it asks a Clock, so tests can pass FakeClock.
public protocol Clock: Sendable {
    func now() -> Date
    /// Waits for `seconds`. Throws CancellationError if the task is cancelled,
    /// before or during the wait. Zero, negative and non-finite values do not wait.
    func sleep(seconds: TimeInterval) async throws
}

public struct SystemClock: Clock {
    public init()
    public func now() -> Date            // Date()
    public func sleep(seconds: TimeInterval) async throws
}
```

`SystemClock.sleep`: `try Task.checkCancellation()`; then if
`!(seconds.isFinite && seconds > 0)` return; else
`try await Task.sleep(for: .seconds(seconds))`.

### 4.4 EarmarkError.swift

```swift
/// An earmark call failed. `status` is the HTTP status, or nil when no
/// response arrived. `detail` is earmark's `detail` text (untrusted: show it
/// as plain text only), or, with no response, why the request failed.
public struct EarmarkError: Error, Sendable, Equatable, CustomStringConvertible {
    public let status: Int?
    public let detail: String

    public init(status: Int?, detail: String)
    /// Builds the error from a response earmark sent (any status).
    public init(response: HTTPResponse)
    /// The request got no response. `detail` is the error's localizedDescription.
    public init(noResponse error: any Error)

    public static let maxDetailLength = 500      // characters
    public static let maxRawBodyLength = 200     // characters, non-JSON bodies

    /// "HTTP 404: job not found", "HTTP 502" (empty detail),
    /// "no response from earmark: <detail>".
    public var description: String
}
```

It does not conform to `LocalizedError` in this step (the user-facing wording
comes with the client in step 02 and the screens later).

### 4.5 Test fakes (test target, `Tests/EarshotCoreTests/Fakes/`)

Not public API; internal to the test target. Each type and method has a `///`
comment saying what it records and what it returns.

```swift
/// Records every request and answers from a script.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    struct Sent: Sendable { let request: HTTPRequest; let body: Data? }
    /// Thrown when a request arrives with nothing scripted.
    struct Unscripted: Error, CustomStringConvertible { let method: HTTPMethod; let url: URL }

    init()
    /// Answers, used first-in first-out, one per request.
    func enqueue(_ response: HTTPResponse)
    func enqueue(status: Int, headers: HTTPHeaders = HTTPHeaders(), body: Data = Data())
    func enqueue(failure: any Error)        // the next send throws this
    /// Used when the queue is empty. Without one, an empty queue throws Unscripted.
    func setHandler(_ handler: @escaping @Sendable (HTTPRequest) throws -> HTTPResponse)

    var sent: [Sent] { get }                // in order
    var requests: [HTTPRequest] { get }     // sent.map(\.request)
    var pendingCount: Int { get }           // scripted answers not yet used
}

/// Time that moves only when told to, or when something sleeps.
final class FakeClock: Clock, @unchecked Sendable {
    static let defaultStart: Date           // 2026-11-28T09:00:00Z
    init(start: Date = FakeClock.defaultStart)
    func now() -> Date
    /// Records the request, then returns at once: checks cancellation, throws
    /// a scripted failure if one is queued, else advances now by `seconds`
    /// (only when finite and positive).
    func sleep(seconds: TimeInterval) async throws
    func advance(by seconds: TimeInterval)
    func set(now: Date)
    func failNextSleep(with error: any Error)   // FIFO, one per sleep
    var sleeps: [TimeInterval] { get }      // every requested duration, in order
}

extension HTTPResponse {
    /// A response with `Content-Type: application/json` and `body` as UTF-8.
    static func json(_ status: Int, _ body: String, headers: HTTPHeaders = HTTPHeaders()) -> HTTPResponse
}
```

`FakeTransport.Sent.body` is captured at send time: `.none` gives nil,
`.bytes(d)` gives `d`, `.file(url)` gives the file's contents read then (nil if
it cannot be read). Capturing at send time matters because a later step
deletes the staged upload file after sending.

### 4.6 Import scan helper (test target, in `SourceImportsTests.swift`)

```swift
/// The module named by each import declaration in `source`, in order.
func importedModules(in source: String) -> [String]
let allowedImports: Set<String> = ["Foundation", "FoundationNetworking"]
```

## 5. Behaviour and edge cases

- **Transport contract.** A 4xx or 5xx is a returned `HTTPResponse`, never a
  thrown error. Throwing means no response. Later client code relies on this to
  map statuses; say it in the protocol's doc comment.
- **Header case.** `headers["retry-after"]` finds a field set as
  `Retry-After`. Setting `headers["content-type"]` after `Content-Type` leaves
  one field, named `content-type`. Setting nil removes every match. Equality is
  exact (names, case, order); tests compare individual lookups, not whole
  header sets, unless they built both sides the same way.
- **`HTTPBody.file`.** The transport streams it; nothing in EarshotCore reads
  it into memory. `HTTPRequest` does not compute Content-Length; the request
  builder in step 02 sets it.
- **`EarmarkError(response:)` rules**, in order:
  1. If the body parses as a JSON object whose `detail` is a `String`: `detail`
     is that string, cut to its first `maxDetailLength` characters if longer.
     It is not trimmed or otherwise changed.
  2. Otherwise, if the body is non-empty: the body decoded as UTF-8 with
     replacement (`String(decoding:as:)`), whitespace and newlines trimmed from
     both ends, then cut to its first `maxRawBodyLength` characters. This covers
     a proxy's HTML page, plain text, a JSON object with no `detail` or a
     non-string `detail` (a list), and a JSON array.
  3. Empty body: `detail` is `""`.
  `status` is `response.status`. Headers are not read (Retry-After belongs to
  step 02). Do not fall back to an `error` key as Python does; the contract
  says error bodies use `detail`, and rule 2 already shows whatever a stranger
  sent.
- **`EarmarkError(noResponse:)`** sets `status` to nil and `detail` to
  `error.localizedDescription`, cut to `maxDetailLength`. It does not
  special-case `CancellationError`; whether a cancellation should become an
  `EarmarkError` at all is the client's call in step 02 (the expected answer is
  that the client rethrows `CancellationError` unwrapped).
- **`description`**: with a status and a non-empty detail,
  `HTTP <status>: <detail>`; with a status and an empty detail,
  `HTTP <status>`; with no status, `no response from earmark: <detail>`, or
  `no response from earmark` when the detail is empty. No URL, header or token
  ever goes into an `EarmarkError`, because neither initializer reads them.
- **Detail is untrusted** (DESIGN 5.5): the type stores it as a plain `String`
  and never interprets it. No logging anywhere in this step.
- **`SystemClock.sleep`** checks cancellation even for a zero or negative
  wait, so a cancelled loop that waits 0 still stops.
- **`FakeClock.sleep`** behaves like `SystemClock.sleep` without waiting:
  order is record, check cancellation, throw a queued failure, advance. It
  records every call, including zero, negative and non-finite ones, so tests
  can assert the exact waits a runner asked for. `advance(by:)` and `now()` are
  safe from any task (lock-guarded).
- **`FakeTransport`** never touches the network or the clock. Each test makes
  its own instance; Swift Testing runs tests in parallel, so no shared static
  fake.
- **Import scan rules** for `importedModules(in:)`, per line:
  1. Trim leading whitespace. Skip lines starting with `//`.
  2. Strip any number of leading attributes: `@` followed by an identifier,
     optionally followed by a parenthesised argument list, then whitespace
     (`@testable`, `@preconcurrency`, `@_exported`, `@_implementationOnly`,
     `@_spi(Name)`).
  3. If what remains starts with the keyword `import` followed by whitespace,
     drop an optional kind keyword (`typealias`, `struct`, `class`, `enum`,
     `protocol`, `let`, `var`, `func`), then take the import path up to
     whitespace, `;` or end of line, and report its first component before any
     `.` (`import struct Foundation.Date` reports `Foundation`;
     `import UIKit.UIView` reports `UIKit`).
  The scan errs toward failing: an `import` line inside a block comment or a
  multi-line string literal counts. `#if canImport(UIKit)` is not an import,
  but the `import UIKit` under it is, which is the case the scan exists for
  (it would compile on Linux and slip past the Linux build).
- **The scan must not pass vacuously.** It locates
  `Sources/EarshotCore` from `#filePath` (three `deletingLastPathComponent()`
  from the test file gives the package root), enumerates recursively, and
  requires that at least one `.swift` file was found and that
  `HTTPTransport.swift` is among them.
- **check-apple.sh** keeps its current exit behaviour after the new block:
  skip with exit 0 when there is no `apps/project.yml`. The new block runs
  `swift --version` then `swift test --package-path "${ROOT}/apps/EarshotCore"`
  only if `apps/EarshotCore/Package.swift` exists, and `set -e` makes a failure
  fail the job. It must stay shellcheck-clean at `-S warning` (`make lint`
  checks `apps/ci/*.sh`).

## 6. Tests

Swift Testing (`import Testing`, `@Test`, `#expect`, `#require`), test target
`EarshotCoreTests`. Fakes live only in `Tests/EarshotCoreTests/Fakes/`. No
test opens a socket or waits on real time.

| Acceptance criterion | Tests |
|---|---|
| Swift package, tools version 6.0, one library product `EarshotCore`, one test target, no dependencies, Swift 6 language mode | `PackageManifestTests.toolsVersionIsSixZero` (first line of `Package.swift`, found via `#filePath`, is exactly `// swift-tools-version: 6.0`); `PackageManifestTests.languageModeIsSix` (manifest contains `swiftLanguageModes: [.v6]`); `PackageManifestTests.hasNoDependencies` (manifest contains no `.package(`, and `dependencies:` occurs exactly once, as `dependencies: ["EarshotCore"]` on the test target); `PackageManifestTests.hasOneProductAndOneTestTarget` (exactly one `.library(` and one `.testTarget(`). The verifier also reads the manifest and runs `swift package describe` (section 7). |
| `make check` runs the tests and they pass | Verifier runs `make check` (section 7); output shows the Swift Testing run with all tests passed. |
| With a deliberately failing test, `make check` fails | Verifier procedure in section 7 (add a failing test, `make check` exits non-zero, remove it). Probed: `swift test` exits 1 on a Swift Testing failure. |
| `HTTPTransport` protocol for one request (method, URL, headers, body as bytes or file) returning status, headers, body | `HTTPTransportTests.requestCarriesMethodURLHeadersBodyAndTimeout`; `HTTPTransportTests.requestDefaultsToNoBodyAndNoTimeout`; `HTTPTransportTests.responseCarriesStatusHeadersAndBody`; `HTTPTransportTests.bodyCasesAreDistinct` (`.none`, `.bytes`, `.file` compare unequal; same file URL equal). |
| Header handling a client depends on | `HTTPHeadersTests.lookupIgnoresCase`; `HTTPHeadersTests.setReplacesEveryMatchIgnoringCase`; `HTTPHeadersTests.setNilRemoves`; `HTTPHeadersTests.dictionaryLiteralKeepsOrder`; `HTTPHeadersTests.fieldsInitKeepsDuplicates`; `HTTPHeadersTests.equalityIsExact`. |
| Transport fake records calls and returns scripted answers (documented) | `HTTPTransportTests.fakeRecordsRequestsInOrder`; `HTTPTransportTests.fakeAnswersFromQueueInOrder`; `HTTPTransportTests.fakeThrowsScriptedFailure`; `HTTPTransportTests.fakeUsesHandlerWhenQueueEmpty`; `HTTPTransportTests.fakeThrowsUnscriptedWhenNothingScripted`; `HTTPTransportTests.fakeCapturesFileBodyAtSendTime` (write a temp file, send `.file`, delete the file, `sent[0].body` still holds the bytes); `HTTPTransportTests.fakeReturnsErrorStatusesWithoutThrowing` (a scripted 404 comes back as a response). Documentation: the verifier checks the `///` comments exist on both fakes and their methods. |
| `Clock` protocol for now and for waiting; real clock | `ClockTests.systemClockNowIsCurrent` (between a `Date()` taken before and after); `ClockTests.systemClockDoesNotWaitForZeroNegativeOrNonFinite` (0, -1, `.nan`, `.infinity` all return; no positive wait is ever requested); `ClockTests.systemClockSleepThrowsWhenCancelled` (cancel the task with `withUnsafeCurrentTask`, then `sleep(seconds: 0)` throws `CancellationError`). |
| Clock fake records calls and returns scripted answers (documented) | `ClockTests.fakeStartsAtDefaultStart`; `ClockTests.fakeSleepAdvancesNowAndRecords`; `ClockTests.fakeRecordsNonPositiveSleepsWithoutAdvancing`; `ClockTests.fakeAdvanceAndSet`; `ClockTests.fakeThrowsScriptedSleepFailureOnce` (first sleep throws the queued error and does not advance, second succeeds); `ClockTests.fakeSleepThrowsWhenCancelled`. |
| Typed earmark error with HTTP status (or none) and `detail` | `EarmarkErrorTests.parsesDetailFromContractErrorBody` (404 `{"detail": "job not found"}` gives status 404 and that detail); `EarmarkErrorTests.parsesContractExampleError` (the section 12 `api-v1-example:error` body, status 409, detail `this job has no transcript yet; it is queued`); `EarmarkErrorTests.ignoresOtherFieldsInErrorBody`; `EarmarkErrorTests.keepsDetailVerbatim` (leading and trailing spaces and a `<script>` text are kept as is); `EarmarkErrorTests.cutsLongDetail` (600 characters become the first 500); `EarmarkErrorTests.nonJSONBodyBecomesTrimmedPrefix` (an HTML 502 page of 300+ characters gives the first 200 after trimming); `EarmarkErrorTests.nonStringDetailFallsBackToBody` (a list-valued `detail`); `EarmarkErrorTests.invalidUTF8IsReplaced`; `EarmarkErrorTests.emptyBodyGivesEmptyDetail`; `EarmarkErrorTests.noResponseHasNilStatus` (from a test error type; detail is its `localizedDescription`); `EarmarkErrorTests.descriptionFormats` (all four `description` forms); `EarmarkErrorTests.equality`. |
| No Apple-only import; a gate test fails if a source imports anything but Foundation or FoundationNetworking | `SourceImportsTests.sourcesImportOnlyFoundation` (the scan; on failure the message names each file and module); `SourceImportsTests.scanFindsSources` (non-vacuous: ≥1 file, includes `HTTPTransport.swift`); parser tests that prove the scan would catch a bad import: `SourceImportsTests.findsPlainImport` (`import UIKit`), `findsAttributedImports` (`@preconcurrency import AVFoundation`, `@_exported import Combine`, `@_spi(X) import Security`, `@testable import Foo`), `findsKindImport` (`import struct Darwin.timeval` gives `Darwin`), `findsSubmoduleImport` (`import UIKit.UIView` gives `UIKit`), `findsImportUnderCanImport` (`#if canImport(UIKit)\nimport UIKit\n#endif` gives `UIKit`), `findsIndentedImport`, `ignoresLineComments` (`// import UIKit` gives nothing), `ignoresIdentifiersStartingWithImport` (`let importer = 1`, `importFile()` give nothing), `allowsFoundationNetworkingGuard` (the `#if canImport(FoundationNetworking)` block gives `["FoundationNetworking"]`, which is allowed). |
| (Own) EarshotCore builds and tests with Xcode's compiler, not only Linux | CI's macOS job runs `swift test` on the package through `check-apple.sh` (section 7). |
| (Own) The transport contract: error statuses are returned, not thrown | Doc comment on `HTTPTransport.send`; `HTTPTransportTests.fakeReturnsErrorStatusesWithoutThrowing` keeps the fake to the same contract later client tests rely on. |

A test that only drives a fake is acceptable here because the fakes are the
step's deliverable; every later step's tests use them, and these tests pin
the behaviour those tests assume.

## 7. Verification

In the sandbox, from `/home/sandy/dev/earshot`:

1. `make check`: passes. The `check-core` part prints `swift --version`
   (6.0.3), then the Swift Testing run ends with every test passed and none
   skipped.
2. `swift test --package-path apps/EarshotCore 2>&1 | grep -E '✘|failed'`:
   no output.
3. `swift package --package-path apps/EarshotCore describe`: one product
   `EarshotCore` (library), targets `EarshotCore` and `EarshotCoreTests`, no
   dependencies.
4. `head -1 apps/EarshotCore/Package.swift`: `// swift-tools-version: 6.0`.
5. Deliberate failure: create
   `apps/EarshotCore/Tests/EarshotCoreTests/ZZDeliberateFailure.swift`
   containing `import Testing` and `@Test func deliberateFailure() { #expect(Bool(false)) }`,
   run `make check; echo "exit=$?"`: exit is non-zero and the output names
   `deliberateFailure`. Delete the file and run `make check` again: passes.
6. Import scan bites: add `#if canImport(Darwin)\nimport Darwin\n#endif` to a
   new file `apps/EarshotCore/Sources/EarshotCore/ZZProbe.swift` (it compiles
   on Linux because the condition is false), run `make check`: it fails in
   `SourceImportsTests.sourcesImportOnlyFoundation`, naming `ZZProbe.swift` and
   `Darwin`. Delete the file.
7. `grep -rn 'import ' apps/EarshotCore/Sources`: every import names
   `Foundation` or `FoundationNetworking`.
8. `git status --porcelain`: changes only under `apps/EarshotCore/`,
   `apps/ci/check-apple.sh` and `apps/steps/`; nothing under `bin/`,
   `python/`, `tests/`, `etc/`, `install.sh` or `.github/`; no `.build/`
   tracked.
9. Privacy rules: `grep -rnE 'https?://' apps/EarshotCore` shows only
   `earmark.example.invalid` (and Apple or Swift documentation links in
   comments, if any); no token-like strings in tests (fake tokens, if any, are
   obviously fake such as `test-token`).

CI:

- The Linux `core` job (`swift:6.0.3` container) runs `check-core.sh`: the
  same as step 1.
- The macOS `apple` job (`macos-26`) runs `check-apple.sh`, which now runs
  `swift test` on the package with Xcode 26's toolchain and then skips the app
  build (no `apps/project.yml` yet). This proves the package compiles and its
  tests pass on Apple's compiler, including the `"26.0"` platform strings and
  the `Clock` shadowing. If it fails on the platform strings, the fix is in
  `Package.swift`, not in CI.

Device checks: none. This step has no app-layer code.

## 8. Deviations

- **`check-apple.sh` runs the package tests on macOS.** The brief asks for CI
  on Linux implicitly through `check-core.sh`; DESIGN 7 lists two toolchains as
  a risk, and running the package under Xcode from step 01 catches drift early.
  It is a script change only; `.github/workflows/ci.yml` is untouched, so no
  host action is needed.
- **The import check is a Swift test, not a shell script.** The brief allows
  either. A test lets the parser itself be tested against bad imports, and it
  runs under both `make check` and CI on both OSes.
- **`HTTPRequest.timeout`** is added beyond the brief's list (method, URL,
  headers, body). Step 02 uploads files of hundreds of MB, and Python uses a
  600 s timeout for them; the platform transport needs a way to be told.

No change to `apps/DESIGN.md`.

## 9. Out of scope

- The earmark client, request building, multipart bodies, Content-Length, the
  bearer header and the mapping of statuses to switchable cases (401, 404,
  409, 410, 413, 415, 422, 503 with Retry-After, no response): step 02. Step
  02 is expected to extend `EarmarkError` (for example a computed `reason`
  enum and a `retryAfter` value) rather than replace it, and to decide how
  `CancellationError` passes through.
- A URLSession transport, background uploads, Keychain: step 11 (`apps/Shared`).
- Decoding job, transcript and summary bodies; contract fixtures: steps 02
  and 03.
- The job runner's use of `Clock` for polling and Retry-After: step 04.
- Any Xcode project, `apps/project.yml`, or app code: step 10 onward.
