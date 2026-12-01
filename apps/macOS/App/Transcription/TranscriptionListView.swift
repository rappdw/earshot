import SwiftUI

/// One transcription row. Titles and statuses come from the user's files and
/// from earmark, so they are shown as text, never as markup or localized keys.
struct TranscriptionRowView: View {
    let row: MacTranscriptionModel.Row
    let showsDate: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: row.title.isEmpty ? "Untitled" : row.title)
                .font(.headline)
            if showsDate, let date = row.startedAt {
                Text(verbatim: date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: row.statusText)
                .foregroundStyle(row.isFailure ? Color.red : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(row.notices.enumerated()), id: \.offset) { _, notice in
                Text(verbatim: notice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if row.canRetry {
                Button("Retry", action: retry)
            }
        }
    }
}

/// The three newest rows, in the menu-bar window. Nothing shows until there is one.
struct TranscriptionMenuSection: View {
    let model: MacTranscriptionModel

    var body: some View {
        let rows = model.menuRows
        if !rows.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Transcriptions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(rows) { row in
                    TranscriptionRowView(row: row, showsDate: false) { model.retry(id: row.id) }
                }
            }
        }
    }
}
