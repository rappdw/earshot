# Step 05: Meeting folder format

No operator decision is needed. One acceptance line of the brief is not
followed as written: audio is looked up `.wav` first, as the CLI does, not FLAC
first (section 8 says why). `apps/DESIGN.md` 4.2 gains the formats this step
pins (section 8).

## 1. Outcome

EarshotCore reads and writes a meeting folder the way the CLI does. It names
new folders `YYYY-MM-DD_HHMMSS[_slug]` with the CLI's slug rule, reads any
`meeting.json` the CLI wrote and writes one with the CLI's fields in the CLI's
order and layout, keeping unknown fields on a rewrite. It assembles a transcript
from earmark's per-channel answers as `run` in `python/transcribe.py` does
(labels, stripping, ordering, languages, warnings, `channels` block) and writes
`transcript.json` and `transcript.md` byte for byte as `write_outputs` does. It
writes `notes.md` with the CLI's footer, builds the summary input as
`read_transcript` does, finds audio as `find_audio` does, and infers a
meeting's context (`business`, `personal`) from its path as
`infer_context_from_dir` does. Every file write is atomic.

Under it sit a small order-preserving JSON value type, a strict parser, and a
writer that reproduces Python's `json.dump(..., ensure_ascii=False, indent=2)`.

The shared fixtures live in `tests/fixtures/meeting-folder/`. Everything in it
except `cases.json` is produced by the Python reference (the real
`write_outputs`, the real `transcribe.run` and `summarize.main` with a mocked
earmark client, the real `meeting.json` heredoc and slug pipeline from
`bin/earshot`). A Python test regenerates every file and compares bytes; Swift
tests produce the same files from `cases.json` and compare bytes. Neither side
can drift alone.

## 2. Findings

Toolchain: `Swift version 6.0.3 (swift-6.0.3-RELEASE)` on aarch64 Linux,
Python 3.13. Probes were compiled in a scratch directory, not in the repo.

**Python reference, read and run.**

- `cmd_record` (`bin/earshot` lines 852 to 879) writes `meeting.json` from a
  heredoc. Fields in order: `title` (through `json_escape`: C0 controls
  deleted, `\` and `"` escaped), `profile`, `mode` (`call` or `in-person`),
  `far_device` (not escaped), `near_device` (quoted string, or `null`
  in-person), `sample_rate` (bare integer), `far_channels` (quoted string,
  from ffprobe, `"?"` on failure), `near_channels` (quoted string or `null`),
  `started_at` and `ended_at` (`date +%Y-%m-%dT%H:%M:%S%z`, so `+0100` with no
  colon), `duration_sec` (bare integer), `stop_reason`, `files`
  (`far_remote` always `"far_remote.wav"`, `near_me` `"near_me.wav"` or
  `null`, `monitor_stereo` `"monitor_stereo.wav"` or `null`). Two-space
  indent, `"key": value`, trailing newline. In-person: `far_device` is the mic
  name. Rendering the heredoc from Python (regex out the template and the
  `json_escape` function, set the variables, run under `bash -c`) reproduces
  it exactly; probed, output shown parses as JSON and matches the layout.
- The layout of that heredoc is exactly what Python's
  `json.dumps(obj, indent=2, ensure_ascii=False) + "\n"` gives for the same
  values. So one writer serves `meeting.json` and `transcript.json`.
- Slug (`bin/earshot` around line 820): `printf '%s' "$TITLE" | tr '[:upper:]'
  '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9-_'`. Probed on GNU tr:
  `Weekly Sync` → `weekly-sync`; `  Q3 Plan: Café & Co.  ` →
  `--q3-plan-caf--co--`; `a_b-c/d\e` → `a_b-cde` (`-` and `_` are both
  literals in `0-9-_`); a tab is deleted; `日本 meeting 😀` → `-meeting-`;
  `ÉCOLE` → `cole`; `!!!` → empty (then no slug). No length cap: a very long
  title makes the CLI's `mkdir` fail. Leading and trailing dashes are kept.
- The folder stamp is `date +%Y-%m-%d_%H%M%S`, always six time digits (git
  history checked back to the first commit).
- `infer_context_from_dir` (`bin/earshot` line 233) matches the meeting path
  plus `/` against each configured root plus `/`, personal first, then
  business, and returns empty otherwise. A path equal to a root matches. It
  compares strings case-sensitively. It is defined but no longer called; the
  layout it encodes (`<root>/business`, `<root>/personal`) is what
  `earshot_load_context` and `export_meeting_roots` use.
- `find_audio` tries `.wav`, then `.flac` (`os.path.isfile`, follows
  symlinks). The existing test is named `..._flac_fallback_...`. `earshot
  clean` (`compress_wav` in `python/meetings.py`) has ffmpeg write the `.flac`
  in place and only then removes the `.wav`, so a folder with both is an
  interrupted clean whose `.flac` may be cut short.
- `resolve_inputs`: near is `EARSHOT_MY_NAME` stripped, or `YOU`; far is
  `ROOM` when `meeting.json` `mode` is exactly `in-person` (any read error
  gives `""`, so `REMOTE`), else `REMOTE`. Channels are listed near, then far.
- `run` and `fetch_segments` assemble the transcript: each segment's text is
  `(text or "").strip()` (Python whitespace), with `speaker`, `channel`,
  `start`, `end`, `text`, `words: None` in that key order. Per channel in job
  order: a `skipped` job adds the warning `"<ch>: earmark skipped the job
  (<error or 'no reason given'>)"` and contributes no segments; a done job sets
  `languages[ch] = t.language or view.language or ""`, `duration_s[ch]` when
  the transcript has one, and warnings `"<ch>: <w>"`. `language = requested or
  languages.get("far") or first value or ""` (Python `or`: empty strings fall
  through). Segments are sorted by `start` (None as 0.0) with Python's stable
  sort. `channels` is `{"transcribed": every job's channel (skipped ones
  included), "skipped": local silence skips, "harmonized_drops": n,
  "duration_s": {...}}`. `meta` has no `model` key, so `transcript.json` always
  has `"model": null`.
- `write_outputs` reads the title from `meeting.json` (`(get("title") or
  "").strip()`, any exception gives `""`), writes `transcript.json` with
  `json.dump(js, fh, ensure_ascii=False, indent=2)` (no trailing newline) and
  `transcript.md` as `# Transcript - <title or folder basename>\n\n`,
  `_earmark - lang <language or '?'> - generated <generated_at>_\n\n`, then for
  each segment with non-empty text `**[<fmt_ts(start)>] <speaker>:** <text>\n\n`.
  Probed with a sample: output as described.
- `fmt_ts`: `int(seconds or 0)` truncates toward zero, then floor `divmod`, then
  `%02d` per part. So `-1.5` gives `-1:59:59`, `360000.0` gives `100:00:00`.
  `int()` of NaN or infinity raises in Python.
- `summarize.main` writes `notes.md` as `notes.rstrip() + "\n\n"` then
  `"---\n_generated by earshot (earmark/<model>) <stamp>_\n"`, where `notes` is
  `(text or "").strip()` from `summarize_earmark`, `model` is `out.get("model")
  or "earmark"`, and `stamp` is `dt.datetime.now().astimezone().isoformat(
  timespec="seconds")` (`+01:00` with a colon, `+00:00` for UTC). Probed by
  patching `summarize.dt` and the client: output
  `'## Summary\nok\n\n---\n_generated by earshot (earmark/qwen3-32b) 2026-11-28T10:05:00+01:00_\n'`.
- `read_transcript`: `transcript.md` wins and is returned whole, read in text
  mode with UTF-8 (universal newlines: `\r\n` and lone `\r` become `\n`);
  otherwise `transcript.json`'s segments as `"<speaker or '?'>: <text>"` lines
  (stripped text, empty ones dropped) joined by `\n`. The summary request key
  is computed over this text, so the apps must build it identically to resume
  the CLI's summary jobs.
- Who reads `meeting.json`: `transcribe.py` (`title`, `mode`), `meetings.py`
  (`mode or "call"`, `duration_sec` when a number), the meeting-narrative
  skill (`title`, `started_at`, `ended_at`). No Python code rewrites it.

**Swift, probed.**

- `Double.description` equals Python's `repr(float)` on 6031 values: edge
  values (`0.0`, `-0.0`, `1e-05`, `0.0001`, `1e15`, `1e16`,
  `0.30000000000000004`, `5e-324`, `1.7976931348623157e+308`), 3000 rounded
  times up to 40000 s, and 3000 random bit patterns. Zero mismatches. So a
  finite Double is written with `description`.
- **Dead ends for writing JSON.** `JSONEncoder` (`.prettyPrinted`) writes
  `"key" : value` (space before the colon), escapes `/` as `\/`, writes `1.0`
  as `1`, and does not keep key order. `JSONSerialization` loses key order on
  Linux (`{"z","a","m"}` came back `m, z, a`), cannot tell `1` from `1.0`
  (`as? Int` succeeds on `1.0`), and writes an empty array as `[\n\n  ]`.
  Neither can produce the CLI's bytes or keep unknown fields in place. The step
  needs its own parser and writer.
- Python's string escaping with `ensure_ascii=False` (probed): `"` `\` `\n`
  `\r` `\t` `\b` `\f` as two-character escapes, other U+0000 to U+001F as
  `\u00XX` with lowercase hex, everything else raw (DEL, U+2028, `/`, emoji).
- A recursive `enum JSONValue` holding `struct JSONObject { [Entry] }` with
  `Entry { key; value: JSONValue }` compiles in Swift 6 mode with synthesized
  `Sendable` and `Equatable`; no `indirect` needed.
- Swift `String ==` uses canonical equivalence (`é` precomposed equals
  decomposed); Python compares code points. Object keys are compared by
  Unicode scalars.
- `"a\r\nb".count` is 3 but has 4 scalars: escaping and newline translation
  must walk `unicodeScalars`, never `Character`s.
- **Atomic writes.** `Data.write(to:options: .atomic)` on Linux replaces by
  rename: a hard link made to the target beforehand still holds the old bytes
  afterwards; a plain `write(to:)` changes the linked file. This hard-link
  check is the test for atomicity. POSIX `rename(2)` and `errno` are visible
  with `import Foundation` alone on Linux (Foundation re-exports Glibc; on
  Apple it re-exports Darwin). `FileManager.replaceItemAt` throws "The file
  doesn't exist" on Linux even when both exist: dead end.
  `Data.write(options: .withoutOverwriting)` throws `CocoaError` 516
  (`.fileWriteFileExists`) when the file exists. `FileHandle.synchronize()`
  works on Linux.
- `FileManager.createDirectory(withIntermediateDirectories: false)` on an
  existing directory throws `CocoaError` code 516 (`.fileWriteFileExists`).
- `ISO8601DateFormatter` with `[.withInternetDateTime]` parses both
  `2026-11-28T09:00:00+0100` and `...+01:00` (and `Z`).
- `Calendar(identifier: .gregorian)` with a fixed `TimeZone(secondsFromGMT:)`
  gives the wall-clock parts; `dateComponents` floors fractional seconds.
  Tests use `TimeZone(secondsFromGMT:)`, not named zones, because the CI
  container (`swift:6.0.3`) may have no tzdata, and `TimeZone(identifier:)`
  would then be nil.
- `String(data:encoding: .utf8)` is nil for invalid UTF-8 and keeps a leading
  BOM as U+FEFF. `String(validating:as:)` behaves the same on Linux but is
  availability-gated on Apple; use `String(data:encoding:)`.
- Swift's `sort` happened to be stable in a probe but is not documented as
  stable. Sorting segments uses the original index as a tie-break.
- `URL.standardizedFileURL` removes `.`, `..` and a trailing slash
  (`/a/b/../c/./d/` gives `/a/c/d`) without resolving symlinks, like the
  CLI's `cd ... && pwd`.

**Not checkable here.** Whether a file renamed into an iOS meeting folder keeps
the folder's backup exclusion and protection class needs a device (steps 11
and 13). The macOS `tr` was not run: the slug table avoids the characters where
BSD `tr` in a UTF-8 locale could differ from GNU `tr` (an uppercase non-ASCII
letter whose lowercase is ASCII, such as U+0130 or U+212A). CI's macOS Python
job runs the same slug test against BSD `tr`.

## 3. Files

Create, in `apps/EarshotCore/Sources/EarshotCore/`:

| File | Purpose |
|---|---|
| `JSONValue.swift` | `JSONValue`, `JSONNumber`, `JSONObject`: ordered, lossless JSON values. |
| `JSONText.swift` | `JSONText.parse` (strict, depth-limited) and `JSONText.pythonDump` (Python's layout), `JSONParseError`. |
| `AtomicFile.swift` | `AtomicFile.write(_:to:)`: hidden temp file in the same folder, sync, rename. |
| `MeetingTime.swift` | The three timestamp forms (folder stamp, CLI `date %z`, Python `isoformat`) and parsing. |
| `MeetingFolderName.swift` | Folder names: build from a date and title (slug rule), parse. |
| `MeetingContext.swift` | `MeetingContext`, `MeetingsRoot`, context inference. |
| `MeetingRecord.swift` | `meeting.json`: typed access over a `JSONObject`, the CLI's new-record shape. |
| `MeetingChannel.swift` | `MeetingChannel`, `SpeakerLabel`, `MeetingAudio`. |
| `TranscriptDocument.swift` | `TranscriptSegment`, `ChannelMap`, `TranscriptChannels`, `TranscriptDocument` (read, JSON text, Markdown, `fmt_ts`), `ChannelResult` and `assemble`. |
| `NotesFile.swift` | `notes.md` rendering. |
| `MeetingFolder.swift` | `MeetingFolder` and `MeetingFolderError`: file names, create, read and write each file, summary input. |

Create, in `apps/EarshotCore/Tests/EarshotCoreTests/`:

| File | Purpose |
|---|---|
| `Support/MeetingFixtures.swift` | Loads `tests/fixtures/meeting-folder/` (cases, expected bytes) and builds Swift inputs from a case. |
| `JSONTextTests.swift` | Parser and writer. |
| `AtomicFileTests.swift` | Atomic replace, no leftovers, failure leaves the old file. |
| `MeetingTimeTests.swift` | Timestamp forms. |
| `MeetingFolderNameTests.swift` | Slug table, names, parsing. |
| `MeetingContextTests.swift` | Inference and roots. |
| `MeetingRecordTests.swift` | CLI fixtures decode; written record matches the CLI bytes; unknown fields survive. |
| `MeetingAudioTests.swift` | Audio lookup. |
| `SpeakerLabelTests.swift` | Labels. |
| `TranscriptFixtureTests.swift` | Writer cases and pipeline cases against the fixtures, byte for byte. |
| `TranscriptAssemblyTests.swift` | Assembly rules case by case. |
| `TranscriptReadTests.swift` | Reading current and older `transcript.json`. |
| `NotesFileTests.swift` | Notes against fixtures, empty summary refused. |
| `SummaryInputTests.swift` | Summary input against fixtures. |
| `MeetingFolderTests.swift` | Create and collisions, read errors, atomicity of every writer. |

Change, in the test target:

| File | Change |
|---|---|
| `Tests/EarshotCoreTests/Support/RepoFiles.swift` | Add `repoRoot` (two levels above `packageRoot`) and `sharedFixtures` (`<repoRoot>/tests/fixtures`). Existing members unchanged. |

Create, in `tests/fixtures/meeting-folder/` (the brief names this place):

| File | Origin |
|---|---|
| `cases.json` | Hand-written inputs (section 4.11). The only hand-written file. |
| `.gitattributes` | `* -text` so git never converts line endings (some expected files contain a raw `\r\n` inside a segment). |
| `slugs.json` | Generated: each title of `cases.json` with the slug the CLI's pipeline gives. |
| `cli/call/meeting.json`, `cli/in-person/meeting.json` | Generated: the `bin/earshot` heredoc rendered with each case's values. |
| `writer/<name>/transcript.json`, `writer/<name>/transcript.md` | Generated by `transcribe.write_outputs`. |
| `pipeline/<name>/transcript.json`, `pipeline/<name>/transcript.md` | Generated by `transcribe.main` with a mocked client. |
| `pipeline/<name>/summary-input-md.txt`, `pipeline/<name>/summary-input-json.txt` | Generated by `summarize.read_transcript` (with and without `transcript.md`). |
| `notes/<name>.md` | Generated by `summarize.main` with a mocked client and clock. |

Change:

| File | Change |
|---|---|
| `tests/test_python.py` | Add `import subprocess`; add the fixture helpers, `write_meeting_folder_fixtures()` and the class `TestMeetingFolderFixtures` (section 6). Existing tests untouched. |
| `apps/DESIGN.md` | 4.2: audio lookup order and a "Formats" list (done by the planner; section 8). |

No change to `Package.swift`, the `Makefile`, `apps/ci/`, `bin/`, `python/`,
`tests/fixtures/harmonize.json`, `tests/test_bash.sh` or any step 01 to 04
source. No host action.

## 4. Interfaces

All public types are `Sendable`. Nothing here calls `Date()`,
`TimeZone.current` or the network: callers pass dates (from the injected
`Clock`) and the time zone. No logging.

### 4.1 JSONValue.swift

```swift
/// A JSON number kept as its text, so a read and rewrite changes nothing.
public struct JSONNumber: Sendable, Equatable, CustomStringConvertible {
    public let text: String
    /// nil unless `text` matches JSON's number grammar:
    /// -?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?
    public init?(text: String)
    public init(_ value: Int)                 // text = String(value)
    /// nil for NaN and infinities. text = value.description, which is Python's repr.
    public init?(_ value: Double)
    public var doubleValue: Double            // Double(text)!
    /// The value when `text` is an integer literal (no '.', 'e', 'E') that fits Int.
    public var intValue: Int?
    public var description: String { text }
}

/// A JSON object that keeps its keys in order.
public struct JSONObject: Sendable, Equatable {
    public struct Entry: Sendable, Equatable { public var key: String; public var value: JSONValue }
    public private(set) var entries: [Entry]
    public init()
    /// Later duplicates replace the earlier value and keep the earlier position
    /// (what a Python dict does).
    public init(_ pairs: [(String, JSONValue)])
    public var keys: [String] { get }
    public var isEmpty: Bool { get }
    /// get: the value for the key (keys compared by Unicode scalars).
    /// set: replaces in place; a new key is appended; nil removes.
    public subscript(key: String) -> JSONValue? { get set }
}

public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(JSONNumber)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    public var stringValue: String? { get }   // .string only
    public var numberValue: JSONNumber? { get }
    public var objectValue: JSONObject? { get }
    public var arrayValue: [JSONValue]? { get }
    public var isNull: Bool { get }
    /// .number(JSONNumber(v)) or .null when v is not finite.
    public static func double(_ v: Double) -> JSONValue
    public static func int(_ v: Int) -> JSONValue
    /// .string(v) or .null when v is nil (likewise for the other optionals).
    public static func optional(_ v: String?) -> JSONValue
}
```

### 4.2 JSONText.swift

```swift
public struct JSONParseError: Error, Sendable, Equatable, CustomStringConvertible {
    public let offset: Int        // byte offset into the input
    public let message: String    // what was wrong, never input text
    public var description: String  // "invalid JSON at byte <offset>: <message>"
}

public enum JSONText {
    public static let defaultMaxDepth = 64
    /// RFC 8259, strict: UTF-8 only, no BOM, no NaN or Infinity, no trailing
    /// data, no raw control characters in strings, nesting at most maxDepth.
    public static func parse(_ data: Data, maxDepth: Int = defaultMaxDepth) throws -> JSONValue
    /// What Python's json.dump(value, fh, ensure_ascii=False, indent=indent)
    /// writes. No trailing newline.
    public static func pythonDump(_ value: JSONValue, indent: Int = 2) -> String
}
```

### 4.3 AtomicFile.swift

```swift
public enum AtomicFile {
    /// Writes `data` to a new hidden file `.<name>.tmp-<UUID>` in the target's
    /// folder, synchronizes it, and renames it over `url`. On any failure the
    /// temporary file is removed and `url` is unchanged. The folder must exist.
    public static func write(_ data: Data, to url: URL) throws
    /// UTF-8 bytes of `text`.
    public static func write(_ text: String, to url: URL) throws
    /// A fresh `.<name>.tmp-<UUID>` next to `url`. Public so tests (which
    /// import EarshotCore without @testable) can check the naming.
    public static func temporaryURL(for url: URL) -> URL
}
```

Errors: what `Data.write`/`FileHandle` throw, or for a failed rename a
`CocoaError(.fileWriteUnknown)` whose `userInfo` carries `NSUnderlyingError`
as `POSIXError` from `errno` when one exists. No path or content in a message
beyond what Foundation puts there.

### 4.4 MeetingTime.swift

```swift
public enum MeetingTime {
    /// "2026-11-28_090000": date +%Y-%m-%d_%H%M%S.
    public static func folderStamp(_ date: Date, timeZone: TimeZone) -> String
    /// "2026-11-28T09:00:00+0100": date +%Y-%m-%dT%H:%M:%S%z (meeting.json).
    public static func cliTimestamp(_ date: Date, timeZone: TimeZone) -> String
    /// "2026-11-28T09:00:00+01:00": datetime.now().astimezone().isoformat(timespec="seconds")
    /// (transcript generated_at, notes footer). UTC gives "+00:00", never "Z".
    public static func isoSeconds(_ date: Date, timeZone: TimeZone) -> String
    /// Parses either offset form, or "Z". nil when unreadable.
    public static func parse(_ text: String) -> Date?
}
```

Rules: take `floor(date.timeIntervalSince1970)` first, then wall-clock parts
from a Gregorian `Calendar` in `timeZone`; offset from
`timeZone.secondsFromGMT(for:)`, sign `+` for zero and east, `-` west,
absolute hours and minutes two digits each. `cliTimestamp` drops leftover
offset seconds; `isoSeconds` appends `:SS` when they are not zero (Python
does). Years are four digits, zero padded.

### 4.5 MeetingFolderName.swift

```swift
public struct MeetingFolderName: Sendable, Hashable, CustomStringConvertible {
    public let year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int
    /// The part after the stamp's "_", verbatim; nil when there is none.
    public let slug: String?
    public static let maxSlugLength = 200

    /// The CLI's slug rule, then capped. "" means no slug.
    public static func slug(for title: String) -> String
    /// Stamp of `date` in `timeZone`, plus "_" + slug(for: title) when non-empty.
    public init(startedAt date: Date, title: String?, timeZone: TimeZone)
    /// nil unless "YYYY-MM-DD_HHMMSS" or "YYYY-MM-DD_HHMMSS_<one or more characters>",
    /// ASCII digits, month 1-12, day 1-31, hour 0-23, minute 0-59, second 0-59.
    public init?(parsing name: String)
    public var stamp: String          // "2026-11-28_090000"
    public var description: String    // stamp, plus "_" + slug when slug != nil
    /// The wall-clock time in `timeZone`; nil if the parts make no date.
    public func date(in timeZone: TimeZone) -> Date?
    /// The same stamp with a suffix for a taken name: "<slug>-<n>", or "<n>" when no slug.
    public func withCollisionSuffix(_ n: Int) -> MeetingFolderName
}
```

`slug(for:)`, on Unicode scalars: drop U+0000 to U+001F (the CLI's
`json_escape` does this to the title; `tr -cd` would drop them anyway); map
`A`-`Z` to `a`-`z`; map U+0020 to `-`; keep only `a`-`z`, `0`-`9`, `-`, `_`;
then keep the first `maxSlugLength` characters.

### 4.6 MeetingContext.swift

```swift
public enum MeetingContext: String, Sendable, Codable, CaseIterable {
    case business, personal
    /// infer_context_from_dir: `meetingFolder` equal to or under personalRoot
    /// gives .personal; else under businessRoot gives .business; else nil.
    /// Paths are compared as standardizedFileURL path components, case-sensitively.
    public static func infer(meetingFolder: URL, personalRoot: URL?, businessRoot: URL?) -> MeetingContext?
}

/// A meetings folder holding business/ and personal/.
public struct MeetingsRoot: Sendable, Hashable {
    public let url: URL
    public init(url: URL)
    public func folder(for context: MeetingContext) -> URL        // url/<rawValue>
    public func context(of meetingFolder: URL) -> MeetingContext? // infer with this root's two folders
    /// Creates a new meeting folder under folder(for: context), or directly
    /// in `url` when context is nil. Creates the context folder if missing.
    public func createMeeting(context: MeetingContext?, startedAt: Date, title: String?,
                              timeZone: TimeZone) throws -> MeetingFolder
}
```

### 4.7 MeetingRecord.swift

```swift
public enum MeetingMode: Sendable, Equatable {
    case call, inPerson
    case other(String)
    public init(rawValue: String)        // "call", "in-person", else .other
    public var rawValue: String
}

/// meeting.json: typed access over the file's JSON object. Every field the
/// file had, known or not, stays in place on a rewrite.
public struct MeetingRecord: Sendable, Equatable {
    public struct Files: Sendable, Equatable {
        public var farRemote: String
        public var nearMe: String?
        public var monitorStereo: String?
        public init(farRemote: String, nearMe: String? = nil, monitorStereo: String? = nil)
    }

    public private(set) var json: JSONObject
    public init(json: JSONObject)
    /// Parses meeting.json bytes; throws JSONParseError, or
    /// MeetingFolderError.unreadable when the top level is not an object.
    public init(data: Data) throws
    /// pythonDump(json, indent: 2) + "\n", as UTF-8.
    public func encoded() -> Data

    /// The CLI's fields in the CLI's order (DESIGN 4.2). Nil values are written as null.
    /// The title has U+0000-U+001F removed, as json_escape does; nil gives "".
    /// far_channels and near_channels are written as strings ("1").
    public static func newRecording(title: String?, mode: MeetingMode, profile: String,
                                    farDevice: String, nearDevice: String?,
                                    sampleRate: Int, farChannels: Int, nearChannels: Int?,
                                    startedAt: Date, endedAt: Date?, durationSeconds: Int?,
                                    stopReason: String?, files: Files,
                                    timeZone: TimeZone) -> MeetingRecord

    // Typed reads. A missing key, null, or a value of another JSON type gives nil.
    public var title: String? { get }
    public var modeText: String? { get }
    /// meetings.py: missing or empty mode means a call.
    public var mode: MeetingMode { get }
    /// transcribe.py: only the exact text "in-person".
    public var isInPerson: Bool { get }
    public var profile: String? { get }
    public var farDevice: String? { get }
    public var nearDevice: String? { get }
    public var sampleRate: Int? { get }
    /// A string as written by the CLI; a number is accepted and given as its text.
    public var farChannels: String? { get }
    public var nearChannels: String? { get }
    public var startedAtText: String? { get }
    public var startedAt: Date? { get }       // MeetingTime.parse
    public var endedAtText: String? { get }
    public var endedAt: Date? { get }
    /// Any JSON number (the CLI writes an integer).
    public var durationSeconds: Double? { get }
    public var stopReason: String? { get }
    public var files: Files? { get }          // nil unless "files" is an object with a string far_remote

    // Writes keep the key's position, or append a new key at the end.
    public mutating func setTitle(_ title: String)     // removes U+0000-U+001F
    public mutating func setEnded(at date: Date, durationSeconds: Int, stopReason: String,
                                  timeZone: TimeZone)  // ended_at, duration_sec, stop_reason
    public subscript(field key: String) -> JSONValue? { get set }
}
```

Suggested `profile` values for later steps: `"iphone"` and `"mac"` (no reader
uses it). Stop reasons the CLI documents: `manual`, `silence`,
`max-duration`, `interrupted`, `recorder-exited`.

### 4.8 MeetingChannel.swift

```swift
public enum MeetingChannel: String, Sendable, Codable, CaseIterable {
    case near, far                          // CaseIterable order is the CLI's job order
    public var audioBaseName: String        // "near_me", "far_remote"
}

public enum SpeakerLabel {
    public static let you = "YOU", remote = "REMOTE", room = "ROOM"
    /// The user's name stripped of Python whitespace, or YOU when that is empty or nil.
    public static func near(userName: String?) -> String
    public static func far(isInPerson: Bool) -> String      // ROOM or REMOTE
    public static func label(for channel: MeetingChannel, isInPerson: Bool, userName: String?) -> String
}

public enum MeetingAudio {
    public static let extensions = ["wav", "flac"]          // find_audio's order
    /// The first "<base>.<ext>" in `folder` that exists and is not a directory
    /// (symlinks followed), else nil.
    public static func find(_ channel: MeetingChannel, in folder: URL) -> URL?
}
```

### 4.9 TranscriptDocument.swift

```swift
/// A small ordered map keyed by channel name ("near", "far", or whatever an older file has).
public struct ChannelMap<Value: Sendable & Equatable>: Sendable, Equatable {
    public struct Entry: Sendable, Equatable { public let channel: String; public var value: Value }
    public private(set) var entries: [Entry]
    public init(_ pairs: [(String, Value)] = [])
    public subscript(channel: String) -> Value? { get set }   // set appends a new channel
    public var isEmpty: Bool { get }
    public var first: Value? { get }
}

public struct TranscriptSegment: Sendable, Equatable {
    public var speaker: String
    public var channel: String?
    public var start: Double?
    public var end: Double?
    public var text: String
    public init(speaker: String, channel: String?, start: Double?, end: Double?, text: String)
}

public struct TranscriptChannels: Sendable, Equatable {
    public var transcribed: [String]
    public var skipped: ChannelMap<String>
    public var harmonizedDrops: Int
    public var durations: ChannelMap<Double>          // "duration_s"
    public init(transcribed: [String] = [], skipped: ChannelMap<String> = ChannelMap(),
                harmonizedDrops: Int = 0, durations: ChannelMap<Double> = ChannelMap())
}

/// What one channel's earmark job gave.
public struct ChannelResult: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// `jobLanguage` is the job view's language, used when the transcript has none.
        case transcribed(EarmarkTranscript, jobLanguage: String?)
        /// earmark answered status "skipped"; `reason` is the job's error text.
        case skipped(reason: String?)
    }
    public let channel: MeetingChannel
    public let speaker: String
    public let outcome: Outcome
    public init(channel: MeetingChannel, speaker: String, outcome: Outcome)
}

/// transcript.json, schema 1.
public struct TranscriptDocument: Sendable, Equatable {
    public static let schemaVersion = 1
    public var schema: Int?            // as read; always written as 1
    public var title: String
    public var backend: String         // "earmark"
    public var model: String?          // always nil from the apps
    public var language: String
    public var languages: ChannelMap<String>
    public var channels: TranscriptChannels
    public var warnings: [String]
    public var generatedAt: String
    public var segments: [TranscriptSegment]

    public init(title: String, model: String? = nil, language: String,
                languages: ChannelMap<String>, channels: TranscriptChannels,
                warnings: [String], generatedAt: String, segments: [TranscriptSegment])

    /// Lenient read of any transcript.json the CLI or the apps wrote (older
    /// ones included). Throws JSONParseError, or MeetingFolderError.unreadable
    /// when the top level is not an object or "segments" is present and not an array.
    public init(data: Data) throws

    /// The bytes write_outputs puts in transcript.json, as a String.
    public func jsonText() -> String
    /// The text write_outputs puts in transcript.md. `folderName` is the heading
    /// when the title is empty.
    public func markdown(folderName: String) -> String
    /// fmt_ts: "HH:MM:SS"; nil, NaN, infinities and values past Int's range give "00:00:00".
    public static func timestamp(_ seconds: Double?) -> String

    /// run() in python/transcribe.py without harmonization (earmark does that).
    public static func assemble(title: String, results: [ChannelResult],
                                localSkips: ChannelMap<String> = ChannelMap(),
                                requestedLanguage: String?, harmonizedDrops: Int = 0,
                                generatedAt: String) -> TranscriptDocument
}
```

### 4.10 NotesFile.swift and MeetingFolder.swift

```swift
public enum NotesFile {
    public static let backend = "earmark"
    /// notes.md as summarize.py writes it. Throws MeetingFolderError.emptySummary
    /// when the text is only Python whitespace.
    public static func render(_ summary: EarmarkSummary, generatedAt: String) throws -> String
}

public enum MeetingFolderError: Error, Sendable, Equatable, CustomStringConvertible {
    /// A file exists but cannot be used. `reason` never holds file content.
    case unreadable(file: String, reason: String)
    case emptySummary
    /// createMeeting found the name and its 98 suffixed forms taken.
    case nameTaken(String)
    public var description: String
}

public struct MeetingFolder: Sendable, Hashable {
    public static let recordFileName = "meeting.json"
    public static let transcriptJSONFileName = "transcript.json"
    public static let transcriptMarkdownFileName = "transcript.md"
    public static let notesFileName = "notes.md"
    public static let ignoreMarkerFileName = ".earshot-ignore"
    public static let monitorBaseName = "monitor_stereo"

    public let url: URL
    public init(url: URL)
    /// The folder's own name (standardized, no trailing slash).
    public var name: String { get }
    public var parsedName: MeetingFolderName? { get }
    public func fileURL(_ fileName: String) -> URL

    /// Creates `parent` if needed, then a new folder named from startedAt and
    /// title; a taken name gets withCollisionSuffix(2...99).
    public static func create(in parent: URL, startedAt: Date, title: String?,
                              timeZone: TimeZone) throws -> MeetingFolder

    /// nil when meeting.json does not exist. Throws unreadable(file: "meeting.json", ...)
    /// when it exists but cannot be read, is not UTF-8 JSON, or is not an object.
    public func readRecord() throws -> MeetingRecord?
    public func writeRecord(_ record: MeetingRecord) throws          // atomic
    /// write_outputs' title: meeting.json title stripped; "" on any problem.
    public func transcriptTitle() -> String
    /// meeting_mode(d) == "in-person"; false on any problem.
    public func isInPerson() -> Bool
    public func speakerLabel(for channel: MeetingChannel, userName: String?) -> String
    public func audio(_ channel: MeetingChannel) -> URL?             // MeetingAudio.find

    /// assemble(title: transcriptTitle(), ...).
    public func makeTranscript(results: [ChannelResult], localSkips: ChannelMap<String> = ChannelMap(),
                               requestedLanguage: String?, harmonizedDrops: Int = 0,
                               generatedAt: String) -> TranscriptDocument
    /// nil when transcript.json does not exist; unreadable(file: "transcript.json", ...) otherwise on failure.
    public func readTranscript() throws -> TranscriptDocument?
    /// transcript.json, then transcript.md, each atomic.
    public func writeTranscript(_ document: TranscriptDocument) throws
    /// notes.md, atomic.
    public func writeNotes(_ summary: EarmarkSummary, generatedAt: String) throws
    /// read_transcript: transcript.md (universal newlines) if it is a file, else
    /// lines from transcript.json, else nil. Throws unreadable on bad UTF-8 or JSON.
    public func summaryInput() throws -> String?
}
```

### 4.11 Fixture format (`tests/fixtures/meeting-folder/cases.json`)

UTF-8, two-space indent, hand-written. Every time value is written with a
decimal point (`0.0`, not `0`) so Python reads a float (section 5).

```json
{
  "slugs": ["Weekly Sync", "..."],
  "cli_meeting": [
    {"name": "call", "utc_offset_seconds": 3600,
     "record": {"title": "Weekly \"sync\" \\ plan\t2", "profile": "obsbot", "mode": "call",
                "far_device": "BlackHole 2ch", "near_device": "Example Microphone",
                "sample_rate": 48000, "far_channels": 2, "near_channels": 1,
                "started_at": "2026-11-28T09:00:00+0100", "ended_at": "2026-11-28T09:45:12+0100",
                "duration_sec": 2712, "stop_reason": "manual",
                "files": {"far_remote": "far_remote.wav", "near_me": "near_me.wav", "monitor_stereo": null}}},
    {"name": "in-person", "...": "near_device, near_channels and files.near_me null; far_device is the mic"}
  ],
  "writer": [
    {"name": "odd-values", "folder_name": "2026-11-28_140000_odd", "meeting": {"title": ""},
     "meta": {"language": "", "languages": {}, "channels": {"transcribed": [], "skipped": {},
              "harmonized_drops": 0, "duration_s": {}}, "warnings": [], "generated_at": "..."},
     "segments": [{"speaker": "...", "channel": "far", "start": null, "end": null, "text": "...", "words": null}]}
  ],
  "pipeline": [
    {"name": "call", "folder_name": "2026-11-28_090000_weekly-sync",
     "meeting": {"title": "  Weekly sync  ", "mode": "call"},
     "audio": {"near": "near_me.flac", "far": "far_remote.flac"},
     "my_name": "Alex", "language": null, "generated_at": "2026-11-28T10:00:00+01:00",
     "channels": {
       "near": {"status": "done", "job_language": null, "transcript": {"language": "en", "duration_s": 9.8,
                "segments": [{"start": 0.0, "end": 4.2, "text": " Good morning. "}], "warnings": []}},
       "far":  {"status": "skipped", "error": "no speech found"}}}
  ],
  "notes": [
    {"name": "qwen", "summary": {"text": "\n\n## Summary\n...\n  ", "model": "qwen3-32b"},
     "generated_at": "2026-11-28T10:05:00+01:00"}
  ]
}
```

The Python test renders a `cli_meeting` case by setting the heredoc's
variables as `cmd_record` does: `TITLE`, `PROFILE`, `MODE`, `FAR_DEV`, `RATE`,
`FAR_CH`, `START_TS`, `END_TS`, `DURATION_SEC`, `stop_reason` from the record;
`NEAR_DEV`, `NEAR_CHJ` and `NEAR_FILE` as a quoted JSON string (`"\"...\""`)
or the bare word `null`; `MON` a path that does not exist (so
`monitor_stereo` is `null`, which every case must have). `far_remote` is
always `far_remote.wav` in the template, so the case's `files.far_remote` must
say so.

`meeting` null means no `meeting.json` in the folder. `transcript` is an
earmark answer as the contract's section 6 shows it, decoded by Swift with
`JSONDecoder` into `EarmarkTranscript`. A writer case's segment keys must be in
the order `speaker, channel, start, end, text, words`, and its `meta.channels`
keys in the order `transcribed, skipped, harmonized_drops, duration_s`, because
`write_outputs` dumps dicts in their own order and the Swift writer has a fixed
one (the Python test checks this).

Required coverage (the implementer may add more):

- `slugs`: at least the titles in section 2's probe list, plus an empty title,
  one of only spaces, one with `_` and `-`, one over 200 characters (its
  expected slug is the CLI's uncapped one; see the Swift test in section 6),
  a tab, digits, mixed case. No title with U+0130, U+212A or another
  uppercase letter whose lowercase is ASCII.
- `cli_meeting`: `call` and `in-person`; the call title holds `"`, `\` and a
  tab (the tab must vanish).
- `writer`: `odd-values` with: start `null`; negative start `-1.5`; starts
  `0.999`, `3599.999`, `36000.5`, `360000.0`; a value printed in exponent form
  (`1e-05`, and `1e+16` as `end`); text with `"`, `\`, `/`, `\u0001`, `\u001f`,
  DEL, ` `, `é` (both NFC and NFD), an emoji; one empty text; an empty
  title so the heading is the folder name; `language` empty so the Markdown says
  `lang ?`; non-empty `languages`, `skipped` and `duration_s` maps. A second case
  `titled` with a title and ordinary values.
- `pipeline`:
  - `call`: near `Alex` and far `REMOTE`, both done; `language` null; near
    transcript language `en`, far transcript language null with
    `job_language` `de` (so `languages.far` is `de` and the document language
    is `de`); a near and a far segment with the same start (near must come
    first); a far segment earlier than every near one; text with leading and
    trailing spaces, with U+3000 at an end, an inner `\r\n`, quotes and an
    emoji; one segment whose text is only spaces; a transcript warning;
    `duration_s` on both.
  - `in-person`: `meeting` `{"mode": "in-person"}` with no title (heading is the
    folder name), far only, `ROOM`; `language` `"en"` requested while the
    transcript says `fr`; no `duration_s`.
  - `far-skipped`: a call whose far job is `skipped` with error
    `no speech found`; `transcribed` must still list `far`.
- `notes`: `qwen` (text with leading blank lines, trailing spaces and a
  trailing U+3000, an inner `\r\n`); `no-model` (`model` null, so the footer
  says `earmark/earmark`).

## 5. Behaviour and edge cases

**JSON parser.**
- Reject before anything else: a leading UTF-8 BOM (Python's `json.load`
  refuses it), invalid UTF-8 (check with `String(data:encoding: .utf8)`).
- Whitespace is space, tab, LF, CR only. Literals `true`, `false`, `null`.
  `NaN`, `Infinity`, `-Infinity` are errors (Python accepts them; neither the
  CLI nor earmark writes them, and Swift cannot keep them).
- Strings: a raw U+0000 to U+001F is an error. Escapes `\" \\ \/ \b \f \n \r
  \t \uXXXX` (hex in either case). A high surrogate followed by `\u` low
  surrogate combines; a lone surrogate becomes U+FFFD (Swift strings cannot
  hold one). Build strings from scalars, not `Character`s.
- Numbers: validate the grammar and keep the exact text. Leading zeros, `+1`,
  `.5`, `1.`, `1e` are errors.
- Objects: duplicate keys keep the first position and the last value.
- Depth: an array or object nested deeper than `maxDepth` is an error, so a
  hostile bundle (step 07) cannot overflow the stack.
- Trailing non-whitespace after the value is an error. Empty input is an
  error.
- `JSONParseError.message` names the problem ("unexpected character",
  "unterminated string", "too deeply nested") and never echoes input text,
  because a title or transcript is meeting content (DESIGN 5.4).

**Python-style writer** (`json.dump`'s pure-Python encoder with `indent=2`:
item separator `,` plus a newline, key separator `": "`):
- Empty array `[]`, empty object `{}` on one line, at any depth.
- Non-empty container: opening bracket, then each item on its own line at
  `indent * (level + 1)` spaces, items separated by `,` + newline, closing
  bracket on its own line at `indent * level` spaces. Object items are
  `"key": value`.
- Strings and keys escaped as in section 2 (lowercase `\u00XX`), walking
  `unicodeScalars`.
- Numbers: `JSONNumber.text`. A number built from a `Double` uses
  `description` (Python's `repr`); one read from a file is written back as it
  was read (Python would normalize `1.50` to `1.5`; no Python code rewrites a
  file the apps read and rewrite, so this is safe).
- `true`, `false`, `null`.

**Int versus float.** Python keeps `0` and `0.0` apart from earmark's JSON and
writes them back differently; Swift's `EarmarkTranscript` decodes `Double`, so
it always writes `0.0`. earmark sends floats (the contract's examples do), so
this only matters for fixtures: every time value in `cases.json` has a decimal
point, and the Python test checks that each is a `float`.

**Atomic writes.**
- Temp name `.<target name>.tmp-<UUID>` in the target's own folder (same
  volume, inside a security-scoped folder on the Mac, hidden from Finder and
  from listings).
- Write with `.withoutOverwriting`, open a `FileHandle(forWritingTo:)`,
  `synchronize()`, close, then `rename(temp, target)`. If `rename` returns
  non-zero, read `errno` at once, remove the temp file, throw.
- Any thrown error removes the temp file (`defer`-style cleanup that ignores
  its own failure).
- Every writer in this step goes through `AtomicFile`. The step 04 state file
  writer (`MeetingJobStateFile`) uses `Data.write(options: .atomic)`, which is
  atomic on both platforms (probed on Linux); it is left as it is and a test is
  added to prove it.
- A replaced file is a new file: per-file attributes on the old one are gone.
  Backup exclusion and data protection belong on the meeting folder (DESIGN
  4.2); steps 11 and 13 confirm on a device.
- `writeTranscript` writes `transcript.json` then `transcript.md`. If the
  second write fails, the first stays (the CLI behaves the same); the error is
  thrown.

**Folder names and creation.**
- The stamp is local time of `startedAt` in the given zone, seconds
  truncated.
- Slug: section 4.5. An empty slug means no `_` suffix. Leading and trailing
  dashes are kept, as the CLI does. Note `"  Q3 Plan  "` gives `--q3-plan--`.
- The cap (200) only shortens titles the CLI cannot record at all (its
  `mkdir` fails past 255 bytes). Stamp (17) + `_` + 200 + `-99` stays under 255.
- `create`: make `parent` with intermediate directories; then try the name
  with `createDirectory(withIntermediateDirectories: false)`. On
  `CocoaError.fileWriteFileExists` (code 516), or when the path already
  exists as anything, try `withCollisionSuffix(2)`, then 3, up to 99; then
  throw `nameTaken(<base name>)`. Never reuse an existing folder (the CLI's
  `mkdir -p` would, and two recordings in the same second would then share
  files).
- Parsing accepts any slug text after `_` (folders renamed by hand, Unicode)
  but not an empty one; `2026-11-28_0900_x` (four digits) is not a meeting
  name.

**Contexts.**
- `infer` compares `standardizedFileURL.pathComponents`: the meeting's
  components must start with the root's. Personal is checked first. Equal
  paths match. `root/personalstuff/x` does not match `root/personal`.
  Symlinks are not resolved (the CLI's `pwd` is logical too).
- A meeting directly in the root, or anywhere else, has no context (nil).
- `MeetingsRoot.createMeeting(context: nil, ...)` puts the folder directly in
  the root (the CLI does this when no context is set). Whether the iPhone uses
  context folders is step 13's call.

**meeting.json.**
- `newRecording` builds the object in the CLI's order with every key present;
  absent values are `null`. `sample_rate` and `duration_sec` are integers;
  `far_channels` and `near_channels` are strings. With the same values as a
  CLI case, the bytes equal the heredoc's (the Swift test proves it), since the
  CLI's `json_escape` only differs from the writer on control characters,
  which `newRecording` removes first.
- `setTitle`, `setEnded` and `subscript(field:)` change one key in place.
  Nothing else in the object changes, numbers keep their text, and the output
  layout is the writer's.
- Typed getters never throw; a wrong type reads as nil. `mode` treats nil and
  `""` as `.call`; `isInPerson` is true only for the exact string `in-person`.
- `readRecord` on a folder without `meeting.json` returns nil (a crashed CLI
  recording has none).

**Speaker labels.** Near is the name stripped of Python whitespace
(`InitialPrompt.isPythonWhitespace`), or `YOU`. Far is `ROOM` for an in-person
meeting, else `REMOTE`. A meeting whose `meeting.json` is missing or unreadable
is a call (`REMOTE`), as `meeting_mode` gives `""`. Labels such as `REMOTE-1`
in older transcripts are read and shown as they are.

**Assembly** (`assemble`, from `run`):
1. Order `results` by channel, near before far (stable), whatever order the
   caller passed.
2. For each: `skipped` adds the warning
   `"<channel>: earmark skipped the job (<reason>)"`, with `no reason given`
   when the reason is nil or empty; no segments, no language. `transcribed`
   adds its segments with text stripped of Python whitespace (on scalars),
   `start`/`end` from earmark, `channel` the raw value, `speaker` from the
   result; `languages[channel]` = first non-empty of transcript language, job
   language, else `""` (an empty value is still recorded); `durations[channel]`
   when `durationSeconds` is non-nil; each transcript warning as
   `"<channel>: <warning>"`.
3. `language` = first non-empty of `requestedLanguage`, `languages["far"]`,
   else `languages.first ?? ""` (the first value even when it is empty).
4. Sort all segments by `start ?? 0.0`, ties by original position.
5. `channels.transcribed` = every result's channel in order, skipped ones
   included; `skipped` = `localSkips`; `harmonized_drops` = the argument.
6. `model` nil, `backend` `"earmark"`, `schema` 1.

**transcript.json and transcript.md.**
- JSON keys in order: `schema, title, backend, model, language, languages,
  channels {transcribed, skipped, harmonized_drops, duration_s}, warnings,
  generated_at, segments`; each segment `speaker, channel, start, end, text,
  words` with `words` always `null`; nil start, end or channel as `null`.
  `jsonText()` is `pythonDump(..., indent: 2)` with no trailing newline.
- Markdown: heading uses `title` when non-empty, else `folderName`; language
  line uses `language` when non-empty, else `?`; a segment is skipped only when
  its text is exactly `""` (the writer does not strip; assembly already did).
- `timestamp`: truncate toward zero (`rounded(.towardZero)`), then floor
  division and modulo by 3600 and 60 (Python `divmod`), each part formatted
  like `%02d` (a negative hour is `-1`, `-11`; hours of 100 or more print in
  full). Nil, non-finite, or beyond `Int` range gives `00:00:00` (Python would
  raise; never reached from earmark).
- Lenient read: top level must be an object. `segments` missing means none.
  Each segment that is not an object is skipped. `speaker` a string, else `?`;
  `text` a string, else `""`; `channel` a string or nil; `start`/`end` numbers
  or nil. `title`, `language`, `generated_at` strings or `""`; `model` string
  or nil; `languages`, `channels.skipped`, `channels.duration_s` keep only
  entries of the right type; `transcribed` keeps strings; `warnings` keeps
  strings; `harmonized_drops` integer or 0; `schema` integer or nil. Unknown
  keys (`words` arrays, a `diarization` block) are ignored. Rewriting a read
  document drops them; no step rewrites a read transcript.

**notes.md.** `text` stripped of Python whitespace at both ends; if empty,
throw `emptySummary`. Then `<text>\n\n---\n_generated by earshot
(earmark/<model>) <generatedAt>_\n`, where `<model>` is the summary's model
when non-empty, else `earmark`. The model text from earmark is written as is,
like the CLI (it is shown as text only). The step 03 "verbatim" rule is about
the client; the file format strips, as the CLI does, so a resumed CLI summary
and an app summary give the same file.

**Summary input.**
- `transcript.md` exists as a file: read bytes, require UTF-8 (else
  `unreadable`), translate `\r\n` then lone `\r` to `\n` on scalars (Python's
  universal newlines), return it. A leading BOM stays as U+FEFF, as Python's
  `utf-8` codec keeps it.
- Else `transcript.json` exists: parse (strict parser; failure is
  `unreadable`); top level must be an object; `segments` an array (missing:
  empty); for each object segment, `text` (string, else `""`) stripped; when
  non-empty, a line `"<speaker>: <text>"` with speaker the string, `?` when the
  key is absent, `None` when it is `null` (Python's `str(None)`), and the JSON
  text of any other value. Lines joined with `\n`, no trailing newline.
- Else nil. The step 04 `SummaryJob` already refuses a blank transcript.

**Privacy.** No logging. Errors carry file names and parser positions, never
titles, transcript or summary text. Fixtures use `Alex`, generic titles and
device names, `earmark.example.invalid`; the Python tests' fake token is
`test-token-not-real`.

## 6. Tests

Swift Testing in `EarshotCoreTests`. Files only in temporary directories from
`RepoFiles.temporaryDirectory()`, removed at the end. No network, no clock
waits; dates are fixed values and zones are `TimeZone(secondsFromGMT:)`. No new
fakes are needed; fixture loading lives in `Support/MeetingFixtures.swift`. A
byte comparison that fails reports the first differing byte offset and the
fixture path, not the contents.

Python tests in `tests/test_python.py`, class `TestMeetingFolderFixtures`. They
use no sockets: the earmark client is a mock object patched over
`transcribe.earmark.Client` and `summarize.earmark.Client`
(`wait_healthy` → True; `submit_transcription(path, initial_prompt=,
language=, filename=)` → `"j-near"`/`"j-far"` by filename; `job(id)` → the
case's view `{"job_id", "status", "error", "language": job_language}`;
`transcript(id)` → the case's transcript; `submit_summary` → `"s-1"`;
`summary(id)` → the case's summary; `delete` → `{}`).
`transcribe.convert_for_upload` writes a dummy file, `channel_peak_db` returns
`-10.0`, and `transcribe.dt` and `summarize.dt` are mocks whose
`datetime.now().astimezone().isoformat(...)` returns the case's
`generated_at`. The environment is patched: `EARSHOT_MY_NAME` from the case,
`EARSHOT_EARMARK_TOKEN=test-token-not-real`, `EARSHOT_LANGUAGE=""`,
`EARSHOT_PROMPT_FILE=""`, `EARSHOT_SUMMARY_BACKEND=""`. Pipeline cases run
`transcribe.main([folder, "--url", "https://earmark.example.invalid",
"--no-harmonize", ("--language", x when set)])`; the audio files named in the
case are created with 2048 zero bytes. Module-level helpers render each kind of
fixture into `{relative path: bytes}`; `write_meeting_folder_fixtures()` writes
them all (the regeneration command is in section 7). The heredoc and slug
pipeline are extracted from `bin/earshot` by regex (`cat >
"${MEET_DIR}/meeting.json" <<EOF` up to `EOF`; the `json_escape` function; the
`SLUG="$(printf ... )"` block) and run with `bash -c`, so a CLI change shows up
as a fixture mismatch.

| Acceptance criterion | Tests |
|---|---|
| Folder names follow `YYYY-MM-DD_HHMMSS[_slug]` with the CLI's slug rule | Python `test_slug_table_matches_cli_pipeline` (runs the extracted pipeline on every `cases.json` title, compares with `slugs.json`; fails if the regex finds no pipeline). Swift `MeetingFolderNameTests.slugTableMatchesCLI` (every `slugs.json` entry, with titles over 200 characters compared against the CLI slug's first 200 characters), `.nameFromDateAndTitle` (`2026-11-28_090000_weekly-sync` at +01:00 from 08:00:00.75Z), `.emptySlugGivesNoSuffix` (`!!!`, `""`, nil), `.controlCharactersDropped`, `.slugIsCapped`, `.stampUsesLocalTimeAndTruncates` (+05:30, -03:30, UTC, 23:59:59.999), `.parsesNamesWithAndWithoutSlug` (slug kept verbatim, Unicode slug), `.rejectsMalformedNames` (`2026-11-28_0900_x`, `2026-13-01_090000`, `2026-11-28_090000_`, letters for digits, `2026-11-28-090000`), `.parsedDateRoundTrips`, `.collisionSuffix` (`_weekly-sync-2`, no slug `_2`). `MeetingFolderTests.createMakesParentAndFolder`, `.createNeverReusesAnExistingFolder` (pre-make the name and the `-2` form; gets `-3`; the existing folders' files untouched), `.createGivesUpAfter99`. |
| `meeting.json` written by the CLI decodes | Python `test_cli_meeting_json_matches_fixtures` (renders the real heredoc for both `cli_meeting` cases and compares bytes with `cli/*/meeting.json`). Swift `MeetingRecordTests.decodesCLICallFixture` and `.decodesCLIInPersonFixture` (every typed getter equals the case's `record`; in-person `isInPerson`, `nearDevice` nil, `files.nearMe` nil), `.decodesLegacyRecords` (`{}` and `{"duration_sec": 3600, "mode": "call"}`, as `tests/test_bash.sh` writes: no throw, mode `.call`, duration 3600), `.wrongTypesReadAsNil` (`far_channels` 2 as a number reads `"2"`; `title` 5 reads nil; `files` a string reads nil), `.parsesBothTimestampForms`. `MeetingFolderTests.readRecordMissingIsNil`, `.readRecordInvalidJSONThrowsUnreadable` (truncated JSON, a top-level array, invalid UTF-8, a BOM; the error's text holds no file content). |
| `meeting.json` written by EarshotCore has every field the CLI writes | Swift `MeetingRecordTests.newRecordingMatchesCLIBytes` (for each `cli_meeting` case, `newRecording` with its values and `TimeZone(secondsFromGMT: utc_offset_seconds)` gives exactly the bytes of `cli/<name>/meeting.json`; the tab in the title is gone), `.newRecordingHasEveryCLIKeyInOrder` (an app-style call and in-person record, `.flac` files, 16000 Hz, ended nil: the top-level and `files` key lists equal the CLI fixture's, value kinds match or are null). |
| Unknown fields survive a read and rewrite | Swift `MeetingRecordTests.unknownFieldsSurviveRewrite` (a CLI fixture plus unknown keys in the middle and at the end: a nested object, an array, `12345678901234567890`, `1.50`, `1E5`, a Unicode key; `setTitle` then `encoded()` then parse: every unknown entry equal, all keys in the original order, number texts unchanged), `.setEndedKeepsPositions`, `.fieldSubscriptAppendsNewKeys`. `MeetingFolderTests.writeRecordRoundTrips`. |
| `transcript.json` and `transcript.md` from a fixed set of segments are byte-identical to `write_outputs`, with fixtures a Python test produces | Python `test_transcript_writer_cases_match_fixtures` (real `write_outputs` on each writer case in a folder named `folder_name`, with `meeting.json` from the case; bytes equal `writer/<name>/*`), `test_transcribe_pipeline_cases_match_fixtures` (real `transcribe.main` as above; bytes equal `pipeline/<name>/*`; `.earmark.json` gone afterwards), `test_fixture_inputs_are_well_formed` (every time value is a float; writer key orders as in 4.11), `test_fixture_dir_has_no_stray_files` (the files on disk are exactly the generated set plus `cases.json` and `.gitattributes`). Swift `TranscriptFixtureTests.writerCasesMatchFixtures` (document built from the case's `meta` and `segments` via `JSONText.parse`; folder with the case's `meeting.json`; `writeTranscript`; bytes equal), `.pipelineCasesMatchFixtures` (`ChannelResult`s from the case, earmark transcripts decoded with `JSONDecoder`; labels from `MeetingFolder.speakerLabel`; `makeTranscript`; `writeTranscript`; bytes equal). |
| Speaker labels follow DESIGN 4.2: the user's name or `YOU`, `REMOTE`, `ROOM` | Swift `SpeakerLabelTests.nearIsNameOrYou` (`Alex`, `"  Alex\u{3000}"` gives `Alex`, `"  "` and nil give `YOU`), `.farIsRemoteForCallsAndRoomInPerson`, `.missingOrOddModeIsACall` (no `meeting.json`, unreadable, `"In-Person"`, `""`: `REMOTE`), `.pipelineFixturesUseTheLabels` (the `call` fixture has `Alex` and `REMOTE`, `in-person` has `ROOM`). `TranscriptReadTests.readsOlderRemoteNLabels` (a CLI-era transcript with `REMOTE-1`, `words` arrays and a `diarization` block reads with labels unchanged). |
| `notes.md` is the summary text plus the CLI's footer line format | Python `test_notes_match_fixtures` (real `summarize.main` with the mocked client and clock, bytes equal `notes/<name>.md`). Swift `NotesFileTests.notesMatchFixtures` (`writeNotes` gives the same bytes), `.emptySummaryIsRefused` (`""`, `" \n\u{3000}"`), `.emptyModelSaysEarmark` (`model: ""`), `.footerFormat`. |
| Audio is found as `.flac` or `.wav` (this plan: `.wav` first, section 8) | Swift `MeetingAudioTests.findsFlac`, `.findsWav`, `.wavWinsWhenBothExist`, `.ignoresDirectoriesNamedLikeAudio`, `.followsSymlinks`, `.nothingGivesNil`, `.nearAndFarUseTheirBaseNames`. |
| Every write is atomic | Swift `AtomicFileTests.replacesByRename` (hard link to the old file keeps the old bytes), `.createsWhenMissing`, `.leavesNoTemporaryFiles` (directory listing after success), `.failureLeavesTargetAndNoTemp` (target directory missing: throws, nothing created; and a target that is a non-empty directory: rename fails, the directory and its contents untouched, no temp left), `.temporaryNameIsHiddenInSameFolder` (`AtomicFile.temporaryURL(for:)` is in the target's folder, starts with `.<name>.tmp-`, and differs between calls). `MeetingFolderTests.writeRecordIsAtomic`, `.writeTranscriptIsAtomic` (both files), `.writeNotesIsAtomic`, `.jobStateFileSaveIsAtomic` (`MeetingJobStateFile` for both slots; the step 04 writer, unchanged), each with the hard-link check. |
| Contexts: a root holds `business/` and `personal/`; context inferred as `infer_context_from_dir` does | Swift `MeetingContextTests.foldersAreUnderRoot`, `.infersPersonalAndBusiness`, `.personalIsCheckedFirst` (personal root nested inside business root), `.rootItselfMatches`, `.siblingPrefixDoesNotMatch` (`personalstuff`), `.trailingSlashAndDotsAreNormalized`, `.outsideAnyRootIsNil`, `.caseSensitive`, `.createMeetingWithAndWithoutContext`, `.contextOfCreatedMeeting`. |
| (Own) The JSON layer is strict, lossless and writes Python's layout | Swift `JSONTextTests.writerMatchesPythonLayout` (a nested value against a literal expected string, empty containers inline at depth), `.escapesLikePython` (every C0 control, DEL, U+2028, `/`, quote, backslash, NFC and NFD `é`, emoji), `.doublesUsePythonRepr` (the section 2 edge values), `.nonFiniteDoubleIsNull`, `.parsesEveryJSONType`, `.keepsKeyOrderAndNumberText`, `.duplicateKeysKeepFirstPositionLastValue`, `.surrogatePairsAndLoneSurrogates`, `.rejectsInvalidInput` (BOM, invalid UTF-8, raw control char in a string, `NaN`, `Infinity`, `01`, `1.`, `.5`, `+1`, trailing data, empty, unterminated string, bad escape), `.depthLimit` (65 nested arrays fail, 64 pass), `.errorsDoNotEchoInput`, `.keysComparedByScalars`. |
| (Own) The transcript is assembled as `run` does | Swift `TranscriptAssemblyTests.stripsTextWithPythonWhitespace`, `.sortsByStartStably`, `.nearBeforeFarWhateverTheInputOrder`, `.languageFallbacks` (requested; far; first value; empty far falls through; all empty gives `""`), `.jobLanguageWhenTranscriptHasNone`, `.skippedChannelWarnsAndStaysTranscribed` (nil, `""` and a text reason), `.transcriptWarningsArePrefixed`, `.durationsOnlyWhenPresent`, `.localSkipsAndDropsPassThrough`, `.modelIsNull`. |
| (Own) `fmt_ts` and the Markdown rules match Python | Swift `TranscriptReadTests.timestampMatchesFmtTs` (`nil`, `0.999`, `59.5`, `3599.999`, `3600.0`, `36000.5`, `360000.0`, `-0.5`, `-1.5` `-1:59:59`, `-3601.0` `-2:59:59`, NaN, infinity), `.markdownSkipsOnlyEmptyText`, `.headingFallsBackToFolderName`. |
| (Own) Older and current transcripts read back | Swift `TranscriptReadTests.readsWhatItWrites` (each fixture's `transcript.json` reads to a document whose `jsonText()` gives the same bytes), `.readsOlderRemoteNLabels`, `.lenientAboutWrongTypes`, `.rejectsNonObjectTopLevel`. `MeetingFolderTests.readTranscriptMissingIsNil`. |
| (Own) The summary input is `read_transcript`'s, so summary keys match the CLI's | Python `test_summary_input_matches_fixtures` (real `read_transcript` with and without `transcript.md`, compared with `pipeline/<name>/summary-input-*.txt`). Swift `SummaryInputTests.markdownInputMatchesFixtures`, `.jsonInputMatchesFixtures`, `.markdownWins`, `.universalNewlines` (`a\r\nb\rc` gives `a\nb\nc`), `.speakerFallbacks` (absent `?`, null `None`), `.noTranscriptIsNil`, `.invalidUTF8Throws`. Equal input text gives equal summary keys, because step 04's `RequestKeyTests` already pin `RequestKey.summary` to `_summary_key`. |
| (Own) Time formats | Swift `MeetingTimeTests.folderStamp`, `.cliTimestampHasNoColon` (`+0100`, `-0330`, `+0000`), `.isoSecondsHasColon` (`+01:00`, `-03:30`, `+00:00`), `.offsetSecondsOnlyInIso`, `.fractionsTruncate`, `.parseAcceptsAllForms`. |

Every test above would fail if its behaviour were removed: the fixture tests
compare bytes produced by the real Python code with bytes produced by the real
Swift code, and the Python side extracts the CLI's own template and pipeline.

## 7. Verification

In the sandbox, from `/home/sandy/dev/earshot`:

1. `make check`: passes. The Python run includes `TestMeetingFolderFixtures`;
   the Swift run lists the new suites with every test passed and none skipped.
2. `python3 -m unittest tests.test_python.TestMeetingFolderFixtures -v`: all
   pass.
3. `swift test --package-path apps/EarshotCore 2>&1 | grep -E '✘|failed'`: no
   output.
4. Regeneration is a no-op:
   `python3 -c 'import sys; sys.path.insert(0, "tests"); import test_python; test_python.write_meeting_folder_fixtures()' && git status --porcelain tests/fixtures`:
   no output.
5. Bytes are protected: `git check-attr text -- tests/fixtures/meeting-folder/pipeline/call/transcript.md`
   says `unset`. `tail -c 1 tests/fixtures/meeting-folder/writer/titled/transcript.json | od -c`
   shows `}` (no trailing newline); the same on `cli/call/meeting.json` shows `\n`.
6. Python bites (the test reads the real `bin/earshot`, so edit it
   temporarily): change `tr ' ' '-'` to `tr ' ' '_'`; `python3 -m unittest tests.test_python.TestMeetingFolderFixtures`
   fails in `test_slug_table_matches_cli_pipeline`; `git checkout bin/earshot`.
   Likewise add `"x": 1,` to the heredoc: `test_cli_meeting_json_matches_fixtures`
   fails; restore.
7. Swift bites: change the writer's control escape to uppercase hex, or the
   `fmt_ts` truncation to rounding, and run `swift test --package-path
   apps/EarshotCore --filter TranscriptFixtureTests`: it fails; restore.
   Change `MeetingAudio.extensions` to FLAC first: `wavWinsWhenBothExist`
   fails; restore. Replace `AtomicFile.write`'s body with a plain
   `data.write(to: url)`: `replacesByRename` and the `MeetingFolderTests`
   atomic tests fail; restore.
8. `grep -rn 'import ' apps/EarshotCore/Sources`: only `Foundation` and
   `FoundationNetworking`. `head -1 apps/EarshotCore/Package.swift`:
   `// swift-tools-version: 6.0`.
9. `grep -rn 'Date()\|TimeZone.current\|print(' apps/EarshotCore/Sources`: no
   new hits in this step's files.
10. `git status --porcelain` after the step: changes only under
    `apps/EarshotCore/`, `tests/fixtures/meeting-folder/`, `tests/test_python.py`,
    `apps/DESIGN.md` and `apps/steps/`. Nothing under `bin/`, `python/`,
    `etc/`, `install.sh`, `.github/`; `tests/fixtures/harmonize.json` and
    `tests/test_bash.sh` unchanged.
11. Privacy: `grep -rnE 'https?://' tests/fixtures/meeting-folder apps/EarshotCore/Sources`
    shows only `earmark.example.invalid` if anything; names in fixtures are
    `Alex` or labels; no token-like strings.

CI:

- `test` job (Ubuntu and macOS): runs `tests/test_python.py`. On macOS the slug
  and heredoc tests run against BSD `tr` and `sed`; a slug mismatch there means
  a title in the table differs between GNU and BSD `tr` and must be replaced,
  not the expected value edited.
- `core` job (`swift:6.0.3` container): the Swift tests, reading
  `tests/fixtures/` from the checkout.
- `apple` job (`macos-26`): `check-apple.sh` runs the package tests with
  Xcode's compiler, proving `rename`/`errno` through Foundation on Darwin, the
  hard-link check on APFS, and the same byte comparisons.

Device checks: none in this step. Steps 11 and 13 check that a file renamed
into a meeting folder on the iPhone is excluded from backup and has the
folder's protection class.

## 8. Deviations

- **Audio is looked up `.wav` first, not FLAC first.** The brief's acceptance
  says "FLAC first"; its goal says "exactly as the CLI does", and
  `find_audio` tries `.wav` first. Both files exist only after an interrupted
  `earshot clean`, where ffmpeg was still writing the `.flac` in place, so the
  `.wav` is the complete one. Matching the CLI also keeps the request key the
  same file name the CLI hashed, so the apps resume the CLI's job. The apps
  themselves only write FLAC, so for their own meetings the order never
  matters. Recorded in DESIGN 4.2.
- **The slug is capped at 200 characters** and **a taken folder name gets a
  numeric suffix.** The CLI has neither: a long title makes its `mkdir` fail,
  and two recordings in the same second share a folder. Both only change
  names the CLI cannot produce or would corrupt. Recorded in DESIGN 4.2.
- **The apps write `meeting.json` strings with full JSON escaping.** The CLI
  escapes only the title; a device name with a quote gives it invalid JSON. For
  every value the CLI handles, the bytes are identical (tested).
- **Fixture files beyond the brief's list.** `meeting.json` fixtures come from
  the real heredoc, and summary-input and notes fixtures from the real
  `summarize.py`, so those criteria are pinned from both sides too. The brief
  names `tests/fixtures/` and `tests/test_python.py`; nothing else outside
  `apps/` changes.
- **A JSON parser and writer in EarshotCore.** Foundation's encoders cannot
  give the CLI's bytes or keep unknown fields in order (section 2). The parser
  is strict and depth-limited because step 07 will feed it untrusted bundles.
- **Assembly and summary input are in this step.** Steps 02 to 04 left
  "speaker labels, segment text stripping and building the summary input from
  a transcript" to step 05; steps 08, 14 and 20 store results through it.
- **`apps/DESIGN.md` 4.2** gains the lookup order and a "Formats" list (folder
  name, `meeting.json` fields, JSON layout, atomic writes and what that means
  for per-file attributes). Contract clarifications; no operator decision
  changes.

## 9. Out of scope

- Listing meetings, pending, search, `.earshot-ignore` marking, skipping
  unreadable folders, the 2000-meeting scan bound: step 06 (it uses
  `MeetingFolder`, `MeetingRecord.durationSeconds`, `MeetingFolderName`,
  `TranscriptDocument(data:)` and `TranscriptDocument.timestamp`).
- The meeting bundle, known-file list and import validation: step 07 (it can
  reuse `JSONText.parse` with its depth limit, and
  `MeetingFolderName.withCollisionSuffix` for "import under a new name").
- Two-channel `/v1/calls` results and their `channels` and `harmonize` blocks:
  step 08 (it fills `TranscriptChannels` and `localSkips` from earmark's answer).
- Settings (name, default context): step 09. The apps pass the name to
  `SpeakerLabel` and the context to `MeetingsRoot`.
- Backup exclusion and data protection on the iPhone's meeting folders: steps
  11 and 13, which must set them on the folder (DESIGN 4.2).
- Writing `meeting.json` at the start of a recording and updating it at stop,
  and the iPhone's folder layout: steps 13 and 19.
- Renaming a meeting (title in `meeting.json`, folder name): steps 15 and 21.
- Converting `.wav` for upload: step 22.
- Harmonizing channels locally: not done by the apps (DESIGN 2.12).

## Operator answers (2026-11-30)

- **Audio lookup order:** `.wav` first, then `.flac`, exactly as the CLI's
  `find_audio` does. The operator approved this deviation from the brief's
  "FLAC first". Keep `MeetingAudio.extensions = ["wav", "flac"]` and the
  `wavWinsWhenBothExist` test as planned.
