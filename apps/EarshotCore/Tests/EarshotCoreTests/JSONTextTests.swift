import Foundation
import Testing
import EarshotCore

struct JSONTextTests {
    private func parse(_ text: String) throws -> JSONValue { try JSONText.parse(Data(text.utf8)) }

    @Test func writerMatchesPythonLayout() {
        let value = JSONValue.object(JSONObject([
            ("a", .int(1)),
            ("list", .array([.int(1), .array([]), .object(JSONObject())])),
            ("empty", .array([])),
            ("nested", .object(JSONObject([("k", .null), ("t", .bool(true)), ("f", .bool(false))]))),
        ]))
        let expected = """
        {
          "a": 1,
          "list": [
            1,
            [],
            {}
          ],
          "empty": [],
          "nested": {
            "k": null,
            "t": true,
            "f": false
          }
        }
        """
        #expect(JSONText.pythonDump(value) == expected)
        #expect(JSONText.pythonDump(.array([])) == "[]")
        #expect(JSONText.pythonDump(.object(JSONObject()), indent: 4) == "{}")
        #expect(JSONText.pythonDump(.array([.int(1)]), indent: 4) == "[\n    1\n]")
    }

    @Test func escapesLikePython() {
        var all = String.UnicodeScalarView()
        for v in 0..<0x20 { all.append(Unicode.Scalar(UInt8(v))) }
        let dumped = JSONText.pythonDump(.string(String(all)))
        #expect(dumped == "\"\\u0000\\u0001\\u0002\\u0003\\u0004\\u0005\\u0006\\u0007\\b\\t\\n\\u000b\\f\\r\\u000e\\u000f\\u0010\\u0011\\u0012\\u0013\\u0014\\u0015\\u0016\\u0017\\u0018\\u0019\\u001a\\u001b\\u001c\\u001d\\u001e\\u001f\"")
        #expect(JSONText.pythonDump(.string("\"\\/\u{7F}\u{2028}")) == "\"\\\"\\\\/\u{7F}\u{2028}\"")
        let nfc = "\u{E9}", nfd = "e\u{301}"
        #expect(JSONText.pythonDump(.string(nfc)) == "\"\u{E9}\"")
        #expect(Array(JSONText.pythonDump(.string(nfd)).unicodeScalars).count == 4)
        #expect(JSONText.pythonDump(.string("\u{1F600}")) == "\"\u{1F600}\"")
        #expect(JSONText.pythonDump(.object(JSONObject([("k\"", .null)]))) == "{\n  \"k\\\"\": null\n}")
    }

    @Test func doublesUsePythonRepr() {
        let cases: [(Double, String)] = [
            (0.0, "0.0"), (-0.0, "-0.0"), (1e-05, "1e-05"), (0.0001, "0.0001"), (1e15, "1000000000000000.0"),
            (1e16, "1e+16"), (0.30000000000000004, "0.30000000000000004"), (5e-324, "5e-324"),
            (1.7976931348623157e+308, "1.7976931348623157e+308"), (3599.999, "3599.999"), (360000.0, "360000.0"),
        ]
        for (value, text) in cases {
            #expect(JSONText.pythonDump(.double(value)) == text)
        }
    }

    @Test func nonFiniteDoubleIsNull() {
        #expect(JSONValue.double(.nan).isNull)
        #expect(JSONValue.double(.infinity).isNull)
        #expect(JSONNumber(-Double.infinity) == nil)
        #expect(JSONText.pythonDump(.double(.nan)) == "null")
    }

    @Test func parsesEveryJSONType() throws {
        let v = try parse(" {\"s\": \"a\\n\\u00e9\\/\", \"n\": -12, \"f\": 1.5e3, \"t\": true, \"x\": false, \"z\": null, \"a\": [1, [], {}]}\t\r\n")
        let o = try #require(v.objectValue)
        #expect(o["s"]?.stringValue == "a\n\u{E9}/")
        #expect(o["n"]?.numberValue?.intValue == -12)
        #expect(o["f"]?.numberValue?.doubleValue == 1500)
        #expect(o["f"]?.numberValue?.intValue == nil)
        #expect(o["t"] == .bool(true))
        #expect(o["x"] == .bool(false))
        #expect(o["z"]?.isNull == true)
        #expect(o["a"]?.arrayValue?.count == 3)
        #expect(try parse("\"\\b\\f\\r\\t\\\"\\\\\"").stringValue == "\u{8}\u{C}\r\t\"\\")
        #expect(try parse("\"\\u00E9\\u00e9\"").stringValue == "\u{E9}\u{E9}")
    }

    @Test func keepsKeyOrderAndNumberText() throws {
        let text = "{\"z\": 1.50, \"a\": 1E5, \"m\": 12345678901234567890, \"big\": -0}"
        let o = try #require(try parse(text).objectValue)
        #expect(o.keys == ["z", "a", "m", "big"])
        #expect(o["z"]?.numberValue?.text == "1.50")
        #expect(o["a"]?.numberValue?.text == "1E5")
        #expect(o["m"]?.numberValue?.text == "12345678901234567890")
        #expect(o["m"]?.numberValue?.intValue == nil)
        let back = JSONText.pythonDump(.object(o))
        #expect(back == "{\n  \"z\": 1.50,\n  \"a\": 1E5,\n  \"m\": 12345678901234567890,\n  \"big\": -0\n}")
    }

    @Test func duplicateKeysKeepFirstPositionLastValue() throws {
        let o = try #require(try parse("{\"a\": 1, \"b\": 2, \"a\": 3}").objectValue)
        #expect(o.keys == ["a", "b"])
        #expect(o["a"]?.numberValue?.intValue == 3)
        let built = JSONObject([("a", .int(1)), ("b", .int(2)), ("a", .int(3))])
        #expect(built.keys == ["a", "b"])
        #expect(built["a"] == .int(3))
    }

    @Test func surrogatePairsAndLoneSurrogates() throws {
        #expect(try parse("\"\\ud83d\\ude00\"").stringValue == "\u{1F600}")
        #expect(try parse("\"\\ud83d\"").stringValue == "\u{FFFD}")
        #expect(try parse("\"\\ude00\"").stringValue == "\u{FFFD}")
        #expect(try parse("\"\\ud83dx\"").stringValue == "\u{FFFD}x")
        #expect(try parse("\"\\ud83d\\u0041\"").stringValue == "\u{FFFD}A")
    }

    @Test func rejectsInvalidInput() {
        let bad: [Data] = [
            Data([0xEF, 0xBB, 0xBF] + Array("{}".utf8)),
            Data([0x22, 0xFF, 0x22]),
            Data("\"a\u{1}b\"".utf8),
            Data("NaN".utf8), Data("Infinity".utf8), Data("-Infinity".utf8),
            Data("01".utf8), Data("1.".utf8), Data(".5".utf8), Data("+1".utf8), Data("1e".utf8), Data("-".utf8),
            Data("{} x".utf8), Data("".utf8), Data("  ".utf8),
            Data("\"abc".utf8), Data("\"\\q\"".utf8), Data("\"\\u12\"".utf8), Data("\"\\u12zz\"".utf8),
            Data("[1,]".utf8), Data("{\"a\" 1}".utf8), Data("{\"a\": 1,}".utf8), Data("{1: 2}".utf8),
            Data("[1".utf8), Data("{\"a\": 1".utf8), Data("tru".utf8), Data("\u{A0}1".utf8),
        ]
        for data in bad {
            #expect(throws: JSONParseError.self) { try JSONText.parse(data) }
        }
    }

    @Test func depthLimit() throws {
        func nested(_ n: Int) -> Data { Data((String(repeating: "[", count: n) + String(repeating: "]", count: n)).utf8) }
        _ = try JSONText.parse(nested(64))
        #expect(throws: JSONParseError.self) { try JSONText.parse(nested(65)) }
        let objects = String(repeating: "{\"a\":", count: 65) + "1" + String(repeating: "}", count: 65)
        #expect(throws: JSONParseError.self) { try JSONText.parse(Data(objects.utf8)) }
        _ = try JSONText.parse(nested(10), maxDepth: 10)
        #expect(throws: JSONParseError.self) { try JSONText.parse(nested(11), maxDepth: 10) }
    }

    @Test func errorsDoNotEchoInput() {
        let secret = "Quarterly layoff plan"
        let inputs = ["{\"title\": \"\(secret)\" \"x\"}", "\"\(secret)", "[\"\(secret)\", nope]", "{\"\(secret)\": }"]
        for input in inputs {
            do {
                _ = try JSONText.parse(Data(input.utf8))
                Issue.record("expected a parse error")
            } catch let error as JSONParseError {
                #expect(!error.description.contains(secret))
                #expect(!error.message.contains(secret))
                #expect(error.description.hasPrefix("invalid JSON at byte \(error.offset): "))
            } catch {
                Issue.record("wrong error type")
            }
        }
    }

    @Test func keysComparedByScalars() throws {
        let nfc = "\u{E9}", nfd = "e\u{301}"
        var o = JSONObject()
        o[nfc] = .int(1)
        o[nfd] = .int(2)
        #expect(o.entries.count == 2)
        #expect(o[nfc] == .int(1))
        #expect(o[nfd] == .int(2))
        let parsed = try #require(try parse("{\"\\u00e9\": 1, \"e\\u0301\": 2}").objectValue)
        #expect(parsed.entries.count == 2)
        o[nfc] = nil
        #expect(o.entries.count == 1)
    }

    @Test func numberGrammar() {
        #expect(JSONNumber(text: "0") != nil)
        #expect(JSONNumber(text: "-0.5e-10") != nil)
        #expect(JSONNumber(text: "1e-05") != nil)
        #expect(JSONNumber(text: "01") == nil)
        #expect(JSONNumber(text: "1.") == nil)
        #expect(JSONNumber(text: "") == nil)
        #expect(JSONNumber(text: "1 ") == nil)
        #expect(JSONNumber(7).text == "7")
    }
}
