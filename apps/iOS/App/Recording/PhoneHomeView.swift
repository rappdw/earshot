import EarshotCore
import SwiftUI

/// The iPhone's main screen: the record panel and the recordings list.
struct PhoneHomeView: View {
    @Environment(RecorderModel.self) private var model
    @Environment(TranscriptionModel.self) private var transcriptions
    @Environment(LibraryModel.self) private var library
    @Environment(LinkModel.self) private var links
    @Environment(\.openURL) private var openURL
    @State private var pendingDelete: RenameTarget?
    @State private var renaming: RenameTarget?
    @State private var sharing: ShareTarget?
    @State private var refusal: String?
    @State private var pendingAudioDelete: RenameTarget?
    @State private var openRoute: MeetingRoute?
    @State private var playing: PlayTarget?
    @State private var addingLink = false
    @State private var pendingLinkRemove: String?
    @FocusState private var titleFocused: Bool

    var body: some View {
        @Bindable var bindable = model
        @Bindable var libraryBinding = library
        List {
            Section {
                TextField("Title", text: $bindable.titleText)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .focused($titleFocused)
                    .onChange(of: model.titleText) { model.titleEdited() }
                Picker("Context", selection: Binding(
                    get: { model.contextName },
                    set: { model.chooseContext(named: $0) })) {
                    ForEach(model.contextChoices) { item in
                        Text(item.title).tag(item.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(!model.canChooseContext)
                panelRow(model.panel)
                if let text = model.startErrorText {
                    Text(verbatim: text)
                        .foregroundStyle(.red)
                }
                if model.microphoneDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                if let text = model.noticeText {
                    Text(verbatim: text)
                        .foregroundStyle(.secondary)
                }
            }
            if library.isSearching {
                Section("Results") {
                    if !library.searchSummary.isEmpty {
                        Text(verbatim: library.searchSummary)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(library.searchRows) { row in
                        searchRowView(row)
                    }
                }
            } else {
                Section("Recordings") {
                    if model.rows.isEmpty && links.rows.isEmpty {
                        Text("No recordings yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(links.rows) { row in
                        linkRowView(row)
                    }
                    ForEach(model.rows) { row in
                        rowView(row)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .searchable(text: $libraryBinding.searchText, prompt: "Search transcripts and notes")
        .task(id: library.searchText) { await library.search() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Add Link…") { addingLink = true }
                    .accessibilityIdentifier("add-link")
            }
        }
        .navigationDestination(for: MeetingRoute.self) { route in
            MeetingScreen(route: route)
        }
        .navigationDestination(item: $openRoute) { route in
            MeetingScreen(route: route)
        }
        .task {
            model.refreshContext()
            await model.refreshList()
        }
        .sheet(item: $renaming) { target in
            RenameSheet(target: target)
        }
        .sheet(item: $sharing) { target in
            ShareOptionsSheet(target: target)
        }
        .sheet(item: $playing) { target in
            PlayerSheet(target: target)
        }
        .sheet(isPresented: $addingLink) {
            AddLinkSheet()
        }
        .confirmationDialog(LinkText.removeTitle, isPresented: linkRemoveDialogShown, titleVisibility: .visible,
                            presenting: pendingLinkRemove) { id in
            Button("Remove", role: .destructive) { Task { await links.remove(id: id) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(verbatim: LinkText.removeMessage)
        }
        .confirmationDialog(MeetingAudioRemoval.confirmationTitle, isPresented: audioDialogShown,
                            titleVisibility: .visible, presenting: pendingAudioDelete) { target in
            Button(MeetingAudioRemoval.confirmButtonTitle, role: .destructive) { deleteRecording(target) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(MeetingAudioRemoval.confirmationMessage(for: .iPhone))
        }
        .confirmationDialog("Delete this meeting?", isPresented: deleteDialogShown, titleVisibility: .visible,
                            presenting: pendingDelete) { target in
            Button("Delete", role: .destructive) { delete(target) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The recording, transcript and summary are removed from this iPhone, and earmark's copy is deleted.")
        }
        .alert("The meeting was not changed", isPresented: refusalShown) {
            Button("OK") {}
        } message: {
            Text(verbatim: refusal ?? "")
        }
    }

    private var deleteDialogShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var linkRemoveDialogShown: Binding<Bool> {
        Binding(get: { pendingLinkRemove != nil }, set: { if !$0 { pendingLinkRemove = nil } })
    }

    private var audioDialogShown: Binding<Bool> {
        Binding(get: { pendingAudioDelete != nil }, set: { if !$0 { pendingAudioDelete = nil } })
    }

    private var refusalShown: Binding<Bool> {
        Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })
    }

    private func delete(_ target: RenameTarget) {
        Task {
            let result = await library.delete(folderName: target.id)
            if case .refused(let text) = result { refusal = text }
        }
    }

    private func deleteRecording(_ target: RenameTarget) {
        Task {
            let result = await library.deleteRecording(folderName: target.id)
            if case .refused(let text) = result { refusal = text }
        }
    }

    /// A search result: the meeting, its first hit as plain text, the count.
    @ViewBuilder private func searchRowView(_ row: LibraryModel.SearchRow) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: row.title)
                .lineLimit(row.isLink ? 1 : nil)
            if !row.dateText.isEmpty {
                Text(verbatim: row.dateText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: row.snippet)
                .font(.footnote)
                .lineLimit(3)
            Text(verbatim: row.countText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        if row.hasTranscript {
            NavigationLink(value: MeetingRoute(folderName: row.folderName, title: row.title)) { content }
        } else {
            content
        }
    }

    /// A link that is not yet a meeting: its host, when it was added, and where it stands.
    /// earmark's failure text is shown verbatim.
    @ViewBuilder private func linkRowView(_ row: LinkModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: row.title)
                .lineLimit(1)
            Text(verbatim: row.dateText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(verbatim: row.statusText)
                .font(.footnote)
                .foregroundStyle(row.isFailure ? Color.red : Color.secondary)
            if row.canRetry {
                Button("Retry") { links.retry(id: row.id) }
                    .buttonStyle(.borderless)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingLinkRemove = row.id
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
        .contextMenu {
            if row.canRetry {
                Button {
                    links.retry(id: row.id)
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
            }
            Button(role: .destructive) {
                pendingLinkRemove = row.id
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    /// The recorder's own status (Recording, Saving) wins; otherwise the
    /// transcription status. earmark's text is shown verbatim.
    @ViewBuilder private func rowView(_ row: RecordingRow) -> some View {
        rowBody(row)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if row.canEdit { rowActions(row) }
            }
            .contextMenu {
                ForEach(model.menuItems(for: row,
                                        transcriptionInFlight: transcriptions.statuses[row.folderName]?.isInFlight
                                            ?? false)) { item in
                    Button(role: item.isDestructive ? .destructive : nil) {
                        perform(item, on: row)
                    } label: {
                        Label(item.title, systemImage: item.systemImage)
                    }
                    .disabled(!item.isEnabled)
                }
            }
    }

    private func perform(_ item: RowMenuItem, on row: RecordingRow) {
        guard let action = MeetingRowAction(rawValue: item.id) else { return }
        switch action {
        case .openTranscript:
            openRoute = MeetingRoute(folderName: row.folderName, title: row.title)
        case .playRecording:
            playing = PlayTarget(id: row.folderName, title: row.title)
        case .rename:
            renaming = RenameTarget(id: row.folderName, title: row.title)
        case .share:
            sharing = ShareTarget(id: row.folderName, title: row.title)
        case .deleteRecording:
            pendingAudioDelete = RenameTarget(id: row.folderName, title: row.title)
        case .deleteMeeting:
            pendingDelete = RenameTarget(id: row.folderName, title: row.title)
        }
    }

    @ViewBuilder private func rowActions(_ row: RecordingRow) -> some View {
        Button(role: .destructive) {
            pendingDelete = RenameTarget(id: row.folderName, title: row.title)
        } label: {
            Label("Delete", systemImage: "trash")
        }
        Button {
            renaming = RenameTarget(id: row.folderName, title: row.title)
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button {
            sharing = ShareTarget(id: row.folderName, title: row.title)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }

    @ViewBuilder private func rowBody(_ row: RecordingRow) -> some View {
        let status = row.statusText.isEmpty ? transcriptions.statuses[row.folderName] : nil
        let summaryText = library.summaryRowText(folderName: row.folderName, hasNotes: row.hasNotes)
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: row.title)
                .lineLimit(row.isLink ? 1 : nil)
            HStack {
                Text(verbatim: row.dateText)
                Text(verbatim: row.durationText)
                if !row.contextText.isEmpty {
                    Text(verbatim: row.contextText)
                }
                if !row.kindText.isEmpty {
                    Text(verbatim: row.kindText)
                }
                if !row.statusText.isEmpty {
                    Text(verbatim: row.statusText)
                        .foregroundStyle(.orange)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            if let status, !status.text.isEmpty {
                Text(verbatim: status.text)
                    .font(.footnote)
                    .foregroundStyle(status.canRetry ? Color.red : Color.secondary)
            }
            if row.audioRemoved {
                Text(verbatim: MeetingListRow.audioRemovedText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !summaryText.isEmpty {
                Text(verbatim: summaryText)
                    .font(.footnote)
                    .foregroundStyle(library.summaryRowIsFailure(folderName: row.folderName)
                                     ? Color.red : Color.secondary)
            }
            if let status, status.canRetry {
                Button("Retry") { transcriptions.retry(folderName: row.folderName) }
                    .buttonStyle(.borderless)
            }
        }
        if row.hasTranscript && row.canEdit {
            NavigationLink(value: MeetingRoute(folderName: row.folderName, title: row.title)) { content }
        } else {
            content
        }
    }

    /// Elapsed time, level bar and buttons in one row, so the separator below
    /// starts at the row's leading edge.
    private func panelRow(_ panel: RecordPanel) -> some View {
        VStack(spacing: 12) {
            Text(model.elapsedText)
                .font(.system(size: 48, weight: .light).monospacedDigit())
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Elapsed time")
            if panel.showsLevel {
                ProgressView(value: model.levelFraction)
                    .accessibilityLabel("Input level")
            }
            controls(panel)
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// Side by side, then stacked, then icons only: no word wraps.
    private func controls(_ panel: RecordPanel) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { ForEach(panel.items) { button(for: $0, iconOnly: false) } }
            VStack(spacing: 12) { ForEach(panel.items) { button(for: $0, iconOnly: false) } }
            HStack(spacing: 12) { ForEach(panel.items) { button(for: $0, iconOnly: true) } }
        }
    }

    @ViewBuilder private func button(for item: RecordPanel.Item, iconOnly: Bool) -> some View {
        let role: ButtonRole? = item.control == .stop ? .destructive : nil
        let base = Button(role: role) {
            perform(item.control)
        } label: {
            if iconOnly {
                Label(item.control.title, systemImage: item.control.systemImage)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .labelStyle(.iconOnly)
            } else {
                Label(item.control.title, systemImage: item.control.systemImage)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
        }
        if item.control == .record {
            base
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(!item.isEnabled)
                .accessibilityLabel(Text(item.control.title))
        } else {
            base
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!item.isEnabled)
                .accessibilityLabel(Text(item.control.title))
        }
    }

    /// Every panel button lowers the title keyboard first.
    private func perform(_ control: RecordControl) {
        titleFocused = false
        switch control {
        case .record: Task { await model.startTapped() }
        case .pause: model.pauseTapped()
        case .resume: model.resumeTapped()
        case .stop: Task { await model.stopTapped() }
        }
    }
}
