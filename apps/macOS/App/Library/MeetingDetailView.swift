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
    /// Opens the Transcribe Again confirmation for this meeting (DESIGN 4.16).
    var requestTranscribeAgain: () -> Void = {}
    @Environment(PlaybackModel.self) private var playback

    private enum Page: Hashable { case transcript, notes }

    @State private var page = Page.transcript

    var body: some View {
        let panel = model.summaryPanel(key: detail.key, hasNotes: detail.hasNotes)
        VStack(alignment: .leading, spacing: 8) {
            header(panel)
            if let source = detail.sourceText {
                // A link item has no audio: its link is shown as plain, selectable text, never opened.
                Text(verbatim: LinkText.sourcePrefix + source)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            } else {
                PlaybackControls(model: playback)
                    .padding(.horizontal)
            }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: detail.key + "\u{0}" + detail.playbackFiles.map(\.path).joined(separator: "\u{0}")) {
            playback.load(key: detail.key, files: detail.playbackFiles)
        }
        .onDisappear { playback.close(key: detail.key) }
        .toolbar {
            ToolbarItemGroup {
                Button(panel.summarizeTitle) { model.summarize(key: detail.key) }
                    .disabled(!model.canSummarize(detail))
                MeetingMoreMenu(moveChoices: model.moveChoices(for: [detail.key]), move: { destinationID in
                    playback.close(key: detail.key)
                    Task { _ = await model.move(keys: [detail.key], to: destinationID) }
                }, perform: perform)
            }
        }
    }

    private func perform(_ action: MeetingMoreAction) {
        switch action {
        case .rename: requestRename()
        case .move: break
        case .copyRecordingPointer: model.copyRecordingPointer(key: detail.key)
        case .revealInFinder: model.revealInFinder(key: detail.key)
        case .delete: requestDelete()
        }
    }

    @ViewBuilder
    private func header(_ panel: SummaryPanel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let shownTitle = detail.title.isEmpty ? "Untitled" : detail.title
            Text(verbatim: shownTitle)
                .font(.title2)
                .lineLimit(Self.titleLineLimit)
                .truncationMode(.tail)
                .help(Text(verbatim: shownTitle))
            Text(verbatim: summaryLine)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(Text(verbatim: summaryLine))
            if let line = model.transcriptionLine(key: detail.key) {
                HStack {
                    Text(verbatim: line.text)
                        .foregroundStyle(line.isFailure ? Color.red : Color.primary)
                        .lineLimit(Self.statusLineLimit)
                        .truncationMode(.tail)
                        .help(Text(verbatim: line.text))
                    if line.canRetry {
                        Button("Retry") { model.retryTranscription(key: detail.key) }
                    }
                }
            }
            ForEach(Array(detail.notices.enumerated()), id: \.offset) { _, notice in
                Text(verbatim: notice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(Self.statusLineLimit)
                    .truncationMode(.tail)
                    .help(Text(verbatim: notice))
            }
            switch detail.transcribeAgain {
            case .offered:
                HStack {
                    noteLine(MacTranscribeAgain.offeredText)
                    Button(MacTranscribeAgain.menuTitle) { requestTranscribeAgain() }
                }
            case .requested:
                noteLine(MacTranscribeAgain.requestedText)
            case .notOffered:
                EmptyView()
            }
            if detail.summaryIsFromEarlierTranscript {
                noteLine(MacTranscribeAgain.earlierSummaryText)
            }
            if let status = panel.statusText {
                Text(verbatim: status)
                    .lineLimit(Self.statusLineLimit)
                    .truncationMode(.tail)
                    .help(Text(verbatim: status))
            }
            ForEach(Array(panel.failureLines.enumerated()), id: \.offset) { index, line in
                Text(verbatim: line)
                    .foregroundStyle(index == 0 ? Color.red : Color.secondary)
                    .lineLimit(Self.statusLineLimit)
                    .truncationMode(.tail)
                    .help(Text(verbatim: line))
            }
        }
        .padding([.horizontal, .top])
    }

    /// A secondary line of fixed text, at most `statusLineLimit` lines.
    private func noteLine(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(Self.statusLineLimit)
            .truncationMode(.tail)
            .help(Text(verbatim: text))
    }

    /// Date, duration and context on one line.
    private var summaryLine: String {
        [detail.dateText, detail.durationText, detail.contextName ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "  \u{00B7}  ")
    }
}

extension MeetingDetailView {
    /// Lines of the title before it is truncated.
    static let titleLineLimit = 2
    /// Lines of each status, notice and failure line before it is truncated.
    static let statusLineLimit = 2
}
