import SwiftUI
import UIKit

/// The navigation value of a Done row.
struct TranscriptRoute: Hashable {
    let folderName: String
}

/// A transcript as plain, selectable text.
struct TranscriptScreen: View {
    let folderName: String
    @Environment(TranscriptionModel.self) private var transcriptions
    @State private var result: TranscriptPageResult?

    private var titleText: String {
        if case .page(let title, _)? = result { return title }
        return ""
    }

    var body: some View {
        content
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .task { result = await transcriptions.transcriptPage(folderName: folderName) }
    }

    @ViewBuilder private var content: some View {
        switch result {
        case nil:
            ProgressView()
        case .page(_, let text)?:
            TranscriptTextView(text: text)
        case .unreadable?:
            Text(verbatim: TranscriptPageResult.unreadableText)
                .foregroundStyle(.secondary)
        }
    }
}

/// A read-only UITextView: any range can be selected and copied, and nothing
/// becomes a link (earmark's text is untrusted).
@MainActor
struct TranscriptTextView: UIViewRepresentable {
    let text: String

    static func makeTextView(text: String) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.dataDetectorTypes = []
        view.isScrollEnabled = true
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.backgroundColor = .clear
        view.text = text
        return view
    }

    func makeUIView(context: Context) -> UITextView {
        Self.makeTextView(text: text)
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}
