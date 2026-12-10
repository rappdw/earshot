import Foundation
import Testing
import EarshotCore

/// The "no link" report (DESIGN 4.18, step 24z): counts, type identifiers and schemes only.
struct ShareReceivedReportTests {
    @Test func exactReport() {
        var received = ShareReceived(itemCount: 1)
        received.record(item: 0, types: ["public.url"], load: .url("mailto:someone@example.com"))
        received.record(item: 0, types: ["public.plain-text"], load: .notTried)
        #expect(received.report == "Received 1 item, 2 attachments.\n1.1 public.url: URL mailto, not http\n1.2 public.plain-text: not tried")
    }

    @Test func pluralForms() {
        #expect(ShareReceived(itemCount: 0).report == "Received 0 items, 0 attachments.")
        var one = ShareReceived(itemCount: 1)
        one.record(item: 0, types: [], load: .noURL)
        #expect(one.report == "Received 1 item, 1 attachment.\n1.1 (no types): no value")
        var two = ShareReceived(itemCount: 2)
        two.record(item: 0, types: ["a"], load: .noURL)
        two.record(item: 1, types: ["b"], load: .noURL)
        #expect(two.report == "Received 2 items, 2 attachments.\n1.1 a: no value\n2.1 b: no value")
    }

    @Test func zeroItems() {
        let received = ShareReceived(itemCount: 0)
        #expect(received.link == nil)
        #expect(received.wantsLoad)
        #expect(received.report == "Received 0 items, 0 attachments.")
    }

    @Test func noHostOrPathInReport() {
        let loads = ["https://host.example/secret/path?q=word x", "mailto:someone@example.com",
                     "file:///private/var/a.pdf", "word-scheme:abc", "plain words"]
        var received = ShareReceived(itemCount: 1)
        for text in loads { received.record(item: 0, types: ["public.url"], load: .url(text)) }
        let report = received.report
        for leak in ["host.example", "secret", "path", "word", "someone", "private", "a.pdf", "abc", "plain"] {
            #expect(!report.contains(leak), Comment(rawValue: leak))
        }
        for label in ["https", "mailto", "file", "other", "none"] {
            #expect(report.contains("URL \(label), "), Comment(rawValue: label))
        }
    }

    @Test func schemeLabels() {
        let table: [(String, String)] = [
            ("https://x", "https"), ("HTTPS://x", "https"), (" https://x", "https"), ("http://x", "http"), ("file:///x", "file"),
            ("mailto:a@b", "mailto"), ("tel:1", "tel"), ("sms:1", "sms"), ("ftp://x", "ftp"),
            ("data:text/plain,x", "data"), ("about:blank", "about"), ("custom://x", "other"),
            ("C:\\x", "other"), (":x", "none"), ("", "none"), ("no colon", "none"), ("1http://x", "none"),
            ("ht tp://x", "none"), ("a_b:x", "none"),
        ]
        for (input, label) in table {
            #expect(ShareReceived.schemeLabel(input) == label, Comment(rawValue: input))
        }
    }

    @Test func reportIsBounded() {
        var received = ShareReceived(itemCount: 50)
        let identifier = String(repeating: "x", count: 300)
        let types = Array(repeating: identifier, count: 50)
        let longText = "https://a.example/" + String(repeating: "p", count: 5000)
        for item in 0..<50 {
            for _ in 0..<50 { received.record(item: item, types: types, load: .url(longText)) }
        }
        let report = received.report
        #expect(report.count <= ShareReceived.reportLimit)
        let lines = report.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count == 8)
        #expect(lines.last == "+2494 more attachments.")
    }

    @Test func identifiersAreCleaned() {
        var received = ShareReceived(itemCount: 1)
        received.record(item: 0, types: ["a\nb", "a b/c", String(repeating: "y", count: 41)], load: .notTried)
        let report = received.report
        #expect(report.contains("a?b, a?b?c, " + String(repeating: "y", count: 37) + "...: not tried"))
        #expect(report.split(separator: "\n").count == 2)
    }

    @Test func moreTypesAreCounted() {
        var received = ShareReceived(itemCount: 1)
        received.record(item: 0, types: ["a", "b", "c", "d", "e", "f", "g"], load: .noURL)
        #expect(received.report.hasSuffix("1.1 a, b, c, d, e, +2 more: no value"))
    }

    @Test func linkIsSetOnceAndNotInReport() {
        var received = ShareReceived(itemCount: 1)
        received.record(item: 0, types: ["public.url"], load: .url("mailto:x@y.example"))
        #expect(received.link == nil)
        received.record(item: 0, types: ["public.url"], load: .url("https://a.example/1"))
        received.record(item: 0, types: ["public.url"], load: .url("https://b.example/2"))
        #expect(received.link == "https://a.example/1")
        #expect(!received.wantsLoad)
        #expect(!received.report.contains("a.example"))
    }

    @Test func reasonCodes() {
        let cases: [(ShareLoad, String)] = [
            (.noURL, "no value"), (.url("mailto:x"), "not http"), (.url("https://a.example/x y"), "space inside"),
            (.url("https://"), "no host"), (.url("https://a.example/" + String(repeating: "a", count: 2040)), "too long"),
            (.url("  "), "empty"), (.url(ShareItemCases.l1), "accepted"), (.notTried, "not tried"),
            (.url(" \(ShareItemCases.l1)\n"), "accepted"),
        ]
        for (load, code) in cases {
            #expect(ShareCheck.of(load).rawValue == code, Comment(rawValue: code))
        }
        #expect(Set(cases.map(\.1)) == Set(ShareCheck.allCases.map(\.rawValue)))
        var received = ShareReceived(itemCount: 1)
        received.record(item: 0, types: ["public.url"], load: .url("https://a.example/x y"))
        #expect(received.report.hasSuffix("1.1 public.url: URL https, space inside"))
    }

    @Test func reportHasNoAppNameOrEmDash() {
        var received = ShareReceived(itemCount: 1)
        received.record(item: 0, types: ["public.url"], load: .url("https://a.example"))
        received.record(item: 0, types: ["x"], load: .noURL)
        received.record(item: 0, types: [], load: .notTried)
        let report = received.report.lowercased()
        #expect(!report.contains("earshot"))
        #expect(!report.contains("\u{2014}"))
    }
}
