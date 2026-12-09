import Foundation

/// What earmark treats as the same link (contract section 19, and earmark's own rules).
/// Pure; Foundation only; a plain scan of the text, never URLComponents.
public enum LinkIdentity: Sendable, Hashable {
    /// The 11-character video id, case kept.
    case youtube(videoID: String)
    /// Country code lowercased; show and episode ids as digits.
    case applePodcastEpisode(country: String, show: String, episode: String)
    /// The text up to (not including) the first "#", byte for byte.
    case direct(String)

    private static let youtubeHosts: Set<String> = [
        "youtu.be", "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
        "youtube-nocookie.com",
    ]
    private static let appleHosts: Set<String> = ["podcasts.apple.com", "itunes.apple.com"]

    private static func split(_ scalars: [Unicode.Scalar], on separator: Unicode.Scalar) -> [[Unicode.Scalar]] {
        scalars.split(separator: separator, omittingEmptySubsequences: false).map(Array.init)
    }

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    private static func isDigits(_ scalars: [Unicode.Scalar]) -> Bool {
        !scalars.isEmpty && scalars.allSatisfy { (0x30...0x39).contains($0.value) }
    }

    private static func isVideoID(_ scalars: [Unicode.Scalar]) -> Bool {
        scalars.count == 11 && scalars.allSatisfy {
            switch $0.value {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x5F: return true
            default: return false
            }
        }
    }

    /// The rules of the step 24v plan, 5.4a, applied to LinkAddress.text.
    public static func of(_ link: LinkAddress) -> LinkIdentity {
        let all = Array(link.text.unicodeScalars)
        let cut = all.firstIndex(of: "#") ?? all.count
        let direct = LinkIdentity.direct(string(Array(all[..<cut])))
        let body = Array(all[..<cut])
        guard let colon = body.firstIndex(of: ":"), colon + 2 < body.count,
              body[colon + 1] == "/", body[colon + 2] == "/" else { return direct }
        let rest = Array(body[(colon + 3)...])
        let authorityEnd = rest.firstIndex { $0 == "/" || $0 == "?" } ?? rest.count
        var authority = Array(rest[..<authorityEnd])
        if authority.contains("@") { return direct }
        if let port = authority.lastIndex(of: ":"), isDigits(Array(authority[(port + 1)...])) {
            authority = Array(authority[..<port])
        }
        let host = string(authority.map { (0x41...0x5A).contains($0.value) ? Unicode.Scalar($0.value + 0x20)! : $0 })
        let afterAuthority = Array(rest[authorityEnd...])
        let queryStart = afterAuthority.firstIndex(of: "?")
        let path = Array(afterAuthority[..<(queryStart ?? afterAuthority.count)])
        let queryItems: [[Unicode.Scalar]] = queryStart.map {
            split(Array(afterAuthority[($0 + 1)...]), on: "&")
        } ?? []
        func values(named name: String) -> [[Unicode.Scalar]] {
            let wanted = Array(name.unicodeScalars)
            return queryItems.compactMap { item in
                let eq = item.firstIndex(of: "=")
                let itemName = Array(item[..<(eq ?? item.count)])
                guard itemName == wanted else { return nil }
                return eq.map { Array(item[($0 + 1)...]) } ?? []
            }
        }
        var segments = split(path, on: "/")
        guard segments.first?.isEmpty == true else { return direct }
        segments.removeFirst()
        let names = segments.map(string)

        if youtubeHosts.contains(host) {
            var id: [Unicode.Scalar]?
            if host == "youtu.be" {
                if segments.count == 1 { id = segments[0] }
            } else if names == ["watch"] {
                let v = values(named: "v")
                if v.count == 1 { id = v[0] }
            } else if segments.count == 2, ["shorts", "live", "embed", "v"].contains(names[0]) {
                id = segments[1]
            }
            if let id, isVideoID(id) { return .youtube(videoID: string(id)) }
            return direct
        }
        if appleHosts.contains(host) {
            let show: [Unicode.Scalar]
            if segments.count == 4, !segments[2].isEmpty, names[1] == "podcast" {
                show = segments[3]
            } else if segments.count == 3, names[1] == "podcast" {
                show = segments[2]
            } else {
                return direct
            }
            let country = segments[0]
            let episodes = values(named: "i")
            guard country.count == 2,
                  country.allSatisfy({ (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value) }),
                  show.count > 2, show[0] == "i", show[1] == "d", isDigits(Array(show[2...])),
                  episodes.count == 1, isDigits(episodes[0]) else { return direct }
            return .applePodcastEpisode(country: string(country).lowercased(), show: string(Array(show[2...])),
                                        episode: string(episodes[0]))
        }
        return direct
    }
}

extension LinkAddress {
    public var identity: LinkIdentity { LinkIdentity.of(self) }
}
