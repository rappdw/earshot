import Foundation
import Testing
import EarshotCore

struct FamilySetupDocTests {
    private static let headings = [
        "## 1. Before you start",
        "## 2. A WireGuard peer that reaches only earmark",
        "## 3. The certificate profile",
        "## 4. The TestFlight invitation",
        "## 5. Issuing a token",
        "## 6. The setup link and QR code",
        "## 7. What to tell the person",
        "## 8. Replacing a token (rotate)",
        "## 9. Cutting someone off (revoke)",
    ]

    private func document() throws -> String {
        let url = RepoFiles.packageRoot.deletingLastPathComponent().appendingPathComponent("FAMILY-SETUP.md")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func matches(_ pattern: String, in text: String) throws -> [[String]] {
        let regex = try NSRegularExpression(pattern: pattern)
        let whole = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: whole).map { match in
            (0..<match.numberOfRanges).map { index in
                guard let range = Range(match.range(at: index), in: text) else { return "" }
                return String(text[range])
            }
        }
    }

    @Test func hasEverySectionInOrder() throws {
        let text = try document()
        let found = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init).filter { $0.hasPrefix("## ") }
        #expect(found == Self.headings)
    }

    @Test func namesTheTokenCommands() throws {
        let text = try document()
        for needle in ["earmark token add", "earmark token revoke", "earmark token rotate", "/v1/whoami",
                       "earmark token --help"] {
            #expect(text.contains(needle))
        }
    }

    @Test func coversTheBriefsTopics() throws {
        let text = try document()
        for needle in ["AllowedIPs", "Certificate Trust Settings", "TestFlight", "Internal",
                       "earshot://setup?url="] {
            #expect(text.contains(needle))
        }
    }

    @Test func revokeOrderIsTokenThenPeerThenTestFlight() throws {
        let text = try document()
        let section = try #require(text.components(separatedBy: "## 9. Cutting someone off (revoke)").last)
        let token = try #require(section.range(of: "earmark token revoke"))
        let peer = try #require(section.range(of: "WireGuard `[Peer]`"))
        let group = try #require(section.range(of: "TestFlight group"))
        #expect(token.lowerBound < peer.lowerBound)
        #expect(peer.lowerBound < group.lowerBound)
    }

    @Test func urlsUsePlaceholderHosts() throws {
        let text = try document()
        let found = try matches(#"https?://(<[^>\s]+>|[^/\s:`'")?#<>]+)"#, in: text)
        #expect(!found.isEmpty)
        for match in found {
            let host = match[1]
            let isPlaceholder = host.hasPrefix("<") && host.hasSuffix(">")
            let isDocumentation = host.hasSuffix(".invalid")
            let isTestNet = host.hasPrefix("192.0.2.")
            let isVendor = host.hasSuffix("apple.com") || host.hasSuffix("wireguard.com")
            #expect(isPlaceholder || isDocumentation || isTestNet || isVendor, "host \(host)")
        }
    }

    @Test func addressesAreDocumentationAddresses() throws {
        let text = try document()
        let found = try matches(#"\b\d{1,3}(?:\.\d{1,3}){3}\b"#, in: text)
        #expect(!found.isEmpty)
        for match in found { #expect(match[0].hasPrefix("192.0.2."), "address \(match[0])") }
    }

    @Test func noKeyOrTokenLikeStrings() throws {
        let text = try document()
        let found = try matches(#"[A-Za-z0-9+/=_-]{32,}"#, in: text)
        #expect(found.isEmpty)
    }

    @Test func hasNoEmDashes() throws {
        let text = try document()
        #expect(!text.contains("\u{2014}"))
    }

    @Test func setupLinkExamplesParseWithoutToken() throws {
        let text = try document()
        let found = try matches(#"earshot://setup\?url=[A-Za-z0-9%._~:/-]+"#, in: text)
        #expect(!found.isEmpty)
        for match in found {
            let url = try #require(URL(string: match[0]))
            let result = SetupLink.parse(url)
            guard case .success = result else {
                Issue.record("a setup link in the runbook does not parse")
                continue
            }
            #expect(!match[0].lowercased().contains("token"))
        }
    }
}
