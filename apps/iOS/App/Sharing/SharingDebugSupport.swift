#if DEBUG
import EarshotCore
import Foundation

extension ShareModel {
    /// A model over `root` and `outgoing`, with its own retention actor over `root`.
    static func forTesting(root: URL, outgoing: URL) -> ShareModel {
        let retention = PhoneAudioRetention(root: root, clock: SystemClock(), timeZone: .current,
                                            logger: AppLogger.app("retention"))
        return ShareModel(root: root, outgoing: outgoing, retention: retention)
    }
}

extension RetentionModel {
    static func forTesting(root: URL) -> RetentionModel {
        let retention = PhoneAudioRetention(root: root, clock: SystemClock(), timeZone: .current,
                                            logger: AppLogger.app("retention"))
        return RetentionModel(retention: retention, days: { 0 })
    }

    /// retention.sweep(days:) now; returns the number of files removed.
    func sweepForTesting(days: Int) async -> Int {
        await retention.sweep(days: days).deletedFiles
    }
}
#endif
