import Foundation
import EarshotCore

// Step 24y: what a host app may hand the share extension, as plain data. One table drives the
// choice tests (every platform) and the tests that evaluate the activation rule (Darwin).
// Declared at file scope so any test can use it whatever its isolation.

/// One attachment as a host hands it: its registered type identifiers, and what a URL load
/// would give (nil when it has no URL representation).
struct CaseAttachment: Sendable {
    let types: [String]
    let url: String?
    /// What NSItemProvider.canLoadObject(ofClass: URL.self) answers.
    let loads: Bool

    init(types: [String], url: String?, loads: Bool? = nil) {
        self.types = types
        self.url = url
        self.loads = loads ?? (url != nil)
    }
}

struct ShareItemCase: Sendable {
    let name: String
    let items: [[CaseAttachment]]      // extension items, each a list of attachments
    let offered: Bool                  // what the rule must answer
    let link: String?                  // what ShareLinkChoice must take

    var flat: [CaseAttachment] { items.flatMap { $0 } }
}

enum ShareItemCases {
    static let l1 = "https://podcasts.example/episode/1"
    static let l2 = "https://video.example/watch/2"
    static let fileText = "file:///private/var/mobile/a.pdf"
    static let mailText = "mailto:someone@example.com"

    static let link = CaseAttachment(types: ["public.url"], url: l1)
    static let link2 = CaseAttachment(types: ["public.url"], url: l2)
    static let image = CaseAttachment(types: ["public.png"], url: nil)
    static let photo = CaseAttachment(types: ["public.jpeg"], url: nil)
    static let text = CaseAttachment(types: ["public.plain-text"], url: nil)
    static let file = CaseAttachment(types: ["com.adobe.pdf", "public.file-url"], url: fileText)
    static let fileOnly = CaseAttachment(types: ["public.file-url"], url: fileText)
    static let fileImage = CaseAttachment(types: ["public.jpeg", "public.file-url"], url: fileText)
    static let linkAndText = CaseAttachment(types: ["public.url", "public.plain-text"], url: l1)
    static let imageAndLink = CaseAttachment(types: ["public.png", "public.url"], url: l1)
    static let mail = CaseAttachment(types: ["public.url"], url: mailText)
    static let fileAsURL = CaseAttachment(types: ["public.url"], url: fileText)
    // Step 24z: shapes that made the 24y choice fail.
    static let linkLoadsNothing = CaseAttachment(types: ["public.url"], url: nil, loads: true)
    static let linkAnswersFileURL = CaseAttachment(types: ["public.url", "public.file-url"], url: l1)
    static let customLink = CaseAttachment(types: ["com.example.share-link"], url: l1)
    static let linkAsText = CaseAttachment(types: ["public.plain-text", "public.url"], url: l1)
    static let paddedLink = CaseAttachment(types: ["public.url"], url: " \(l1)\n")
    static let spacedLink = CaseAttachment(types: ["public.url"], url: "https://a.example/x y")

    /// Hand-written conformance for every identifier the table uses.
    static let conformsToURL: [String: Bool] = [
        "public.url": true, "public.file-url": true, "public.jpeg": false, "public.png": false,
        "public.heic": false, "public.plain-text": false, "public.utf8-plain-text": false,
        "com.adobe.pdf": false,
    ]
    static let conformsToFileURL: [String: Bool] = [
        "public.url": false, "public.file-url": true, "public.jpeg": false, "public.png": false,
        "public.heic": false, "public.plain-text": false, "public.utf8-plain-text": false,
        "com.adobe.pdf": false,
    ]

    /// The guide's dictionary shape.
    static func dictionary(_ c: ShareItemCase) -> [String: Any] {
        ["extensionItems": c.items.map { item in
            ["attachments": item.map { ["registeredTypeIdentifiers": $0.types] }]
        }]
    }

    // MARK: Expansion

    /// Every ordering of the list.
    static func permutations<T>(_ list: [T]) -> [[T]] {
        guard list.count > 1 else { return [list] }
        var out: [[T]] = []
        for index in list.indices {
            var rest = list
            let head = rest.remove(at: index)
            out += permutations(rest).map { [head] + $0 }
        }
        return out
    }

    /// One case per ordering and per grouping: all in one extension item, and one attachment
    /// per extension item.
    static func expand(_ label: String, _ set: [CaseAttachment], offered: Bool, link: String?) -> [ShareItemCase] {
        expand(label, set, offered: offered) { _ in link }
    }

    /// Same, with the expected link computed from each ordering.
    static func expand(_ label: String, _ set: [CaseAttachment], offered: Bool,
                       link: ([CaseAttachment]) -> String?) -> [ShareItemCase] {
        var out: [ShareItemCase] = []
        for (n, order) in permutations(set).enumerated() {
            out.append(ShareItemCase(name: "\(label) order \(n) one item", items: [order],
                                     offered: offered, link: link(order)))
            out.append(ShareItemCase(name: "\(label) order \(n) items each", items: order.map { [$0] },
                                     offered: offered, link: link(order)))
        }
        return out
    }

    /// The first web link in flat order among attachments that load.
    static func firstWeb(_ order: [CaseAttachment]) -> String? {
        order.first { a in
            guard a.loads, let text = a.url else { return false }
            if case .success = LinkAddress.check(text) { return true }
            return false
        }?.url
    }

    /// Step 24y's raw prefix test, copied here as a reference.
    static func prefix24y(_ text: String) -> Bool {
        let lower = String(text.unicodeScalars.map { (0x41...0x5A).contains($0.value) ? Character(Unicode.Scalar($0.value + 32)!) : Character($0) })
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }

    static let offeredSets: [(String, [CaseAttachment])] = [
        ("link", [link]),
        ("link and image", [link, image]),
        ("link and text", [link, text]),
        ("link, image and text", [link, image, text]),
        ("link, file-backed image and text", [link, fileImage, text]),
        ("link and text in one provider", [linkAndText]),
        ("image and link in one provider", [imageAndLink]),
        ("link and file", [link, file]),
    ]

    static let notOfferedSets: [(String, [CaseAttachment])] = [
        ("photo", [photo]),
        ("photo with a caption", [photo, text]),
        ("file", [file]),
        ("file url only", [fileOnly]),
        ("file-backed image", [fileImage]),
        ("text", [text]),
        ("two links", [link, link2]),
        ("two links and an image", [link, link2, image]),
    ]

    /// Documented limits: the rule cannot see a scheme, so these are offered; the choice
    /// refuses them.
    static let limitSets: [(String, [CaseAttachment])] = [
        ("limit mailto link", [mail]),
        ("limit mailto link and image", [mail, image]),
        ("limit file url as a url", [fileAsURL]),
    ]

    static let all: [ShareItemCase] = {
        var out: [ShareItemCase] = []
        for (label, set) in offeredSets { out += expand(label, set, offered: true, link: l1) }
        out.append(ShareItemCase(name: "no extension items", items: [], offered: false, link: nil))
        out.append(ShareItemCase(name: "one item with no attachments", items: [[]], offered: false, link: nil))
        for (label, set) in notOfferedSets {
            if label.hasPrefix("two links") {
                // Step 24z: two different web links take the first.
                out += expand(label, set, offered: false) { order in
                    order.first { $0.url == l1 || $0.url == l2 }?.url
                }
            } else {
                out += expand(label, set, offered: false, link: nil)
            }
        }
        // Item A holds one link, item B two: a single nested count gets this wrong.
        for (n, b) in permutations([link2, link]).enumerated() {
            out.append(ShareItemCase(name: "three links in two items order \(n)", items: [[link], b],
                                     offered: false, link: l1))
        }
        for (label, set) in limitSets {
            out += expand(label, set, offered: true, link: nil)
        }
        return out
    }()

    // MARK: Step 24z

    /// Shapes the 24y choice got wrong. `offered` is not used for these.
    static let loadSets: [(String, [CaseAttachment])] = [
        ("loads nothing then link", [linkLoadsNothing, link]),
        ("link that answers file url", [linkAnswersFileURL]),
        ("link that answers file url and image", [linkAnswersFileURL, image]),
        ("custom identifier link", [customLink]),
        ("custom identifier link and image", [customLink, image]),
        ("link as text", [linkAsText]),
        ("padded link", [paddedLink]),
        ("spaced link then link", [spacedLink, link]),
        ("spaced link alone", [spacedLink]),
        ("link as text and image", [linkAsText, image]),
        ("same link twice", [link, link]),
        ("file url then link", [fileAsURL, link]),
        ("mailto then link", [mail, link]),
        ("mailto alone", [mail]),
        ("file url alone", [fileAsURL]),
        ("loads nothing alone", [linkLoadsNothing]),
        ("link and not loadable link", [CaseAttachment(types: ["public.url"], url: l2, loads: false), link]),
        ("not loadable link alone", [CaseAttachment(types: ["public.url"], url: l1, loads: false)]),
    ]

    static let loadCases: [ShareItemCase] = loadSets.flatMap { pair in
        expand(pair.0, pair.1, offered: true, link: firstWeb)
    }

    /// The extension's loop (ShareExtensionModel.receive), with `loads` for canLoadObject and
    /// `url` for the load result. Counts the loads made.
    static func simulate(_ c: ShareItemCase) -> (received: ShareReceived, loads: Int) {
        var received = ShareReceived(itemCount: c.items.count)
        var loads = 0
        for (index, item) in c.items.enumerated() {
            for attachment in item {
                if received.wantsLoad && attachment.loads {
                    loads += 1
                    received.record(item: index, types: attachment.types,
                                    load: attachment.url.map(ShareLoad.url) ?? .noURL)
                } else {
                    received.record(item: index, types: attachment.types, load: .notTried)
                }
            }
        }
        return (received, loads)
    }

    /// Step 24v: the first attachment that can load whose load gives a URL; what was sent is
    /// that text trimmed when LinkAddress.check accepts it, else nothing.
    static func step24v(_ c: ShareItemCase) -> String? {
        guard let text = c.flat.first(where: { $0.loads && $0.url != nil })?.url,
              case .success(let checked) = LinkAddress.check(text) else { return nil }
        return checked.text
    }

    /// Step 24y: attachments that offer a URL and no file URL (by the conformance maps) and can
    /// load; exactly one whose text passes the old prefix test, then LinkAddress.check.
    static func step24y(_ c: ShareItemCase) -> String? {
        var texts: [String] = []
        for a in c.flat where a.loads {
            let urls = a.types.map { conformsToURL[$0] ?? false }
            let files = a.types.map { conformsToFileURL[$0] ?? false }
            guard urls.contains(true), !files.contains(true), let text = a.url else { continue }
            if prefix24y(text) { texts.append(text) }
        }
        guard texts.count == 1, case .success(let checked) = LinkAddress.check(texts[0]) else { return nil }
        return checked.text
    }
}
