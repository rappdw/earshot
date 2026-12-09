import Foundation

public enum ShareSaveReason: String, Sendable, CaseIterable { case unreachable, tokenRejected, earmarkTooOld, other }

public enum ShareOutcome: Sendable, Equatable {
    case sent
    case saved(ShareSaveReason)
    /// earmark's detail, verbatim (already token-redacted by EarmarkError).
    case refused(detail: String)
    case notALink(LinkInputProblem)
    case noLink
    case notSetUp
    case couldNotSave

    /// The ShareText line: sent, saved* by reason, refused -> detail (refusedWithoutText when it is
    /// empty after trimming whitespace), notALink -> tooLong for .tooLong else notALink, noLink,
    /// notSetUp, couldNotSave.
    public var message: String {
        switch self {
        case .sent: return ShareText.sent
        case .saved(let reason):
            switch reason {
            case .unreachable: return ShareText.savedUnreachable
            case .tokenRejected: return ShareText.savedTokenRejected
            case .earmarkTooOld: return ShareText.savedEarmarkTooOld
            case .other: return ShareText.savedOther
            }
        case .refused(let detail):
            return detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ShareText.refusedWithoutText : detail
        case .notALink(let problem):
            return problem == .tooLong ? ShareText.tooLong : ShareText.notALink
        case .noLink: return ShareText.noLink
        case .notSetUp: return ShareText.notSetUp
        case .couldNotSave: return ShareText.couldNotSave
        }
    }

    /// True for refused, notALink, noLink, notSetUp and couldNotSave (shown in red).
    public var isProblem: Bool {
        switch self {
        case .sent, .saved: return false
        case .refused, .notALink, .noLink, .notSetUp, .couldNotSave: return true
        }
    }
}

/// The whole share, decided here so `swift test` reaches it (DESIGN 4.18).
public struct ShareSender: Sendable {
    public static let timeout: TimeInterval = 10

    private let inbox: ShareInbox?
    private let clock: any Clock
    private let logger: AppLogger
    private let protect: @Sendable (URL) throws -> Void

    public init(inbox: ShareInbox?, clock: any Clock, logger: AppLogger,
                protect: @escaping @Sendable (URL) throws -> Void) {
        self.inbox = inbox
        self.clock = clock
        self.logger = logger
        self.protect = protect
    }

    /// The order of DESIGN 4.18: check the link, check the setup, save the handoff, send one
    /// request, record the job. Sends at most one request, through `transport`.
    public func share(_ text: String?, setupData: Data?, token: EarmarkToken?,
                      transport: any HTTPTransport) async -> ShareOutcome {
        guard let text else {
            logger.info("share without a web link")
            return .noLink
        }
        let link: LinkAddress
        switch LinkAddress.check(text) {
        case .failure(let problem):
            logger.info("share without a web link")
            return .notALink(problem)
        case .success(let checked):
            link = checked
        }
        guard let inbox, inbox.exists, let setup = ShareSetup.decode(setupData), let token else {
            logger.info("share without setup")
            return .notSetUp
        }

        var handoff = ShareHandoff(id: UUID().uuidString, link: link, sharedAt: clock.now(),
                                   initialPrompt: setup.options.initialPrompt, language: setup.options.language)
        do {
            try inbox.save(handoff, protect: protect)
        } catch {
            logger.error("shared link could not be saved")
            return .couldNotSave
        }

        let client = EarmarkClient(endpoint: setup.endpoint, token: token, transport: transport)
        do {
            let job = try await client.submitLinkDirectly(link, options: setup.options, timeout: Self.timeout)
            handoff.jobID = job.jobID
            do {
                try inbox.save(handoff, protect: protect)
            } catch {
                logger.error("shared link job id not saved")
            }
            logger.info("shared link sent")
            return .sent
        } catch let error as EarmarkError {
            if let status = error.status, [413, 415, 422].contains(status) {
                inbox.discard(id: handoff.id)
                logger.info("shared link refused")
                return .refused(detail: error.detail)
            }
            let reason: ShareSaveReason
            if error.reason == .unauthorized {
                reason = .tokenRejected
            } else if JobRunner<LinkJob>.isTransient(error) {
                reason = .unreachable
            } else {
                reason = .other
            }
            return saved(reason)
        } catch is LinksUnsupportedError {
            return saved(.earmarkTooOld)
        } catch is CancellationError {
            return saved(.unreachable)
        } catch {
            return saved(.other)
        }
    }

    private func saved(_ reason: ShareSaveReason) -> ShareOutcome {
        logger.info("shared link saved for later \(reason)")
        return .saved(reason)
    }
}
