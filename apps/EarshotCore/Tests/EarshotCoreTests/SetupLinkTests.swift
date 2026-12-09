import Foundation
import Testing
import EarshotCore

struct SetupLinkTests {
    private let encoded = #"https%3A%2F%2Fearmark.example.invalid"#

    private func parse(_ text: String) throws -> Result<EarmarkEndpoint, SetupLinkProblem> {
        let url = try #require(URL(string: text))
        return SetupLink.parse(url)
    }

    private func problem(_ text: String) throws -> SetupLinkProblem? {
        let result = try parse(text)
        if case .failure(let problem) = result { return problem }
        return nil
    }

    private func address(_ text: String) throws -> String? {
        let result = try parse(text)
        if case .success(let endpoint) = result { return endpoint.description }
        return nil
    }

    // MARK: Accepted

    @Test func acceptsEncodedLink() throws {
        let text = try address("earshot://setup?url=" + encoded)
        #expect(text == "https://earmark.example.invalid")
    }

    @Test func acceptsUnencodedLink() throws {
        let text = try address("earshot://setup?url=https://earmark.example.invalid/earmark")
        #expect(text == "https://earmark.example.invalid/earmark")
    }

    @Test func acceptsUppercaseSchemeAndHost() throws {
        let text = try address("EARSHOT://SETUP?url=" + encoded)
        #expect(text == "https://earmark.example.invalid")
    }

    @Test func keepsPortAndPathPrefix() throws {
        let text = try address(#"earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%3A8443%2Fearmark"#)
        #expect(text == "https://earmark.example.invalid:8443/earmark")
    }

    @Test func normalizesTrailingSlash() throws {
        let text = try address(#"earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%2F"#)
        #expect(text == "https://earmark.example.invalid")
    }

    @Test func acceptsPrintableAsciiAtBothEnds() throws {
        let text = try address(#"earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%2F%21%7E"#)
        #expect(text == "https://earmark.example.invalid/!~")
    }

    // MARK: Refused

    @Test func refusesOverlongLink() throws {
        let long = String(repeating: "a", count: 2100)
        #expect(try problem("earshot://setup?url=https%3A%2F%2F" + long + ".example.invalid") == .tooLong)
    }

    @Test func acceptsLinkAtTheLengthLimit() throws {
        let prefix = "earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%2F"
        let text = prefix + String(repeating: "a", count: SetupLink.maxLength - prefix.utf8.count)
        #expect(text.utf8.count == SetupLink.maxLength)
        #expect(try problem(text) == nil)
    }

    @Test func refusesOtherScheme() throws {
        #expect(try problem("https://setup?url=" + encoded) == .notSetupLink)
    }

    @Test func refusesOtherHost() throws {
        #expect(try problem("earshot://config?url=" + encoded) == .notSetupLink)
    }

    @Test func refusesOpaqueForm() throws {
        #expect(try problem("earshot:setup?url=" + encoded) == .notSetupLink)
    }

    @Test func refusesUserAndPassword() throws {
        #expect(try problem("earshot://u:p@setup?url=" + encoded) == .notSetupLink)
        #expect(try problem("earshot://u@setup?url=" + encoded) == .notSetupLink)
        #expect(try problem("earshot://:p@setup?url=" + encoded) == .notSetupLink)
    }

    @Test func refusesPort() throws {
        #expect(try problem("earshot://setup:99?url=" + encoded) == .notSetupLink)
    }

    @Test func refusesPath() throws {
        #expect(try problem("earshot://setup/?url=" + encoded) == .notSetupLink)
        #expect(try problem("earshot://setup/more?url=" + encoded) == .notSetupLink)
    }

    @Test func refusesFragment() throws {
        #expect(try problem("earshot://setup?url=" + encoded + "#frag") == .notSetupLink)
    }

    @Test func refusesNoQuery() throws {
        #expect(try problem("earshot://setup") == .missingAddress)
    }

    @Test func refusesNamelessValue() throws {
        #expect(try problem("earshot://setup?url") == .missingAddress)
    }

    @Test func refusesEmptyValue() throws {
        #expect(try problem("earshot://setup?url=") == .missingAddress)
    }

    @Test func refusesTokenField() throws {
        #expect(try problem("earshot://setup?url=" + encoded + "&token=abc") == .extraFields)
        #expect(try problem("earshot://setup?token=abc") == .extraFields)
    }

    @Test func refusesRepeatedURL() throws {
        #expect(try problem("earshot://setup?url=" + encoded + "&url=" + encoded) == .extraFields)
    }

    @Test func refusesEmptyExtraItem() throws {
        #expect(try problem("earshot://setup?&url=" + encoded) == .extraFields)
    }

    @Test func refusesUppercaseFieldName() throws {
        #expect(try problem("earshot://setup?URL=" + encoded) == .extraFields)
    }

    @Test func refusesTrailingNewline() throws {
        #expect(try problem("earshot://setup?url=" + encoded + "%0A") == .unsafeCharacters)
    }

    @Test func refusesBidiOverride() throws {
        #expect(try problem("earshot://setup?url=%E2%80%AEhttps%3A%2F%2Fearmark.example.invalid") == .unsafeCharacters)
    }

    @Test func refusesSpace() throws {
        #expect(try problem("earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%20") == .unsafeCharacters)
    }

    @Test func refusesDeleteCharacter() throws {
        #expect(try problem("earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%2F%7F") == .unsafeCharacters)
    }

    @Test func refusesHTTP() throws {
        #expect(try problem(#"earshot://setup?url=http%3A%2F%2Fearmark.example.invalid"#) == .address(.notHTTPS))
    }

    @Test func refusesCredentialsInAddress() throws {
        #expect(try problem(#"earshot://setup?url=https%3A%2F%2Fa%40earmark.example.invalid"#)
                == .address(.hasCredentials))
    }

    @Test func refusesQueryInAddress() throws {
        #expect(try problem(#"earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%3Fx%3D1"#)
                == .address(.hasQueryOrFragment))
    }

    @Test func refusesEmptyHashInAddress() throws {
        #expect(try problem(#"earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%23"#)
                == .address(.hasQueryOrFragment))
    }

    // MARK: Make

    @Test func makeEncodesEverythingButUnreserved() throws {
        let endpoint = try #require(EarmarkEndpoint(string: "https://earmark.example.invalid:8443/earmark"))
        let url = SetupLink.link(for: endpoint)
        #expect(url.absoluteString
                == "earshot://setup?url=https%3A%2F%2Fearmark.example.invalid%3A8443%2Fearmark")
        let tilde = try #require(EarmarkEndpoint(string: "https://earmark.example.invalid/a_b-c~d.e"))
        #expect(SetupLink.link(for: tilde).absoluteString.hasSuffix("%2Fa_b-c~d.e"))
    }

    @Test func makeRoundTrips() throws {
        for text in ["https://earmark.example.invalid", "https://earmark.example.invalid:8443/earmark/x",
                     "https://192.0.2.10"] {
            let endpoint = try #require(EarmarkEndpoint(string: text))
            let result = SetupLink.parse(SetupLink.link(for: endpoint))
            #expect(result == .success(endpoint))
        }
    }

    // MARK: Messages

    @Test func messagesNeverHoldTheLink() throws {
        let links = [
            "earshot://setup?url=" + encoded + "&token=abc",
            "earshot://setup?url=http%3A%2F%2Fearmark.example.invalid",
            "earshot://setup?url=" + encoded + "%0A",
            "earshot://setup/?url=" + encoded,
        ]
        for link in links {
            let found = try #require(try problem(link))
            #expect(!found.message.contains("earmark.example.invalid"))
            #expect(!found.message.contains("token"))
        }
        #expect(SetupLinkProblem.alreadySetUp.message
                == "SoundMargin is already set up. To use another earmark address, open Settings and change it there.")
        #expect(SetupLinkProblem.extraFields.message
                == "This setup link is not valid. Ask the operator for a new one, or type the address.")
        #expect(SetupLinkProblem.address(.notHTTPS).message
                == "This setup link is not valid. The address must start with https://.")
    }

    @Test func everyProblemMapsToItsKind() {
        let pairs: [(SetupLinkProblem, SetupLinkProblemKind)] = [
            (.tooLong, .tooLong), (.notSetupLink, .notSetupLink), (.missingAddress, .missingAddress),
            (.extraFields, .extraFields), (.unsafeCharacters, .unsafeCharacters),
            (.address(.empty), .address), (.alreadySetUp, .alreadySetUp),
        ]
        for (problem, kind) in pairs { #expect(problem.kind == kind) }
        #expect(pairs.count == SetupLinkProblemKind.allCases.count)
    }

    @Test func isSetupLinkChecksSchemeOnly() throws {
        let invalid = try #require(URL(string: "earshot://x"))
        let upper = try #require(URL(string: "EARSHOT://anything"))
        let file = try #require(URL(string: "file:///tmp/a.earshotmeeting"))
        #expect(SetupLink.isSetupLink(invalid))
        #expect(SetupLink.isSetupLink(upper))
        #expect(!SetupLink.isSetupLink(file))
    }
}
