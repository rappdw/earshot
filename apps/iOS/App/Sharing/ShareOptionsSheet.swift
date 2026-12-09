import EarshotCore
import SwiftUI

struct ShareTarget: Identifiable, Hashable {
    /// The meeting's folder name.
    let id: String
    let title: String
}

/// The two ways to share a meeting. Titles and messages are plain text.
struct ShareOptionsSheet: View {
    let target: ShareTarget
    @Environment(ShareModel.self) private var share
    @Environment(\.dismiss) private var dismiss
    @State private var choices: ShareModel.Choices?
    @State private var includeAudio = false
    @State private var alertText: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(Text(verbatim: target.title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .task {
            let found = await share.choices(folderName: target.id)
            choices = found
            includeAudio = found.hasAudio
        }
        .alert("\(AppInfo.displayName) could not share this meeting", isPresented: alertShown) {
            Button("OK") {}
        } message: {
            Text(verbatim: alertText ?? "")
        }
    }

    private var alertShown: Binding<Bool> {
        Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })
    }

    @ViewBuilder private var content: some View {
        if let choices {
            if let refusal = choices.refusal {
                VStack(spacing: 16) {
                    Text(verbatim: refusal)
                    Button("Close") { dismiss() }
                }
                .padding()
            } else {
                form(choices)
            }
        } else {
            ProgressView()
        }
    }

    private func form(_ choices: ShareModel.Choices) -> some View {
        Form {
            Section {
                Text(verbatim: MeetingShareText.destinationNotice)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button {
                    start(.bundle)
                } label: {
                    Text(verbatim: MeetingShareText.bundleTitle)
                }
                .disabled(!choices.canSendBundle || share.isPreparing)
                Text(verbatim: MeetingShareText.bundleDetail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if choices.hasAudio {
                    Toggle(MeetingShareText.includeAudio, isOn: $includeAudio)
                } else if choices.audioRemoved {
                    Text(verbatim: MeetingListRow.audioRemovedText)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Button {
                    start(.text)
                } label: {
                    Text(verbatim: MeetingShareText.textTitle)
                }
                .disabled(!choices.canShareText || share.isPreparing)
                if !choices.canShareText {
                    Text(verbatim: MeetingShareText.noText)
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: MeetingShareText.textDetail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if share.isPreparing {
                HStack {
                    ProgressView()
                    Text(verbatim: MeetingShareText.preparing)
                }
            }
        }
    }

    private func start(_ kind: ShareModel.Kind) {
        let withAudio = includeAudio && (choices?.hasAudio ?? false)
        Task {
            let result = await share.prepare(folderName: target.id, kind: kind, includeAudio: withAudio)
            switch result {
            case .refused(let text):
                alertText = text
            case .ready(let urls):
                let controller = ShareSheet.makeController(items: urls) { shareCompleted() }
                if !ShareSheet.present(controller) {
                    await share.finished()
                    alertText = "\(AppInfo.displayName) could not open the share sheet."
                }
            }
        }
    }

    /// The share sheet finished or was cancelled: remove the files, close the options.
    private func shareCompleted() {
        Task {
            await share.finished()
            dismiss()
        }
    }
}
