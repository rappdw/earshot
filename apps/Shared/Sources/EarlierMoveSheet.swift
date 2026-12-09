#if os(macOS)
import EarshotCore
import SwiftUI

/// The sheet of the Folders section: asks whether to move a context's earlier
/// meetings, or shows what the move did. Text that holds a title or a folder
/// name is shown as text.
struct EarlierMoveSheetView: View {
    let sheet: EarlierMoveSheet
    let onMove: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch sheet {
            case .prompt(_, let title, let message):
                Text(verbatim: title)
                    .font(.headline)
                Text(verbatim: message)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(EarlierMeetingsText.notNowButton, action: onDismiss)
                        .keyboardShortcut(.cancelAction)
                    Button(EarlierMeetingsText.moveButton, action: onMove)
                        .keyboardShortcut(.defaultAction)
                }
            case .result(let text):
                ScrollView {
                    Text(verbatim: text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 320)
                HStack {
                    Spacer()
                    Button(EarlierMeetingsText.okButton, action: onDismiss)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
#endif
