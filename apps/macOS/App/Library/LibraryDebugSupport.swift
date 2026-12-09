#if DEBUG
import AppKit
import EarshotCore
import Foundation

extension MacLibraryModel {
    /// A model over `meetingsRoot` and `applicationSupport`, talking to
    /// https://<host> through URLSessionTransport(protocolClasses:) with a
    /// fixed token, a named pasteboard, no folder watcher, and always ready.
    /// It has its own transcription model. The app tests cannot name
    /// EarshotCore types, so every parameter is a Foundation type. `warms`
    /// gives the transcription model a summary warmer (step 24q).
    static func forTesting(meetingsRoot: URL, applicationSupport: URL, host: String,
                           protocolClasses: [AnyClass], token: String,
                           pasteboardName: String, warms: Bool = false,
                           contextFolders: ContextFolderAccess? = nil,
                           watches: Bool = false) -> MacLibraryModel {
        let access = contextFolders ?? ContextFolderAccess.forTesting()
        let transcription = MacTranscriptionModel.forTesting(
            meetingsRoot: meetingsRoot, applicationSupport: applicationSupport, host: host,
            protocolClasses: protocolClasses, token: token, userName: "Alex", glossary: "", language: nil,
            warms: warms, contextFolders: access)
        let endpoint = EarmarkEndpoint(string: "https://\(host)")
        let earmarkToken = EarmarkToken(token)
        let transport = URLSessionTransport(protocolClasses: protocolClasses)
        let relay = LibraryRelay()
        let summarizer = makeSummarizer(
            relay: relay, logger: AppLogger.app("library-test"),
            layout: { await MainActor.run { access.layout(meetingsFolder: meetingsRoot) } },
            makeClient: {
                guard let endpoint, let earmarkToken else { return nil }
                return EarmarkClient(endpoint: endpoint, token: earmarkToken, transport: transport)
            })
        // A named pasteboard, never the general one. A failable or a plain
        // initializer both fit an optional.
        let named: NSPasteboard? = NSPasteboard(name: NSPasteboard.Name(rawValue: pasteboardName))
        let pasteboard = named ?? NSPasteboard.withUniqueName()
        let model = MacLibraryModel(
            transcription: transcription, summarizer: summarizer, relay: relay, support: applicationSupport,
            timeZone: .current, watches: watches, pasteboard: pasteboard,
            layout: { access.layout(meetingsFolder: meetingsRoot) },
            scanLayout: {
                access.resolve()
                return access.layout(meetingsFolder: meetingsRoot)
            },
            usableRoot: { meetingsRoot },
            pruneEarlier: { access.prune(emptyEarlierIDs: $0) },
            isReady: { true },
            folderLost: {}, onTokenRejected: {})
        relay.set(model)
        return model
    }

    /// Refreshes, then waits until every queued rescan is done.
    func refreshAndWaitForTesting() async {
        refresh()
        await openRefreshTask?.value
    }

    /// Selects a meeting and waits for its detail to load.
    func selectAndWaitForTesting(_ key: String) async {
        select(key)
        await openDetailTask?.value
    }

    /// Selects a meeting, waits for its detail to load, then for the warm call it caused.
    func selectAndWaitForWarmForTesting(_ key: String) async {
        select(key)
        await openDetailTask?.value
        await transcription.waitForWarmForTesting()
    }

    /// selectMany, then waits for the detail task and the warmer.
    func selectManyAndWaitForWarmForTesting(_ keys: Set<String>) async {
        selectMany(keys)
        await openDetailTask?.value
        await transcription.waitForWarmForTesting()
    }

    /// Waits for every summary task, the rescan and the detail reload they cause.
    func waitForSummariesForTesting() async {
        await summarizer.waitForIdle()
        await openRefreshTask?.value
        await openDetailTask?.value
    }

    /// The ids (meeting keys) of the list's rows, in order.
    var rowIDsForTesting: [String] { rows.map(\.id) }
    var rowTitlesForTesting: [String] { rows.map(\.title) }

    /// Whether Delete Recording is offered for the row with this key; nil when there is no such row.
    func canDeleteRecordingForTesting(key: String) -> Bool? {
        rows.first { $0.id == key }?.canDeleteRecording
    }

    /// "<id>:<title>:<enabled|disabled>" for each Move to choice of these meetings.
    func moveChoicesForTesting(_ keys: [String]) -> [String] {
        moveChoices(for: Set(keys)).map { "\($0.id):\($0.title):\($0.isEnabled ? "enabled" : "disabled")" }
    }

    /// Moves the meetings, then waits for the rescan and the detail reload it causes.
    func moveAndWaitForTesting(_ keys: [String], to destinationID: String) async -> Bool {
        let ok = await move(keys: Set(keys), to: destinationID)
        await openRefreshTask?.value
        await openDetailTask?.value
        return ok
    }

    /// Asks for Transcribe Again for these meetings and waits for the rescan and the detail reload.
    func transcribeAgainAndWaitForTesting(_ keys: [String]) async -> Bool {
        let ok = await transcribeAgain(keys: keys)
        await openRefreshTask?.value
        await openDetailTask?.value
        return ok
    }

    /// Waits until the transcriber has no task, then for the rescan that follows.
    func waitForTranscriptionIdleForTesting() async {
        await waitForTranscriberIdle()
        refresh()
        await openRefreshTask?.value
        await openDetailTask?.value
    }

    /// What the row offers; nil when there is no such row.
    func rowFlagsForTesting(key: String) -> (offered: Bool, requested: Bool, canSummarize: Bool,
                                             canDeleteRecording: Bool)? {
        rows.first { $0.id == key }.map {
            (offered: $0.canTranscribeAgain, requested: $0.isTranscribingAgain, canSummarize: $0.canSummarize,
             canDeleteRecording: $0.canDeleteRecording)
        }
    }

    /// The Transcribe Again lines the open meeting shows, then its transcription line.
    func detailLinesForTesting() -> [String] {
        guard let detail else { return [] }
        var lines: [String] = []
        switch detail.transcribeAgain {
        case .offered: lines.append(MacTranscribeAgain.offeredText)
        case .requested: lines.append(MacTranscribeAgain.requestedText)
        case .notOffered: break
        }
        if detail.summaryIsFromEarlierTranscript { lines.append(MacTranscribeAgain.earlierSummaryText) }
        if let line = transcriptionLine(key: detail.key) { lines.append(line.text) }
        return lines
    }

    /// The meetings among `keys` that offer Transcribe Again, in the list's order.
    func transcribeAgainKeysForTesting(_ keys: [String]) -> [String] { transcribeAgainKeys(for: Set(keys)) }

    /// The confirmation's title for these meetings.
    func transcribeAgainTitleForTesting(_ keys: [String]) -> String? { transcribeAgainPrompt(for: keys)?.title }

    func selectManyForTesting(_ keys: [String]) { selectMany(Set(keys)) }
    var selectedKeysForTesting: [String] { selectedKeys.sorted() }
    func setImportingForTesting(_ importing: Bool) { isImporting = { importing } }
    func setDeliveringForTesting(_ on: Bool) { isDelivering = { on } }

    /// The lines the library shows above its list for a current folder that cannot be found.
    var folderNoticesForTesting: [String] { folderNotices }

    /// The layout the actions use has no chosen folder.
    var currentLayoutIsStandardForTesting: Bool { currentLayout?.isStandard ?? false }

    /// The file names the open meeting's player would open, in order.
    var detailPlaybackFileNamesForTesting: [String] {
        detail?.playbackFiles.map(\.lastPathComponent) ?? []
    }
    var detailTranscriptForTesting: String? { detail?.transcriptText }
    var detailNotesForTesting: String? { detail?.notesText }
    var pasteboardStringForTesting: String? { pasteboardString }

    /// Releases the named pasteboard the model wrote to.
    func releasePasteboardForTesting() { releasePasteboard() }
}
#endif
