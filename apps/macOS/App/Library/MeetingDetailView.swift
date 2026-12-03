import EarshotCore
import SwiftUI

/// The open meeting: header, status, a Transcript / Notes picker and the text.
/// Every string from a file or from earmark is `Text(verbatim:)` or the plain
/// text view; fixed labels may be literals.
struct MeetingDetailView: View {
    let model: MacLibraryModel
    let detail: MacLibraryModel.Detail
    /// The window owns the rename sheet and the delete confirmation.
    let requestRename: () -> Void
    let requestDelete: () -> Void
    @Environment(PlaybackModel.self) private var playback

    private enum Page: Hashable { case transcript, notes }

    @State private var page = Page.transcript

    var body: some View {
        let panel = model.summaryPanel(key: detail.key, hasNotes: detail.hasNotes)
        VStack(alignment: .leading, spacing: 8) {
            header(panel)
            PlaybackControls(model: playback)
                .padding(.horizontal)
            Picker("Show", selection: $page) {
                Text("Transcript").tag(Page.transcript)
                Text("Notes").tag(Page.notes)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            if page == .transcript, playback.availability == .ready, !detail.seekMap.targets.isEmpty {
                Text("Click a time to play from there.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }
            if page == .transcript {
                PlainTextView(text: detail.transcriptText, onClickIndex: { index in
                    if let seconds = model.seekSeconds(atTranscriptIndex: index) { playback.jump(to: seconds) }
                })
            } else {
                PlainTextView(text: detail.notesText)
            }
        }
        .task(id: detail.key + "\u{0}" + detail.playbackFiles.map(\.path).joined(separator: "\u{0}")) {
            playback.load(key: detail.key, files: detail.playbackFiles)
        }
        .onDisappear { playback.close(key: detail.key) }
        .toolbar {
            ToolbarItemGroup {
                Button(panel.summarizeTitle) { model.summarize(key: detail.key) }
                    .disabled(!model.canSummarize(detail))
                Button("Rename\u{2026}", action: requestRename)
                Button("Delete\u{2026}", action: requestDelete)
                Button("Reveal in Finder") { model.revealInFinder(key: detail.key) }
                Button("Copy Recording Pointer") { model.copyRecordingPointer(key: detail.key) }
            }
        }
    }

    @ViewBuilder
    private func header(_ panel: SummaryPanel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: detail.title.isEmpty ? "Untitled" : detail.title)
                .font(.title2)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: summaryLine)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let line = model.transcriptionLine(key: detail.key) {
                HStack {
                    Text(verbatim: line.text)
                        .foregroundStyle(line.isFailure ? Color.red : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if line.canRetry {
                        Button("Retry") { model.retryTranscription(key: detail.key) }
                    }
                }
            }
            ForEach(Array(detail.notices.enumerated()), id: \.offset) { _, notice in
                Text(verbatim: notice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let status = panel.statusText {
                Text(verbatim: status)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(panel.failureLines.enumerated()), id: \.offset) { index, line in
                Text(verbatim: line)
                    .foregroundStyle(index == 0 ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding([.horizontal, .top])
    }

    /// Date, duration and context on one line.
    private var summaryLine: String {
        [detail.dateText, detail.durationText, detail.contextName ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "  \u{00B7}  ")
    }
}
