import Foundation

/// The rule that decides a call has ended (step 24t). Pure. Holds process ids
/// in memory for the length of one recording; never stored, logged or shown.
public struct CallEndWatch: Sendable, Equatable {
    /// Seconds every watched process must stay quiet before earshot asks.
    public static let quietSeconds: TimeInterval = 10

    public enum Phase: Sendable, Equatable {
        /// No question open; an end asks.
        case watching
        /// A question is open.
        case asking(id: String)
        /// Keep Recording; waits for a microphone to be taken again.
        case kept
    }

    public let recordingID: String
    public private(set) var phase: Phase = .watching

    private var seen: Set<Int32> = []
    private var quietSince: Date?
    private var asked = 0

    /// `recordingID` prefixes the question ids ("<recordingID>-1", "-2", ...).
    public init(recordingID: String) {
        self.recordingID = recordingID
    }

    /// How many processes have run microphone input in this recording (for a log count).
    public var seenCount: Int { seen.count }

    /// The open question's id, or nil.
    public var openQuestionID: String? {
        if case .asking(let id) = phase { return id }
        return nil
    }

    /// Applies one look taken at `now`.
    public mutating func observe(_ snapshot: AudioActivitySnapshot, at now: Date) -> CallEndEvent {
        let others = snapshot.processes.filter { $0.pid != snapshot.ownPID }
        let holding = others.filter { $0.isRunningInput }
        for process in holding { seen.insert(process.pid) }
        guard !seen.isEmpty else { return .none }

        let active = others.contains { seen.contains($0.pid) && ($0.isRunningInput || $0.isRunningOutput) }
        if active {
            quietSince = nil
            guard !holding.isEmpty else { return .none }
            switch phase {
            case .asking:
                phase = .watching
                return .withdrawn
            case .kept:
                phase = .watching
                return .rearmed
            case .watching:
                return .none
            }
        }

        guard case .watching = phase else { return .none }
        if let since = quietSince, now >= since {
            if now.timeIntervalSince(since) >= Self.quietSeconds {
                asked += 1
                let id = "\(recordingID)-\(asked)"
                phase = .asking(id: id)
                quietSince = nil
                return .asked(id: id)
            }
        } else {
            quietSince = now
        }
        return .none
    }

    /// The user's answer to question `questionID`.
    public mutating func answer(_ answer: CallEndAnswer, questionID: String) -> CallEndAnswerOutcome {
        guard openQuestionID == questionID else { return .ignored }
        switch answer {
        case .stop:
            return .stopRecording
        case .keep:
            phase = .kept
            return .keptRecording
        }
    }
}

public enum CallEndEvent: Sendable, Equatable {
    case none
    /// A question opened.
    case asked(id: String)
    /// The open question closed: a microphone was taken again.
    case withdrawn
    /// After Keep Recording, a microphone was taken again.
    case rearmed
}

/// The two answers. rawValue is logged.
public enum CallEndAnswer: String, Sendable, CaseIterable {
    case stop, keep

    /// CallEndText.stopActionID -> .stop, keepActionID -> .keep, anything else nil
    /// (the default action and the dismiss action are not answers).
    public init?(actionIdentifier: String) {
        switch actionIdentifier {
        case CallEndText.stopActionID: self = .stop
        case CallEndText.keepActionID: self = .keep
        default: return nil
        }
    }
}

public enum CallEndAnswerOutcome: Sendable, Equatable {
    /// The caller stops the recording as the Stop button does.
    case stopRecording
    case keptRecording
    /// No such open question.
    case ignored
}

public enum CallEndText {
    public static let line = "The call seems to have ended. Stop the recording?"
    public static let stopButton = "Stop"
    public static let keepButton = "Keep Recording"
    public static let notificationTitle = "The call seems to have ended"
    public static let notificationBody = "\(AppName.display) is still recording. Stop the recording, or keep recording?"
    public static let notificationID = "earshot-call-ended"
    public static let categoryID = "earshot-call-ended"
    public static let stopActionID = "earshot-call-end-stop"
    public static let keepActionID = "earshot-call-end-keep"
    /// The userInfo key holding the question id.
    public static let questionKey = "question"
}
