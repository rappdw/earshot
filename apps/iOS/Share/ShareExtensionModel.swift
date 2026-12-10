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
        case finished(message: String, isProblem: Bool, report: String?)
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
        let received = await receive()
        let stored = await Task.detached { ShareKeychain.read() }.value
        let sender = ShareSender(inbox: SharedContainer.inbox(), clock: SystemClock(),
                                 logger: AppLogger.app("share"),
                                 protect: { folder in try DeviceFileProtection.protectFolder(folder) })
        let outcome = await sender.share(received.link, setupData: stored.setup, token: stored.token,
                                         transport: URLSessionTransport())
        // The report of what was received goes on screen only when no link was found. It is
        // never logged.
        phase = .finished(message: outcome.message, isProblem: outcome.isProblem,
                          report: outcome == .noLink ? received.report : nil)
    }

    /// What the items hold and the first web link among them (DESIGN 4.18). In the order the host
    /// hands them over, every attachment that can load a URL is loaded as a URL and nothing else,
    /// until a link is taken. The provider stays on the main actor; the completion handler is
    /// marked @Sendable, since the system may call it on any queue, and touches only the
    /// continuation.
    private func receive() async -> ShareReceived {
        let extensionItems = items.compactMap { $0 as? NSExtensionItem }
        var received = ShareReceived(itemCount: extensionItems.count)
        for (index, item) in extensionItems.enumerated() {
            for provider in item.attachments ?? [] {
                let types = provider.registeredTypeIdentifiers
                if received.wantsLoad && provider.canLoadObject(ofClass: URL.self) {
                    let text = await loadURLText(provider)
                    received.record(item: index, types: types, load: text.map(ShareLoad.url) ?? .noURL)
                } else {
                    received.record(item: index, types: types, load: .notTried)
                }
            }
        }
        return received
    }

    private func loadURLText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in
                continuation.resume(returning: url?.absoluteString)
            }
        }
    }
}
