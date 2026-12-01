import Foundation
import Synchronization

/// One background URLSession for uploads. Create exactly one per process, at
/// launch, before the app delegate forwards background events. Foundation
/// types only; BackgroundUploads connects it to EarshotCore's tickets.
final class BackgroundUploader: Sendable {
    static let defaultIdentifier = "earshot.uploads"

    enum Outcome: Sendable {
        case answer(HTTPAnswer)
        case failure(any Error)
    }

    typealias Completion = @Sendable (_ taskDescription: String?, _ outcome: Outcome) async -> Void
    typealias Progress = @Sendable (_ taskDescription: String?, _ sent: Int64, _ expected: Int64) -> Void

    let identifier: String
    let session: URLSession
    let delegate: BackgroundUploadDelegate

    /// Tests pass a non-background configuration (URLSessionTransport.makeConfiguration
    /// with StubURLProtocol, so no request leaves the process) and a unique identifier.
    init(identifier: String, configuration: URLSessionConfiguration,
         progress: @escaping Progress, completion: @escaping Completion) {
        self.identifier = identifier
        let delegate = BackgroundUploadDelegate(progress: progress, completion: completion)
        self.delegate = delegate
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    /// Uploads on any network, with no waiting for a good moment (decision 13).
    static func makeBackgroundConfiguration(identifier: String) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.isDiscretionary = false
        #if os(iOS)
        configuration.sessionSendsLaunchEvents = true
        #endif
        configuration.allowsCellularAccess = true
        configuration.allowsExpensiveNetworkAccess = true
        configuration.allowsConstrainedNetworkAccess = true
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }

    /// Returns the task identifier.
    @discardableResult
    func start(_ request: URLRequest, bodyFile: URL, taskDescription: String) -> Int {
        let task = session.uploadTask(with: request, fromFile: bodyFile)
        task.taskDescription = taskDescription
        task.resume()
        return task.taskIdentifier
    }

    /// true and stores the handler when `identifier` is this session's.
    func handleEvents(forSessionIdentifier identifier: String,
                      completionHandler: @escaping @Sendable () -> Void) -> Bool {
        guard identifier == self.identifier else { return false }
        delegate.storeSystemCompletion(completionHandler)
        return true
    }

    /// taskDescription of every task still running or suspended.
    func runningTaskDescriptions() async -> [String] {
        let tasks = await session.allTasks
        return tasks.filter { $0.state == .running || $0.state == .suspended }
            .compactMap(\.taskDescription)
    }

    /// Waits for every completion handler started so far.
    func drain() async {
        await delegate.drain()
    }

    /// error != nil: .failure(error). An HTTPURLResponse: .answer, body as given.
    /// Anything else: .failure(URLError(.badServerResponse)).
    static func outcome(response: URLResponse?, body: Data, error: (any Error)?) -> Outcome {
        if let error { return .failure(error) }
        guard let http = response as? HTTPURLResponse else { return .failure(URLError(.badServerResponse)) }
        return .answer(HTTPAnswer(status: http.statusCode, headers: URLSessionTransport.answerHeaders(http),
                                  body: body))
    }
}

final class BackgroundUploadDelegate: NSObject, URLSessionDataDelegate, Sendable {
    static let maxBodyBytes = 1 << 20

    private struct State {
        var responses: [Int: HTTPURLResponse] = [:]
        var bodies: [Int: Data] = [:]
        var running: [Int: Task<Void, Never>] = [:]
        var started = 0
        var systemCompletion: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())
    private let progress: BackgroundUploader.Progress
    private let completion: BackgroundUploader.Completion

    init(progress: @escaping BackgroundUploader.Progress, completion: @escaping BackgroundUploader.Completion) {
        self.progress = progress
        self.completion = completion
    }

    func storeSystemCompletion(_ handler: @escaping @Sendable () -> Void) {
        state.withLock { $0.systemCompletion = handler }
    }

    func drain() async {
        let tasks = state.withLock { Array($0.running) }
        for (key, task) in tasks {
            await task.value
            state.withLock { _ = $0.running.removeValue(forKey: key) }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse {
            let id = dataTask.taskIdentifier
            state.withLock { $0.responses[id] = http }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        state.withLock { s in
            let have = s.bodies[id]?.count ?? 0
            let room = max(0, Self.maxBodyBytes - have)
            if room > 0 {
                s.bodies[id, default: Data()].append(data.prefix(room))
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progress(task.taskDescription, totalBytesSent, totalBytesExpectedToSend)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let id = task.taskIdentifier
        let stored = state.withLock { $0.responses.removeValue(forKey: id) }
        let body = state.withLock { $0.bodies.removeValue(forKey: id) } ?? Data()
        let outcome = BackgroundUploader.outcome(response: stored ?? task.response, body: body, error: error)
        let description = task.taskDescription
        let completion = completion
        let key = state.withLock { s -> Int in
            s.started += 1
            return s.started
        }
        let handle = Task {
            await completion(description, outcome)
        }
        state.withLock { $0.running[key] = handle }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task {
            await drain()
            let handler = state.withLock { s -> (@Sendable () -> Void)? in
                let handler = s.systemCompletion
                s.systemCompletion = nil
                return handler
            }
            if let handler {
                await MainActor.run { handler() }
            }
        }
    }
}
