import Foundation

/// Where the next recording goes, as the record panel shows it (step 24f,
/// DESIGN 4.3). Sticky: a pick holds until relaunch. Locked while recording.
public struct RecordingChoice<Value: Sendable & Equatable>: Sendable, Equatable {
    public private(set) var value: Value
    /// The user picked a value in this process (even the one already shown).
    public private(set) var isChosen: Bool

    public init(start: Value) {
        self.value = start
        self.isChosen = false
    }

    /// Locked: returns false and changes nothing. Otherwise sets value,
    /// isChosen = true, returns true.
    @discardableResult
    public mutating func choose(_ value: Value, locked: Bool) -> Bool {
        guard !locked else { return false }
        self.value = value
        isChosen = true
        return true
    }

    /// Locked or chosen: nothing. Otherwise value = start.
    public mutating func refresh(start: Value, locked: Bool) {
        guard !locked, !isChosen else { return }
        value = start
    }
}

/// Each platform's start value and list of choices.
public enum RecordingChoices {
    /// iPhone, in display order.
    public static let phone: [MeetingContext] = [.business, .personal]

    /// The settings' default context, or business when it is nil (the iPhone
    /// has no meetings-folder choice).
    public static func phoneStart(_ settings: EarshotSettings) -> MeetingContext {
        settings.defaultContext ?? .business
    }

    /// Mac, in display order: business, personal, meetings folder.
    public static let mac: [RecordingDestination] = RecordingDestination.allCases

    /// nil is the meetings folder itself.
    public static func macStart(_ settings: EarshotSettings) -> RecordingDestination {
        RecordingDestination(settings.defaultContext)
    }
}
