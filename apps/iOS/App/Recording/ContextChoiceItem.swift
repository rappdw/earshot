import EarshotCore
import Foundation

/// One segment of the context selector, as Foundation values.
struct ContextChoiceItem: Identifiable, Equatable {
    /// MeetingContext raw value: "business" or "personal".
    let id: String
    /// "Business" or "Personal".
    let title: String

    /// RecordingChoices.phone, in order.
    static let all: [ContextChoiceItem] = RecordingChoices.phone.map {
        ContextChoiceItem(id: $0.rawValue, title: $0.title)
    }
}
