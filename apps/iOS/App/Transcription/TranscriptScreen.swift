import SwiftUI
import UIKit

/// A read-only UITextView: any range can be selected and copied, and nothing
/// becomes a link (earmark's text is untrusted). With `onTapOffset`, a tap
/// reports the UTF-16 offset of the text it landed on, and the text keeps its
/// own selection gestures.
@MainActor
struct TranscriptTextView: UIViewRepresentable {
    let text: String
    var onTapOffset: ((Int) -> Void)?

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

    /// The plain text view plus a tap recognizer that reports into `coordinator`.
    /// The recognizer does not retain its target, so the caller keeps the coordinator.
    static func makeTextView(text: String, coordinator: Coordinator) -> UITextView {
        let view = makeTextView(text: text)
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        context.coordinator.onTapOffset = onTapOffset
        if onTapOffset != nil { return Self.makeTextView(text: text, coordinator: context.coordinator) }
        return Self.makeTextView(text: text)
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.onTapOffset = onTapOffset
        if view.text != text { view.text = text }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTapOffset: ((Int) -> Void)?

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let view = recognizer.view as? UITextView,
                  let handler = onTapOffset,
                  let position = view.closestPosition(to: recognizer.location(in: view)) else { return }
            handler(view.offset(from: view.beginningOfDocument, to: position))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
