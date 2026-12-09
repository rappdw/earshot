#if DEBUG
import EarshotCore
import Foundation

extension LinkModel {
    /// A model over `root`, talking to https://<host> through
    /// URLSessionTransport(protocolClasses:) with `token`, with no waiting between
    /// polls, and settings with the given glossary, language and default context
    /// (a MeetingContext raw value or nil). It has no app or recorder model, so
    /// runPass always runs. `sharesFolder` is the App Group's Shares folder (nil: no share import).
    static func forTesting(root: URL, host: String, protocolClasses: [AnyClass], token: String,
                           glossary: String? = nil, language: String? = nil,
                           defaultContext: String? = "business", sharesFolder: URL? = nil) -> LinkModel {
        let logger = AppLogger.app("links")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let endpoint = EarmarkEndpoint(string: "https://\(host)")
        let earmarkToken = EarmarkToken(token)
        let transport = URLSessionTransport(protocolClasses: protocolClasses)
        let settings = EarshotSettings(glossary: glossary ?? "", language: language,
                                       defaultContext: defaultContext.flatMap { MeetingContext(rawValue: $0) })
        let queue = EarmarkDeletionQueue(fileURL: PhoneMeetingsLocation.deletionQueue(root: root),
                                         clock: SystemClock(), logger: logger)
        let environment = LinkTranscriberEnvironment(
            root: root, clock: SystemClock(), timeZone: .current, policy: JobRunnerPolicy(pollInterval: 0),
            logger: logger,
            makeClient: {
                guard let endpoint, let earmarkToken else { return nil }
                return EarmarkClient(endpoint: endpoint, token: earmarkToken, transport: transport)
            },
            settings: { settings },
            notify: { _ in },
            rowsChanged: { _ in },
            deletions: queue,
            protectFolder: { folder in try DeviceFileProtection.protectFolder(folder) },
            shareInbox: sharesFolder.map { ShareInbox(folder: $0) })
        return LinkModel(tracker: LinkTranscriber(environment: environment), root: root, needsSetup: false)
    }

    /// The request key of a link with the given glossary and language (what a ledger entry
    /// must carry for a resumed job to be followed, not sent again); nil when the link is refused.
    static func requestKeyForTesting(link: String, glossary: String? = nil, language: String? = nil) -> String? {
        guard case .success(let address) = LinkAddress.check(link) else { return nil }
        let options = LinkOptions(initialPrompt: InitialPrompt.trim(glossary).text, language: language)
        return try? LinkJob(link: address, options: options).requestKey()
    }

    /// Waits for every link task, then refreshes the rows.
    func waitForIdleForTesting() async {
        await tracker.waitForIdle()
        show(await tracker.rows())
    }

    /// The ledger file's text, or nil when there is none.
    func ledgerTextForTesting() -> String? {
        try? String(contentsOf: PhoneMeetingsLocation.linkLedger(root: root), encoding: .utf8)
    }

    /// The same as runPass(), then waits and refreshes the rows.
    func runPassAndWaitForTesting() async {
        await tracker.runPass()
        await waitForIdleForTesting()
    }
}

extension ShareSetupPublisher {
    /// sync over a FilePreferenceStore at `preferencesFile` holding `server` and settings with
    /// `glossary` and `language`, into the item of `service`; returns the item's text afterwards
    /// (nil when there is none).
    static func syncForTesting(ready: Bool?, service: String, preferencesFile: URL, server: String?,
                               glossary: String, language: String?) -> String? {
        try? FileManager.default.createDirectory(at: preferencesFile.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let store = FilePreferenceStore(fileURL: preferencesFile, logger: AppLogger.app("preferences"))
        if let server {
            store.set(server, forKey: PreferenceKey.serverURL)
        } else {
            store.removeObject(forKey: PreferenceKey.serverURL)
        }
        store.set(EarshotSettings(glossary: glossary, language: language).encoded(), forKey: PreferenceKey.settings)
        let item = KeychainItem(service: service, account: "share-setup")
        sync(ready: ready, item: item, preferences: store)
        guard let data = try? item.read() else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
#endif
