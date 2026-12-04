import SwiftUI

/// The open meeting's More menu items (toolbar "..."), in the order shown.
/// Step 24k adds its Move item here.
enum MeetingMoreAction: String, CaseIterable, Identifiable {
    case rename, copyRecordingPointer, revealInFinder, delete

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rename: "Rename\u{2026}"
        case .copyRecordingPointer: "Copy Recording Pointer"
        case .revealInFinder: "Reveal in Finder"
        case .delete: "Delete\u{2026}"
        }
    }

    var systemImage: String {
        switch self {
        case .rename: "pencil"
        case .copyRecordingPointer: "doc.on.clipboard"
        case .revealInFinder: "folder"
        case .delete: "trash"
        }
    }

    var isDestructive: Bool { self == .delete }

    /// The menu's groups, separated by dividers.
    static let sections: [[MeetingMoreAction]] = [
        [.rename, .copyRecordingPointer, .revealInFinder],
        [.delete],
    ]
}

/// The toolbar's "..." menu. Every item is enabled.
struct MeetingMoreMenu: View {
    let perform: (MeetingMoreAction) -> Void

    var body: some View {
        Menu {
            ForEach(Array(MeetingMoreAction.sections.enumerated()), id: \.offset) { index, section in
                if index > 0 { Divider() }
                ForEach(section) { action in
                    Button(role: action.isDestructive ? .destructive : nil) { perform(action) } label: {
                        Text(verbatim: action.title)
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
