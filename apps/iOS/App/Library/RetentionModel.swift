import EarshotCore
import Foundation

/// Runs PhoneAudioRetention from the scene phase: a sweep when the app becomes
/// active, then an hourly check while it stays active. EarshotCore decides what
/// is deleted and when a sweep is due; this class only calls it.
@MainActor
final class RetentionModel {
    let retention: PhoneAudioRetention
    private let days: @MainActor () -> Int
    private let listChanged: @MainActor () async -> Void
    private var loop: Task<Void, Never>?

    init(retention: PhoneAudioRetention, days: @escaping @MainActor () -> Int,
         listChanged: @escaping @MainActor () async -> Void = {}) {
        self.retention = retention
        self.days = days
        self.listChanged = listChanged
    }

    static func live(recorder: RecorderModel) -> RetentionModel {
        let root = PhoneMeetingsLocation.root(applicationSupport: URL.applicationSupportDirectory)
        let retention = PhoneAudioRetention(root: root, clock: SystemClock(), timeZone: .current,
                                            logger: AppLogger.app("retention"))
        return RetentionModel(
            retention: retention,
            days: { PhoneEarmarkAccess.currentSettings().audioRetentionDays },
            listChanged: { [weak recorder] in await recorder?.refreshList() })
    }

    /// Active: sweepIfDue now, then start the hourly loop if none runs.
    /// Background: cancel the loop. Other phases: nothing.
    func scenePhaseChanged(isActive: Bool, isBackground: Bool) {
        if isActive {
            Task { await sweepIfDue() }
            if loop == nil {
                loop = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(3600))
                        if Task.isCancelled { return }
                        await self?.sweepIfDue()
                    }
                }
            }
        } else if isBackground {
            loop?.cancel()
            loop = nil
        }
    }

    func sweepIfDue() async {
        let days = self.days()
        let report = await retention.sweepIfDue(days: days)
        if (report?.deletedFiles ?? 0) > 0 { await listChanged() }
    }
}
