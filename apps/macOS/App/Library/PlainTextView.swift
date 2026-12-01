import AppKit
import SwiftUI

/// A read-only plain-text view for a transcript or a summary. It is an
/// NSTextView made in code with every flag set: no rich text, no link or data
/// detection, no text checking. The text goes in through `string`, so
/// nothing is parsed as Markdown, HTML or a link.
struct PlainTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = Self.makeScrollView()
        Self.set(text, in: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        Self.set(text, in: scrollView)
    }

    @MainActor
    static func makeScrollView() -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let size = scrollView.contentSize
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height))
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
