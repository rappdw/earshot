import EarshotCore
import Foundation
import Observation

/// What the extension reads from the Keychain, off the main actor. A Keychain error reads as
/// "nothing stored", which the sender answers with "open the app first".
private enum ShareKeychain {
    static func read() -> (token: EarmarkToken?, setup: Data?) {
        let token = try? KeychainTokenStore().read()
        let setup = try? KeychainItem.shareSetup.read()
        return (token, setup)
    }
}

/// Loads the shared link, runs EarshotCore's ShareSender and shows its one line. Thin: every
/// decision is in EarshotCore.
@MainActor @Observable
final class ShareExtensionModel {
    enum Phase: Equatable {
        case sending
        case finished(message: String, isProblem: Bool)
    }

    private(set) var phase: Phase = .sending
    @ObservationIgnored private var context: NSExtensionContext?
    @ObservationIgnored private var items: [Any] = []
    @ObservationIgnored private var started = false

    func start(items: [Any], context: NSExtensionContext?) {
        guard !started else { return }
        started = true
        self.context = context
        self.items = items
        Task { await self.run() }
    }

    func close() {
        context?.completeRequest(returningItems: [], completionHandler: nil)
    }

    private func run() async {
        let text = await webLinkText()
        let stored = await Task.detached { ShareKeychain.read() }.value
        let sender = ShareSender(inbox: SharedContainer.inbox(), clock: SystemClock(),
                                 logger: AppLogger.app("share"),
                                 protect: { folder in try DeviceFileProtection.protectFolder(folder) })
        let outcome = await sender.share(text, setupData: stored.setup, token: stored.token,
                                         transport: URLSessionTransport())
        phase = .finished(message: outcome.message, isProblem: outcome.isProblem)
    }

    /// The one web link among the items, as text (DESIGN 4.18). Only attachments that are web
    /// links by the activation rule are loaded, and only as URLs; an image, a file or text is
    /// never loaded. The provider stays on the main actor; the completion handler is marked
    /// @Sendable, since the system may call it on any queue, and touches only the continuation.
    private func webLinkText() async -> String? {
        let providers = items.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        let attachments = providers.map {
            ShareAttachment(offersURL: $0.hasItemConformingToTypeIdentifier(ShareLinkChoice.urlType),
                            offersFileURL: $0.hasItemConformingToTypeIdentifier(ShareLinkChoice.fileURLType))
        }
        var loaded: [String?] = []
        for index in ShareLinkChoice.candidates(attachments) {
            let provider = providers[index]
            guard provider.canLoadObject(ofClass: URL.self) else { loaded.append(nil); continue }
            let text = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in
                    continuation.resume(returning: url?.absoluteString)
                }
            }
            loaded.append(text)
        }
        return ShareLinkChoice.choose(loaded)
    }
}
