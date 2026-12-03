import Foundation

public enum RetentionSchedule {
    public static let interval: TimeInterval = 86_400

    /// True when lastSweep is nil, when now - lastSweep >= interval, or when
    /// now < lastSweep (the clock moved back).
    public static func isDue(lastSweep: Date?, now: Date) -> Bool {
        guard let lastSweep else { return true }
        if now < lastSweep { return true }
        return now.timeIntervalSince(lastSweep) >= interval
    }
}

public struct RetentionSweepReport: Sendable, Equatable {
    /// Folder names with at least one file removed, in scan order.
    public var meetings: [String]
    public var deletedFiles: Int
    public var failedFiles: Int

    public init(meetings: [String] = [], deletedFiles: Int = 0, failedFiles: Int = 0) {
        self.meetings = meetings
        self.deletedFiles = deletedFiles
        self.failedFiles = failedFiles
    }
}

/// Deletes expired audio on the iPhone (DESIGN 4.5, 4.10). One instance per process.
public actor PhoneAudioRetention {
    private let root: URL
    private let clock: any Clock
    private let timeZone: TimeZone
    private let logger: AppLogger
    private let removeFile: @Sendable (URL) throws -> Void
    private var held: [String: Int] = [:]

    /// The time of this instance's last sweep, nil before the first.
    public private(set) var lastSweep: Date?

    public init(root: URL, clock: any Clock, timeZone: TimeZone, logger: AppLogger,
                removeFile: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        self.root = root
        self.clock = clock
        self.timeZone = timeZone
        self.logger = logger
        self.removeFile = removeFile
    }

    /// sweep(days:) when RetentionSchedule.isDue(lastSweep:now: clock.now()); else nil.
    public func sweepIfDue(days: Int) -> RetentionSweepReport? {
        guard RetentionSchedule.isDue(lastSweep: lastSweep, now: clock.now()) else { return nil }
        return sweep(days: days)
    }

    /// Always sweeps and sets lastSweep to clock.now(). There is no suspension
    /// point between the scan and the removals, so a hold either precedes the
    /// scan or follows the whole sweep.
    @discardableResult
    public func sweep(days: Int) -> RetentionSweepReport {
        let now = clock.now()
        lastSweep = now
        let scan: LibraryScan
        do {
            scan = try MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone: timeZone)
                .scan(isCancelled: { false })
        } catch {
            logger.error("audio retention scan failed")
            return RetentionSweepReport()
        }
        let kept = scan.entries.filter { entry in
            held[entry.folder.name, default: 0] == 0 && !RecordingFinisher.isUnfinished(entry.folder)
        }
        var report = RetentionSweepReport()
        for file in AudioRetention.expiredAudio(in: kept, now: now, days: days) {
            do {
                try removeFile(file.url)
                report.deletedFiles += 1
                let name = file.url.deletingLastPathComponent().lastPathComponent
                if !report.meetings.contains(name) { report.meetings.append(name) }
            } catch {
                report.failedFiles += 1
            }
        }
        if report.deletedFiles > 0 {
            logger.info("audio retention removed \(report.deletedFiles) files from \(report.meetings.count) meetings")
        }
        if report.failedFiles > 0 {
            logger.error("audio retention could not remove \(report.failedFiles) files")
        }
        return report
    }

    /// Delete Recording (DESIGN 4.14). Refuses .beingShared while the folder is
    /// held, then .beingTranscribed when `transcriptionInFlight`, then .notFound
    /// when there is no such folder; then removes the audio. Runs on this actor,
    /// so it never overlaps a sweep. Returns the number of files removed.
    public func removeAudio(folderName: String, transcriptionInFlight: Bool) throws -> Int {
        if held[folderName, default: 0] > 0 { throw AudioRemovalError.beingShared }
        if transcriptionInFlight { throw AudioRemovalError.beingTranscribed }
        guard let folder = PhoneMeetingsLocation.folder(named: folderName, in: root) else {
            throw AudioRemovalError.notFound
        }
        let count = try MeetingAudioRemoval.removeAudio(folder, context: nil, timeZone: timeZone,
                                                        removeFile: removeFile)
        logger.info("audio removed by the user, \(count) files")
        return count
    }

    /// Holds `folderName` (a sweep skips it) while `work` runs; released on return and on throw.
    public func whileHolding<T: Sendable>(_ folderName: String,
                                          _ work: @Sendable () async throws -> T) async rethrows -> T {
        held[folderName, default: 0] += 1
        do {
            let value = try await work()
            release(folderName)
            return value
        } catch {
            release(folderName)
            throw error
        }
    }

    private func release(_ folderName: String) {
        let count = held[folderName, default: 0] - 1
        if count > 0 { held[folderName] = count } else { held[folderName] = nil }
    }
}
