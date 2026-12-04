import SwiftUI

/// The open meeting's More menu items (toolbar "..."), in the order shown.
/// Move is a submenu; the other items are buttons.
enum MeetingMoreAction: String, CaseIterable, Identifiable {
    case rename, move, copyRecordingPointer, revealInFinder, delete

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rename: "Rename\u{2026}"
        case .move: "Move to"
        case .copyRecordingPointer: "Copy Recording Pointer"
        case .revealInFinder: "Reveal in Finder"
        case .delete: "Delete\u{2026}"
        }
    }

    var systemImage: String {
        switch self {
        case .rename: "pencil"
        case .move: "folder"
        case .copyRecordingPointer: "doc.on.clipboard"
        case .revealInFinder: "folder"
        case .delete: "trash"
        }
    }

    var isDestructive: Bool { self == .delete }

    /// The menu's groups, separated by dividers.
    static let sections: [[MeetingMoreAction]] = [
        [.rename, .move, .copyRecordingPointer, .revealInFinder],
        [.delete],
    ]
}

/// The toolbar's "..." menu. Every action is enabled; the Move to submenu disables the choices the meeting is already in.
struct MeetingMoreMenu: View {
    /// The Move to submenu's entries for the open meeting.
    let moveChoices: [MacLibraryModel.MoveChoice]
    /// Called with the chosen destination's id.
    let move: (String) -> Void
    /// Called for every action but `.move`, which the submenu handles.
    let perform: (MeetingMoreAction) -> Void

    var body: some View {
        Menu {
            ForEach(Array(MeetingMoreAction.sections.enumerated()), id: \.offset) { index, section in
                if index > 0 { Divider() }
                ForEach(section) { action in
                    if action == .move {
                        Menu {
                            ForEach(moveChoices) { choice in
                                Button { move(choice.id) } label: { Text(verbatim: choice.title) }
                                    .disabled(!choice.isEnabled)
                            }
                        } label: {
                            Text(verbatim: action.title)
                        }
                    } else {
                        Button(role: action.isDestructive ? .destructive : nil) { perform(action) } label: {
                            Text(verbatim: action.title)
                        }
                    }
                }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .menuIndicator(.hidden)
        .help("More")
    }
}
