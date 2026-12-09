#if os(macOS)
import EarshotCore
import SwiftUI

/// The Business and Personal folder rows of Settings' Folders section, the
/// earlier folders that cannot be found, and the last refusal. Text that names
/// a folder is shown as text.
struct ContextFoldersSection: View {
    let model: SettingsViewModel

    var body: some View {
        ForEach(model.contextFolderLines) { line in
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent(line.title) {
                    HStack {
                        Text(verbatim: line.path)
                        Button("Choose\u{2026}") { model.chooseContextFolder(line.id) }
                            .disabled(model.isMovingEarlierMeetings)
                    }
                }
                if line.isMissing {
                    Text(SettingsViewModel.missingFolderText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if model.canMoveEarlierMeetings, let text = line.earlierText {
                    HStack {
                        Text(verbatim: text)
                            .font(.footnote)
                        if model.movingContextName == line.id {
                            ProgressView()
                                .controlSize(.small)
                            Text(verbatim: model.earlierMoveProgressText ?? "")
                                .font(.footnote)
                        } else {
                            Button(EarlierMeetingsText.buttonTitle) { model.offerEarlierMove(line.id) }
                                .disabled(model.isMovingEarlierMeetings)
                        }
                    }
                }
            }
        }
        ForEach(model.earlierFolderLines) { line in
            HStack {
                Text(verbatim: line.text)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Remove") { model.removeEarlierFolder(id: line.id) }
                    .help(SettingsViewModel.removeHelpText)
                    .disabled(model.isMovingEarlierMeetings)
            }
        }
        if let text = model.contextFolderMessage {
            Text(verbatim: text).foregroundStyle(.red)
        }
    }
}
#endif
