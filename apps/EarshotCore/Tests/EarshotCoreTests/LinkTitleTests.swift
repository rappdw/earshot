import Foundation
import Testing
import EarshotCore

struct LinkTitleTests {
    @Test func plainTitleIsKept() {
        #expect(LinkTitle.clean("The roadmap, explained") == "The roadmap, explained")
        #expect(LinkTitle.clean("Zoë <b>& \"quotes\" [x](y)") == "Zoë <b>& \"quotes\" [x](y)")
    }

    @Test func whitespaceBecomesOneSpace() {
        #expect(LinkTitle.clean("  a\t\tb\nc\r\nd  ") == "a b c d")
        #expect(LinkTitle.clean("a\u{2028}b\u{2029}c") == "a b c")
        #expect(LinkTitle.clean("a\u{00A0}\u{3000}b") == "a b")
    }

    @Test func controlsAreDropped() {
        #expect(LinkTitle.clean("a\u{0000}b\u{0007}c\u{007F}d") == "abcd")
        #expect(LinkTitle.clean("a \u{0007} b") == "a b")
    }

    @Test func bidirectionalControlsAreDropped() {
        let controls: [UInt32] = [0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                                  0x2066, 0x2067, 0x2068, 0x2069]
        for value in controls {
            let scalar = Unicode.Scalar(value)!
            #expect(LinkTitle.clean("a\(scalar)b") == "ab", "U+\(String(value, radix: 16))")
        }
    }

    @Test func emojiWithJoinersSurvive() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        #expect(LinkTitle.clean("Hi \(family)") == "Hi \(family)")
    }

    @Test func cappedAtTwoHundredScalars() throws {
        let long = String(repeating: "a", count: 300)
        #expect(LinkTitle.clean(long)?.unicodeScalars.count == 200)
        // the cut never leaves a trailing space
        let spaced = String(repeating: "a", count: 199) + " bbbbbbbb"
        #expect(LinkTitle.clean(spaced) == String(repeating: "a", count: 199))
        let wide = String(repeating: "\u{1F600}", count: 250)
        #expect(LinkTitle.clean(wide)?.unicodeScalars.count == 200)
    }

    @Test func nothingLeftIsNil() {
        #expect(LinkTitle.clean(nil) == nil)
        #expect(LinkTitle.clean("") == nil)
        #expect(LinkTitle.clean(" \t\n ") == nil)
        #expect(LinkTitle.clean("\u{202E}\u{0007}") == nil)
    }

    @Test func titleFallsBackToTheHost() throws {
        guard case .success(let link) = LinkAddress.check("https://Media.Example.org/talk.mp3") else {
            Issue.record("link refused"); return
        }
        #expect(LinkTitle.title(nil, link: link) == "media.example.org")
        #expect(LinkTitle.title("  ", link: link) == "media.example.org")
        #expect(LinkTitle.title("Talk 42", link: link) == "Talk 42")
    }
}
