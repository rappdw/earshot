/// A button of the iPhone record panel.
public enum RecordControl: String, Sendable, CaseIterable, Identifiable {
    case record, pause, resume, stop

    public var id: String { rawValue }

    /// The word on the button and its accessibility label.
    public var title: String {
        switch self {
        case .record: return "Record"
        case .pause: return "Pause"
        case .resume: return "Resume"
        case .stop: return "Stop"
        }
    }

    /// The SF Symbol.
    public var systemImage: String {
        switch self {
        case .record: return "record.circle"
        case .pause: return "pause.fill"
        case .resume: return "play.fill"
        case .stop: return "stop.fill"
        }
    }
}

/// What the iPhone record panel shows. The enabled rules are the recorder
/// model's; this decides only which controls appear and whether the level
/// bar shows.
public struct RecordPanel: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public let control: RecordControl
        public let isEnabled: Bool
        public var id: RecordControl { control }

        public init(_ control: RecordControl, isEnabled: Bool) {
            self.control = control
            self.isEnabled = isEnabled
        }
    }

    /// In display order.
    public let items: [Item]
    /// The input level bar is shown.
    public let showsLevel: Bool

    public init(phase: RecordingPhaseName, canStart: Bool, canPause: Bool,
                canResume: Bool, canStop: Bool) {
        switch phase {
        case .idle:
            items = [Item(.record, isEnabled: canStart)]
            showsLevel = false
        case .recording:
            items = [Item(.pause, isEnabled: canPause), Item(.stop, isEnabled: canStop)]
            showsLevel = true
        case .paused, .interrupted:
            items = [Item(.resume, isEnabled: canResume), Item(.stop, isEnabled: canStop)]
            showsLevel = true
        }
    }
}
