import Foundation

public struct DeletionDrainReport: Sendable, Equatable {
    /// Removed after 200, 202, 204, 404 or 410.
    public var deleted: Int
    /// Still queued.
    public var kept: Int
    /// Given up after 30 days.
    public var dropped: Int
    /// No response, a transient status or 401 ended the drain.
    public var stopped: Bool

    public init(deleted: Int = 0, kept: Int = 0, dropped: Int = 0, stopped: Bool = false) {
        self.deleted = deleted
        self.kept = kept
        self.dropped = dropped
        self.stopped = stopped
    }
}

/// earmark jobs that must still be deleted. earmark refuses to delete a queued
/// or running job (409) and has no cancel, so the ids wait in a file until a
/// DELETE succeeds (DESIGN 4.9). The file holds ids and times only.
public actor EarmarkDeletionQueue {
    public static let maxAge: TimeInterval = 30 * 86_400

    private struct Entry: Equatable {
        let id: JobID
        let queuedAt: Date
    }

    private struct FileEntry: Encodable {
        let jobID: String
        let queuedAt: Date
        private enum CodingKeys: String, CodingKey {
            case jobID = "job_id"
            case queuedAt = "queued_at"
        }
    }

    private struct FileBody: Encodable {
        let jobs: [FileEntry]
    }

    private let fileURL: URL
    private let clock: any Clock
    private let logger: AppLogger
    private var draining = false

    public init(fileURL: URL, clock: any Clock, logger: AppLogger) {
        self.fileURL = fileURL
        self.clock = clock
        self.logger = logger
    }

    /// Appends ids not already queued, with queued_at = now in whole seconds,
    /// and writes the file atomically. Throws when the file cannot be written.
    public func add(_ ids: [JobID]) throws {
        var entries = readEntries()
        let now = wholeSeconds(clock.now())
        var added = false
        for id in ids where !entries.contains(where: { $0.id == id }) {
            entries.append(Entry(id: id, queuedAt: now))
            added = true
        }
        if added { try write(entries) }
    }

    /// The queued ids in order.
    public func pending() -> [JobID] {
        readEntries().map(\.id)
    }

    /// One DELETE per id queued when the drain starts, in order. A drain that
    /// starts while another runs returns an empty report at once.
    public func drain(using client: EarmarkClient) async -> DeletionDrainReport {
        if draining { return DeletionDrainReport() }
        draining = true
        defer { draining = false }

        var report = DeletionDrainReport()
        for item in readEntries() {
            do {
                try await client.deleteJob(item.id)
                remove(item.id)
                report.deleted += 1
            } catch is CancellationError {
                break
            } catch let error as EarmarkError {
                if error.reason == .notFound || error.reason == .gone {
                    remove(item.id)
                    report.deleted += 1
                } else if error.isTokenRejection || JobRunner<SummaryJob>.isTransient(error) {
                    report.stopped = true
                    break
                } else if clock.now().timeIntervalSince(item.queuedAt) >= Self.maxAge {
                    remove(item.id)
                    report.dropped += 1
                    logger.info("gave up deleting a job on earmark")
                }
            } catch {
                report.stopped = true
                break
            }
        }
        report.kept = readEntries().count
        if report.deleted > 0 || report.dropped > 0 || report.stopped {
            logger.info("deletion queue: \(report.deleted) deleted, \(report.kept) kept, \(report.dropped) dropped")
        }
        return report
    }

    // MARK: File

    /// Removes `id` from the file as it is now, not as it was when the drain began.
    private func remove(_ id: JobID) {
        let current = readEntries()
        let remaining = current.filter { $0.id != id }
        if remaining.count == current.count { return }
        do {
            try write(remaining)
        } catch {
            logger.error("could not save the deletion queue")
        }
    }

    /// Lenient: a missing, unreadable or non-JSON file is empty; an entry with a
    /// bad job_id is dropped; a missing or bad queued_at becomes the time of reading.
    private func readEntries() -> [Entry] {
        guard let data = try? Data(contentsOf: fileURL),
              let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let jobs = top["jobs"] as? [Any] else { return [] }
        let now = wholeSeconds(clock.now())
        let parser = ISO8601DateFormatter()
        var entries: [Entry] = []
        for item in jobs {
            guard let object = item as? [String: Any],
                  let raw = object["job_id"] as? String, let id = JobID(raw) else { continue }
            let queuedAt = (object["queued_at"] as? String).flatMap { parser.date(from: $0) } ?? now
            entries.append(Entry(id: id, queuedAt: queuedAt))
        }
        return entries
    }

    private func write(_ entries: [Entry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let body = FileBody(jobs: entries.map { FileEntry(jobID: $0.id.rawValue, queuedAt: $0.queuedAt) })
        try AtomicFile.write(try encoder.encode(body), to: fileURL)
    }

    private func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}
