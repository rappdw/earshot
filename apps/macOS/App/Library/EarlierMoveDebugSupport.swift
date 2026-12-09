#if DEBUG
import EarshotCore
import Foundation

extension MacLibraryModel {
    /// A Settings model over `services` wired to this library: the move
    /// closure, and onContextFoldersChanged to contextFoldersChanged().
    func settingsModelForTesting(services: AppServices) -> SettingsViewModel {
        SettingsViewModel(
            services: services,
            onContextFoldersChanged: { [weak self] in self?.contextFoldersChanged() },
            moveEarlierMeetings: { [weak self] context, progress in
                await self?.moveEarlierMeetings(of: context, progress: progress)
            })
    }

    /// Moves the earlier meetings of "business" or "personal", then waits for
    /// the rescan and the detail reload it causes. Returns the text Settings would show.
    func moveEarlierAndWaitForTesting(_ contextName: String) async -> String {
        guard let context = MeetingContext(rawValue: contextName) else { return "" }
        let text = await moveEarlierMeetings(of: context, progress: { _, _ in })
        await openRefreshTask?.value
        await openDetailTask?.value
        return text
    }
}

extension SettingsViewModel {
    /// A choice of folder, then the recount and the prompt it causes.
    func applyContextFolderAndWaitForTesting(_ url: URL, contextName: String) async {
        applyContextFolder(url, contextName: contextName)
        await earlierTask?.value
    }

    func refreshEarlierCountsForTesting() async { await refreshEarlierCounts() }

    /// The Move Meetings Here button, then the recount and the prompt it causes.
    func offerEarlierMoveAndWaitForTesting(_ contextName: String) async {
        offerEarlierMove(contextName)
        await earlierTask?.value
    }

    /// confirmEarlierMove(), then waits for the move and the recount after it.
    func confirmEarlierMoveAndWaitForTesting() async {
        confirmEarlierMove()
        await earlierTask?.value
    }

    func earlierCountForTesting(_ contextName: String) -> Int {
        contextFolderLines.first { $0.id == contextName }?.earlierCount ?? 0
    }

    func earlierTextForTesting(_ contextName: String) -> String? {
        contextFolderLines.first { $0.id == contextName }?.earlierText
    }

    /// The prompt's title, nil when no prompt is shown.
    var earlierPromptTitleForTesting: String? {
        if case .prompt(_, let title, _)? = earlierMoveSheet { return title }
        return nil
    }

    var earlierPromptMessageForTesting: String? {
        if case .prompt(_, _, let message)? = earlierMoveSheet { return message }
        return nil
    }

    /// The result text, nil when no result is shown.
    var earlierResultForTesting: String? {
        if case .result(let text)? = earlierMoveSheet { return text }
        return nil
    }

    /// Every progress text shown during moves, in order.
    var earlierProgressLogForTesting: [String] { earlierProgressLog }
}
#endif
