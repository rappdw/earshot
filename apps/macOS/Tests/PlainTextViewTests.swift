import AppKit
import Foundation
import SwiftUI
import Testing
@testable import EarshotMac

/// The transcript and notes view shows text as text: nothing detected, nothing a link.
@MainActor struct PlainTextViewTests {
    @Test func textViewIsPlainAndDetectsNothing() throws {
        let scroll = PlainTextView.makeScrollView()
        let view = try #require(PlainTextView.textView(in: scroll))
        #expect(!view.isEditable)
        #expect(view.isSelectable)
        #expect(!view.isRichText)
        #expect(!view.importsGraphics)
        #expect(!view.allowsImageEditing)
        #expect(!view.isAutomaticLinkDetectionEnabled)
        #expect(!view.isAutomaticDataDetectionEnabled)
        #expect(!view.isAutomaticTextReplacementEnabled)
        #expect(!view.isAutomaticQuoteSubstitutionEnabled)
        #expect(!view.isAutomaticDashSubstitutionEnabled)
        #expect(!view.isAutomaticSpellingCorrectionEnabled)
        #expect(!view.isContinuousSpellCheckingEnabled)
        #expect(!view.isGrammarCheckingEnabled)
        #expect(view.enabledTextCheckingTypes == 0)
        #expect(view.usesFindBar)
        #expect(view.textContainerInset == NSSize(width: 12, height: 12))
        #expect(view.textContainer?.widthTracksTextView == true)
    }

    @Test func scrollViewDoesNotAdjustInsetsForTheToolbar() {
        let scroll = PlainTextView.makeScrollView()
        #expect(!scroll.automaticallyAdjustsContentInsets)
        #expect(scroll.contentInsets.top == 0)
        #expect(scroll.contentInsets.left == 0)
        #expect(scroll.contentInsets.bottom == 0)
        #expect(scroll.contentInsets.right == 0)
    }

    @Test func fittingSizeFollowsTheProposal() {
        #expect(PlainTextView.fittingSize(for: .zero) == .zero)
        #expect(PlainTextView.fittingSize(for: ProposedViewSize(width: 300, height: 200)) == CGSize(width: 300, height: 200))
        #expect(PlainTextView.fittingSize(for: .unspecified) == PlainTextView.idealSize)
        #expect(PlainTextView.fittingSize(for: ProposedViewSize(width: 300, height: nil)) == CGSize(width: 300, height: 240))
    }

    @Test func urlTextHasNoLinkAttribute() throws {
        let scroll = PlainTextView.makeScrollView()
        let view = try #require(PlainTextView.textView(in: scroll))
        let text = "see https://earmark.example.invalid/x and https://192.0.2.1 and <b>tags</b> and [x](https://earmark.example.invalid)"
        PlainTextView.set(text, in: scroll)
        #expect(view.string == text)
        let storage = try #require(view.textStorage)
        var links = 0
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length), options: []) { value, _, _ in
            if value != nil { links += 1 }
        }
        #expect(links == 0)
    }

    @Test func settingTheSameTextLeavesTheViewAlone() throws {
        let scroll = PlainTextView.makeScrollView()
        let view = try #require(PlainTextView.textView(in: scroll))
        PlainTextView.set("one\ntwo", in: scroll)
        view.setSelectedRange(NSRange(location: 2, length: 1))
        PlainTextView.set("one\ntwo", in: scroll)
        #expect(view.selectedRange() == NSRange(location: 2, length: 1))
        PlainTextView.set("three", in: scroll)
        #expect(view.string == "three")
    }

    @Test func clickableViewKeepsEveryFlag() throws {
        let scroll = PlainTextView.makeScrollView()
        let view = try #require(PlainTextView.textView(in: scroll) as? SeekableTextView)
        view.onClickIndex = { _ in }
        #expect(!view.isEditable)
        #expect(view.isSelectable)
        #expect(!view.isRichText)
        #expect(!view.importsGraphics)
        #expect(!view.allowsImageEditing)
        #expect(!view.isAutomaticLinkDetectionEnabled)
        #expect(!view.isAutomaticDataDetectionEnabled)
        #expect(!view.isAutomaticTextReplacementEnabled)
        #expect(!view.isAutomaticQuoteSubstitutionEnabled)
        #expect(!view.isAutomaticDashSubstitutionEnabled)
        #expect(!view.isAutomaticSpellingCorrectionEnabled)
        #expect(!view.isContinuousSpellCheckingEnabled)
        #expect(!view.isGrammarCheckingEnabled)
        #expect(view.enabledTextCheckingTypes == 0)
        #expect(view.usesFindBar)
        #expect(view.textContainerInset == NSSize(width: 12, height: 12))
        #expect(view.textContainer?.widthTracksTextView == true)
        PlainTextView.set("[00:00:01] see https://e.invalid/x", in: scroll)
        let storage = try #require(view.textStorage)
        var links = 0
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length), options: []) { value, _, _ in
            if value != nil { links += 1 }
        }
        #expect(links == 0)
    }
}
