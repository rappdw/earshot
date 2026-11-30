import Foundation
import Testing
import EarshotCore

struct SummaryInstructionsTests {
    @Test func defaultMatchesPython() throws {
        let ref = Array(try SummaryReference.load().systemPrompt.unicodeScalars)
        let ours = Array(SummaryInstructions.default.unicodeScalars)
        let firstDiff = zip(ref, ours).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            ?? (ref.count == ours.count ? nil : min(ref.count, ours.count))
        #expect(firstDiff == nil, "first differing scalar index: \(firstDiff ?? -1)")
        #expect(ref == ours)
    }

    @Test func fixtureIsNotVacuous() throws {
        let prompt = try SummaryReference.load().systemPrompt
        #expect(prompt.unicodeScalars.count > 500)
        #expect(prompt.contains("## Action Items"))
    }

    @Test func capMatchesPython() throws {
        let ref = try SummaryReference.load().instructionsMaxChars
        #expect(SummaryInstructions.maxCharacters == ref)
        #expect(SummaryInstructions.maxCharacters == 20000)
    }

    @Test func defaultFitsTheCap() {
        #expect(SummaryInstructions.default.unicodeScalars.count <= SummaryInstructions.maxCharacters)
    }
}
