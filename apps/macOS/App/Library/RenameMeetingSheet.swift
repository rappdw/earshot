import SwiftUI

/// The title field of a rename. Save is enabled only for a title the core accepts.
struct RenameMeetingSheet: View {
    let model: MacLibraryModel
    let key: String
    let currentTitle: String
    let close: () -> Void

    @State private var title: String
    @State private var saving = false

    init(model: MacLibraryModel, key: String, currentTitle: String, close: @escaping () -> Void) {
        self.model = model
        self.key = key
        self.currentTitle = currentTitle
        self.close = close
        _title = State(initialValue: currentTitle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename meeting")
                .font(.headline)
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || !model.canRename(title))
            }
        }
        .padding(20)
        .frame(minWidth: 360)
    }

    private func save() {
        guard !saving, model.canRename(title) else { return }
        saving = true
        let text = title
        Task {
            let saved = await model.rename(key: key, to: text)
            saving = false
            if saved { close() }
        }
    }
}
