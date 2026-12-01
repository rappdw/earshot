import SwiftUI

/// The iPhone's main screen: the record panel and the recordings list.
struct PhoneHomeView: View {
    @Environment(RecorderModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var bindable = model
        List {
            Section {
                TextField("Title", text: $bindable.titleText)
                    .textInputAutocapitalization(.sentences)
                    .onChange(of: model.titleText) { model.titleEdited() }
                Text(model.elapsedText)
                    .font(.system(size: 48, weight: .light).monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Elapsed time")
                ProgressView(value: model.levelFraction)
                    .accessibilityLabel("Input level")
                controls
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
            Section("Recordings") {
                if model.rows.isEmpty {
                    Text("No recordings yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.title)
                        HStack {
                            Text(verbatim: row.dateText)
                            Text(verbatim: row.durationText)
                            if !row.statusText.isEmpty {
                                Text(verbatim: row.statusText)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { await model.refreshList() }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                Task { await model.startTapped() }
            } label: {
                Label("Record", systemImage: "record.circle")
            }
            .disabled(!model.canStart)

            if model.canResume {
                Button {
                    model.resumeTapped()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
            } else {
                Button {
                    model.pauseTapped()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .disabled(!model.canPause)
            }

            Button(role: .destructive) {
                Task { await model.stopTapped() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .disabled(!model.canStop)
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
    }
}
