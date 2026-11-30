import Testing
import EarshotCore

struct SearchQueryTests {
    private func q(_ s: String) -> SearchQuery { SearchQuery(s)! }

    @Test func caseInsensitive() {
        #expect(q("BUDGET").matches("the budget"))
        #expect(q("budget").matches("The BUDGET"))
        #expect(q("\u{C9}COLE").matches("\u{E9}cole"))
    }

    @Test func canonicalEquivalence() {
        let nfc = "caf\u{E9}", nfd = "cafe\u{301}"
        #expect(q(nfc).matches("un \(nfd) noir"))
        #expect(q(nfd).matches("un \(nfc) noir"))
    }

    @Test func baseLetterDoesNotMatchAccented() {
        #expect(!q("cafe").matches("caf\u{E9}"))
        #expect(!q("cafe").matches("cafe\u{301}"))
    }

    @Test func phraseIsLiteral() {
        #expect(!q("a.c").matches("abc"))
        #expect(q("a.c").matches("a.c"))
        #expect(q("(x").matches("see (x)"))
        #expect(q("a  b").matches("a  b"))
        #expect(!q("a  b").matches("a b"))
    }

    @Test func strippedAndEmptyIsNil() {
        #expect(SearchQuery("") == nil)
        #expect(SearchQuery("  \t") == nil)
        #expect(SearchQuery("\u{3000}") == nil)
        #expect(q(" plan ").text == "plan")
    }

    @Test func substringInsideWord() {
        #expect(q("plan").matches("replanning"))
    }
}
