import Foundation

/// What the extension knows about one attachment before loading anything: whether it
/// registers a type conforming to public.url, and whether it registers one conforming to
/// public.file-url. The app layer fills it with NSItemProvider.hasItemConformingToTypeIdentifier.
public struct ShareAttachment: Sendable, Equatable {
    public var offersURL: Bool
    public var offersFileURL: Bool

    public init(offersURL: Bool, offersFileURL: Bool) {
        self.offersURL = offersURL
        self.offersFileURL = offersFileURL
    }
}

/// Which shared item the extension takes (DESIGN 4.18). The same definition of "web link" as
/// the activation rule in EarshotShare-Info.plist.
public enum ShareLinkChoice {
    public static let urlType = "public.url"
    public static let fileURLType = "public.file-url"

    /// A web link by the rule: offers a URL and no file URL.
    public static func isWebLink(_ attachment: ShareAttachment) -> Bool {
        attachment.offersURL && !attachment.offersFileURL
    }

    /// Positions, in the flattened attachment list, of the attachments that may be loaded as a
    /// URL. Ascending. Never an image, text or file.
    public static func candidates(_ attachments: [ShareAttachment]) -> [Int] {
        attachments.indices.filter { isWebLink(attachments[$0]) }
    }

    /// True when the text starts with "http://" or "https://", ASCII case-insensitive. Nothing
    /// else is checked here; ShareSender applies 4.17's rule.
    public static func isHTTP(_ text: String) -> Bool {
        func lowered(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
            (scalar.value >= 0x41 && scalar.value <= 0x5A) ? Unicode.Scalar(scalar.value + 32)! : scalar
        }
        let scalars = Array(text.unicodeScalars)
        func hasPrefix(_ prefix: String) -> Bool {
            let p = Array(prefix.unicodeScalars)
            return scalars.count >= p.count && zip(scalars, p).allSatisfy { lowered($0) == $1 }
        }
        return hasPrefix("https://") || hasPrefix("http://")
    }

    /// The one http or https text among the loaded candidates (nil entries are loads that gave
    /// nothing). Nil when there is none or more than one. Order does not matter.
    public static func choose(_ loaded: [String?]) -> String? {
        let webTexts = loaded.compactMap { $0 }.filter(isHTTP)
        return webTexts.count == 1 ? webTexts[0] : nil
    }
}
