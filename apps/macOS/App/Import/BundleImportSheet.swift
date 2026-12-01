import SwiftUI

/// The sheet over the library window for one `.earshotmeeting` file: what it
/// holds and where to save it, or why it cannot be imported.
struct BundleImportSheet: View {
    let model: MacBundleImportModel

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            switch model.stage {
            case .choosing(let preview)?:
                Text(verbatim: "Import \u{201C}" + preview.title + "\u{201D}")
                    .font(.headline)
                if !preview.dateText.isEmpty {
                    Text(verbatim: preview.dateText)
                }
                Text(verbatim: preview.hasTranscript ? "With transcript" : "No transcript yet")
                Text(verbatim: preview.hasAudio ? "With audio" : "Without audio")
                Text(verbatim: preview.fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Save to", selection: $model.destination) {
                    Text("Business").tag("business")
                    Text("Personal").tag("personal")
                    Text("Meetings folder").tag("root")
                }
                HStack {
                    Spacer()
                    Button("Cancel") { model.dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Import") { model.confirm() }
                        .keyboardShortcut(.defaultAction)
                }
            case .working?:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Importing")
                }
            case .collision(let message)?:
                Text(verbatim: message)
                HStack {
                    Spacer()
                    Button("Cancel") { model.dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Import as Copy") { model.importAsCopy() }
                        .keyboardShortcut(.defaultAction)
                }
            case .failed(let message)?:
                Text(verbatim: message)
                HStack {
                    Spacer()
                    Button("OK") { model.dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            case nil:
                EmptyView()
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
