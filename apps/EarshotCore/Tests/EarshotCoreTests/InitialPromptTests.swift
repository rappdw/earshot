import Foundation
import Testing
import EarshotCore

struct InitialPromptTests {
    private func scalars(_ s: String?) -> [UInt32]? { s.map { $0.unicodeScalars.map(\.value) } }

    private struct Case: Decodable {
        let cap: Int
        let input: String?
        let name: String
        let text: String?
        let trimmed: Bool
    }

    @Test func matchesPythonTable() throws {
        let data = try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("trim-prompt-cases.json"))
        let cases = try JSONDecoder().decode([Case].self, from: data)
        #expect(cases.count >= 150)
        #expect(cases.contains { $0.cap == 1000 && $0.trimmed })
        for c in cases {
            let got = InitialPrompt.trim(c.input, cap: c.cap)
            #expect(got.wasTrimmed == c.trimmed, "case \(c.name): wasTrimmed")
            #expect(scalars(got.text) == scalars(c.text), "case \(c.name): text")
        }
    }

    @Test func stripsAndKeepsShortText() {
        let r = InitialPrompt.trim("  short ", cap: 100)
        #expect(r.text == "short")
        #expect(!r.wasTrimmed)
    }

    @Test func keepsTailAtWordBoundary() {
        let r = InitialPrompt.trim("alpha beta gamma delta", cap: 13)
        #expect(r.text == "gamma delta")
        #expect(r.wasTrimmed)
    }

    @Test func nilEmptyAndBlankAreNone() {
        for input in [nil, "", "   "] as [String?] {
            let r = InitialPrompt.trim(input, cap: 1000)
            #expect(r.text == nil)
            #expect(!r.wasTrimmed)
        }
    }

    @Test func separatorsOnlyTailBecomesEmpty() {
        let r = InitialPrompt.trim("a" + String(repeating: ";", count: 20), cap: 10)
        #expect(r.text == "")
        #expect(r.wasTrimmed)
    }

    @Test func noSpaceCutsMidWord() {
        let r = InitialPrompt.trim(String(repeating: "x", count: 20), cap: 10)
        #expect(r.text == String(repeating: "x", count: 10))
        #expect(r.wasTrimmed)
        #expect(InitialPrompt.trim("ab cdefghij", cap: 10).text == "cdefghij")
        #expect(InitialPrompt.trim("one,two;three four", cap: 12).text == "o;three four")
        #expect(InitialPrompt.trim("a\r\nb c d e f", cap: 9).text == "c d e f")
    }

    @Test func stripsPythonOnlyWhitespace() {
        let r = InitialPrompt.trim("\u{1C} hello \u{1F}", cap: 100)
        #expect(r.text == "hello")
        #expect(!r.wasTrimmed)
        #expect(InitialPrompt.trim("\u{A0}word\u{3000}", cap: 100).text == "word")
    }

    @Test func keepsZeroWidthSpace() {
        let input = "\u{200B} hi \u{200B}"
        let r = InitialPrompt.trim(input, cap: 100)
        #expect(scalars(r.text) == scalars(input))
        #expect(!r.wasTrimmed)
    }

    @Test func cutsByScalarsNotCharacters() {
        let r = InitialPrompt.trim(String(repeating: "e\u{301}", count: 8), cap: 5)
        #expect(scalars(r.text) == [0x301, 0x65, 0x301, 0x65, 0x301])
        #expect(r.wasTrimmed)
    }

    @Test func defaultCapIsOneThousand() {
        let r = InitialPrompt.trim(String(repeating: "a", count: 1500))
        #expect(r.wasTrimmed)
        #expect((r.text?.unicodeScalars.count ?? 0) <= 1000)
        #expect(InitialPrompt.maxCharacters == 1000)
    }

    @Test func whitespaceTableIsPythons() {
        var listed: [UInt32] = Array(0x09...0x0D) + Array(0x1C...0x1F) + [0x20, 0x85, 0xA0, 0x1680]
        listed += Array(0x2000...0x200A) + [0x2028, 0x2029, 0x202F, 0x205F, 0x3000]
        #expect(listed.count == 29)
        for value in listed {
            let s = Unicode.Scalar(value)!
            let r = InitialPrompt.trim(String(s) + "x" + String(s), cap: 10)
            #expect(r.text == "x", "U+\(String(value, radix: 16)) should be stripped")
        }
        for value: UInt32 in [0x200B, 0xFEFF, 0x180E] {
            let s = Unicode.Scalar(value)!
            let input = String(s) + "x" + String(s)
            #expect(scalars(InitialPrompt.trim(input, cap: 10).text) == scalars(input),
                    "U+\(String(value, radix: 16)) should be kept")
        }
    }
}
