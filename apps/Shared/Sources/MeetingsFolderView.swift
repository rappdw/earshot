#if os(macOS)
import SwiftUI

/// "Meetings folder: <path or Not chosen>" with a Choose button. Used by
/// setup and settings.
struct MeetingsFolderRow: View {
    let path: String?
    let action: () -> Void

    var body: some View {
        LabeledContent("Meetings folder") {
            HStack {
                Text(path ?? "Not chosen")
                    .foregroundStyle(path == nil ? .secondary : .primary)
                Button("Choose\u{2026}", action: action)
            }
        }
    }
}

/// Shown when the Mac has no meetings folder, or has lost it.
struct MeetingsFolderView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            if let notice = model.noticeText {
                Text(notice)
            }
            if let message = model.folderMessage {
                Text(message).foregroundStyle(.red)
            }
            Button("Choose\u{2026}") {
                Task { await model.chooseMeetingsFolder() }
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding()
        .frame(maxWidth: 480)
    }
}
#endif
