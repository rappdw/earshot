# Step 06: Library queries: list, pending, search

No operator decision is needed. One acceptance line is not followed to the
letter: a meeting whose `meeting.json` cannot be read is reported **and still
listed**, instead of skipped, because the CLI lists it and pending must still
offer it (section 8). `apps/DESIGN.md` gains section 4.6, "Library queries",
which writes down the rules this step implements (section 8).

## 1. Outcome

EarshotCore answers the three questions the library screens ask, with the
rules of `python/meetings.py`:

- **List.** `MeetingLibrary.scan()` walks each meetings folder (its own
  entries, `business/`, `personal/`, one level deep), and returns one
  `LibraryEntry` per meeting, newest first, with title, date, mode, duration,
  context, whether it has a transcript and notes, its audio files and their
  total size, the ignore mark and whether job state files exist. Anything that
  is not a meeting or cannot be read comes back in a `problems` list. Nothing
  in a scan throws except cancellation.
- **Pending.** `LibraryPending.select(...)` picks, from a scan, the meetings
  with channel audio and no transcript, leaving out ignored ones unless asked
  and leaving out recordings still in progress, and says how many ignored ones
  it hid. `MeetingFolder.markIgnored()` and `clearIgnored()` write and remove
  `.earshot-ignore`.
- **Search.** `LibrarySearch.search(...)` finds a case-insensitive phrase in
  every meeting's `transcript.json` segments and `notes.md` lines, and returns
  per meeting the matching line, its speaker and timestamp (transcript), its
  line number (notes), and the neighbouring lines.

A small `AudioHeader` reads a FLAC or WAV file's length from its header, so
an old CLI meeting without `duration_sec` still shows a length (the CLI asks
`ffprobe`). A scan of 2000 synthetic meetings is bounded at 5 seconds in a
debug build (measured: about 0.3 s here), and the list never parses a
transcript.

Everything is synchronous, value-typed and `Sendable`; the app layer calls it
off the main actor. No logging, no `Date()`, no `TimeZone.current`: callers
pass `now` (from the injected `Clock`) and the time zone.

## 2. Findings

Toolchain: `Swift version 6.0.3` on aarch64 Linux. Probes were built in the
scratchpad as a package depending on `apps/EarshotCore` by path, debug and
release. Nothing in the repo was touched by the probes.

**Python reference (`python/meetings.py`, `bin/earshot`), read.**

- Roots: `export_meeting_roots` (`bin/earshot` line 409) exports
  `EARSHOT_ROOTS` as the meetings folder, then `business`, then `personal`,
  each only if it is a directory. `roots()` drops duplicates.
- `meetings()`: for each root, `os.listdir`, keep `d` when `os.path.isdir(d)`
  (follows symlinks), not seen before, and `is_meeting(d)`; sort all by
  basename, descending. The top-level root's `business`/`personal` children
  are not meetings (no `meeting.json`), so the CLI passes over them silently.
  Hidden folders are not special-cased by the CLI.
- `is_meeting`: any of `meeting.json`, `transcript.json`, `far_remote.wav`,
  `far_remote.flac` is a file (`os.path.isfile`, follows symlinks).
- `cmd_list`: context is the basename of the root it was found under; audio
  is `audio_files(d)`: `far_remote`, `near_me`, `monitor_stereo` each with
  `.wav` then `.flac`, every one that is a file; size is their sum; transcript
  shown when `load_transcript` parses to something truthy; notes when
  `notes.md` is a file. It does not read `meeting.json`.
- `pending_meetings(now, include_ignored)`:
  1. skip when `transcript.json` is a file (not parsed);
  2. `channel_audio(d)`: `far_remote`/`near_me` with `.wav`/`.flac`, files of
     at least `MIN_AUDIO_BYTES = 1024`; skip when none;
  3. `ignored` = `.earshot-ignore` is a file; skip when ignored and not asked;
  4. `meeting.json` read with any exception giving `{}`; when it does **not
     exist** and `now - max(mtime of channel audio) < IN_PROGRESS_SECS = 600`,
     skip ("likely still recording");
  5. duration = `duration_sec` when an int or float, else the max of
     non-zero `ffprobe` durations of the channel audio, else `None`;
  6. mode = `meta.get("mode") or "call"`; bytes = sum of channel audio sizes.
  `cmd_pending` also reports how many ignored meetings were hidden.
- Ignore marker: `earshot pending` → ignore runs `: > "${d}/.earshot-ignore"`
  (an empty file). Undo is deleting the file. Nothing else reads or writes it.
- `cmd_grep`: regex, `re.IGNORECASE`, over `transcript.json` segments' `text`
  only (not notes), printing `<folder> [fmt_ts(start)] <speaker or ?>: <text
  stripped>`, capped at 50 hits unless `--all`. No neighbouring lines.
- In-progress detail that matters for the apps: the CLI writes `meeting.json`
  only when a recording stops, so "no `meeting.json`" meant "maybe still
  recording". Step 05 leaves the apps free to write `meeting.json` at the
  start (steps 13 and 19), with `ended_at` null until stop. The rule therefore
  also treats a readable record without `ended_at` as possibly in progress,
  and takes an explicit set of folders the app knows it is recording into.

**Existing EarshotCore (step 05), read.** `MeetingFolder` (`readRecord`,
`readTranscript`, file-name constants including `ignoreMarkerFileName`),
`MeetingsRoot` (`folder(for:)`), `MeetingRecord` (`title`, `mode`,
`startedAt`, `endedAtText`, `durationSeconds`), `MeetingFolderName(parsing:)`
and `date(in:)`, `MeetingAudio`, `TranscriptDocument(data:)` and
`timestamp(_:)`, `PythonText.strip` and `universalNewlines` (internal),
`AtomicFile.write`, `MeetingJobStateFile.transcriptionFileName` and
`.summaryFileName`. `MeetingFolderError.unreadable(file:reason:)` reasons
never hold file content. All are reused; none changes.

**Swift and Foundation on Linux, probed.**

- Scan cost (debug build, 2000 folders each with `meeting.json`, a 2 KB
  `far_remote.flac`, `transcript.json`, `notes.md`): listing each folder once
  with `contentsOfDirectory(atPath:)`, `fileExists(atPath:isDirectory:)` on the
  names present, `attributesOfItem` on each audio file, `readRecord()` and
  `MeetingFolderName(parsing:)`: **0.27 s**. Creating the 2000 folders: 0.22 s.
- Search cost: `MeetingFolder.readTranscript()` over 2000 transcripts of 300
  segments (38 KB each, 76 MB) takes 5.3 s debug, 1.4 s release; matching
  600 000 segments with `lowercased()` + `firstRange(of:)` 0.6 s. So the
  search scale test uses smaller transcripts (section 6), and search is
  cancellable between meetings.
- Matching semantics, probed: `"cafe\u{301}".lowercased().firstRange(of:
  "caf\u{E9}")` finds it (Character comparison is canonical equivalence);
  `"cafe\u{301}".firstRange(of: "cafe")` does not (a base letter does not
  match its accented form); `"hi 👍🏽".contains("👍")` is false (grapheme
  clusters). `"STRASSE".lowercased()` is `strasse`, so it does not match
  `straße` with `lowercased()`, while Foundation's
  `range(of:options:.caseInsensitive)` does match it. Foundation's matching
  is a platform library whose results could differ between Linux and Apple;
  the stdlib's `lowercased()` and `Character` equality are the same code on
  both. **Use the stdlib, not `range(of:options:)` or `localizedStandardContains`.**
  EarshotCore's tests also run on macOS (`check-apple.sh` runs `swift test`
  on the package first), so the pinned cases are checked on both.
- `attributesOfItem(atPath:)` does **not** follow a symlink (a link to a 5000
  byte file reports 52); `URL.resourceValues(.fileSizeKey)` does not follow it
  on Linux either. `attributesOfItem(atPath: url.resolvingSymlinksInPath().path)`
  gives 5000. Python's `getsize`/`getmtime` follow links, so resolve first.
- `FileManager.setAttributes([.modificationDate: date], ofItemAtPath:)` sets
  the mtime exactly (fractional seconds kept); tests use it instead of
  waiting. `attributes[.size]` is an `NSNumber`; read with
  `(x as? NSNumber)?.int64Value`.
- `contentsOfDirectory` on an unreadable folder throws `CocoaError` 257.
  **Dead end for tests:** CI's Linux job runs in the `swift:6.0.3` container,
  likely as root, where `chmod 000` does not stop reading. Tests make a
  location unreadable by pointing it at a missing path or a regular file, and
  make a `meeting.json` unreadable by its content, never by permissions.
- `contentsOfDirectory(atPath:)` returns hidden names; skip names starting
  with `.` explicitly (do not rely on `.skipsHiddenFiles`, which takes URLs and
  differs in what it treats as hidden on Apple).
- `FileHandle(forReadingFrom:)`, `seek(toOffset:)`, `read(upToCount:)` and
  `offset()` work on Linux (read 1048 of 2048 bytes after seeking to 1000).
- `ContinuousClock().measure { }` is available in Swift 6.0 on Linux and on
  Apple; it is used only to bound the scale tests, never in sources.

**FLAC and WAV headers.** FLAC, per RFC 9639 (fetched from
rfc-editor.org): the stream starts with `fLaC`; the first metadata block MUST
be STREAMINFO (4-byte header: 1 bit last-block flag, 7 bits type 0, 24-bit
big-endian length 34). STREAMINFO body: min block 16 bits, max block 16, min
frame 24, max frame 24, **sample rate 20 bits**, channels-1 3, bits-1 5,
**total samples 36 bits (0 = unknown)**, MD5 128. So in the file: sample rate
is bytes 18, 19 and the top 4 bits of 20; total samples are the low 4 bits of
byte 21 and bytes 22 to 25. WAV (RIFF): `RIFF`, 32-bit little-endian size,
`WAVE`, then chunks of 4-byte id, 32-bit LE size, body padded to an even
length; `fmt ` body bytes 8 to 11 are the byte rate; `data` size is the audio
length. A recording killed mid-write can leave the `data` size 0 or
`0xFFFFFFFF`; `ffprobe` then estimates from the file size, and so does this
plan. No `ffmpeg` exists in the sandbox, so test headers are built by hand
from these layouts; there is no FLAC encoder to cross-check against.

**Not checkable here.** Scan speed on APFS and on an iPhone, and on a meetings
folder reached through a security-scoped bookmark: the operator sees it at
the milestone (section 7).

## 3. Files

Create, in `apps/EarshotCore/Sources/EarshotCore/`:

| File | Purpose |
|---|---|
| `AudioHeader.swift` | `AudioHeader.durationSeconds(of:)`: FLAC STREAMINFO and WAV header length, reading at most a few KB. |
| `LibraryEntry.swift` | `LibraryEntry`, `LibraryAudioFile`, `LibraryProblem`, `LibraryLocation`. |
| `MeetingLibrary.swift` | `MeetingLibrary`: locations of each root, the scan, ordering, the "is a meeting" rule. |
| `LibraryPending.swift` | `PendingMeeting`, `PendingList`, `LibraryPending.select`. |
| `MeetingIgnoreMarker.swift` | `MeetingFolder` extension: `isIgnored`, `markIgnored()`, `clearIgnored()`. |
| `SearchQuery.swift` | `SearchQuery`: normalising and matching one line. |
| `LibrarySearch.swift` | `SearchSource`, `SearchLine`, `SearchHit`, `MeetingSearchResult`, `LibrarySearchResults`, `LibrarySearch.search`, notes line splitting. |

Create, in `apps/EarshotCore/Tests/EarshotCoreTests/`:

| File | Purpose |
|---|---|
| `Support/LibraryFixtures.swift` | Builds meeting folders in a temporary directory (section 6), and hand-made FLAC and WAV headers. |
| `AudioHeaderTests.swift` | Header lengths and refusals. |
| `LibraryScanTests.swift` | List: fields, roots, ordering, problems. |
| `LibraryPendingTests.swift` | Pending rules. |
| `MeetingIgnoreMarkerTests.swift` | Marking and unmarking. |
| `SearchQueryTests.swift` | Matching semantics. |
| `LibrarySearchTests.swift` | Search results, neighbours, notes footer, problems, limit, cancellation. |
| `LibraryScaleTests.swift` | 2000-meeting scan and search bounds; list does not parse transcripts. |

Change:

| File | Change |
|---|---|
| `apps/DESIGN.md` | New 4.6 "Library queries" (done by the planner; section 8). |

No change to `Package.swift`, the `Makefile`, `apps/ci/`, any existing source
or test, `bin/`, `python/`, `tests/`, `etc/`, `install.sh` or
`.github/`. No new fake: the library reads real files in temporary folders,
and `now` is a parameter. No host action.

## 4. Interfaces

All public types are `Sendable` and `Equatable`. Nothing reads the clock or
the current time zone.

### 4.1 AudioHeader.swift

```swift
public enum AudioHeader {
    /// Length in seconds from the file's header, or nil when the file is not
    /// a FLAC or WAV this reader understands, or the header does not say.
    /// Never reads the audio data: at most 64 KB of the file in all.
    /// Symlinks are followed.
    public static func durationSeconds(of url: URL) -> Double?
}
```

Rules (decide by the first four bytes, not the extension):

- **FLAC** (`fLaC`): need at least 42 bytes. Byte 4's low 7 bits must be 0
  (STREAMINFO) and bytes 5 to 7 must be 34; else nil. Sample rate
  `(b18 << 12) | (b19 << 4) | (b20 >> 4)`; total samples
  `((b21 & 0x0F) << 32) | b22 << 24 | b23 << 16 | b24 << 8 | b25`.
  nil when either is 0. Duration = total / rate.
- **WAV** (`RIFF` and bytes 8 to 11 `WAVE`): walk chunks from offset 12, at
  most 64 chunks, never reading a chunk body except `fmt ` (first 16 bytes).
  Byte rate from `fmt ` (LE u32 at body offset 8); nil if 0 or if `data`
  comes before `fmt `. At `data`: body offset `o`, declared size `s`. Let
  `available = fileSize - o`. Use `s` unless `s == 0`, `s == 0xFFFFFFFF` or
  `s > available`, in which case use `available`. Duration = size / byteRate;
  nil when that size is 0 or negative. A chunk whose declared size runs past
  the end before `data` is found gives nil. Odd sizes skip one pad byte.
- Anything else (`RF64`, `RIFX`, `OggS`, short or unreadable files) gives nil.

### 4.2 LibraryEntry.swift

```swift
/// One folder the library scans, with the context its meetings get.
public struct LibraryLocation: Sendable, Equatable {
    public let url: URL
    public let context: MeetingContext?
    /// True for a meetings folder's own entries: its business/ and personal/
    /// subfolders are passed over there, because they are scanned as locations.
    public let isRoot: Bool
    public init(url: URL, context: MeetingContext?, isRoot: Bool)
}

public struct LibraryAudioFile: Sendable, Equatable {
    public let url: URL
    /// "far_remote", "near_me" or "monitor_stereo".
    public let baseName: String
    /// "wav" or "flac".
    public let fileExtension: String
    public let bytes: Int64
    /// Content modification time, symlinks followed; nil when unknown.
    public let modifiedAt: Date?
    public init(url: URL, baseName: String, fileExtension: String, bytes: Int64, modifiedAt: Date?)
    /// far_remote or near_me, as channel_audio counts them.
    public var isChannelAudio: Bool { get }
}

public struct LibraryEntry: Sendable, Equatable, Identifiable {
    public let folder: MeetingFolder
    public let context: MeetingContext?
    /// meeting.json title stripped of Python whitespace; nil when missing,
    /// empty, not a string, or the record is unreadable. The UI falls back to
    /// the folder name.
    public let title: String?
    /// meeting.json started_at, else the folder name's stamp in the scan's
    /// time zone, else nil.
    public let startedAt: Date?
    /// nil when there is no readable meeting.json. A readable one with no
    /// mode or an empty one gives .call (MeetingRecord.mode).
    public let mode: MeetingMode?
    /// duration_sec when it is a finite number >= 0, else the longest
    /// AudioHeader duration among channel audio files of >= 1024 bytes
    /// (zero and nil ignored), else nil.
    public let durationSeconds: Double?
    public let hasRecord: Bool           // meeting.json is a file (readable or not)
    /// meeting.json's ended_at is a non-empty string. False when there is no
    /// readable record.
    public let hasEnded: Bool
    /// Set when meeting.json exists and cannot be used. Never holds content.
    public let recordProblem: MeetingFolderError?
    public let hasTranscript: Bool       // transcript.json is a file (not parsed)
    public let hasNotes: Bool            // notes.md is a file
    /// far_remote, near_me, monitor_stereo, each .wav then .flac, every one
    /// that is a file (audio_files in meetings.py), in that order.
    public let audioFiles: [LibraryAudioFile]
    public let isIgnored: Bool           // .earshot-ignore is a file
    public let hasTranscriptionJob: Bool // .earmark.json is a file
    public let hasSummaryJob: Bool       // .earmark-summary.json is a file

    public init(folder: MeetingFolder, context: MeetingContext?, title: String?, startedAt: Date?,
                mode: MeetingMode?, durationSeconds: Double?, hasRecord: Bool, hasEnded: Bool,
                recordProblem: MeetingFolderError?, hasTranscript: Bool, hasNotes: Bool,
                audioFiles: [LibraryAudioFile], isIgnored: Bool,
                hasTranscriptionJob: Bool, hasSummaryJob: Bool)

    /// The folder's standardized path.
    public var id: String { get }
    /// Sum of every audio file's bytes (the CLI list's size column).
    public var audioBytes: Int64 { get }
    /// Channel audio files of at least LibraryPending.minimumAudioBytes.
    public var usableChannelAudio: [LibraryAudioFile] { get }
    public var hasAudio: Bool { get }    // any channel audio file, any size
}

public struct LibraryProblem: Sendable, Equatable, CustomStringConvertible {
    public enum Kind: Sendable, Equatable {
        /// A location that is missing, is not a folder, or cannot be listed.
        /// Only reported for a meetings folder itself, or for a business/ or
        /// personal/ that exists and cannot be listed.
        case locationUnreadable
        /// A folder in a location with none of the files that make a meeting.
        case notAMeeting
        /// A file in a meeting that cannot be used. `reason` never holds content.
        case unreadable(file: String, reason: String)
    }
    public let url: URL
    public let kind: Kind
    public init(url: URL, kind: Kind)
    /// "<folder name>: not a meeting folder", "<folder name>: <file> cannot be
    /// used: <reason>", "<path>: cannot be read". No file content.
    public var description: String { get }
}
```

### 4.3 MeetingLibrary.swift

```swift
public struct MeetingLibrary: Sendable {
    public let roots: [MeetingsRoot]
    public let timeZone: TimeZone        // for dates in folder names
    public init(roots: [MeetingsRoot], timeZone: TimeZone)

    /// For each root in order: (root.url, nil, isRoot: true),
    /// (root/business, .business, false), (root/personal, .personal, false).
    public var locations: [LibraryLocation] { get }

    /// `isCancelled` is asked before each location and each folder; when it
    /// says true the scan throws CancellationError. Nothing else throws.
    public func scan(isCancelled: () -> Bool = { Task.isCancelled }) throws -> LibraryScan

    /// The entry for one folder, as a scan would make it (for refreshing one
    /// row when the app sees a change). nil, with the problem, when it is
    /// not a meeting or not a folder.
    public func entry(for folder: URL, context: MeetingContext?) -> (LibraryEntry?, LibraryProblem?)

    /// The "is a meeting" rule of meetings.py.
    public static let meetingMarkerFiles = ["meeting.json", "transcript.json",
                                            "far_remote.wav", "far_remote.flac"]
    /// The order a scan returns: startedAt descending (nil last), then folder
    /// name descending (compared by Unicode scalars), then path.
    public static func newestFirst(_ a: LibraryEntry, _ b: LibraryEntry) -> Bool
}

public struct LibraryScan: Sendable, Equatable {
    public let entries: [LibraryEntry]   // newest first
    public let problems: [LibraryProblem] // in the order found
    public init(entries: [LibraryEntry], problems: [LibraryProblem])
}
```

### 4.4 LibraryPending.swift

```swift
public struct PendingMeeting: Sendable, Equatable {
    public let entry: LibraryEntry
    /// usableChannelAudio of the entry.
    public let audio: [LibraryAudioFile]
    public let audioBytes: Int64         // sum over `audio`
    public let durationSeconds: Double?  // entry.durationSeconds
    public let mode: MeetingMode         // entry.mode ?? .call
    public let isIgnored: Bool
}

public struct PendingList: Sendable, Equatable {
    public let meetings: [PendingMeeting]        // in the scan's order
    /// Ignored meetings left out (0 when includeIgnored).
    public let hiddenIgnoredCount: Int
}

public enum LibraryPending {
    public static let minimumAudioBytes: Int64 = 1024   // MIN_AUDIO_BYTES
    public static let inProgressSeconds: TimeInterval = 600  // IN_PROGRESS_SECS

    public static func select(from entries: [LibraryEntry], now: Date,
                              includeIgnored: Bool = false,
                              recording: Set<String> = []) -> PendingList
    /// True when the entry is in `recording` (by LibraryEntry.id), or has no
    /// readable finished record (no meeting.json, or a readable one whose
    /// ended_at is not a non-empty string) and its newest usable channel
    /// audio was modified less than inProgressSeconds before `now`.
    public static func isStillRecording(_ entry: LibraryEntry, now: Date,
                                        recording: Set<String>) -> Bool
}
```

### 4.5 MeetingIgnoreMarker.swift

```swift
extension MeetingFolder {
    /// .earshot-ignore is a file (symlinks followed). A folder of that name does not count.
    public var isIgnored: Bool { get }
    /// Writes an empty .earshot-ignore (atomic). Idempotent. Throws when the
    /// folder does not exist or cannot be written.
    public func markIgnored() throws
    /// Removes .earshot-ignore when it is a file. No-op when absent or when
    /// the name is a folder. Throws only when removal fails.
    public func clearIgnored() throws
}
```

### 4.6 SearchQuery.swift

```swift
public struct SearchQuery: Sendable, Equatable {
    /// The query as the user typed it, stripped of Python whitespace.
    public let text: String
    /// nil when `raw` is empty or only whitespace.
    public init?(_ raw: String)
    /// True when `line.lowercased()` contains `text.lowercased()` as a run of
    /// Characters (stdlib `firstRange(of:)`; canonical equivalence; no regex,
    /// no locale, no Foundation string search).
    public func matches(_ line: String) -> Bool
}
```

The folded query is computed once in `init`, not per call.

### 4.7 LibrarySearch.swift

```swift
public enum SearchSource: String, Sendable, Equatable { case transcript, notes }

public struct SearchLine: Sendable, Equatable {
    /// transcript: index into transcript.json's segments (0-based, counting
    /// every segment, empty ones included). notes: 1-based line number in notes.md.
    public let index: Int
    /// Stripped of Python whitespace. A segment may hold inner newlines.
    public let text: String
    public let speaker: String?          // transcript only ("?" when absent, as read)
    public let start: Double?            // transcript only
    /// transcript: TranscriptDocument.timestamp(start) ("00:00:00" when nil,
    /// as fmt_ts does); notes: nil.
    public let timestamp: String?
}

public struct SearchHit: Sendable, Equatable {
    public let source: SearchSource
    public let line: SearchLine
    public let before: [SearchLine]      // oldest first, at most contextLines
    public let after: [SearchLine]       // at most contextLines
}

public struct MeetingSearchResult: Sendable, Equatable {
    public let entry: LibraryEntry
    public let hits: [SearchHit]         // transcript hits in order, then notes hits
}

public struct LibrarySearchResults: Sendable, Equatable {
    public let query: SearchQuery?
    public let results: [MeetingSearchResult]   // entries' order; meetings with no hit left out
    public let problems: [LibraryProblem]
    public let hitCount: Int
    /// The limit was reached; later meetings were not searched.
    public let truncated: Bool
}

public enum LibrarySearch {
    public static let defaultLimit = 500
    public static let defaultContextLines = 1

    public static func search(_ query: String, in entries: [LibraryEntry],
                              contextLines: Int = defaultContextLines,
                              limit: Int = defaultLimit,
                              isCancelled: () -> Bool = { Task.isCancelled }) throws -> LibrarySearchResults

    /// notes.md's searchable lines: (1-based line number, stripped text),
    /// blank lines and the generated-by footer left out.
    public static func notesLines(_ text: String) -> [(number: Int, text: String)]
}

extension MeetingLibrary {
    /// scan() then LibrarySearch.search over its entries; the scan's problems
    /// come first in the result's problems.
    public func search(_ query: String, contextLines: Int = LibrarySearch.defaultContextLines,
                       limit: Int = LibrarySearch.defaultLimit,
                       isCancelled: () -> Bool = { Task.isCancelled }) throws -> LibrarySearchResults
}
```

`isCancelled` is a non-escaping closure parameter so tests can cancel
deterministically after N calls; the default reads the calling task.

## 5. Behaviour and edge cases

**Locations and the scan.**
- Locations are scanned in `locations` order. A meetings folder that is
  missing, is a file, or cannot be listed gives one `locationUnreadable`
  problem and the scan goes on. A missing `business/` or `personal/` is
  normal and silent; one that exists and cannot be listed (or is a file) is a
  `locationUnreadable` problem.
- Entries of a location: `contentsOfDirectory(atPath:)`, names sorted (by
  Unicode scalars) so problems come in a stable order. Skip silently: names
  starting with `.`; anything that is not a directory after following
  symlinks; in a root location, the names `business` and `personal`.
- Duplicate folders (same standardized path, reached from two roots) are
  kept once, the first time seen, with that location's context.
- A folder is a meeting when one of `meetingMarkerFiles` is a file (follow
  symlinks; a directory of that name does not count). Otherwise a
  `notAMeeting` problem. A folder that disappears between listing and
  inspection is passed over silently.
- Per meeting folder, list its names once and test only names present: for
  each one, "is a file" via `fileExists(atPath:isDirectory:)`. Audio sizes and
  mtimes via `attributesOfItem(atPath: url.resolvingSymlinksInPath().path)`;
  a file whose attributes cannot be read counts with 0 bytes and nil mtime.
- `meeting.json`: `MeetingFolder.readRecord()`. On a throw, keep the entry,
  set `recordProblem` to the `MeetingFolderError`, add an `unreadable`
  problem with the same file and reason, and use no record (title, mode nil;
  `hasEnded` false; date from the folder name). Any other error type thrown
  becomes `unreadable(file: "meeting.json", reason: "it could not be read")`.
- **The scan never opens `transcript.json` or `notes.md`.** `hasTranscript`
  is "is a file", as pending in the CLI uses it. A corrupt transcript is
  reported by search, not by the list.
- `startedAt`: `record.startedAt` (parses both offset forms), else
  `parsedName?.date(in: timeZone)`. A folder name like `notes-old` with no
  record has nil and sorts last.
- `durationSeconds`: `record.durationSeconds` when finite and `>= 0`; else
  max of `AudioHeader.durationSeconds` over `usableChannelAudio` ignoring nil
  and 0; else nil. Headers are only read when the record does not give a
  duration, so a scan of app-made meetings reads no audio.
- Order: `newestFirst`. Folder names compare by Unicode scalars, not
  `String <` (which is canonical-equivalence based and could tie distinct
  names).

**Pending.**
- Selected when: `!hasTranscript`, `usableChannelAudio` non-empty, not still
  recording, and (`!isIgnored` or `includeIgnored`). The ignored count counts
  meetings that pass every other test and are ignored; it is 0 when
  `includeIgnored`.
- Still recording: `recording.contains(entry.id)` always wins. Otherwise
  only an unfinished entry can be recording, where
  `unfinished = !entry.hasRecord || (entry.recordProblem == nil && !entry.hasEnded)`.
  An unreadable `meeting.json` counts as finished (the CLI checks only for
  the file's absence). Then `now - newest mtime < 600` (strict, so exactly
  600 seconds old is pending). Files with nil mtime are ignored; if none has
  an mtime, not recording. A future mtime counts as recent (as the CLI).
- A meeting with `.earmark.json` is still pending (a transcription job may be
  running or crashed); the UI shows `entry.hasTranscriptionJob`.
- `mode` is `entry.mode ?? .call`, matching `meta.get("mode") or "call"`.

**Ignore marker.** `markIgnored` uses `AtomicFile.write(Data(), to:)` so a
rename makes the marker and the meeting folder's protection applies (DESIGN
4.2). `clearIgnored` uses `removeItem` only after checking it is a file.
Neither touches anything else in the folder.

**Search.**
- `SearchQuery(raw)` nil gives empty results with no problems and reads
  nothing. No regex, no wildcards; the phrase is matched as typed, inner
  spaces included.
- For each entry in order, check `isCancelled()` first. Then:
  - Transcript: `entry.folder.readTranscript()`. nil (no file) is skipped. A
    throw adds an `unreadable` problem for `transcript.json` and goes on to
    notes. Searchable lines are segments whose stripped text is non-empty,
    keeping each segment's index; neighbours are the adjacent searchable
    lines. The search reads `transcript.json` only, as `earshot grep` does;
    a meeting with only `transcript.md` has no transcript hits.
  - Notes: `notes.md` when it is a file; bytes must be UTF-8
    (`String(data:encoding:.utf8)`), else an `unreadable` problem with reason
    "it is not valid UTF-8". Split with `PythonText.universalNewlines` then on
    `\n`; line numbers count every line, from 1; lines that strip to empty are
    not searchable and not neighbours; text is stripped.
  - **Footer:** when the last two searchable lines are exactly `---` and a
    line starting with `_generated by earshot (`, both are dropped. So a query
    for "earshot" or "earmark" does not hit every meeting's footer, while a
    `---` inside the notes body is kept.
- A hit's `before` and `after` hold up to `contextLines` searchable lines from
  the same source (a negative value is treated as 0). Neighbours may
  themselves be hits; each hit is listed once with its own neighbours.
- `limit`: hits are counted across all meetings; when the count reaches
  `limit` the search stops after that hit, sets `truncated`, and the last
  meeting's result holds the hits found so far. `limit <= 0` means no limit.
- Hit text is the stored text, never interpreted. Results and problems carry
  no other file content.

**Privacy.** No logging anywhere in these files. Problem descriptions hold
folder names, file names and parser positions only. Test data uses neutral
words and `Alex`.

## 6. Tests

Swift Testing, in `EarshotCoreTests`. Every test builds its folders in
`RepoFiles.temporaryDirectory()` and removes it. No network, no waiting:
`now` is a fixed `Date`, mtimes are set with `setAttributes`, zones are
`TimeZone(secondsFromGMT:)`. Cancellation uses a counting closure. No new fake.

`Support/LibraryFixtures.swift`:

```swift
enum LibraryFixtures {
    /// A meeting folder under `parent` named `name`, with the given files.
    /// `record` is written as given (Data, so invalid content is possible).
    static func meeting(_ name: String, in parent: URL, record: Data? = nil,
                        files: [String: Data] = [:], modifiedAt: [String: Date] = [:]) throws -> URL
    static func record(title: String?, mode: String? = "call", startedAt: String?,
                       endedAt: String?, durationSec: Double?) -> Data   // CLI field names
    static func flacHeader(sampleRate: Int, totalSamples: UInt64, padTo: Int = 0) -> Data
    static func wav(byteRate: Int, dataBytes: Int, declaredDataSize: UInt32? = nil,
                    extraChunkBefore: (id: String, size: Int)? = nil) -> Data
    static func audio(bytes: Int) -> Data          // zeros, for size-only cases
}
```

| Acceptance criterion | Tests |
|---|---|
| List: every meeting under the roots, newest first, with title, date, mode, duration, context, transcript and notes flags, audio size | `LibraryScanTests.findsMeetingsInRootBusinessAndPersonal` (one in each location; contexts nil, `.business`, `.personal`; the `business`/`personal` folders themselves are not entries and not problems). `.fieldsFromCLIRecord` (copies `tests/fixtures/meeting-folder/cli/call/meeting.json`: title `Weekly "sync" \ plan2`, startedAt 2026-11-28T08:00:00Z, mode `.call`, duration 2712). `.titleStrippedAndEmptyIsNil` (`"  Plan  "` gives `Plan`; `""` and `"  "` give nil; a number gives nil). `.dateFallsBackToFolderName` (no record, folder `2026-11-28_090000_x`, zone +01:00 gives 08:00Z; unparseable name gives nil). `.modeNilWithoutRecordAndCallWhenMissing`. `.flagsFromFiles` (`transcript.json`, `notes.md`, `.earmark.json`, `.earmark-summary.json`, `.earshot-ignore` each toggles only its flag; a directory named `notes.md` does not count). `.audioFilesAndBytesLikeCLIList` (far `.wav` 3000 bytes, far `.flac` 2000, near `.flac` 500, `monitor_stereo.wav` 700: four files in the CLI order, `audioBytes` 6200, `hasAudio` true). `.symlinkedAudioCountsTargetSize`. `.newestFirstAcrossLocations` (five meetings across roots and contexts, dates out of name order; ties broken by name descending; undated last). `.startedAtBeatsFolderName` (record says a later time than the name). `.durationFromHeaderWhenRecordHasNone` (FLAC 16000 Hz, 480000 samples gives 30.0; a WAV beside it giving 45.0 wins as the max; record with `duration_sec` 12 ignores headers). `.duplicateRootsListedOnce`. `.multipleRoots`. `.entryForOneFolder` (matches the scan's entry; a non-meeting gives the problem). |
| Pending: audio and no transcript, ignored excluded unless asked | `LibraryPendingTests.selectsAudioWithoutTranscript` (has transcript.json: out; no audio: out; far `.flac` 2048 bytes: in). `.tinyAudioIsNotAudio` (1023 bytes out, 1024 in; `audioBytes` counts only usable files; `monitor_stereo` never counts). `.nearOnlyAudioCounts`. `.ignoredHiddenAndCounted` (two ignored: out, `hiddenIgnoredCount` 2; with `includeIgnored` both in with `isIgnored` true and count 0). `.ignoredButTranscribedNotCounted`. `.stillRecordingWithoutRecord` (no meeting.json; mtime `now - 599` out, `now - 600` in, `now + 30` out). `.stillRecordingWithUnfinishedRecord` (record with `ended_at` null and recent audio: out; with `ended_at` set: in). `.unreadableRecordCountsAsFinished` (recent audio, record `{`: in, mode `.call`). `.recordingSetAlwaysExcludes` (old audio, finished record, folder in `recording`: out). `.modeAndDuration` (in-person record: `.inPerson`; record with no mode: `.call`; no duration and FLAC header: from header; WAV with data size 0: from file size). `.keepsScanOrder`. `.transcriptionJobStillPending`. |
| Marking and unmarking are provided | `MeetingIgnoreMarkerTests.markWritesEmptyMarker` (file exists, 0 bytes, `isIgnored` true, the meeting's other files byte-identical, no `.tmp-` leftovers). `.markIsIdempotent`. `.clearRemovesMarker`. `.clearWithoutMarkerIsNoOp`. `.markerFolderDoesNotCount` (a directory named `.earshot-ignore`: `isIgnored` false; `clearIgnored` leaves it). `.markMissingFolderThrows`. `.markAffectsPendingAndList` (scan, mark, rescan: pending loses it, list keeps it with `isIgnored`). |
| Search: case-insensitive, over transcripts and notes, returning meeting, matching line, timestamp and neighbours | `SearchQueryTests.caseInsensitive` (`BUDGET` matches `the budget`; `ÉCOLE` matches `école`). `.canonicalEquivalence` (NFC query on NFD text and the reverse). `.baseLetterDoesNotMatchAccented` (`cafe` vs `café` in both forms). `.phraseIsLiteral` (`a.c` does not match `abc`; `(x` matches `(x)`; inner double space must match). `.strippedAndEmptyIsNil` (`""`, `"  \t"`, U+3000 give nil; `" plan "` text is `plan`). `.substringInsideWord`. `LibrarySearchTests.transcriptHitWithTimestampAndNeighbours` (copies `pipeline/call/transcript.json`; query `same START` gives two hits, indexes 2 and 3, speakers `Alex` and `REMOTE`, timestamps `00:00:10`, each with one neighbour before and after, the meeting's entry attached). `.notesHitWithLineNumber` (copies `notes/qwen.md`; `friday` gives line 2 `We agreed on Friday.` with neighbours `## Summary` and `Second line.`, timestamp nil). `.footerIsNotSearched` (`earshot` and `qwen3` give nothing in that file; a notes file with `---` mid-body and a hit next to it keeps `---` as a neighbour). `.emptySegmentsSkippedButIndexesKept` (segment 1 blank: neighbours of segment 2 are 0 and 3; hit index stays 2). `.segmentWithInnerNewline` (`line two` matches the segment `line one\nline two`). `.contextLinesZeroAndLarge` (0 gives none; 5 at the file's start gives fewer before). `.missingStartGivesZeroTimestamp`. `.resultsInEntryOrderTranscriptThenNotes`. `.noQueryReadsNothing` (whitespace query: no results, no problems, even with a corrupt transcript present). |
| A folder that is not a meeting, or has unreadable JSON, is skipped and reported, never fatal | `LibraryScanTests.nonMeetingFolderReported` (folder with only `readme.txt`: `notAMeeting` problem, not an entry; others still listed). `.hiddenAndFilesIgnoredSilently` (`.cache/`, a stray `x.txt`, `business` at the root). `.unreadableRecordListedAndReported` (`{`, `[1]`, invalid UTF-8, a BOM: entry present with `recordProblem`, title nil, date from the name; one `unreadable(file: "meeting.json")` problem each; its `description` contains no byte of the file). `.missingRootReported` (a path that does not exist, and a regular file as root: one `locationUnreadable` each; a second good root still listed; nothing thrown). `.missingContextFolderSilent`. `LibrarySearchTests.corruptTranscriptReportedNotesStillSearched` (`transcript.json` is `{"segments": 5}`: problem for transcript.json, notes hit still returned). `.invalidUTF8NotesReported`. |
| A scan of 2000 synthetic meetings completes within a bound the plan sets | `LibraryScaleTests.scan2000Meetings` (2000 meetings split over `business` and `personal`, each with `meeting.json`, a 2048-byte `far_remote.flac`, `transcript.json`, `notes.md`; every 10th without `duration_sec` and with a real FLAC header; `ContinuousClock().measure` of `scan()` under **5 seconds**; 2000 entries, 0 problems, newest first). `.listDoesNotParseTranscripts` (200 meetings whose `transcript.json` is `{` and `notes.md` invalid UTF-8: no problems, `hasTranscript` and `hasNotes` true). `.search2000Meetings` (2000 meetings, 20 segments and 10 notes lines each, 1 in 100 containing the phrase: `search` under **10 seconds**, exactly the expected hits). Bounds are about 15 to 20 times the sandbox's measurement, for slower CI runners and parallel tests. |

Criteria added by this plan:

| Criterion | Tests |
|---|---|
| Lengths come from FLAC and WAV headers when `meeting.json` has none | `AudioHeaderTests.flacStreamInfo` (44100 Hz, 441000 samples gives 10.0; a 36-bit sample count above 2^32 decodes). `.flacUnknownTotalIsNil`. `.flacWrongFirstBlockIsNil`. `.wavFromDataChunk` (byteRate 32000, 64000 bytes gives 2.0). `.wavSkipsChunkBeforeData` (a `LIST` chunk of odd size 9 with its pad byte). `.wavUnfinalizedUsesFileSize` (declared 0, and `0xFFFFFFFF`, and larger than the file: all from the bytes present). `.wavDataBeforeFmtIsNil`. `.unknownFormatsAreNil` (`RF64`, `OggS`, 10 random bytes, an empty file, a missing file). `.largeFileAnswersFromHeader` (a WAV header declaring 200 MB of data, extended to that size as a sparse file with `FileHandle.truncate(atOffset:)`: 200 MB / byteRate). That only the header is read is checked by reading the source: no read of more than 64 KB in all. |
| Search is cancellable and capped | `LibrarySearchTests.cancelStopsBetweenMeetings` (closure true on its third call: throws `CancellationError`). `LibraryScanTests.cancelStopsScan`. `LibrarySearchTests.limitTruncates` (limit 3 over 5 hits in two meetings: 3 hits, `truncated` true, `hitCount` 3; limit 0 means all). |
| Nothing in EarshotCore reads the clock or zone, or logs | Covered by the existing `SourceImportsTests`; the verifier also greps (section 7). |

## 7. Verification

In the sandbox, from `/home/sandy/dev/earshot`:

1. `make check`: passes. The Swift run lists the new suites, every test
   passed, none skipped.
2. `swift test --package-path apps/EarshotCore --filter 'Library|AudioHeader|SearchQuery|MeetingIgnoreMarker'`:
   all pass. Note the time `LibraryScaleTests` reports; it should be well
   under the bounds.
3. Bites (each makes a named test fail; restore after):
   - Change `LibraryPending.minimumAudioBytes` to 1023: `tinyAudioIsNotAudio`.
   - Change `<` to `<=` in the in-progress check: `stillRecordingWithoutRecord`.
   - Remove the footer drop in `notesLines`: `footerIsNotSearched`.
   - Make `SearchQuery.matches` compare without `lowercased()`: `caseInsensitive`.
   - Make the scan `readTranscript()` for `hasTranscript`:
     `listDoesNotParseTranscripts`.
   - Make an unreadable `meeting.json` skip the folder:
     `unreadableRecordListedAndReported` and `unreadableRecordCountsAsFinished`.
   - Sort by folder name only: `startedAtBeatsFolderName`.
4. `grep -rn 'import ' apps/EarshotCore/Sources`: only `Foundation` and
   `FoundationNetworking`. `head -1 apps/EarshotCore/Package.swift`:
   `// swift-tools-version: 6.0`.
5. `grep -nE 'Date\(\)|TimeZone\.current|print\(|NSLog|Logger|range\(of:|localizedStandardContains|caseInsensitive' apps/EarshotCore/Sources/EarshotCore/{AudioHeader,LibraryEntry,MeetingLibrary,LibraryPending,MeetingIgnoreMarker,SearchQuery,LibrarySearch}.swift`:
   no output.
6. `git status --porcelain`: changes only under `apps/EarshotCore/`,
   `apps/DESIGN.md` and `apps/steps/`.
7. Privacy: test data has no hostname but `earmark.example.invalid`, no names
   but `Alex`, no token-like strings.

CI:

- `core` job (`swift:6.0.3` container on Linux): the same tests, likely as
  root (which is why no test relies on file permissions).
- `apple` job (`macos-26`): `check-apple.sh` runs the package tests with
  Xcode's compiler first, which proves the matching cases, symlink handling,
  `setAttributes` mtimes and the scale bounds on APFS. No app code changes, so
  the app builds are unaffected.

Device checks: none in this step. When step 21 lands, the operator opens the
library on the existing `~/Notes/meetings` archive: every CLI meeting is
listed, newest first, and the list appears in about a second. Step 21 and 23
carry that item to `apps/LIVE-CHECKLIST.md`.

## 8. Deviations

- **An unreadable `meeting.json` is reported and the meeting is still
  listed.** The brief says such a folder "is skipped and reported". The CLI's
  `list` never reads `meeting.json`, and its `pending` treats an unreadable one
  as empty and still offers the recording. Skipping it would hide a meeting's
  transcript and audio from the user and drop a crashed recording from
  pending. The meeting is listed with what its folder name and files give, and
  the problem is reported, so the "never fatal, reported" part holds. A
  folder that is not a meeting is skipped and reported as briefed.
- **Search is a literal phrase, not a regular expression,** and covers notes
  as well as transcripts. `earshot grep` takes a regex over transcripts only;
  the brief asks for a query over both. A regex typed into a search field is
  rarely meant, and a bad one would be an error to explain.
- **Pending also treats an app-written `meeting.json` without `ended_at` as
  possibly recording,** and takes the set of folders the app is recording
  into. The CLI only knew "no `meeting.json` yet". This keeps the CLI's
  answer for every CLI meeting.
- **Durations come from FLAC and WAV headers** where the CLI runs `ffprobe`.
  Same answer for well-formed files; for an unfinalized WAV both estimate from
  the file size.
- **`apps/DESIGN.md` 4.6 is new** and records the library rules above. No
  operator decision changes.

## 9. Out of scope

- Screens: the iPhone list and search (step 15), the Mac library window,
  watching the folder for changes and refreshing a row with
  `MeetingLibrary.entry(for:context:)` (step 21), the Pending view with
  Transcribe, Delete and Ignore (step 22).
- Deleting a meeting, renaming, and deleting its earmark job (steps 15, 21,
  22).
- Converting `.wav` for upload (step 22); audio retention and "audio removed"
  (steps 09 and 16).
- Searching titles, `transcript.md`-only meetings, or highlighting match
  ranges inside a line: not asked; a later step may add them.
- Where the iPhone keeps its meetings folder (step 13); this step takes any
  `MeetingsRoot`.
