import Foundation
import Testing
import EarshotCore

/// The earlier-meetings mover over a harness, built the way
/// MacMeetingMoveLayoutTests builds its mover: one layout snapshot for the
/// transcriber, the summarizer and the mover.
func earlierRig(_ h: MacTranscriberHarness, layout: MeetingsLayout, script: RenameScript? = nil,
                writeRecord: (@Sendable (MeetingFolder, MeetingRecord) throws -> Void)? = nil,
                sameVolume: (@Sendable (URL, URL) -> Bool)? = nil,
                summaryTransport: (any HTTPTransport)? = nil)
    -> (MacEarlierMeetingsMover, MacTranscriber, PhoneSummarizer) {
    h.layoutOverride = layout
    let transcriber = h.transcriber()
    let summarizer = summaryTransport.map { h.macSummarizer(log: MacSummaryLog(), layout: layout, transport: $0) }
        ?? h.macSummarizer(log: MacSummaryLog(), layout: layout)
    let step: @Sendable (String, String) -> Int32 = { script?.run($0, $1) ?? rename($0, $1) }
    let write: @Sendable (MeetingFolder, MeetingRecord) throws -> Void = writeRecord ?? { try $0.writeRecord($1) }
    let mover = MacMeetingMover(layout: layout, staging: h.macStaging, timeZone: MacTranscriberHarness.utc,
                                clock: h.clock, transcriber: transcriber, summarizer: summarizer,
                                renameItem: step, writeRecord: write)
    let volume: @Sendable (URL, URL) -> Bool = sameVolume ?? { _, _ in true }
    return (MacEarlierMeetingsMover(mover: mover, layout: layout, sameVolume: volume), transcriber, summarizer)
}

/// Answers "is an import writing?" and counts the questions. With `after(n)`
/// the nth question and every later one is answered true.
final class ImportingSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int?
    private var asked = 0

    init(after limit: Int? = nil) { self.limit = limit }

    static func after(_ n: Int) -> ImportingSwitch { ImportingSwitch(after: n) }
    static let never = ImportingSwitch()
    static let always = ImportingSwitch(after: 1)

    var questions: Int { lock.withLock { asked } }

    func ask() -> Bool {
        lock.withLock {
            asked += 1
            guard let limit else { return false }
            return asked >= limit
        }
    }
}

/// Records each (done, total) a run reports.
final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [(done: Int, total: Int)] = []

    func record(_ done: Int, _ total: Int) { lock.withLock { log.append((done, total)) } }
    var calls: [(done: Int, total: Int)] { lock.withLock { log } }
}

enum EarlierMeetingsFixtures {
    /// A finished meeting folder holding only a meeting.json (enough for a scan and a move).
    @discardableResult
    static func lightMeeting(_ name: String, in parent: URL, title: String? = nil,
                             context: String? = nil) throws -> URL {
        var json = #"{"title": \#(title.map { "\"\($0)\"" } ?? "null"), "mode": "call", "#
        json += #""started_at": "2026-11-20T14:00:00Z", "ended_at": "2026-11-20T14:01:00Z", "duration_sec": 60"#
        if let context { json += #", "context": "\#(context)""# }
        json += "}"
        return try LibraryFixtures.meeting(name, in: parent, record: Data(json.utf8))
    }

    /// Every file under `url` as "relative path" -> bytes ("" for a folder).
    static func contents(of url: URL) -> [String: Data] {
        let fm = FileManager.default
        var out: [String: Data] = [:]
        guard let names = fm.enumerator(atPath: url.path)?.allObjects as? [String] else { return out }
        for name in names {
            var isDirectory: ObjCBool = false
            let path = url.appendingPathComponent(name).path
            _ = fm.fileExists(atPath: path, isDirectory: &isDirectory)
            out[name] = isDirectory.boolValue ? Data() : (fm.contents(atPath: path) ?? Data())
        }
        return out
    }
}

extension MacTranscriberHarness {
    /// A summarizer that finds meetings through `layout` and sends its requests to `gate`.
    func macSummarizer(log: MacSummaryLog, layout: MeetingsLayout, transport gate: any HTTPTransport) -> PhoneSummarizer {
        PhoneSummarizer(environment: PhoneSummarizerEnvironment(
            locator: .mac(layout: { layout }), passResumesOnlyAppJobs: true, clock: clock,
            timeZone: MacTranscriberHarness.utc, logger: AppLogger(category: "test", sink: sink),
            makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: gate) },
            statusChanged: { key, status in log.record(key, status) },
            notesWritten: { key in log.recordNotes(key) }))
    }
}
