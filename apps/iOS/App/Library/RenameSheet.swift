import SwiftUI

/// The row a rename sheet is for. `id` is the folder name.
struct RenameTarget: Identifiable, Equatable {
    let id: String
    let title: String
}

/// The rename form: a title field, Cancel and Save.
struct RenameSheet: View {
    let target: RenameTarget
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var refusal: String?
    @State private var saving = false

    init(target: RenameTarget) {
        self.target = target
        _text = State(initialValue: target.title)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $text)
                if let refusal {
                    Text(verbatim: refusal)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("Rename")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || !library.canRename(text))
                }
            }
        }
    }

    private func save() {
        saving = true
        Task {
            let result = await library.rename(folderName: target.id, to: text)
            saving = false
            switch result {
            case .done: dismiss()
            case .refused(let message): refusal = message
            }
        }
    }
}
