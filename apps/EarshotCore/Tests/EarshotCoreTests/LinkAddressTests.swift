import Foundation
import Testing
import EarshotCore

struct LinkAddressTests {
    private func accepted(_ text: String) -> LinkAddress? {
        if case .success(let link) = LinkAddress.check(text) { return link }
        return nil
    }

    private func problem(_ text: String) -> LinkInputProblem? {
        if case .failure(let problem) = LinkAddress.check(text) { return problem }
        return nil
    }

    @Test func acceptsHttpAndHttps() {
        for text in ["https://youtu.be/k3Jx9Qp2LmA", "http://media.example.org/talk.mp3",
                     "HTTPS://Example.ORG/A%2Fb?x=1#f", "HtTp://example.org",
                     "https://podcasts.apple.com/us/podcast/x/id1?i=2"] {
            #expect(accepted(text)?.text == text)
        }
    }

    @Test func refusesEverythingElse() {
        let cases: [(String, LinkInputProblem)] = [
            ("", .empty), ("   \n\t", .empty), ("youtu.be/x", .notHTTP), ("ftp://example.org/a", .notHTTP),
            ("javascript:alert(1)", .notHTTP), ("mailto:alex@example.invalid", .notHTTP),
            ("http:/x", .notHTTP), ("https:", .notHTTP),
            ("https://", .notALink), ("https://@/", .notALink), ("https:///path", .notALink),
            ("https://:8080/", .notALink), ("https://[::1/", .notALink),
            ("https://example.org/a b", .notALink), ("https://example.org/a\tb", .notALink),
            ("https://example.org/a\nb", .notALink), ("https://example.org/a\u{2028}b", .notALink),
            ("https://example.org/a\u{202E}b", .notALink), ("https://example.org/a\u{0007}b", .notALink),
            ("https://example.org/a\u{200F}b", .notALink),
        ]
        for (text, expected) in cases {
            #expect(problem(text) == expected, "\(expected) for \(text.debugDescription)")
        }
    }

    @Test func lengthLimitIsInScalars() {
        let prefix = "https://example.org/"
        let ok = prefix + String(repeating: "a", count: LinkAddress.maxCharacters - prefix.count)
        #expect(ok.unicodeScalars.count == 2048)
        #expect(accepted(ok)?.text == ok)
        #expect(problem(ok + "a") == .tooLong)
        // 2048 scalars of two UTF-16 units each are still accepted
        let wide = prefix + String(repeating: "\u{1F600}", count: 2048 - prefix.count)
        #expect(accepted(wide) != nil)
    }

    @Test func surroundingWhitespaceOnly() {
        let link = accepted(" \n\thttps://example.org/a b".replacingOccurrences(of: "a b", with: "a%20b") + " \u{00A0}\r\n")
        #expect(link?.text == "https://example.org/a%20b")
        // inside is never changed
        #expect(accepted("https://example.org/A%2Fb?x=1&y=%E2%82%AC#Frag")?.text
                == "https://example.org/A%2Fb?x=1&y=%E2%82%AC#Frag")
        #expect(accepted("https://example.org/ü")?.text == "https://example.org/ü")
    }

    @Test func hostIsLowercasedWithoutUserOrPort() {
        let cases: [(String, String)] = [
            ("https://YouTu.BE/x", "youtu.be"),
            ("https://alex:secret@Example.ORG:8443/x?y#z", "example.org"),
            ("https://Example.org:/x", "example.org"),
            ("https://[2001:DB8::1]:8080/x", "[2001:db8::1]"),
            ("http://192.0.2.7:80", "192.0.2.7"),
            ("https://example.org?x=1", "example.org"),
            ("https://example.org#f", "example.org"),
            ("https://ÜBER.example/x", "Über.example"),
            ("https://a@b@host.example/x", "host.example"),
        ]
        for (text, host) in cases {
            #expect(accepted(text)?.host == host, "host of \(text)")
        }
    }

    @Test func problemMessagesAreFixed() {
        #expect(LinkInputProblem.empty.message == "Paste or type a link.")
        #expect(LinkInputProblem.tooLong.message
                == "That link is too long. earmark takes links of up to 2048 characters.")
        #expect(LinkInputProblem.notHTTP.message == "SoundMargin sends links that start with https:// or http://.")
        #expect(LinkInputProblem.notALink.message
                == "That is not a whole link. Copy the link again and paste it here.")
    }
}
