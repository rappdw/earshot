import Foundation
import Testing
@testable import EarshotMac

struct MeetingMoreMenuTests {
    @Test func itemsAndOrder() {
        #expect(MeetingMoreAction.sections.flatMap { $0 }.map(\.title)
            == ["Rename\u{2026}", "Move to", "Copy Recording Pointer", "Reveal in Finder", "Delete\u{2026}"])
    }

    @Test func everyActionAppearsOnce() {
        let flat = MeetingMoreAction.sections.flatMap { $0 }
        #expect(flat.count == MeetingMoreAction.allCases.count)
        #expect(Set(flat) == Set(MeetingMoreAction.allCases))
    }

    @Test func onlyDeleteIsDestructiveAndLast() {
        for action in MeetingMoreAction.allCases {
            #expect(action.isDestructive == (action == .delete))
        }
        #expect(MeetingMoreAction.sections.last == [.delete])
    }
}
