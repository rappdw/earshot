import Testing
import EarshotCore

struct HTTPHeadersTests {
    @Test func lookupIgnoresCase() {
        var h = HTTPHeaders()
        h["Retry-After"] = "5"
        #expect(h["retry-after"] == "5")
        #expect(h["RETRY-AFTER"] == "5")
        #expect(h["Other"] == nil)
    }

    @Test func setReplacesEveryMatchIgnoringCase() {
        var h = HTTPHeaders([(name: "Content-Type", value: "a"), (name: "X", value: "1"),
                             (name: "CONTENT-TYPE", value: "b")])
        h["content-type"] = "c"
        #expect(h.fields.count == 2)
        #expect(h.fields.last?.name == "content-type")
        #expect(h["Content-Type"] == "c")
    }

    @Test func setNilRemoves() {
        var h = HTTPHeaders([(name: "A", value: "1"), (name: "a", value: "2"), (name: "B", value: "3")])
        h["A"] = nil
        #expect(h["a"] == nil)
        #expect(h.fields.count == 1)
        #expect(!h.isEmpty)
        h["b"] = nil
        #expect(h.isEmpty)
    }

    @Test func dictionaryLiteralKeepsOrder() {
        let h: HTTPHeaders = ["B": "2", "A": "1", "C": "3"]
        #expect(h.map(\.name) == ["B", "A", "C"])
        let dup: HTTPHeaders = ["X-Id": "1", "x-id": "2"]
        #expect(dup.fields.count == 1)
        #expect(dup["X-Id"] == "2")
    }

    @Test func fieldsInitKeepsDuplicates() {
        let h = HTTPHeaders([(name: "Set-Cookie", value: "a"), (name: "Set-Cookie", value: "b")])
        #expect(h.fields.count == 2)
        #expect(h["set-cookie"] == "a")
    }

    @Test func equalityIsExact() {
        let a: HTTPHeaders = ["A": "1", "B": "2"]
        #expect(a == ["A": "1", "B": "2"])
        #expect(a != ["B": "2", "A": "1"])
        #expect(a != ["a": "1", "B": "2"])
        #expect(a != ["A": "1"])
        #expect(a != ["A": "1", "B": "3"])
    }
}
