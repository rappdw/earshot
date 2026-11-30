import Testing
import EarshotCore

struct WhisperLanguageTests {
    @Test func codesMatchContract() throws {
        let contract = try ContractExamples.languageCodes()
        #expect(contract.count == 100)
        #expect(WhisperLanguage.codes == Set(contract))
        #expect(WhisperLanguage.codes.count == 100)
    }

    @Test func normalizeLowercasesAndTrims() throws {
        #expect(try WhisperLanguage.normalize("EN") == "en")
        #expect(try WhisperLanguage.normalize("  Haw\n") == "haw")
    }

    @Test func blankIsNil() throws {
        #expect(try WhisperLanguage.normalize(nil) == nil)
        #expect(try WhisperLanguage.normalize("") == nil)
        #expect(try WhisperLanguage.normalize(" \n ") == nil)
    }

    @Test func unknownThrows() {
        #expect(throws: EarmarkRequestError.unknownLanguage("english")) {
            try WhisperLanguage.normalize("english")
        }
        #expect(throws: EarmarkRequestError.unknownLanguage("xx")) {
            try WhisperLanguage.normalize("xx")
        }
    }
}
