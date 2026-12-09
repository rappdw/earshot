import EarshotCore
import SwiftUI

/// Add Link: a text field and the system's Paste button. The clipboard is
/// read only through that button (or the field's own Paste menu), never by the app.
struct AddLinkSheet: View {
    @Environment(LinkModel.self) private var links
    @Environment(\.dismiss) private var dismiss
    @State private var refusal: String?
    @State private var isAdding = false

    /// The paste control may call this on any thread, so it is Sendable and
    /// hops to the main actor before it touches the model.
    private var paste: @Sendable ([String]) -> Void {
        let model = links
        return { strings in
            let first = strings.first
            Task { @MainActor in
                if let first { model.draftText = first }
            }
        }
    }

    var body: some View {
        @Bindable var bindable = links
        NavigationStack {
            Form {
                Section {
                    TextField("Link", text: $bindable.draftText, prompt: Text(verbatim: "https://"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { add() }
                        .accessibilityIdentifier("add-link-field")
                    PasteButton(payloadType: String.self, onPaste: paste)
                } footer: {
                    Text(verbatim: LinkText.privacyNote)
                }
                if let message = links.inputMessage(links.draftText) ?? refusal {
                    Section {
                        Text(verbatim: message)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        links.draftText = ""
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(!links.canAdd(links.draftText) || isAdding)
                }
            }
            .onChange(of: links.draftText) { refusal = nil }
        }
    }

    private func add() {
        guard links.canAdd(links.draftText), !isAdding else { return }
        isAdding = true
        let text = links.draftText
        Task {
            let result = await links.add(text)
            isAdding = false
            switch result {
            case .added:
                links.draftText = ""
                dismiss()
            case .refused(let message):
                refusal = message
            }
        }
    }
}
