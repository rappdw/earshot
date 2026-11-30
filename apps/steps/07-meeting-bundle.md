# Step 07: Meeting bundle

No operator decision is needed. One acceptance line is proved at a smaller
size than the brief names: the "500 MB entry" criterion is tested with a
32 MiB entry and instrumented reads, because CRC-32 in a debug build runs at
about 60 MB/s here (section 8). `apps/DESIGN.md` 4.4 gains the bundle format
this step pins (section 8).

## 1. Outcome

EarshotCore writes one meeting folder to a `.earshotmeeting` file and reads
it back, in pure Swift. The file is a standard ZIP (stored entries, no ZIP64)
whose entries are `<folder name>/<file>`. Export takes `meeting.json`, the
transcript files, `notes.md` and, when asked, one audio file per channel, and
never anything else (no job state, no ignore marker). Import checks the whole
archive first: structure, every name, flags, method, sizes against fixed
limits, every CRC, and that `meeting.json` parses. Only then does it copy the
files into a hidden staging folder beside the destination and move that
folder into place. An existing meeting of the same name in the meetings
folder, `business/` or `personal/` is reported as a collision and nothing is
written; on request the import goes in under the next free name. Reading and
writing go through 1 MiB chunks, so memory does not grow with the audio.

There is no app-layer code in this step. Step 16 (iPhone share) calls
`export`; step 22 (Mac import) calls `inspect` and `importBundle`.

## 2. Findings

Toolchain: `Swift version 6.0.3 (swift-6.0.3-RELEASE)` on aarch64 Linux.
Probes were built as a scratch package in the scratchpad, not in the repo.

- **ZIP layout, checked against three readers.** A probe wrote a two-entry
  stored ZIP with the exact fields of section 4.6 (version needed 20, made by
  `0x0314`, flags `0x0800`, method 0, DOS date `0x0021` and time 0, external
  attributes `0o100644 << 16`, CRC patched into the local header after the
  data was written, central directory, end record with no comment).
  `unzip -t` printed `OK` for both entries and exited 0; `zipinfo` showed
  `-rw-r--r-- 2.0 unx ... b- stor 80-Jan-01 00:00`; Python's
  `zipfile.ZipFile(...).testzip()` returned `None` with `compress_type 0`,
  `flag_bits 2048`, `date_time (1980, 1, 1, 0, 0, 0)`; `unzip` extracted the
  files with mode 0644 into the folder named by the entries. So patching the
  CRC by seeking back is fine and no data descriptor is needed.
- **CRC-32 speed.** Table-driven, one byte at a time, over
  `UnsafeRawBufferPointer`: 39 MB/s debug, 267 MB/s release. Slicing-by-8
  (eight 256-entry tables, `loadUnaligned` of two `UInt32`s per step):
  61 MB/s debug, 2 GB/s release. Both gave `cbf43926` for `"123456789"`.
  `swift test` builds debug, so a 500 MB entry costs about 8 s per pass and
  import makes two passes plus export's one: too slow for a unit test. A long
  arithmetic expression of eight table lookups made the 6.0.3 type checker
  give up ("unable to type-check this expression in reasonable time"): split
  it into one `let` per lookup with an explicit `UInt32` type.
- **FileHandle on Linux.** `FileHandle(forUpdating:)`, `write(contentsOf:)`,
  `offset()`, `seek(toOffset:)`, `seekToEnd()`, `read(upToCount:)` and
  `readToEnd()` all behave as on Apple; `read(upToCount:)` at end of file
  returns `nil`, not empty `Data`.
- **Moving a folder into place.** `rename(2)` of a directory onto an existing
  empty directory **succeeds** on Linux (it replaces it): dead end for the
  final move. `FileManager.moveItem(at:to:)` onto an existing directory throws
  `CocoaError` code 516 (`.fileWriteFileExists`) on Linux, and Apple documents
  the same refusal. Use `moveItem` for the folder, and treat 516 as a
  collision.
- **Swift Testing.** `@Test(.enabled(if: condition))` exists in the 6.0.3
  testing library; a test whose condition is false is reported as skipped,
  not failed. `Process` with `executableURL` found by walking `PATH` with
  `FileManager.isExecutableFile` runs `unzip` from a test on Linux. `unzip` is
  at `/usr/bin/unzip` in the sandbox and on macOS runners. The CI Linux
  container (`swift:6.0.3`) was not checked from here; it may lack `unzip`,
  in which case that one test is skipped there and runs in CI's macOS job.
- **Existing code this builds on.** `MeetingFolderName(parsing:)` accepts any
  slug text after `_`; `withCollisionSuffix(n)` gives `<slug>-n` or `n`.
  `MeetingRecord(init(data:))` throws `JSONParseError` or
  `MeetingFolderError.unreadable` for a non-object. `MeetingAudio.find` looks
  for `.wav` then `.flac`. `AtomicFile.temporaryURL(for:)` names
  `.<name>.tmp-<UUID>`. `MeetingsRoot.folder(for:)` gives `<root>/business`
  and `<root>/personal`. The library passes over hidden folders silently
  (DESIGN 4.6), so a leftover staging folder never shows up as a meeting.
- **Not checkable here.** How AirDrop, Files and Finder treat the file is
  steps 16 and 22. Whether macOS `unzip` and Archive Utility accept the file
  is proved for `unzip` by CI's macOS job (the same test); Archive Utility is
  not needed by any step.

## 3. Files

Create, in `apps/EarshotCore/Sources/EarshotCore/`:

| File | Purpose |
|---|---|
| `CRC32.swift` | `CRC32`: incremental CRC-32 (ISO-HDLC, the ZIP one), slicing-by-8. |
| `ByteSource.swift` | `ByteSource` protocol and `FileByteSource`: random-access chunked reads. |
| `StoredZip.swift` | Internal: `StoredZipWriter` (local header, streamed data, CRC patch, central directory, end record) and `StoredZipReader` (end record, central directory, local header checks, streamed CRC and copy). |
| `MeetingBundle.swift` | Public API: `MeetingBundleFile`, `MeetingBundleLimits`, `MeetingBundleEntry`, `MeetingBundleContents`, `MeetingBundleCollision`, `MeetingBundleImport`, `MeetingBundleError`, and `MeetingBundle` (`export`, `inspect`, `importBundle`, name rules). |

Create, in `apps/EarshotCore/Tests/EarshotCoreTests/`:

| File | Purpose |
|---|---|
| `Support/RawZip.swift` | A ZIP builder independent of the production writer, with knobs to make every malformed case (section 6). Its own bitwise CRC. |
| `Support/BundleFixtures.swift` | Builds a meeting folder with known files, snapshots a directory tree, finds a tool on `PATH`. |
| `Fakes/RecordingByteSource.swift` | Wraps a `ByteSource`; records request count, largest request and bytes read. |
| `Fakes/SwitchingByteSource.swift` | Serves one `Data` for its first `n` reads and another after. |
| `CRC32Tests.swift` | Known values, incremental equals one-shot. |
| `MeetingBundleExportTests.swift` | What export writes and refuses; `unzip -t`. |
| `MeetingBundleImportTests.swift` | Round trips, independent-writer interop, staging cleanup. |
| `MeetingBundleRefusalTests.swift` | Every refusal, each proving nothing was written. |
| `MeetingBundleCollisionTests.swift` | Collision report and keep-both naming. |
| `MeetingBundleStreamingTests.swift` | Chunked reads on export and import. |

Change:

| File | Change |
|---|---|
| `apps/DESIGN.md` | 4.4: the format pinned here (done by the planner; section 8). |

No change to `Package.swift`, the `Makefile`, `apps/ci/`, any existing source
or test, `bin/`, `python/`, `tests/`. No host action.

## 4. Interfaces

All public types are `Sendable` except the `ByteSource` classes. Nothing here
calls `Date()`, `TimeZone.current` or the network, and nothing logs. Every
function is synchronous; the app layer calls them off the main actor.

### 4.1 CRC32.swift

```swift
/// CRC-32 as ZIP uses it (polynomial 0xEDB88320 reflected, init and final xor 0xFFFFFFFF).
public struct CRC32: Sendable, Equatable {
    public init()
    public mutating func update(_ bytes: UnsafeRawBufferPointer)
    public mutating func update(_ data: Data)
    /// The checksum of everything given so far.
    public var value: UInt32 { get }
    public static func checksum(_ data: Data) -> UInt32
}
```

Tables are `static let` arrays (lazily initialised, thread-safe). Slicing-by-8
with a byte-at-a-time tail; no expression with more than two table lookups
(section 2).

### 4.2 ByteSource.swift

```swift
/// Random-access reads. Not Sendable: used inside one synchronous call.
public protocol ByteSource: AnyObject {
    var size: UInt64 { get }
    /// Bytes [offset, offset + count) clipped to `size`; fewer only at the end.
    /// Callers never ask for more than MeetingBundle.chunkSize.
    func read(at offset: UInt64, count: Int) throws -> Data
}

public final class FileByteSource: ByteSource {
    /// Opens `url` for reading; `size` is taken once, here. Throws for a
    /// missing file or a directory.
    public init(url: URL) throws
    public let size: UInt64
    public func read(at offset: UInt64, count: Int) throws -> Data
    // deinit closes the handle
}
```

### 4.3 MeetingBundle.swift

```swift
/// The only file names a bundle may hold, in export order.
public enum MeetingBundleFile: String, Sendable, CaseIterable {
    case record = "meeting.json"
    case transcriptJSON = "transcript.json"
    case transcriptMarkdown = "transcript.md"
    case notes = "notes.md"
    case nearWAV = "near_me.wav", nearFLAC = "near_me.flac"
    case farWAV = "far_remote.wav", farFLAC = "far_remote.flac"
    public var channel: MeetingChannel? { get }   // nil for the four text files
    public var isAudio: Bool { get }
}

public struct MeetingBundleLimits: Sendable, Equatable {
    public var recordBytes: UInt64     // 1_048_576 (meeting.json)
    public var textBytes: UInt64       // 67_108_864 (transcript.json, transcript.md, notes.md, each)
    public var audioBytes: UInt64      // 2_147_483_648 (each audio file)
    public var totalBytes: UInt64      // 4_000_000_000 (sum of all entry sizes)
    public var maxEntries: Int         // 16 (as the end record declares)
    public init(recordBytes: UInt64 = 1_048_576, textBytes: UInt64 = 67_108_864,
                audioBytes: UInt64 = 2_147_483_648, totalBytes: UInt64 = 4_000_000_000,
                maxEntries: Int = 16)
    public static let standard: MeetingBundleLimits
    public func limit(for file: MeetingBundleFile) -> UInt64
}

public struct MeetingBundleEntry: Sendable, Equatable {
    public let file: MeetingBundleFile
    public let size: UInt64
}

/// A bundle that passed every check.
public struct MeetingBundleContents: Sendable, Equatable {
    public let folderName: MeetingFolderName
    public let record: MeetingRecord
    public let entries: [MeetingBundleEntry]        // archive order, no directory entry
    public var hasAudio: Bool { get }
    public var totalBytes: UInt64 { get }
}

public enum MeetingBundleCollision: Sendable, Equatable {
    case refuse      // throw .collision, write nothing
    case keepBoth    // import under the next free name
}

public struct MeetingBundleImport: Sendable, Equatable {
    public let folder: MeetingFolder               // where it landed
    public let contents: MeetingBundleContents
    /// The bundle's folder name when the import was renamed, else nil.
    public let renamedFrom: String?
}

public enum MeetingBundleError: Error, Sendable, Equatable, CustomStringConvertible {
    case notABundle(reason: String)        // not a ZIP, or its structure is inconsistent
    case unsupported(reason: String)       // ZIP64, multi-disk, data descriptor, other flags, symlink entry
    case unsafePath                        // absolute, "..", ".", empty component, backslash, NUL or control
                                           // character, not UTF-8, nested, at the top level, or a second folder
    case invalidFolderName
    case unknownFile                       // a file name not in MeetingBundleFile (name not kept: untrusted)
    case duplicateEntry(MeetingBundleFile)
    case conflictingAudio(MeetingChannel)  // both .wav and .flac for one channel
    case compressed(MeetingBundleFile)
    case encrypted(MeetingBundleFile)
    case crcMismatch(MeetingBundleFile)
    case entryTooLarge(MeetingBundleFile)
    case totalTooLarge
    case tooManyEntries
    case missingRecord
    case unreadableRecord(reason: String)  // reason from JSONParseError/MeetingFolderError, never content
    case sourceChanged(MeetingBundleFile)  // export: a file got shorter while it was read
    case collision(existing: URL)
    case nameTaken(String)                 // keepBoth found the name and -2 ... -99 all taken
    public var description: String
}

public enum MeetingBundle {
    public static let fileExtension = "earshotmeeting"
    public static let chunkSize = 1 << 20
    public static let maxFolderNameBytes = 230

    /// "<folder name>.earshotmeeting".
    public static func fileName(for folder: MeetingFolder) -> String
    /// The layout rule of DESIGN 4.4: parses as MeetingFolderName, slug only
    /// a-z 0-9 - _, at most maxFolderNameBytes UTF-8 bytes.
    public static func isValidFolderName(_ name: String) -> Bool

    /// Writes the bundle to a temporary file beside `destination`, then
    /// renames it over `destination` (replacing a file there). On any error
    /// the temporary file is removed and `destination` is unchanged.
    @discardableResult
    public static func export(_ folder: MeetingFolder, includeAudio: Bool, to destination: URL,
                              limits: MeetingBundleLimits = .standard,
                              openFile: (URL) throws -> any ByteSource = { try FileByteSource(url: $0) })
        throws -> MeetingBundleContents

    /// Every import check, writing nothing.
    public static func inspect(_ source: any ByteSource,
                               limits: MeetingBundleLimits = .standard) throws -> MeetingBundleContents
    public static func inspect(at url: URL,
                               limits: MeetingBundleLimits = .standard) throws -> MeetingBundleContents

    /// inspect, then the collision check, then the copy. `context` nil puts
    /// the meeting directly in the root (as MeetingsRoot.createMeeting does).
    @discardableResult
    public static func importBundle(_ source: any ByteSource, into root: MeetingsRoot,
                                    context: MeetingContext?,
                                    onCollision: MeetingBundleCollision = .refuse,
                                    limits: MeetingBundleLimits = .standard) throws -> MeetingBundleImport
    @discardableResult
    public static func importBundle(at url: URL, into root: MeetingsRoot, context: MeetingContext?,
                                    onCollision: MeetingBundleCollision = .refuse,
                                    limits: MeetingBundleLimits = .standard) throws -> MeetingBundleImport
}
```

`description` texts (plain, no file content, no entry names from the
archive):

| Case | Text |
|---|---|
| `notABundle` | `this file is not an earshot meeting bundle (<reason>)` |
| `unsupported` | `this bundle uses a ZIP feature earshot does not read (<reason>)` |
| `unsafePath` | `this bundle has a file outside its meeting folder` |
| `invalidFolderName` | `this bundle's folder name is not a meeting name` |
| `unknownFile` | `this bundle holds a file earshot does not import` |
| `duplicateEntry(f)` | `this bundle holds <f> twice` |
| `conflictingAudio(c)` | `this bundle holds two audio files for the <c> channel` |
| `compressed(f)` | `<f> in this bundle is compressed` |
| `encrypted(f)` | `<f> in this bundle is encrypted` |
| `crcMismatch(f)` | `<f> in this bundle is damaged` |
| `entryTooLarge(f)` | `<f> is larger than a bundle allows` |
| `totalTooLarge` | `this bundle is larger than earshot allows` |
| `tooManyEntries` | `this bundle holds too many files` |
| `missingRecord` | `this bundle has no meeting.json` |
| `unreadableRecord(r)` | `this bundle's meeting.json cannot be read (<r>)` |
| `sourceChanged(f)` | `<f> changed while it was being exported` |
| `collision(u)` | `a meeting named <last path component of u> is already in the library` |
| `nameTaken(n)` | `the folder name <n> and its numbered forms are all taken` |

`<f>` is the file's raw value; `<c>` is `near` or `far`. The folder names in
the last two have passed `isValidFolderName`, so they are ASCII.

### 4.4 Export

1. Folder name: `isValidFolderName(folder.name)` else `invalidFolderName`.
2. Choose files in `MeetingBundleFile` order: each of the four text files
   that is a regular file (symlinks followed, as `MeetingFolder` does);
   `meeting.json` missing gives `missingRecord`. With `includeAudio`, for
   `near` then `far`, `MeetingAudio.find(channel, in:)`, which gives the
   `.wav` when both exist (one file per channel, never both).
3. Open each through `openFile`. Size over `limits.limit(for:)` gives
   `entryTooLarge`; sum over `totalBytes` gives `totalTooLarge`.
4. Read `meeting.json` in chunks (its size is at most `recordBytes`) and
   check `MeetingRecord(data:)`; failure gives `unreadableRecord`.
5. Write to `AtomicFile.temporaryURL(for: destination)` with
   `StoredZipWriter`: per entry a local header with the known sizes and CRC 0,
   then the data in `chunkSize` reads, updating `CRC32`, then seek back to
   offset + 14 and write the CRC, then seek to the end. A read that returns
   fewer bytes than the size said gives `sourceChanged`. Then the central
   directory and the end record. `synchronize()`, close, `rename(2)` over
   `destination` (a file target; this is the `AtomicFile` pattern). Any error
   removes the temporary file.
6. Return the contents (folder name, record, entries).

### 4.5 Import

`importBundle` calls the same validation function `inspect` uses (pass 1),
then:

1. Destination parent: `root.folder(for: context)` or `root.url`.
2. Collision: the bundle's folder name exists (any kind of item) in
   `root.url`, `root.folder(for: .business)` or `root.folder(for: .personal)`.
   With `.refuse`, throw `collision(existing:)` naming the first found in that
   order. With `.keepBoth`, try `folderName.withCollisionSuffix(n)` for
   n = 2 ... 99, taking the first absent from all three; none gives
   `nameTaken(<bundle folder name>)`.
3. Create the parent with intermediate directories.
4. Create `<parent>/.<final name>.import-<UUID>` (not intermediate). For each
   entry in archive order, create the file in it and copy the data in
   `chunkSize` reads, recomputing the CRC; `synchronize()` and close each.
   A CRC that now differs gives `crcMismatch` (the archive changed between
   passes).
5. `FileManager.moveItem(staging, <parent>/<final name>)`. A
   `CocoaError(.fileWriteFileExists)` means the name was taken meanwhile:
   with `.refuse` throw `collision`, with `.keepBoth` try the next suffix.
6. Any error in steps 4 and 5 removes the staging folder (ignoring its own
   failure). The parent folder, if step 3 created it, may stay.

### 4.6 ZIP fields (all little-endian)

Writer, per entry (`name` = UTF-8 of `<folder name>/<file>`):

- Local header (30 bytes + name): signature `0x04034b50`, version needed 20,
  flags `0x0800`, method 0, time `0x0000`, date `0x0021`, CRC, compressed
  size, uncompressed size (equal), name length, extra length 0, name.
- Central header (46 bytes + name): signature `0x02014b50`, made by `0x0314`,
  version needed 20, flags `0x0800`, method 0, time, date, CRC, sizes, name
  length, extra 0, comment 0, disk 0, internal attributes 0, external
  attributes `0x81A40000`, local header offset, name.
- End record (22 bytes): signature `0x06054b50`, disk 0, directory disk 0,
  entries on disk, entries total, directory size, directory offset, comment
  length 0.
- No directory entry. An offset or size that would not fit in 32 bits gives
  `totalTooLarge` (the limits keep it from happening).

Reader, pass 1, in this order (each test archive has exactly one defect, but
the order is fixed so errors are predictable):

1. `size >= 22`, else `notABundle`. Find the end record by scanning back from
   `size - 22` to `max(0, size - 22 - 65535)` for its signature with a comment
   length that reaches exactly the end of the file; none gives `notABundle`.
   That scan is one read of at most 65,557 bytes.
2. `unsupported` when the 20 bytes before the end record start with the ZIP64
   locator signature `0x07064b50`, when any disk number is non-zero, when
   entries on disk differ from entries total, or when a count is `0xFFFF` or
   the directory size or offset is `0xFFFFFFFF`.
3. Entries total over `maxEntries` gives `tooManyEntries`.
4. Directory offset + size must equal the end record's offset, and the size
   must be at most 65,536; else `notABundle`. Read the directory (one read).
5. Each central header: signature, and the header, name, extra and comment
   inside the directory; else `notABundle`. Collect the fields.
6. Names, per entry: UTF-8 (`String(data:encoding: .utf8)`), no U+0000 to
   U+001F, no U+007F, no `\`, not starting with `/`; split on `/`; a file is
   exactly two components, the directory entry exactly `<folder>/` (two
   components, the second empty); no component `.`, `..` or empty (except the
   directory entry's trailing one). Any failure, a single-component name, or a
   folder component that differs from the first entry's, gives `unsafePath`.
   The folder component failing `isValidFolderName` gives `invalidFolderName`.
   A file component not in `MeetingBundleFile` gives `unknownFile`.
7. Flags: bit 0 or bit 6 gives `encrypted(file)`; bit 3 or any bit other than
   11 gives `unsupported`. Method not 0 gives `compressed(file)`. Compressed
   size not equal to uncompressed size gives `notABundle`. Made by host 3
   (Unix) with a file type in `external >> 16 & 0o170000` that is not 0 and not
   `0o100000` (files) or `0o040000` (the directory entry) gives `unsupported`.
8. The directory entry: at most one, size 0, CRC 0; else `notABundle`. Its
   flags and method are checked as in 7.
9. Duplicate file gives `duplicateEntry`; both extensions for one channel give
   `conflictingAudio`.
10. Size over `limit(for:)` gives `entryTooLarge`; sum over `totalBytes` gives
    `totalTooLarge`.
11. Each local header (one 30-byte read, one name read): signature, name bytes
    equal to the central name, same flags, method, CRC and sizes; the data
    range `[offset + 30 + name length + local extra length, + size)` ends at or
    before the directory offset; ranges of different entries (header start to
    data end) do not overlap. Else `notABundle`.
12. No `meeting.json` (including an empty archive) gives `missingRecord`.
13. `meeting.json`: read in chunks, CRC checked (`crcMismatch(.record)`),
    `MeetingRecord(data:)` (`unreadableRecord`).
14. Every other entry: CRC over its data in `chunkSize` reads, mismatch gives
    `crcMismatch(file)`.

A read that returns fewer bytes than the structure says gives `notABundle`
("the file ended early").

## 5. Behaviour and edge cases

- **Allowlist, not denylist.** Export picks from `MeetingBundleFile` only.
  `.earmark.json`, `.earmark-summary.json`, `.earshot-ignore`,
  `monitor_stereo.*`, `.<name>.tmp-*` files and anything a user dropped in
  the folder are never exported, and import refuses every one of them as
  `unknownFile`. `monitor_stereo` is a CLI-only stereo monitor; no app writes
  it and pending never counts it.
- **Names are compared byte for byte** and case-sensitively. `Meeting.json`
  is unknown. On a case-insensitive Mac volume this matters: only the exact
  lower-case names are written.
- **Strict folder names.** Every app-made folder name passes
  `isValidFolderName` (slug rule of DESIGN 4.2, cap 200, suffix `-99`). A
  hand-renamed CLI folder may not, and then cannot be exported; no step
  exports from the Mac. The rule keeps Unicode normalization, separators and
  control characters out of the path entirely.
- **Nothing is written before pass 1 passes.** Not the context folder, not
  the staging folder. The collision check also comes before any write.
- **Staging.** The staging folder is hidden, so a crash leaves only a hidden
  folder that the library ignores. It is in the destination parent, so the
  final move is a rename on one volume and, on iOS, the folder takes the
  parent's protection class (no step imports on iOS yet).
- **Do not use `rename(2)` for the folder** (it replaces an empty directory
  on Linux) and do not create the final folder first and fill it (a reader
  would see it half written).
- **Imported content is copied as is.** A renamed import (`-2`) keeps its
  `meeting.json` and `transcript.md` untouched, including a heading that names
  the old folder when the title was empty. Imported files get the current
  modification time. A bundle has no job state, so the Mac never resumes the
  iPhone's earmark jobs.
- **An audio-free or transcript-free bundle is valid.** `meeting.json` alone
  is enough. A bundle with audio and no transcript lands in pending on the
  Mac.
- **Export replaces `destination`** atomically when it exists; the caller
  (step 16) picks a temporary path. A directory at `destination` makes the
  rename fail and the error is thrown.
- **Chunked I/O.** Every `ByteSource.read` asks for at most `chunkSize`
  bytes, except the end-record scan (at most 65,557) and the central
  directory read (at most 65,536), both under `chunkSize`. No function holds
  more than one chunk of entry data.
- **Untrusted text.** Entry names from an archive never go into an error.
  `meeting.json` content never goes into an error (`JSONParseError` gives a
  position only). The title is not used by this step.
- **Integer safety.** All offsets and sizes are `UInt64` in arithmetic; a
  field read from the archive is checked against the file size before it is
  used as an offset. No `Int` conversion of an unchecked 32-bit value.

## 6. Tests

Swift Testing, in `EarshotCoreTests`. Every test builds its files in
`RepoFiles.temporaryDirectory()` and removes it. No network, no clock, no
sleeps.

Helpers:

```swift
// Support/BundleFixtures.swift
enum BundleFixtures {
    static let folderName = "2026-11-28_090000_weekly-sync"
    /// A meeting folder `name` under `parent` holding meeting.json (a CLI-shaped
    /// record), transcript.json, transcript.md, notes.md, near_me.flac and
    /// far_remote.flac (distinct small byte patterns), plus .earmark.json,
    /// .earmark-summary.json, .earshot-ignore, other.txt and .meeting.json.tmp-x.
    static func meeting(in parent: URL, name: String = folderName) throws -> MeetingFolder
    /// Every path under `root` (hidden included), relative, with file bytes.
    static func snapshot(_ root: URL) throws -> [String: Data?]
    /// An executable named `name` on PATH, or nil.
    static func tool(_ name: String) -> URL?
}

// Support/RawZip.swift: independent of StoredZip.swift.
struct RawZip {
    struct Entry {
        var name: String                 // written as UTF-8 unless nameBytes is set
        var nameBytes: [UInt8]? = nil
        var data: Data = Data()
        var method: UInt16 = 0
        var flags: UInt16 = 0x0800
        var crc: UInt32? = nil           // nil: computed
        var declaredSize: UInt32? = nil  // nil: data.count; written in both headers
        var localName: String? = nil     // nil: same as name
        var madeBy: UInt16 = 0x0314
        var externalAttributes: UInt32 = 0x81A4_0000
        var centralOffset: UInt32? = nil // nil: the real local header offset
    }
    var entries: [Entry]
    var declaredEntryCount: UInt16? = nil
    var zip64Locator = false             // write a ZIP64 locator before the end record
    func build() -> Data
    static func bundle(folder: String = BundleFixtures.folderName,
                       files: [(String, Data)]) -> RawZip   // "<folder>/<file>" entries
}
```

Fakes (in `Fakes/`): `RecordingByteSource(wrapping:)` with `requestCount`,
`largestRequest`, `bytesRead`; `SwitchingByteSource(first: Data, then: Data,
switchAfterReads: Int)`.

Every refusal test asserts the specific error **and** that
`BundleFixtures.snapshot(root)` is unchanged (the root starts with one
unrelated meeting in `business/`, so "unchanged" includes "not touched").

| Acceptance criterion | Tests |
|---|---|
| Export writes a standard ZIP with stored entries holding the meeting's files, with audio included or left out | `MeetingBundleExportTests.exportWithAudioHoldsTextAndAudio` (inspect gives entries `meeting.json, transcript.json, transcript.md, notes.md, near_me.flac, far_remote.flac` in that order, sizes equal the files). `.exportWithoutAudioHoldsTextOnly` (four entries, `hasAudio` false). `.exportedEntriesAreStoredUnderTheFolder` (parse the exported bytes with a small test-side walk of the central directory: every name is `<folder>/<file>`, method 0, flags `0x0800`, compressed size equals size). `.exportPicksWavBeforeFlac` (folder with both `far_remote.wav` and `.flac`: only the `.wav`). |
| `unzip -t` accepts it (a test runs it when `unzip` is present) | `MeetingBundleExportTests.unzipAcceptsExport`, `@Test(.enabled(if: BundleFixtures.tool("unzip") != nil))`, inside `#if os(macOS) \|\| os(Linux)`: `unzip -t` exits 0, and `unzip -Z1` lists exactly the six expected names. |
| The reader round-trips it | `MeetingBundleImportTests.roundTripWithAudio` (export, import into an empty root with `.business`: `<root>/business/<folder>` holds exactly the six files, byte-identical). `.roundTripWithoutAudio` (four files). `.roundTripWithoutContext` (`context: nil` lands in the root). |
| State files and `.earshot-ignore` are never exported | `MeetingBundleExportTests.exportNeverIncludesStateOrUnknownFiles` (fixture folder has `.earmark.json`, `.earmark-summary.json`, `.earshot-ignore`, `other.txt`, `.meeting.json.tmp-x`, `monitor_stereo.flac`; with audio and without, no entry name ends with any of them). |
| Import refuses an entry whose path leaves the meeting folder or is absolute, before writing anything | `MeetingBundleRefusalTests.refusesUnsafePath`, parameterized over `../x/meeting.json`, `<f>/../meeting.json`, `<f>/./meeting.json`, `/<f>/meeting.json`, `<f>//meeting.json`, `<f>/sub/meeting.json`, `meeting.json` (top level), `<f>\meeting.json`, a name with NUL, invalid UTF-8 name bytes, and a second folder (`<f>/meeting.json` plus `2026-11-29_090000_x/notes.md`): each `unsafePath`. `.refusesInvalidFolderName` (`notes/meeting.json`, `2026-11-28_090000_Caf\u{e9}/meeting.json`, `2026-11-28_090000_a b/...`, a 231-byte name): `invalidFolderName`. |
| ... an unknown file name | `.refusesUnknownFile`, parameterized over `evil.sh`, `Meeting.json`, `.earmark.json`, `.earmark-summary.json`, `.earshot-ignore`, `monitor_stereo.flac`, `far_remote.mp3`: `unknownFile`. |
| ... a duplicate entry | `.refusesDuplicateEntry` (`meeting.json` twice: `duplicateEntry(.record)`). `.refusesTwoAudioFilesForOneChannel` (`far_remote.wav` and `.flac`: `conflictingAudio(.far)`). |
| ... a compressed or encrypted entry | `.refusesCompressedEntry` (method 8 on `far_remote.flac`: `compressed(.farFLAC)`). `.refusesEncryptedEntry` (flag bit 0: `encrypted(.farFLAC)`). |
| ... a CRC mismatch | `.refusesCRCMismatch`, parameterized over `meeting.json` and `far_remote.flac` (wrong CRC in both headers): `crcMismatch(file)`. |
| ... an entry or total size over limits the plan sets | `.refusesEntryOverLimit` (limits with `audioBytes: 1000`, a 1001-byte `far_remote.flac`: `entryTooLarge(.farFLAC)`; 1000 bytes passes). `.refusesTotalOverLimit` (`totalBytes: 1500`, two 800-byte audio files: `totalTooLarge`). `.refusesTooManyEntries` (`declaredEntryCount` 17 with standard limits: `tooManyEntries`). `MeetingBundleImportTests.standardLimitsAreThePlanned` (`MeetingBundleLimits.standard` equals 1,048,576 / 67,108,864 / 2,147,483,648 / 4,000,000,000 / 16). |
| ... a missing or undecodable `meeting.json` | `.refusesMissingRecord` (only `notes.md`; and an empty archive: `missingRecord`). `.refusesUndecodableRecord`, parameterized over `{`, `[1]`, bytes `FF FE`, a BOM before `{}`: `unreadableRecord`, and its description contains none of the record's bytes. |
| Import into a root that already has that meeting neither overwrites nor fails silently: it reports the collision and can import under a new name | `MeetingBundleCollisionTests.collisionIsReportedAndNothingChanges` (import twice into `.business` with `.refuse`: second throws `collision(existing:)` equal to the first folder's URL; snapshot unchanged). `.collisionInAnotherContextIsReported` (existing in `personal/`, import into `.business`). `.keepBothUsesNextFreeName` (second and third imports with `.keepBoth` land in `..._weekly-sync-2` and `-3`, `renamedFrom` is the bundle's name, the first folder byte-identical). `.keepBothWithoutSlug` (folder `2026-11-28_090000` gives `2026-11-28_090000_2`). `.keepBothSkipsNamesTakenElsewhere` (`-2` exists in `personal/`: import into `business/` gets `-3`). `.keepBothRunsOut` (name and `-2` ... `-99` exist: `nameTaken`, nothing written). |
| The archive is written and read as a stream; a 500 MB audio entry does not need 500 MB of memory | `MeetingBundleStreamingTests.exportReadsInChunks` (a folder whose `far_remote.flac` is 32 MiB + 1 byte of a pattern, written in chunks; `openFile` wraps each `FileByteSource` in a `RecordingByteSource`: for that file `largestRequest <= MeetingBundle.chunkSize`, `requestCount >= 33`, `bytesRead == size`). `.importReadsInChunks` (that bundle through a `RecordingByteSource` for `importBundle`: `largestRequest <= chunkSize`, and the imported audio equals the original, compared in chunks). See section 8 for the size. |

Criteria added by this plan:

| Criterion | Tests |
|---|---|
| Malformed archives are refused, not trusted | `MeetingBundleRefusalTests.refusesMalformedArchive`, parameterized: 10 random bytes, an empty file, a valid bundle cut short by 10 bytes, a local name that differs from the central name, two central entries pointing at one local header (`centralOffset`), a declared size larger than the data: each `notABundle`. `.refusesUnsupportedArchive`: ZIP64 locator, flag bit 3 (data descriptor), a symlink entry (`externalAttributes` `0xA1FF_0000`): each `unsupported`. |
| The reader accepts a bundle it did not write | `MeetingBundleImportTests.importsBundleFromIndependentWriter` (a `RawZip` bundle with a `<f>/` directory entry, entries in a different order, made by host 0 with attributes 0: imports, files byte-identical). |
| Export refuses what import would refuse, and leaves nothing behind | `MeetingBundleExportTests.exportRefusesFolderWithoutRecord` (`missingRecord`). `.exportRefusesUnreadableRecord`. `.exportRefusesInvalidFolderName` (folder `old meeting`). `.exportRefusesOversizeFile` (`textBytes: 10`: `entryTooLarge(.transcriptJSON)`). Each: `destination` does not exist afterwards and its folder has no `.tmp-` file. `.exportReplacesDestination` (an existing file at `destination` is replaced by a valid bundle). |
| An archive that changes between the check and the copy leaves no meeting behind | `MeetingBundleImportTests.importCleansUpWhenArchiveChanges` (count the reads `inspect` makes on a `RecordingByteSource` wrapping a `SwitchingByteSource` that never switches (`switchAfterReads: .max`), k; `SwitchingByteSource(first: bundle, then: bundle with one far audio byte flipped, switchAfterReads: k)`; `importBundle` throws `crcMismatch(.farFLAC)`; the destination parent holds no meeting folder and no hidden entry). |
| CRC-32 is correct | `CRC32Tests.knownValues` (`""` gives 0, `"123456789"` gives `0xCBF43926`, 1 MiB of a pattern equals the `RawZip` bitwise CRC). `.incrementalEqualsOneShot` (split at 0, 1, 7, 8, 9 and 1000 bytes). |

The tests that read 32 MiB through a debug CRC take a few seconds; no other
test here moves more than a few kilobytes.

## 7. Verification

In the sandbox, from `/home/sandy/dev/earshot`:

1. `make check`: passes. The Swift run lists the new suites, every test
   passed; `unzipAcceptsExport` is **passed**, not skipped (the sandbox has
   `unzip`).
2. `swift test --package-path apps/EarshotCore --filter 'MeetingBundle|CRC32'`:
   all pass.
3. Bites (each makes a named test fail; restore after):
   - Add `.earmark.json` to the export file list (and `MeetingBundleFile`):
     `exportNeverIncludesStateOrUnknownFiles`, `refusesUnknownFile`.
   - Skip the CRC comparison in pass 1: `refusesCRCMismatch` (the
     nothing-written assertion or the error).
   - Accept method 8: `refusesCompressedEntry`.
   - Drop the `..` check: `refusesUnsafePath`.
   - Overwrite on collision (remove the existence check):
     `collisionIsReportedAndNothingChanges`.
   - Read each entry in one `read` of its full size:
     `exportReadsInChunks`, `importReadsInChunks`.
   - Remove the staging cleanup: `importCleansUpWhenArchiveChanges`.
4. `grep -rn 'import ' apps/EarshotCore/Sources`: only `Foundation` and
   `FoundationNetworking`. `head -1 apps/EarshotCore/Package.swift`:
   `// swift-tools-version: 6.0`.
5. `grep -nE 'Date\(\)|TimeZone\.current|print\(|NSLog|Logger' apps/EarshotCore/Sources/EarshotCore/{CRC32,ByteSource,StoredZip,MeetingBundle}.swift`:
   no output.
6. `git status --porcelain`: changes only under `apps/EarshotCore/`,
   `apps/DESIGN.md` and `apps/steps/`.
7. Privacy: test data has no hostname, no name but `Alex`, no token-like
   string.

CI:

- `core` job (`swift:6.0.3` on Linux): the same tests. If the container has
  no `unzip`, `unzipAcceptsExport` is skipped there.
- `apple` job (`macos-26`): `check-apple.sh` runs the package tests with
  Xcode's compiler first, including `unzipAcceptsExport` against macOS's
  `unzip`, and `moveItem`'s refusal on APFS. No app code changes.

Device checks: none in this step. AirDrop of a bundle and its import are
steps 16 and 22, and their checklist items.

## 8. Deviations

- **The 500 MB criterion is tested at 32 MiB + 1 byte.** CRC-32 runs at about
  60 MB/s in the debug build `swift test` uses (section 2), and export plus
  import's two passes would take about 25 s for 500 MB. The tests instead
  observe every read through `ByteSource` and assert no request exceeds
  1 MiB while 33 or more are made for the one entry: memory is bounded by the
  chunk, whatever the entry's size. The public `openFile` parameter of
  `export` and the `ByteSource` overloads of `inspect` and `importBundle` exist
  for that observation (the same seam pattern as `HTTPTransport`).
- **`apps/DESIGN.md` 4.4** now pins the layout (`<folder>/<file>`), the file
  list, the entry fields, the limits, the staging import and the collision
  rule. No operator decision changes.
- **Collisions are looked for in all three locations** (the meetings folder,
  `business/`, `personal/`), not only the chosen context, because the same
  meeting filed under another context is still "that meeting" to the user.
- **Folder names in a bundle are stricter than the library's.** Only names an
  app would make are accepted (section 5). The library still lists any
  folder.
- **`monitor_stereo` is left out of bundles.** DESIGN 4.4 says "one meeting
  folder's files"; that CLI-only file is not something the iPhone has or the
  Mac app uses.

## 9. Out of scope

- The share sheet, the "include audio" switch and the temporary export
  location (step 16).
- Registering the `.earshotmeeting` type, asking for the context, and
  explaining errors on the Mac (step 22). `MeetingBundleError.description`
  gives them the text.
- Progress reporting during a long export or import.
- Merging a bundle into an existing meeting (for example newer notes).
- Importing on the iPhone, and setting backup exclusion on an imported folder.
- Preserving file modification times in the bundle.
