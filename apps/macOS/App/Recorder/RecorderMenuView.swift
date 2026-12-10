import AppKit
import EarshotCore
import SwiftUI

/// The menu-bar item's label. It reads only model state, so it keeps updating
/// while the menu window is closed.
struct RecorderMenuBarLabel: View {
    let recorder: MacRecorderModel

    var body: some View {
        let appearance = recorder.appearance
        HStack(spacing: 4) {
            Image(systemName: appearance.symbolName)
            if let text = appearance.text {
                Text(text).monospacedDigit()
            }
        }
        .accessibilityLabel(appearance.accessibilityLabel)
    }
}

/// The menu window: the recording form, the recorder's messages, and the app's
/// own commands. Text that came from earmark never appears here.
struct RecorderMenuView: View {
    @Bindable var recorder: MacRecorderModel
    let app: AppModel
    let transcription: MacTranscriptionModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            messages
            TranscriptionMenuSection(model: transcription)
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 320)
        .onAppear { recorder.menuOpened() }
    }

    // MARK: Form and status

    @ViewBuilder
    private var content: some View {
        switch recorder.activity {
        case .idle:
            idleForm
        case .starting:
            Text("Starting. macOS may ask for permission; answer within a minute.")
        case .recording:
            VStack(alignment: .leading, spacing: 6) {
                Text((recorder.form.mode == .call ? "Call" : "In person") + ", " + recorder.form.destination.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(recorder.form.title.isEmpty ? "Untitled" : recorder.form.title)
                    .font(.headline)
                Text(recorder.appearance.text ?? "")
                    .font(.title2.monospacedDigit())
                if let text = recorder.microphoneNoticeText {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let text = recorder.silenceWarningText {
                    Label(text, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let name = recorder.microphoneOfferName {
                    Button(MacRecordingWarning.switchButtonTitle(deviceName: name)) {
                        Task { await recorder.useOfferedMicrophone() }
                    }
                }
                if let text = recorder.callEndQuestionText {
                    Text(text)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(CallEndText.stopButton) { Task { await recorder.callEndStopTapped() } }
                        Button(CallEndText.keepButton) { recorder.callEndKeepTapped() }
                    }
                }
                Button("Stop") { Task { await recorder.stopTapped() } }
                    .disabled(!recorder.canStop)
            }
        case .saving:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Saving")
            }
        }
    }

    @ViewBuilder
    private var idleForm: some View {
        TextField("Title", text: $recorder.form.title)
        Picker("Mode", selection: $recorder.form.mode) {
            Text("Call").tag(CaptureMode.call)
            Text("In person").tag(CaptureMode.inPerson)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        Picker("Save to", selection: Binding(
            get: { recorder.form.destination },
            set: { recorder.chooseDestination($0) })) {
            Text(RecordingDestination.context(.business).title).tag(RecordingDestination.context(.business))
            Text(RecordingDestination.context(.personal).title).tag(RecordingDestination.context(.personal))
            Text(RecordingDestination.meetingsFolder.title).tag(RecordingDestination.meetingsFolder)
        }
        if let text = recorder.contextFolderNoticeText {
            Text(verbatim: text)
                .font(.footnote)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text("Microphone: \(recorder.microphoneSummary)")
            .font(.callout)
        if recorder.isRecovering {
            Text("Finishing earlier recordings.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        Button("Record") {
            if recorder.recordTapped() { closeMenuWindow() }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!recorder.canStart)
    }

    /// Closes the menu-bar window (step 24aa). The fallbacks of the step plan's
    /// section 2.1 replace only this body.
    private func closeMenuWindow() { dismiss() }

    @ViewBuilder
    private var messages: some View {
        if let text = recorder.startErrorText {
            Text(text).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
        if let text = recorder.noticeText {
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        if recorder.waitingCount > 0, recorder.folderUnavailable {
            Button("Choose Meetings Folder\u{2026}") { showLibrary() }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Open \(AppInfo.displayName)") { showLibrary() }
            SettingsLink { Text("Settings\u{2026}") }
            Button("Quit \(AppInfo.displayName)") { NSApp.terminate(nil) }
        }
    }

    private func showLibrary() {
        openWindow(id: "library")
        NSApp.activate()
    }
}
