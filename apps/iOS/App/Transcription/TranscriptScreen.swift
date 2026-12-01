import SwiftUI
import UIKit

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
