import EarshotCore
import Foundation

/// Connects BackgroundUploader to EarshotCore's tickets. Thin: right by reading.
final class BackgroundUploads: Sendable {
    enum StartError: Error { case invalidTicket }

    let stagingDirectory: URL
    private let uploader: BackgroundUploader

    init(stagingDirectory: URL, identifier: String = BackgroundUploader.defaultIdentifier,
         onProgress: @escaping @Sendable (UploadTicket, Int64, Int64) -> Void,
         onCompletion: @escaping @Sendable (UploadTicket, UploadResult) async -> Void) {
        let logger = AppLogger.app("upload")
        self.stagingDirectory = stagingDirectory
        uploader = BackgroundUploader(
            identifier: identifier,
            configuration: BackgroundUploader.makeBackgroundConfiguration(identifier: identifier),
            progress: { description, sent, expected in
                guard let ticket = UploadTicket(taskDescription: description) else { return }
                onProgress(ticket, sent, expected)
            },
            completion: { description, outcome in
                guard let ticket = UploadTicket(taskDescription: description) else {
                    logger.error("upload finished without a readable ticket")
                    return
                }
                let result: UploadResult
                switch outcome {
                case .answer(let answer):
                    result = .response(HTTPResponse(
                        status: answer.status,
                        headers: HTTPHeaders(answer.headers.map { (name: $0.name, value: $0.value) }),
                        body: answer.body))
                case .failure(let error):
                    result = .noResponse(error)
                }
                await onCompletion(ticket, result)
                try? FileManager.default.removeItem(at: ticket.bodyURL(in: stagingDirectory))
            })
    }

    /// Makes the ticket, else throws .invalidTicket; sends `upload.request`
    /// through URLSessionTransport.urlRequest and the uploader.
    func start(_ upload: PreparedUpload, meeting: String, slot: String, now: Date) throws -> UploadTicket {
        guard let ticket = UploadTicket(upload: upload, meeting: meeting, slot: slot,
                                        stagingDirectory: stagingDirectory, createdAt: now) else {
            throw StartError.invalidTicket
        }
        let request = URLSessionTransport.urlRequest(
            method: upload.request.method.rawValue, url: upload.request.url,
            headers: upload.request.headers.fields, timeout: upload.request.timeout)
        uploader.start(request, bodyFile: upload.bodyURL, taskDescription: ticket.taskDescription)
        return ticket
    }

    func handleEvents(forSessionIdentifier identifier: String,
                      completionHandler: @escaping @Sendable () -> Void) -> Bool {
        uploader.handleEvents(forSessionIdentifier: identifier, completionHandler: completionHandler)
    }

    func inFlightTickets() async -> [UploadTicket] {
        await uploader.runningTaskDescriptions().compactMap { UploadTicket(taskDescription: $0) }
    }
}

extension BackgroundUploads: BackgroundUploading {}
