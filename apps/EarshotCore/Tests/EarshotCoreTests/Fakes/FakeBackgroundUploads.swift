import Foundation
import EarshotCore

/// A BackgroundUploading that starts nothing: it records what it was asked to
/// send and lists the tickets as in flight until a test finishes them.
final class FakeBackgroundUploads: BackgroundUploading, @unchecked Sendable {
    struct Started: Sendable {
        let ticket: UploadTicket
        let request: HTTPRequest
        /// The staged body, read when start was called.
        let bodyBytes: Data?
    }

    struct StartRefused: Error {}

    private let lock = NSLock()
    private let staging: URL
    private var running: [UploadTicket] = []
    private var log: [Started] = []
    private var refuseNext = false

    init(stagingDirectory: URL) { staging = stagingDirectory }

    /// The next start throws, once.
    var failNextStart: Bool {
        get { lock.withLock { refuseNext } }
        set { lock.withLock { refuseNext = newValue } }
    }

    var inFlight: [UploadTicket] {
        get { lock.withLock { running } }
        set { lock.withLock { running = newValue } }
    }

    var started: [Started] { lock.withLock { log } }

    /// The upload ended: it is no longer in flight.
    func finish(_ ticket: UploadTicket) {
        lock.withLock { running.removeAll { $0.id == ticket.id } }
    }

    func start(_ upload: PreparedUpload, meeting: String, slot: String, now: Date) async throws -> UploadTicket {
        if lock.withLock({ () -> Bool in
            let refuse = refuseNext
            refuseNext = false
            return refuse
        }) { throw StartRefused() }
        guard let ticket = UploadTicket(upload: upload, meeting: meeting, slot: slot,
                                        stagingDirectory: staging, createdAt: now) else {
            throw StartRefused()
        }
        let body = try? Data(contentsOf: upload.bodyURL)
        lock.withLock {
            log.append(Started(ticket: ticket, request: upload.request, bodyBytes: body))
            running.append(ticket)
        }
        return ticket
    }

    func inFlightTickets() async -> [UploadTicket] { inFlight }
}
