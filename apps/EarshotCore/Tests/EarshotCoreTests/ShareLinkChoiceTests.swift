import Foundation
import Testing
import EarshotCore

/// Which shared link the extension takes (DESIGN 4.18, step 24z): decided by what loads.
struct ShareLinkChoiceTests {
    private func link(_ attachments: [[CaseAttachment]]) -> String? {
        let c = ShareItemCase(name: "ad hoc", items: attachments, offered: true, link: nil)
        return ShareItemCases.simulate(c).received.link
    }

    private func loads(_ attachments: [[CaseAttachment]]) -> Int {
        let c = ShareItemCase(name: "ad hoc", items: attachments, offered: true, link: nil)
        return ShareItemCases.simulate(c).loads
    }

    @Test func everyCaseTakesItsLink() {
        for c in ShareItemCases.all + ShareItemCases.loadCases {
            #expect(ShareItemCases.simulate(c).received.link == c.link, Comment(rawValue: c.name))
        }
    }

    @Test func customIdentifierLinkIsTaken() {
        #expect(link([[ShareItemCases.customLink]]) == ShareItemCases.l1)
        #expect(link([[ShareItemCases.image, ShareItemCases.customLink]]) == ShareItemCases.l1)
    }

    @Test func fileURLAnswerStillTakesWebLink() {
        #expect(link([[ShareItemCases.linkAnswersFileURL]]) == ShareItemCases.l1)
    }

    @Test func linkAfterAttachmentThatLoadsNothing() {
        #expect(link([[ShareItemCases.linkLoadsNothing, ShareItemCases.link]]) == ShareItemCases.l1)
        #expect(link([[ShareItemCases.linkLoadsNothing], [ShareItemCases.link]]) == ShareItemCases.l1)
    }

    @Test func linkAsTextIsTaken() {
        #expect(link([[ShareItemCases.linkAsText]]) == ShareItemCases.l1)
    }

    @Test func noWebLinkGivesNil() {
        #expect(link([]) == nil)
        #expect(link([[]]) == nil)
        #expect(link([[ShareItemCases.image, ShareItemCases.text]]) == nil)
        #expect(link([[ShareItemCases.linkLoadsNothing]]) == nil)
    }

    @Test func twoDistinctLinksTakeTheFirst() {
        #expect(link([[ShareItemCases.link, ShareItemCases.link2]]) == ShareItemCases.l1)
        #expect(link([[ShareItemCases.link2, ShareItemCases.link]]) == ShareItemCases.l2)
        #expect(link([[ShareItemCases.link2], [ShareItemCases.link]]) == ShareItemCases.l2)
    }

    @Test func sameLinkTwiceIsTaken() {
        #expect(link([[ShareItemCases.link, ShareItemCases.link]]) == ShareItemCases.l1)
        #expect(link([[ShareItemCases.link], [ShareItemCases.link]]) == ShareItemCases.l1)
    }

    @Test func acceptsExactlyWhatLinkAddressAccepts() {
        let texts = [ShareItemCases.l1, " \(ShareItemCases.l1)\n", "HTTPS://A.EXAMPLE", "https://a.example/x y",
                     "https://a.example/x\ty", "https://", "https://@", "ftp://x", "mailto:x",
                     "https://a.example/" + String(repeating: "a", count: 2100), "", "  \n"]
        for text in texts {
            var accepted = false
            if case .success = LinkAddress.check(text) { accepted = true }
            #expect((ShareCheck.of(.url(text)) == .accepted) == accepted, Comment(rawValue: "\(text.count) scalars"))
            var received = ShareReceived(itemCount: 1)
            received.record(item: 0, types: ["public.url"], load: .url(text))
            #expect((received.link == text) == accepted, Comment(rawValue: "\(text.count) scalars"))
        }
    }

    @Test func paddedLinkIsTaken() {
        #expect(link([[ShareItemCases.paddedLink]]) == " \(ShareItemCases.l1)\n")
    }

    @Test func takesWhatStep24vSent() {
        for c in ShareItemCases.all + ShareItemCases.loadCases {
            guard let sent = ShareItemCases.step24v(c) else { continue }
            let taken = ShareItemCases.simulate(c).received.link
            #expect(taken != nil, Comment(rawValue: c.name))
            if let taken, case .success(let checked) = LinkAddress.check(taken) {
                #expect(checked.text == sent, Comment(rawValue: c.name))
            } else {
                Issue.record(Comment(rawValue: "taken link does not pass the check in \(c.name)"))
            }
        }
    }

    @Test func linkAfterAFileURL() {
        #expect(link([[ShareItemCases.fileAsURL, ShareItemCases.link]]) == ShareItemCases.l1)
    }

    @Test func linkAfterASpacedLink() {
        #expect(link([[ShareItemCases.spacedLink, ShareItemCases.link]]) == ShareItemCases.l1)
        #expect(link([[ShareItemCases.spacedLink]]) == nil)
    }

    @Test func sendsWhereStep24yDid() {
        for c in ShareItemCases.all + ShareItemCases.loadCases {
            guard let old = ShareItemCases.step24y(c) else { continue }
            let taken = ShareItemCases.simulate(c).received.link
            #expect(taken != nil, Comment(rawValue: c.name))
            if let taken, case .success(let checked) = LinkAddress.check(taken) {
                // The same link 24y sent, or an earlier one that 24y did not try.
                let earlier = ShareItemCases.firstWeb(c.flat)
                #expect(checked.text == old || taken == earlier, Comment(rawValue: c.name))
            } else {
                Issue.record(Comment(rawValue: "taken link does not pass the check in \(c.name)"))
            }
        }
    }

    @Test func notLoadableIsNeverTried() {
        let hidden = CaseAttachment(types: ["public.url"], url: ShareItemCases.l1, loads: false)
        let c = ShareItemCase(name: "not loadable", items: [[hidden]], offered: true, link: nil)
        let result = ShareItemCases.simulate(c)
        #expect(result.received.link == nil)
        #expect(result.loads == 0)
        #expect(result.received.attachments.map(\.load) == [.notTried])
    }

    @Test func stopsAtTheFirstLink() {
        let list = [ShareItemCases.link, ShareItemCases.link2, ShareItemCases.image]
        #expect(loads([list]) == 1)
        #expect(loads(list.map { [$0] }) == 1)
        #expect(!ShareItemCases.simulate(ShareItemCase(name: "x", items: [list], offered: true, link: nil))
            .received.wantsLoad)
    }

    @Test func otherSchemesGiveNil() {
        #expect(link([[ShareItemCases.mail]]) == nil)
        #expect(link([[ShareItemCases.fileAsURL]]) == nil)
        #expect(link([[ShareItemCases.fileAsURL, ShareItemCases.link]]) == ShareItemCases.l1)
        #expect(link([[ShareItemCases.mail, ShareItemCases.link]]) == ShareItemCases.l1)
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
        let loadNames = ShareItemCases.loadCases.map(\.name)
        for (label, _) in ShareItemCases.loadSets {
            #expect(loadNames.contains { $0.hasPrefix(label) }, Comment(rawValue: label))
        }
    }
}
