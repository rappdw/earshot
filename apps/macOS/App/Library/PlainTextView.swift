import AppKit
import SwiftUI

/// A read-only plain-text view for a transcript or a summary. It is an
/// NSTextView made in code with every flag set: no rich text, no link or data
/// detection, no text checking. The text goes in through `string`, so
/// nothing is parsed as Markdown, HTML or a link.
struct PlainTextView: NSViewRepresentable {
    let text: String
    /// Called with the UTF-16 index of a single click that selects nothing.
    var onClickIndex: ((Int) -> Void)?

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = Self.makeScrollView()
        Self.set(text, in: scrollView)
        (Self.textView(in: scrollView) as? SeekableTextView)?.onClickIndex = onClickIndex
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        Self.set(text, in: scrollView)
        (Self.textView(in: scrollView) as? SeekableTextView)?.onClickIndex = onClickIndex
    }

    /// The size reported for a proposal: the proposal itself, with unspecified
    /// dimensions taken from `idealSize`. Fully flexible, from zero up.
    static let idealSize = CGSize(width: 320, height: 240)
    static func fittingSize(for proposal: ProposedViewSize) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: idealSize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        Self.fittingSize(for: proposal)
    }

    @MainActor
    static func makeScrollView() -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        let size = scrollView.contentSize
        let textView = SeekableTextView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height))
        textView.minSize = NSSize(width: 0, height: size.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: size.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 12, height: 12)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.enabledTextCheckingTypes = 0
        textView.usesFindBar = true
        textView.font = NSFont.preferredFont(forTextStyle: .body)
        textView.textColor = NSColor.labelColor
        textView.drawsBackground = false

        scrollView.documentView = textView
        return scrollView
    }

    /// The text view inside a scroll view made by `makeScrollView`.
    @MainActor
    static func textView(in scrollView: NSScrollView) -> NSTextView? {
        scrollView.documentView as? NSTextView
    }

    /// Sets the text only when it differs, which keeps the scroll position on an unchanged reload.
    @MainActor
    static func set(_ text: String, in scrollView: NSScrollView) {
        guard let textView = textView(in: scrollView), textView.string != text else { return }
        textView.string = text
    }
}

/// A plain NSTextView that reports a plain click. Dragging to select, double
/// and triple clicks and Copy are the text view's own.
final class SeekableTextView: NSTextView {
    var onClickIndex: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        // NSTextView tracks the mouse inside this call, so the selection is known afterwards.
        super.mouseDown(with: event)
        if event.clickCount == 1, selectedRange().length == 0 {
            onClickIndex?(index)
        }
    }
}
