import Foundation
import Testing
import EarshotCore

/// A scripted rename(2): each call takes the next step; once the script is
/// used up, calls rename for real. Records every call.
final class RenameScript: @unchecked Sendable {
    enum Step {
        /// Does the real rename.
        case real
        /// Fails with errno, changing nothing.
        case fail(Int32)
        /// Renames, then reports failure with errno.
        case renameThenFail(Int32)
        /// Removes the source first, as a concurrent delete would, then renames for real.
        case removeSourceFirst
    }

    private let lock = NSLock()
    private var steps: [Step]
    private var log: [(from: String, to: String)] = []

    init(_ steps: [Step] = []) { self.steps = steps }

    var calls: [(from: String, to: String)] { lock.withLock { log } }

    func run(_ from: String, _ to: String) -> Int32 {
        let step: Step = lock.withLock {
            log.append((from, to))
            return steps.isEmpty ? .real : steps.removeFirst()
        }
        switch step {
        case .real:
            return rename(from, to)
        case .fail(let code):
            errno = code
            return -1
        case .renameThenFail(let code):
            _ = rename(from, to)
            errno = code
            return -1
        case .removeSourceFirst:
            try? FileManager.default.removeItem(atPath: from)
            return rename(from, to)
        }
    }
}

extension MacTranscriberHarness {
    /// A mover over this harness's meetings folder and staging.
    func macMover(transcriber: MacTranscriber, summarizer: PhoneSummarizer,
                  renameItem: (@Sendable (String, String) -> Int32)? = nil,
                  writeRecord: (@Sendable (MeetingFolder, MeetingRecord) throws -> Void)? = nil) -> MacMeetingMover {
        MacMeetingMover(root: root, staging: macStaging, timeZone: MacTranscriberHarness.utc, clock: clock,
                        transcriber: transcriber, summarizer: summarizer,
                        renameItem: renameItem ?? { rename($0, $1) },
                        writeRecord: writeRecord ?? { try $0.writeRecord($1) })
    }

    /// A summarizer whose requests go to `transport`.
    func macSummarizer(log: MacSummaryLog, transport gate: any HTTPTransport) -> PhoneSummarizer {
        let root = self.root
        return PhoneSummarizer(environment: PhoneSummarizerEnvironment(
            locator: .mac(root: { root }), passResumesOnlyAppJobs: true, clock: clock,
            timeZone: MacTranscriberHarness.utc, logger: AppLogger(category: "test", sink: sink),
            makeClient: { EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: gate) },
            statusChanged: { key, status in log.record(key, status) },
            notesWritten: { key in log.recordNotes(key) }))
    }

    /// The meeting's folder for a key, nil when it is not there.
    func folder(_ key: String) -> MeetingFolder? { MacMeetingsLocation.folder(key: key, in: root) }

    /// Every path under the meetings folder (relative, sorted), for "nothing changed".
    func tree() -> [String] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(atPath: root.path) else { return [] }
        return (walker.allObjects as? [String] ?? []).sorted()
    }
}
