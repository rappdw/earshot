import EarshotCore
import SwiftUI

/// The main window's ready screen: sidebar, the meetings of the section (or
/// the search hits), and the open meeting.
struct MacLibraryView: View {
    @Environment(MacLibraryModel.self) private var model
    @Environment(MacPendingModel.self) private var pending
    @Environment(MacBundleImportModel.self) private var importer
    @Environment(PlaybackModel.self) private var playback
    @State private var renameTarget: EditTarget?
    @State private var deleteTarget: EditTarget?
    @State private var audioDeleteTarget: EditTarget?
    @State private var transcribeAgainTarget: TranscribeAgainTarget?

    /// A meeting a rename or a delete is asked for.
    private struct EditTarget: Identifiable {
        let id: String
        let title: String
    }

    /// The meetings a Transcribe Again is asked for, with the confirmation's texts.
    private struct TranscribeAgainTarget: Identifiable {
        let keys: [String]
        let title: String
        let message: String
        var id: String { keys.joined(separator: "\u{0}") }
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            sidebar
        } content: {
            list
        } detail: {
            detailPane
        }
        .searchable(text: $model.searchText, placement: .toolbar)
        .task {
            model.start()
            importer.start()
        }
        .dropDestination(for: URL.self) { urls, _ in
            let accepted = urls.contains { MacBundleImporter.isBundleFile($0) }
            importer.receive(urls)
            return accepted
        }
        // Closing the sheet is only by its own buttons, so a queued file's sheet is never dismissed by mistake.
        .sheet(isPresented: Binding(get: { importer.stage != nil }, set: { _ in })) {
            BundleImportSheet(model: importer)
        }
        .sheet(item: $renameTarget) { target in
            RenameMeetingSheet(model: model, key: target.id, currentTitle: target.title) { renameTarget = nil }
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible, presenting: deleteTarget) { target in
            Button("Delete", role: .destructive) {
                let key = target.id
                playback.close(key: key)
                Task { _ = await model.delete(key: key) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The meeting folder, with its audio, transcript and notes, is removed. This cannot be undone.")
        }
        .confirmationDialog(audioDeleteTitle, isPresented: Binding(
            get: { audioDeleteTarget != nil },
            set: { if !$0 { audioDeleteTarget = nil } }),
            titleVisibility: .visible, presenting: audioDeleteTarget) { target in
            Button(MeetingAudioRemoval.confirmButtonTitle, role: .destructive) {
                let key = target.id
                playback.close(key: key)
                Task { _ = await model.deleteRecording(key: key) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(MeetingAudioRemoval.confirmationMessage(for: .mac))
        }
        .confirmationDialog(transcribeAgainTarget?.title ?? "", isPresented: Binding(
            get: { transcribeAgainTarget != nil },
            set: { if !$0 { transcribeAgainTarget = nil } }),
            titleVisibility: .visible, presenting: transcribeAgainTarget) { target in
            Button(MacTranscribeAgain.buttonTitle) {
                let keys = target.keys
                Task { _ = await model.transcribeAgain(keys: keys) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text(verbatim: target.message)
        }
        .task(id: model.searchText) { await model.search() }
        .alert(AppInfo.displayName, isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } })
        ) {
            Button("OK") { model.message = nil }
        } message: {
            Text(verbatim: model.message ?? "")
        }
    }

    /// A String, so the title is shown as typed and not as a localized key.
    private var deleteTitle: String {
        "Delete \u{201C}" + (deleteTarget?.title ?? "") + "\u{201D}?"
    }

    /// A String, so the title is shown as typed and not as a localized key.
    private var audioDeleteTitle: String {
        "Delete the recording of \u{201C}" + (audioDeleteTarget?.title ?? "") + "\u{201D}?"
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: Binding<String?>(
            get: { model.section },
            set: { if let value = $0 { model.selectSection(value) } })
        ) {
            ForEach(model.sidebar) { entry in
                HStack {
                    Text(verbatim: entry.title)
                    Spacer()
                    Text(verbatim: String(entry.count))
                        .foregroundStyle(.secondary)
                }
                .tag(entry.id)
            }
            Section {
                HStack {
                    Text(verbatim: "Pending")
                    Spacer()
                    Text(verbatim: String(pending.pendingCount))
                        .foregroundStyle(.secondary)
                }
                .tag(MacLibraryModel.pendingSectionID)
            }
        }
        .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        VStack(spacing: 0) {
            ForEach(model.folderNotices, id: \.self) { line in
                Text(verbatim: line)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            listContent
        }
        .navigationSplitViewColumnWidth(
            min: showsPending ? 300 : 260, ideal: showsPending ? 380 : 320)
    }

    private var showsPending: Bool {
        !model.isSearching && model.section == MacLibraryModel.pendingSectionID
    }

    @ViewBuilder
    private var listContent: some View {
        if model.isSearching {
            VStack(spacing: 0) {
                if !model.searchSummary.isEmpty {
                    Text(verbatim: model.searchSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
                List(selection: selectionBinding) {
                    ForEach(model.searchRows) { row in
                        SearchRowView(row: row).tag(row.id)
                    }
                }
            }
        } else if model.section == MacLibraryModel.pendingSectionID {
            MacPendingView { key, title in deleteTarget = EditTarget(id: key, title: title) }
        } else {
            List(selection: Binding<Set<String>>(
                get: { model.selectedKeys },
                set: { model.selectMany($0) })
            ) {
                ForEach(model.rows) { row in
                    MeetingRowView(row: row)
                        .tag(row.id)
                }
            }
            // The selected rows when the menu starts on one of them, else the clicked row.
            .contextMenu(forSelectionType: String.self) { keys in
                rowMenu(keys)
            }
            .overlay {
                if model.rows.isEmpty {
                    Text("No meetings here.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var selectionBinding: Binding<String?> {
        Binding(get: { model.selection }, set: { model.select($0) })
    }

    // MARK: Row menu

    /// One row: the usual items, with Move to after Rename. Several rows: only Move to.
    @ViewBuilder
    private func rowMenu(_ keys: Set<String>) -> some View {
        if keys.count == 1, let key = keys.first {
            if let row = model.rows.first(where: { $0.id == key }) {
                Button(row.hasNotes ? "Summarize again" : "Summarize") { model.summarize(key: row.id) }
                    .disabled(!row.canSummarize)
                if row.canTranscribeAgain {
                    Button(MacTranscribeAgain.menuTitle) { askTranscribeAgain(keys) }
                }
                Button("Rename\u{2026}") { renameTarget = EditTarget(id: row.id, title: row.title) }
                moveMenu(keys)
                Button("Copy Recording Pointer") { model.copyRecordingPointer(key: row.id) }
                Button("Reveal in Finder") { model.revealInFinder(key: row.id) }
                Divider()
                if row.canDeleteRecording {
                    Button("Delete Recording\u{2026}") {
                        audioDeleteTarget = EditTarget(id: row.id, title: row.title)
                    }
                }
                Button("Delete\u{2026}") { deleteTarget = EditTarget(id: row.id, title: row.title) }
            } else {
                moveMenu(keys)
                transcribeAgainItem(keys)
            }
        } else if keys.count > 1 {
            moveMenu(keys)
            transcribeAgainItem(keys)
        }
    }

    /// Transcribe Again… for the qualifying meetings of several rows.
    @ViewBuilder
    private func transcribeAgainItem(_ keys: Set<String>) -> some View {
        if !model.transcribeAgainKeys(for: keys).isEmpty {
            Button(MacTranscribeAgain.menuTitle) { askTranscribeAgain(keys) }
        }
    }

    /// Opens the confirmation for the qualifying meetings among `keys`.
    private func askTranscribeAgain(_ keys: Set<String>) {
        askTranscribeAgain(model.transcribeAgainKeys(for: keys))
    }

    private func askTranscribeAgain(_ keys: [String]) {
        guard let prompt = model.transcribeAgainPrompt(for: keys) else { return }
        transcribeAgainTarget = TranscribeAgainTarget(keys: keys, title: prompt.title, message: prompt.message)
    }

    private func moveMenu(_ keys: Set<String>) -> some View {
        Menu {
            ForEach(model.moveChoices(for: keys)) { choice in
                Button {
                    move(keys, to: choice.id)
                } label: {
                    Text(verbatim: choice.title)
                }
                .disabled(!choice.isEnabled)
            }
        } label: {
            Text(verbatim: MacLibraryModel.moveMenuTitle)
        }
    }

    /// Playback of each meeting stops first, as for a delete.
    private func move(_ keys: Set<String>, to destinationID: String) {
        for key in keys { playback.close(key: key) }
        Task { _ = await model.move(keys: keys, to: destinationID) }
    }

    // MARK: Detail

    @ViewBuilder
    private var detailPane: some View {
        if let text = model.selectionCountText {
            Text(verbatim: text)
                .foregroundStyle(.secondary)
        } else if let detail = model.detail {
            MeetingDetailView(
                model: model, detail: detail,
                requestRename: { renameTarget = EditTarget(id: detail.key, title: detail.title) },
                requestDelete: { deleteTarget = EditTarget(id: detail.key, title: detail.title) },
                requestTranscribeAgain: { askTranscribeAgain([detail.key]) })
        } else if let notice = model.goneNotice {
            Text(verbatim: notice)
                .foregroundStyle(.secondary)
        } else {
            Text("Select a meeting.")
                .foregroundStyle(.secondary)
        }
    }
}

/// One meeting in the list.
struct MeetingRowView: View {
    let row: MacLibraryModel.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            let title = row.title.isEmpty ? "Untitled" : row.title
            Text(verbatim: title)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(Text(verbatim: title))
            Text(verbatim: [row.dateText, row.durationText, row.contextName ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: "  \u{00B7}  "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            // Always one line, so a row's height never depends on its status.
            // A single space, because an empty Text can measure as zero height.
            if row.statusText.isEmpty {
                Text(verbatim: " ")
                    .font(.caption)
                    .lineLimit(1)
            } else {
                Text(verbatim: row.statusText)
                    .font(.caption)
                    .foregroundStyle(row.isFailure ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(Text(verbatim: row.statusText))
            }
        }
        .padding(.vertical, 2)
    }
}

/// One search hit.
private struct SearchRowView: View {
    let row: MacLibraryModel.SearchRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: row.title.isEmpty ? "Untitled" : row.title)
                .font(.headline)
            Text(verbatim: [row.dateText, row.contextName ?? "", row.countText]
                .filter { !$0.isEmpty }
                .joined(separator: "  \u{00B7}  "))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: row.snippet)
                .font(.callout)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}
