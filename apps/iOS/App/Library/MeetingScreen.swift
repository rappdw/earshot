import EarshotCore
import SwiftUI

/// The navigation value of a meeting row that has a transcript.
struct MeetingRoute: Hashable {
    let folderName: String
    let title: String
}

/// A meeting's transcript and summary. earmark's text is shown as plain,
/// selectable text, never as Markdown.
struct MeetingScreen: View {
    let route: MeetingRoute
    @Environment(TranscriptionModel.self) private var transcriptions
    @Environment(LibraryModel.self) private var library
    @Environment(PlaybackModel.self) private var playback
    @State private var tab = Tab.transcript
    @State private var page: TranscriptPageResult?
    @State private var notes: LibraryModel.NotesResult?
    @State private var sharing: ShareTarget?
    @State private var source = Source.unknown

    /// What the screen shows where a recording's player is.
    private enum Source: Equatable {
        /// Not read yet: nothing is shown.
        case unknown
        case recording
        /// A link item: its link, as text.
        case link(String)
    }

    private enum Tab: Hashable {
        case transcript
        case summary
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) {
                Text("Transcript").tag(Tab.transcript)
                Text("Summary").tag(Tab.summary)
            }
            .pickerStyle(.segmented)
            .padding()
            sourceView
            switch tab {
            case .transcript:
                transcriptContent
            case .summary:
                summaryContent
            }
        }
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    sharing = ShareTarget(id: route.folderName, title: route.title)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }
        .sheet(item: $sharing) { target in
            ShareOptionsSheet(target: target)
        }
        .task {
            if let link = await library.linkSource(folderName: route.folderName) {
                source = .link(link)
            } else {
                source = .recording
                playback.loadPhoneMeeting(folderName: route.folderName)
            }
        }
        .task { library.meetingOpened(folderName: route.folderName) }
        .onDisappear { playback.close(key: route.folderName) }
        .task { page = await transcriptions.transcriptPage(folderName: route.folderName) }
        .task(id: library.notesRevision[route.folderName] ?? 0) {
            notes = await library.notesText(folderName: route.folderName)
        }
    }

    /// The player of a recording, or the link of a link item. The link is plain,
    /// selectable text: never a Link, never opened.
    @ViewBuilder private var sourceView: some View {
        switch source {
        case .unknown:
            EmptyView()
        case .recording:
            PlaybackControls(model: playback)
                .padding(.horizontal)
                .padding(.bottom, 8)
        case .link(let url):
            Text(verbatim: LinkText.sourcePrefix + url)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
    }

    @ViewBuilder private var transcriptContent: some View {
        if let page {
            switch page {
            case .page(_, let text, _):
                if playback.availability == .ready && page.hasTimestamps {
                    Text("Tap a time to play from there.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
                TranscriptTextView(text: text, onTapOffset: { offset in
                    if let seconds = page.seekSeconds(atUTF16Offset: offset) { playback.jump(to: seconds) }
                })
            case .unreadable:
                Text(verbatim: TranscriptPageResult.unreadableText)
                    .foregroundStyle(.secondary)
                    .padding()
                Spacer()
            }
        } else {
            ProgressView()
                .padding()
            Spacer()
        }
    }

    private var hasNotes: Bool {
        guard let notes else { return false }
        switch notes {
        case .text, .unreadable: return true
        case .none: return false
        }
    }

    @ViewBuilder private var summaryContent: some View {
        let panel = library.summaryPanel(folderName: route.folderName, hasNotes: hasNotes)
        VStack(alignment: .leading, spacing: 8) {
            panelView(panel)
                .padding(.horizontal)
            notesView(panel)
        }
    }

    @ViewBuilder private func panelView(_ panel: SummaryPanel) -> some View {
        if let text = panel.statusText {
            HStack {
                if panel.isWorking { ProgressView() }
                Text(verbatim: text)
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(Array(panel.failureLines.enumerated()), id: \.offset) { pair in
            Text(verbatim: pair.element)
                .foregroundStyle(pair.offset == 0 ? Color.red : Color.secondary)
        }
        if panel.showsSummarize {
            Button {
                library.summarize(folderName: route.folderName)
            } label: {
                Text(verbatim: panel.summarizeTitle)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private func notesView(_ panel: SummaryPanel) -> some View {
        if let notes {
            switch notes {
            case .text(let text):
                TranscriptTextView(text: text)
            case .unreadable:
                Text(verbatim: LibraryModel.unreadableNotesText)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                Spacer()
            case .none:
                if !panel.isWorking {
                    Text("No summary yet. Tap Summarize to make one with earmark.")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
                Spacer()
            }
        } else {
            ProgressView()
                .padding(.horizontal)
            Spacer()
        }
    }
}
