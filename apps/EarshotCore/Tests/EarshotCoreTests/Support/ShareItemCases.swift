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

    /// What the app layer would compute for an attachment, from the two maps. Nil for an
    /// identifier missing from either map.
    static func attachment(_ a: CaseAttachment) -> ShareAttachment? {
        var offersURL = false
        var offersFileURL = false
        for type in a.types {
            guard let url = conformsToURL[type], let fileURL = conformsToFileURL[type] else { return nil }
            offersURL = offersURL || url
            offersFileURL = offersFileURL || fileURL
        }
        return ShareAttachment(offersURL: offersURL, offersFileURL: offersFileURL)
    }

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
        var out: [ShareItemCase] = []
        for (n, order) in permutations(set).enumerated() {
            out.append(ShareItemCase(name: "\(label) order \(n) one item", items: [order],
                                     offered: offered, link: link))
            out.append(ShareItemCase(name: "\(label) order \(n) items each", items: order.map { [$0] },
                                     offered: offered, link: link))
        }
        return out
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
        for (label, set) in notOfferedSets { out += expand(label, set, offered: false, link: nil) }
        // Item A holds one link, item B two: a single nested count gets this wrong.
        for (n, b) in permutations([link2, link]).enumerated() {
            out.append(ShareItemCase(name: "three links in two items order \(n)", items: [[link], b],
                                     offered: false, link: nil))
        }
        for (label, set) in limitSets {
            out += expand(label, set, offered: true, link: nil)
        }
        return out
    }()
}
