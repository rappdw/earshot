#if DEBUG
import EarshotCore
import Foundation

extension LibraryModel {
    /// A model over `root` that has no server: its client is always nil, and it
    /// has no transcription, app or recorder model.
    static func forTesting(root: URL) -> LibraryModel {
        let logger = AppLogger.app("library")
        let queue = EarmarkDeletionQueue(fileURL: PhoneMeetingsLocation.deletionQueue(root: root),
                                         clock: SystemClock(), logger: logger)
        let environment = PhoneSummarizerEnvironment(
            root: root, clock: SystemClock(), timeZone: .current, logger: logger,
            makeClient: { nil },
            statusChanged: { _, _ in },
            notesWritten: { _ in })
        let retention = PhoneAudioRetention(root: root, clock: SystemClock(), timeZone: .current, logger: logger)
        return LibraryModel(summarizer: PhoneSummarizer(environment: environment), deletions: queue,
                            root: root, timeZone: .current, transcriptions: nil, retention: retention,
                            clientProvider: { nil })
    }

    /// The queued earmark job ids, as text.
    func pendingDeletionsForTesting() async -> [String] {
        await deletions.pending().map(\.rawValue)
    }
}
#endif
