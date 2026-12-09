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
        let text = await firstURLText()
        let stored = await Task.detached { ShareKeychain.read() }.value
        let sender = ShareSender(inbox: SharedContainer.inbox(), clock: SystemClock(),
                                 logger: AppLogger.app("share"),
                                 protect: { folder in try DeviceFileProtection.protectFolder(folder) })
        let outcome = await sender.share(text, setupData: stored.setup, token: stored.token,
                                         transport: URLSessionTransport())
        phase = .finished(message: outcome.message, isProblem: outcome.isProblem)
    }

    /// The first URL any attachment can load, as text. The provider stays on the main actor;
    /// the completion handler is marked @Sendable, since the system may call it on any queue,
    /// and touches only the continuation.
    private func firstURLText() async -> String? {
        for case let item as NSExtensionItem in items {
            for provider in item.attachments ?? [] where provider.canLoadObject(ofClass: URL.self) {
                let text = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                    _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in
                        continuation.resume(returning: url?.absoluteString)
                    }
                }
                if let text { return text }
            }
        }
        return nil
    }
}
