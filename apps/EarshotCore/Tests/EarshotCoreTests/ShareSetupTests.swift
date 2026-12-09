import Foundation
import Testing
import EarshotCore

struct ShareSetupTests {
    private let endpoint = TestEnv.endpoint

    private func setup(glossary: String = "Alex, earmark", language: String? = "en") throws -> ShareSetup {
        try #require(ShareSetup(endpoint: endpoint, settings: EarshotSettings(glossary: glossary, language: language)))
    }

    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test func formatIsPinned() throws {
        #expect(text(try setup().encoded()) ==
            #"{"initial_prompt":"Alex, earmark","language":"en","schema":1,"server":"https://earmark.example.invalid"}"#)
        #expect(text(try setup(glossary: "  ", language: nil).encoded()) ==
            #"{"initial_prompt":null,"language":null,"schema":1,"server":"https://earmark.example.invalid"}"#)
        let prefixed = try #require(EarmarkEndpoint(string: "https://earmark.example.invalid:8443/api/"))
        let withPath = try #require(ShareSetup(endpoint: prefixed, settings: EarshotSettings()))
        #expect(text(withPath.encoded()).contains(#""server":"https://earmark.example.invalid:8443/api""#))
    }

    @Test func keysAreExactly() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: try setup().encoded()) as? [String: Any])
        #expect(Set(object.keys) == ["initial_prompt", "language", "schema", "server"])
    }

    @Test func roundTrip() throws {
        for endpointText in ["https://earmark.example.invalid", "https://earmark.example.invalid:8443/api"] {
            let endpoint = try #require(EarmarkEndpoint(string: endpointText))
            for (glossary, language) in [("Alex, earmark", "en"), ("", nil), ("Alex", "de")] as [(String, String?)] {
                let original = try #require(ShareSetup(endpoint: endpoint,
                                                       settings: EarshotSettings(glossary: glossary, language: language)))
                let decoded = try #require(ShareSetup.decode(original.encoded()))
                #expect(decoded == original)
                #expect(EarmarkEndpoint(string: decoded.endpoint.description) == decoded.endpoint)
                #expect(decoded.encoded() == original.encoded())
            }
        }
    }

    @Test func decodeRefuses() throws {
        func refused(_ json: String?, _ why: String) {
            #expect(ShareSetup.decode(json.map { Data($0.utf8) }) == nil, Comment(rawValue: why))
        }
        refused(nil, "no data")
        refused("not json", "not JSON")
        refused("[]", "not an object")
        refused(#"{"initial_prompt":null,"language":null,"schema":2,"server":"https://earmark.example.invalid"}"#, "schema 2")
        refused(#"{"initial_prompt":null,"language":null,"server":"https://earmark.example.invalid"}"#, "no schema")
        refused(#"{"initial_prompt":null,"language":null,"schema":1}"#, "no server")
        refused(#"{"initial_prompt":null,"language":null,"schema":1,"server":"http://earmark.example.invalid"}"#, "http server")
        refused(#"{"initial_prompt":null,"language":null,"schema":1,"server":5}"#, "server not a string")
        refused(#"{"initial_prompt":null,"language":"xx","schema":1,"server":"https://earmark.example.invalid"}"#, "unknown language")
        refused(#"{"initial_prompt":3,"language":null,"schema":1,"server":"https://earmark.example.invalid"}"#, "prompt type")
        refused(#"{"initial_prompt":null,"language":3,"schema":1,"server":"https://earmark.example.invalid"}"#, "language type")
        #expect(ShareSetup.decode(Data(#"{"initial_prompt":null,"language":null,"schema":1,"server":"https://earmark.example.invalid"}"#.utf8)) != nil)
    }

    @Test func unknownLanguageGivesNoSetup() {
        #expect(ShareSetup(endpoint: endpoint, settings: EarshotSettings(language: "xx")) == nil)
    }

    /// What Add Link sends, for a table of glossaries and languages.
    @Test func optionsMatchAddLink() throws {
        let long = String(repeating: "word ", count: 600)
        let glossaries = ["", "   \n", "Alex", "  Alex, earmark  ", long, "one\u{00A0}two"]
        let languages: [String?] = [nil, "", "  ", "en", "EN", " de ", "yue"]
        let link = try #require({ () -> LinkAddress? in
            if case .success(let address) = LinkAddress.check(LinkHarness.youtube) { return address }
            return nil
        }())
        for glossary in glossaries {
            for language in languages {
                let settings = EarshotSettings(glossary: glossary, language: language)
                let made = try LinkEntry.new(link, settings: settings, now: FakeClock().now())
                let shared = try #require(ShareSetup(endpoint: endpoint, settings: settings))
                #expect(shared.options == made.options, Comment(rawValue: "glossary \(glossary.count), language \(language ?? "nil")"))
            }
        }
        // a language Add Link refuses is a language the setup refuses
        let bad = EarshotSettings(language: "xx")
        #expect((try? LinkEntry.new(link, settings: bad, now: FakeClock().now())) == nil)
        #expect(ShareSetup(endpoint: endpoint, settings: bad) == nil)
    }

    @Test func actionRules() throws {
        let settings = EarshotSettings(glossary: "Alex", language: "en")
        let data = try setup(glossary: "Alex").encoded()
        let other = Data("old".utf8)
        // loading: always leave
        #expect(ShareSetup.action(ready: nil, endpoint: endpoint, settings: settings, stored: other) == .leave)
        #expect(ShareSetup.action(ready: nil, endpoint: endpoint, settings: settings, stored: nil) == .leave)
        // not ready (setup screen): remove what is stored
        #expect(ShareSetup.action(ready: false, endpoint: endpoint, settings: settings, stored: data) == .remove)
        #expect(ShareSetup.action(ready: false, endpoint: endpoint, settings: settings, stored: nil) == .leave)
        // ready: write when it differs
        #expect(ShareSetup.action(ready: true, endpoint: endpoint, settings: settings, stored: nil) == .write(data))
        #expect(ShareSetup.action(ready: true, endpoint: endpoint, settings: settings, stored: other) == .write(data))
        #expect(ShareSetup.action(ready: true, endpoint: endpoint, settings: settings, stored: data) == .leave)
        // ready without an endpoint, or with a language no setup can hold: remove what is stored
        #expect(ShareSetup.action(ready: true, endpoint: nil, settings: settings, stored: data) == .remove)
        #expect(ShareSetup.action(ready: true, endpoint: nil, settings: settings, stored: nil) == .leave)
        let bad = EarshotSettings(language: "xx")
        #expect(ShareSetup.action(ready: true, endpoint: endpoint, settings: bad, stored: data) == .remove)
        #expect(ShareSetup.action(ready: true, endpoint: endpoint, settings: bad, stored: nil) == .leave)
        // a changed glossary is a new write
        let changed = EarshotSettings(glossary: "Alex, earmark", language: "en")
        let rewritten = try setup(glossary: "Alex, earmark").encoded()
        #expect(ShareSetup.action(ready: true, endpoint: endpoint, settings: changed, stored: data) == .write(rewritten))
    }
}
