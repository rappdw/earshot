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

    /// forTesting(root:) plus a summary warmer talking to https://<host> through
    /// URLSessionTransport(protocolClasses:) with `token`, its stamp in `root`.
    static func forTesting(root: URL, host: String, protocolClasses: [AnyClass], token: String) -> LibraryModel {
        let logger = AppLogger.app("library")
        let queue = EarmarkDeletionQueue(fileURL: PhoneMeetingsLocation.deletionQueue(root: root),
                                         clock: SystemClock(), logger: logger)
        let environment = PhoneSummarizerEnvironment(
            root: root, clock: SystemClock(), timeZone: .current, logger: logger,
            makeClient: { nil },
            statusChanged: { _, _ in },
            notesWritten: { _ in })
        let retention = PhoneAudioRetention(root: root, clock: SystemClock(), timeZone: .current, logger: logger)
        let endpoint = EarmarkEndpoint(string: "https://\(host)")
        let earmarkToken = EarmarkToken(token)
        let transport = URLSessionTransport(protocolClasses: protocolClasses)
        let warmer = SummaryWarmer(environment: SummaryWarmerEnvironment(
            clock: SystemClock(), logger: AppLogger.app("summary-warm-test"),
            stampFile: PhoneMeetingsLocation.summaryWarmStamp(root: root),
            makeClient: {
                guard let endpoint, let earmarkToken else { return nil }
                return EarmarkClient(endpoint: endpoint, token: earmarkToken, transport: transport)
            }))
        return LibraryModel(summarizer: PhoneSummarizer(environment: environment), deletions: queue,
                            root: root, timeZone: .current, transcriptions: nil, retention: retention,
                            clientProvider: { nil }, warmer: warmer)
    }

    /// meetingOpened, then waits for the warmer.
    func meetingOpenedAndWaitForTesting(folderName: String) async {
        meetingOpened(folderName: folderName)
        await warmer?.waitForIdle()
    }

    /// The queued earmark job ids, as text.
    func pendingDeletionsForTesting() async -> [String] {
        await deletions.pending().map(\.rawValue)
    }
}
#endif
