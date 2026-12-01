import EarshotCore
import SwiftUI

/// The pending list: meetings with audio and no transcript, each with its
/// length, size, mode and status, and the buttons its row allows.
struct MacPendingView: View {
    @Environment(MacPendingModel.self) private var model
    @Environment(MacLibraryModel.self) private var library
    /// Asks the library window for its delete confirmation: the meeting's key and title.
    let requestDelete: (String, String) -> Void

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Text(verbatim: "Pending")
                .font(.title2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 12)
                .padding(.bottom, 6)
            List(selection: selectionBinding) {
                ForEach(model.rows) { row in
                    PendingRowView(
                        row: row,
                        transcribe: { Task { await model.transcribe(key: row.id) } },
                        ignore: { Task { await model.ignore(key: row.id) } },
                        stopIgnoring: { Task { await model.stopIgnoring(key: row.id) } },
                        delete: { requestDelete(row.id, row.title) })
                        .tag(row.id)
                }
            }
            .overlay {
                if model.rows.isEmpty {
                    Text(verbatim: MacPendingList.emptyText)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            Divider()
            HStack {
                if !model.hiddenText.isEmpty {
                    Text(verbatim: model.hiddenText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Show Ignored", isOn: $model.showIgnored)
            }
            .padding(10)
        }
    }

    private var selectionBinding: Binding<String?> {
        Binding(get: { library.selection }, set: { library.select($0) })
    }
}

/// One pending meeting.
private struct PendingRowView: View {
    let row: MacPendingModel.Row
    let transcribe: () -> Void
    let ignore: () -> Void
    let stopIgnoring: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: row.title.isEmpty ? "Untitled" : row.title)
                .font(.headline)
            Text(verbatim: [row.dateText, row.lengthText, row.sizeText, row.modeText, row.contextName ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: "  \u{00B7}  "))
                .font(.caption)
                .foregroundStyle(.secondary)
            if !row.statusText.isEmpty {
                Text(verbatim: row.statusText)
                    .font(.caption)
                    .foregroundStyle(row.isFailure ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if row.canTranscribe { Button("Transcribe", action: transcribe) }
                if row.canIgnore { Button("Ignore", action: ignore) }
                if row.canStopIgnoring { Button("Stop Ignoring", action: stopIgnoring) }
                if row.canDelete { Button("Delete Recording\u{2026}", action: delete) }
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(.vertical, 2)
    }
}
