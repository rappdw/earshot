import EarshotCore
import SwiftUI

private struct SetupSheet: Identifiable {
    let id = UUID()
    let model: SetupViewModel
}

/// The settings form. Edits are a draft until Save.
struct SettingsView: View {
    @Bindable var model: SettingsViewModel
    let app: AppModel
    @State private var sheet: SetupSheet?

    var body: some View {
        Form {
            Section("earmark") {
                LabeledContent("Address", value: model.serverText)
                Button("Change\u{2026}") { present(.changeServer) }
                Text(model.tokenStatusText)
                if let holder = model.holderText {
                    Text(verbatim: holder)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Replace\u{2026}") { present(.replaceToken) }
            }
            Section("You") {
                TextField("Your name", text: $model.userName)
                VStack(alignment: .leading) {
                    Text("Glossary")
                    TextEditor(text: $model.glossary)
                        .frame(minHeight: 80)
                }
                Picker("Language", selection: $model.languageCode) {
                    Text("Detect automatically").tag(String?.none)
                    ForEach(SettingsEditor.languageChoices, id: \.self) { code in
                        Text(Self.label(for: code)).tag(String?.some(code))
                    }
                }
                Picker("Default context", selection: $model.defaultContextName) {
                    Text("Business").tag(String?.some("business"))
                    Text("Personal").tag(String?.some("personal"))
                    Text("Meetings folder itself").tag(String?.none)
                }
            }
            if model.showsRetention {
                Section("Audio") {
                    Stepper(value: $model.audioRetentionDays, in: 0...3650) {
                        HStack {
                            Text("Keep audio for")
                            TextField("Days", value: $model.audioRetentionDays, format: .number)
                                .multilineTextAlignment(.trailing)
                            Text("days")
                        }
                    }
                    Text("0 keeps audio forever.").font(.footnote)
                }
            }
            #if os(iOS) && DEBUG
            DebugExitSection()
            #endif
            #if os(macOS)
            Section("Recording") {
                MicrophoneSettingsSection(preferences: app.services.preferences)
            }
            if model.showsMeetingsFolder {
                Section("Folders") {
                    MeetingsFolderRow(path: model.meetingsFolderPath) { model.changeMeetingsFolder() }
                        .disabled(model.isMovingEarlierMeetings)
                    ContextFoldersSection(model: model)
                }
                .sheet(item: $model.earlierMoveSheet) { item in
                    EarlierMoveSheetView(
                        sheet: item, onMove: { model.confirmEarlierMove() },
                        onDismiss: { model.dismissEarlierMoveSheet() })
                }
            }
            #endif
            Section {
                if let message = model.message {
                    Text(message).foregroundStyle(.red)
                }
                Button("Revert") { model.revert() }
                    .disabled(!model.hasChanges)
                Button("Save") { _ = model.save() }
                    .disabled(!model.hasChanges)
            }
        }
        .formStyle(.grouped)
        .task { await model.load() }
        .sheet(item: $sheet) { item in
            SetupSheetContent(model: item.model) {
                sheet = nil
                Task { await model.load() }
            }
        }
    }

    private func present(_ mode: SetupMode) {
        sheet = SetupSheet(model: app.makeSetupModel(mode: mode))
    }

    private static func label(for code: String) -> String {
        let name = Locale.current.localizedString(forLanguageCode: code) ?? code
        return "\(name) (\(code))"
    }
}

/// A setup screen in a sheet. Closes itself after a save.
private struct SetupSheetContent: View {
    let model: SetupViewModel
    let finished: () -> Void

    var body: some View {
        NavigationStack {
            SetupView(model: model)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: finished)
                    }
                }
        }
        .onChange(of: model.didSave) { _, saved in
            if saved { finished() }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}
