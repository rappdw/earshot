#if DEBUG
import EarshotCore
import Foundation

extension MacTranscriptionModel {
    /// A model over `meetingsRoot` and `applicationSupport`, talking to
    /// https://<host> through URLSessionTransport(protocolClasses:) with a
    /// fixed token and fixed settings, and a notifier that only records
    /// identifiers. Always treated as ready (no AppModel). The app tests cannot
    /// name EarshotCore types, so every parameter is a Foundation type.
    static func forTesting(meetingsRoot: URL, applicationSupport: URL, host: String,
                           protocolClasses: [AnyClass], token: String,
                           userName: String, glossary: String, language: String?) -> MacTranscriptionModel {
        let staging = MacTranscriptionLocation.uploadStaging(applicationSupport: applicationSupport)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let endpoint = EarmarkEndpoint(string: "https://\(host)")
        let earmarkToken = EarmarkToken(token)
        let transport = URLSessionTransport(protocolClasses: protocolClasses)
        let settings = EarshotSettings(userName: userName, glossary: glossary, language: language)
        let relay = TranscriptionRelay()
        return make(
            relay: relay, support: applicationSupport,
            root: { meetingsRoot },
            makeClient: {
                guard let endpoint, let earmarkToken else { return nil }
                return EarmarkClient(endpoint: endpoint, token: earmarkToken, transport: transport)
            },
            settings: { settings },
            notify: { notice in await relay.notified(notice) },
            logger: AppLogger.app("transcription-test"), deletionLogger: AppLogger.app("deletion-test"),
            isReady: { true }, onTokenRejected: {}, askForNotifications: {})
    }

    /// runPass, then waits until the transcriber is idle.
    func runPassAndWaitForTesting() async {
        await transcriber.runPass()
        await transcriber.waitForIdle()
    }

    func retryAndWaitForTesting(id: String) async {
        await transcriber.retry(id: id)
        await transcriber.waitForIdle()
    }

    /// The identifiers of the notifications the notifier was asked to post.
    var postedNotificationIDs: [String] { recordedNotificationIDs }
}

extension MacCallAudioReader {
    /// CallMix.write with a MacCallAudioReader; returns the mix's sample count. For the app tests.
    static func mixForTesting(microphone: URL, callAudio: URL, to destination: URL) throws -> Int {
        let report = try CallMix.write(microphone: microphone, callAudio: callAudio,
                                       reader: MacCallAudioReader(), to: destination)
        return Int(report.mixSamples)
    }
}
#endif
