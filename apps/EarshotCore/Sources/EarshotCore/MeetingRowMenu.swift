import Foundation

public enum MeetingRowAction: String, Sendable, CaseIterable, Identifiable {
    case openTranscript, playRecording, rename, share, deleteRecording, deleteMeeting

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openTranscript: return "Open Transcript"
        case .playRecording: return "Play Recording"
        case .rename: return "Rename"
        case .share: return "Share"
        case .deleteRecording: return "Delete Recording"
        case .deleteMeeting: return "Delete Meeting"
        }
    }

    public var systemImage: String {
        switch self {
        case .openTranscript: return "doc.text"
        case .playRecording: return "play.fill"
        case .rename: return "pencil"
        case .share: return "square.and.arrow.up"
        case .deleteRecording: return "waveform.slash"
        case .deleteMeeting: return "trash"
        }
    }

    public var isDestructive: Bool { self == .deleteRecording || self == .deleteMeeting }
}

/// The iPhone's long-press menu (DESIGN 4.9).
public enum MeetingRowMenu {
    public struct Item: Sendable, Equatable, Identifiable {
        public let action: MeetingRowAction
        public let isEnabled: Bool
        public var id: MeetingRowAction { action }

        public init(_ action: MeetingRowAction, isEnabled: Bool) {
            self.action = action
            self.isEnabled = isEnabled
        }
    }

    /// [] when !canEdit. Otherwise, in MeetingRowAction.allCases order.
    public static func items(canEdit: Bool, hasTranscript: Bool, hasAudio: Bool, hasTranscriptionJob: Bool,
                             transcriptionInFlight: Bool, recordingInProgress: Bool) -> [Item] {
        guard canEdit else { return [] }
        return MeetingRowAction.allCases.compactMap { action in
            switch action {
            case .openTranscript:
                return hasTranscript ? Item(action, isEnabled: true) : nil
            case .playRecording:
                return hasAudio ? Item(action, isEnabled: !recordingInProgress) : nil
            case .rename, .share, .deleteMeeting:
                return Item(action, isEnabled: true)
            case .deleteRecording:
                return MeetingAudioRemoval.isOffered(
                    hasTranscript: hasTranscript, hasAudio: hasAudio, hasTranscriptionJob: hasTranscriptionJob,
                    transcriptionInFlight: transcriptionInFlight) ? Item(action, isEnabled: true) : nil
            }
        }
    }
}
