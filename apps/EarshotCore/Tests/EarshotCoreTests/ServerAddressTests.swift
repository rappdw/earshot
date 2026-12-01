import Foundation
import Testing
import EarshotCore

struct ServerAddressTests {
    static let refusals: [(String, ServerAddressProblem)] = [
        ("", .empty), ("   ", .empty),
        ("http://earmark.example.invalid", .notHTTPS),
        ("ftp://earmark.example.invalid", .notHTTPS),
        ("earmark.example.invalid", .notHTTPS),
        ("https://", .noHost),
        ("https://alex@earmark.example.invalid", .hasCredentials),
        ("https://alex:pw@earmark.example.invalid", .hasCredentials),
        ("https://earmark.example.invalid/?a=1", .hasQueryOrFragment),
        ("https://earmark.example.invalid/?", .hasQueryOrFragment),
        ("https://earmark.example.invalid/#top", .hasQueryOrFragment),
        ("https://earmark.example.invalid/#", .hasQueryOrFragment),
    ]

    static let accepted: [(String, String)] = [
        ("https://earmark.example.invalid/", "https://earmark.example.invalid"),
        ("  HTTPS://earmark.example.invalid:8443/earmark///  ", "https://earmark.example.invalid:8443/earmark"),
        ("https://192.0.2.10", "https://192.0.2.10"),
    ]

    @Test(arguments: refusals) func refusesWithReason(_ input: String, _ problem: ServerAddressProblem) {
        #expect(ServerAddress.parse(input) == .failure(problem))
    }

    @Test(arguments: accepted) func acceptsAndNormalizes(_ input: String, _ expected: String) throws {
        let endpoint = try ServerAddress.parse(input).get()
        #expect(endpoint.description == expected)
    }

    @Test(arguments: accepted) func storedFormReadsBack(_ input: String, _ expected: String) throws {
        let endpoint = try ServerAddress.parse(input).get()
        #expect(EarmarkEndpoint(string: endpoint.description) == endpoint)
    }

    @Test func agreesWithEndpoint() {
        let inputs = Self.refusals.map(\.0) + Self.accepted.map(\.0)
        for input in inputs {
            let endpoint = EarmarkEndpoint(string: input)
            switch ServerAddress.parse(input) {
            case .success(let parsed): #expect(parsed == endpoint, "\(input)")
            case .failure: #expect(endpoint == nil, "\(input)")
            }
        }
    }

    @Test func messagesDistinct() {
        let messages = ServerAddressProblem.allCases.map(\.message)
        #expect(messages.count == 6)
        #expect(Set(messages).count == messages.count)
        for message in messages {
            #expect(!message.isEmpty)
            #expect(!message.contains("\u{2014}"))
        }
        #expect(ServerAddressProblem.empty.message == "Enter earmark's address.")
    }
}
