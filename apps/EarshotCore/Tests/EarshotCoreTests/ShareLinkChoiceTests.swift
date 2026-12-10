import Foundation
import Testing
import EarshotCore

/// Which shared item the extension takes (DESIGN 4.18, step 24y), over the same cases the
/// activation rule is evaluated against.
struct ShareLinkChoiceTests {
    private func flatAttachments(_ c: ShareItemCase) throws -> [ShareAttachment] {
        try c.flat.map { try #require(ShareItemCases.attachment($0), "unmapped type in \(c.name)") }
    }

    @Test func everyCaseTakesItsLink() throws {
        for c in ShareItemCases.all {
            let flat = c.flat
            let attachments = try flatAttachments(c)
            let loaded = ShareLinkChoice.candidates(attachments).map { flat[$0].url }
            #expect(ShareLinkChoice.choose(loaded) == c.link, Comment(rawValue: c.name))
        }
    }

    @Test func candidatesAreOnlyWebLinks() throws {
        for c in ShareItemCases.all {
            let flat = c.flat
            let attachments = try flatAttachments(c)
            let picked = ShareLinkChoice.candidates(attachments)
            #expect(picked == picked.sorted(), Comment(rawValue: c.name))
            for index in picked {
                #expect(flat[index].types.contains("public.url"), Comment(rawValue: c.name))
                #expect(!flat[index].types.contains("public.file-url"), Comment(rawValue: c.name))
                #expect(attachments[index].offersURL && !attachments[index].offersFileURL,
                        Comment(rawValue: c.name))
            }
            // Nothing that is not a web link is a candidate.
            for index in flat.indices where !picked.contains(index) {
                #expect(!ShareLinkChoice.isWebLink(attachments[index]), Comment(rawValue: c.name))
            }
        }
        // An image, text and a file are never candidates, wherever they sit.
        let others = [ShareItemCases.image, ShareItemCases.photo, ShareItemCases.text, ShareItemCases.file,
                      ShareItemCases.fileOnly, ShareItemCases.fileImage]
        let mapped = try others.map { try #require(ShareItemCases.attachment($0)) }
        #expect(ShareLinkChoice.candidates(mapped).isEmpty)
    }

    @Test func orderDoesNotMatter() throws {
        let base = [ShareItemCases.link, ShareItemCases.image, ShareItemCases.text]
        let orders = ShareItemCases.permutations(base)
        #expect(orders.count == 6)
        for order in orders {
            let attachments = try order.map { try #require(ShareItemCases.attachment($0)) }
            let loaded = ShareLinkChoice.candidates(attachments).map { order[$0].url }
            #expect(ShareLinkChoice.choose(loaded) == ShareItemCases.l1)
        }
        #expect(ShareLinkChoice.choose(["https://a.example/1", nil]) == ShareLinkChoice.choose([nil, "https://a.example/1"]))
    }

    @Test func noWebLinkGivesNil() {
        #expect(ShareLinkChoice.choose([]) == nil)
        #expect(ShareLinkChoice.choose([nil]) == nil)
        #expect(ShareLinkChoice.choose([nil, nil]) == nil)
    }

    @Test func twoWebLinksGiveNil() {
        #expect(ShareLinkChoice.choose([ShareItemCases.l1, ShareItemCases.l2]) == nil)
        #expect(ShareLinkChoice.choose([ShareItemCases.l1, nil, ShareItemCases.l2]) == nil)
    }

    @Test func sameLinkTwiceGivesNil() {
        #expect(ShareLinkChoice.choose([ShareItemCases.l1, ShareItemCases.l1]) == nil)
    }

    @Test func otherSchemesGiveNil() {
        #expect(ShareLinkChoice.choose([ShareItemCases.mailText]) == nil)
        #expect(ShareLinkChoice.choose([ShareItemCases.fileText]) == nil)
        // A file URL beside the one web link does not make two, and is not taken.
        #expect(ShareLinkChoice.choose([ShareItemCases.fileText, ShareItemCases.l1]) == ShareItemCases.l1)
    }

    @Test func httpPrefixIsCaseInsensitive() {
        for text in ["https://x", "http://x", "HTTPS://x", "Http://x"] {
            #expect(ShareLinkChoice.isHTTP(text), Comment(rawValue: text))
        }
        for text in ["mailto:a@b.example", "file:///x", "ftp://x", "https:/x", " https://x", "", "http:"] {
            #expect(!ShareLinkChoice.isHTTP(text), Comment(rawValue: text))
        }
    }

    @Test func tableHasEveryBriefCase() {
        let names = ShareItemCases.all.map(\.name)
        let required = ["link order", "link and image order", "link and text order", "link, image and text order",
                        "photo order", "photo with a caption order", "file order", "text order",
                        "two links order", "no extension items", "one item with no attachments",
                        "three links in two items", "limit mailto link order", "limit file url as a url order"]
        for prefix in required {
            #expect(names.contains { $0.hasPrefix(prefix) }, Comment(rawValue: prefix))
        }
        for (label, set) in ShareItemCases.offeredSets + ShareItemCases.notOfferedSets where set.count > 0 {
            #expect(names.contains { $0.hasPrefix(label) && $0.hasSuffix("one item") }, Comment(rawValue: label))
            #expect(names.contains { $0.hasPrefix(label) && $0.hasSuffix("items each") }, Comment(rawValue: label))
        }
        #expect(ShareItemCases.all.contains { $0.offered })
        #expect(ShareItemCases.all.contains { !$0.offered })
        // Every identifier the table uses is mapped.
        for c in ShareItemCases.all {
            for a in c.flat { #expect(ShareItemCases.attachment(a) != nil, Comment(rawValue: c.name)) }
        }
    }
}
