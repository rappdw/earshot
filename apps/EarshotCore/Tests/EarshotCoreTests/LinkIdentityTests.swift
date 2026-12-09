import Foundation
import Testing
import EarshotCore

struct LinkIdentityTests {
    private static let id = "k3Jx9Qp2LmA"

    private func identity(_ text: String) throws -> LinkIdentity {
        guard case .success(let link) = LinkAddress.check(text) else { throw CocoaError(.fileReadCorruptFile) }
        return link.identity
    }

    private func direct(_ text: String) -> LinkIdentity {
        .direct(String(text.prefix { $0 != "#" }))
    }

    @Test func sameVideoInEveryForm() throws {
        let id = Self.id
        let forms = [
            "https://youtu.be/\(id)", "https://youtu.be/\(id)?si=a", "https://youtu.be/\(id)?si=b&t=42",
            "https://youtube.com/watch?v=\(id)", "https://www.youtube.com/watch?v=\(id)",
            "https://m.youtube.com/watch?v=\(id)", "https://music.youtube.com/watch?v=\(id)",
            "https://www.youtube.com/watch?si=x&v=\(id)&list=y", "https://www.youtube.com/shorts/\(id)",
            "https://www.youtube.com/live/\(id)", "https://youtube-nocookie.com/embed/\(id)",
            "https://www.youtube.com/v/\(id)", "http://youtu.be/\(id)", "https://youtu.be/\(id)#t=1",
            "HTTPS://YOUTU.BE/\(id)", "https://youtu.be:443/\(id)",
        ]
        for form in forms {
            #expect(try identity(form) == .youtube(videoID: id), Comment(rawValue: form))
        }
    }

    @Test func differentVideosDiffer() throws {
        #expect(try identity("https://youtu.be/k3Jx9Qp2LmA") != identity("https://youtu.be/k3Jx9Qp2LmB"))
        #expect(try identity("https://youtu.be/k3Jx9Qp2LmA") != identity("https://youtu.be/K3Jx9Qp2LmA"))
    }

    @Test func youtubeThatDoesNotParseFallsBack() throws {
        let id = Self.id
        let texts = [
            "https://youtu.be/k3Jx9Qp2Lm", "https://youtu.be/k3Jx9Qp2LmAB", "https://youtu.be/k3Jx9Qp2Lm!",
            "https://www.youtube.com/watch?v=\(id)&v=\(id)", "https://www.youtube.com/watch?x=\(id)",
            "https://www.youtube.com/watch/?v=\(id)", "https://www.youtube.com/shorts/\(id)/x",
            "https://www.youtube.com/@name", "https://www.youtube.com/playlist?list=PL12345678901",
            "https://youtube.com.example.org/watch?v=\(id)", "https://user@youtu.be/\(id)",
            "https://www.youtube.com/watch?v=\(id)#frag",
        ]
        for text in texts where !text.hasSuffix("#frag") {
            #expect(try identity(text) == direct(text), Comment(rawValue: text))
        }
        // a fragment is the one thing a direct identity drops
        #expect(try identity("https://youtube.com.example.org/a#x") == identity("https://youtube.com.example.org/a"))
    }

    @Test func appleEpisodeWithAndWithoutSlug() throws {
        let want = LinkIdentity.applePodcastEpisode(country: "us", show: "123", episode: "456")
        let forms = [
            "https://podcasts.apple.com/us/podcast/the-show/id123?i=456",
            "https://podcasts.apple.com/us/podcast/id123?i=456",
            "https://podcasts.apple.com/us/podcast/the-show/id123?i=456&uo=4",
            "https://podcasts.apple.com/us/podcast/the-show/id123?uo=4&i=456#x",
            "https://itunes.apple.com/us/podcast/the-show/id123?i=456",
            "https://podcasts.apple.com/US/podcast/the-show/id123?i=456",
        ]
        for form in forms { #expect(try identity(form) == want, Comment(rawValue: form)) }
    }

    @Test func twoEpisodesOfOneShowDiffer() throws {
        #expect(try identity("https://podcasts.apple.com/us/podcast/s/id123?i=456")
                != identity("https://podcasts.apple.com/us/podcast/s/id123?i=789"))
    }

    @Test func twoStoresDiffer() throws {
        #expect(try identity("https://podcasts.apple.com/us/podcast/s/id123?i=456")
                != identity("https://podcasts.apple.com/gb/podcast/s/id123?i=456"))
    }

    @Test func appleThatDoesNotParseFallsBack() throws {
        let texts = [
            "https://podcasts.apple.com/us/podcast/the-show/id123",
            "https://podcasts.apple.com/us/podcast/the-show/id123?i=abc",
            "https://podcasts.apple.com/us/podcast/the-show/id123?i=1&i=2",
            "https://podcasts.apple.com/us/podcast/the-show/idabc?i=456",
            "https://podcasts.apple.com/us/podcast/the-show/id?i=456",
            "https://podcasts.apple.com/usa/podcast/the-show/id123?i=456",
            "https://podcasts.apple.com/us/podcast/a/b/id123?i=456",
        ]
        for text in texts { #expect(try identity(text) == direct(text), Comment(rawValue: text)) }
    }

    @Test func directIgnoresOnlyTheFragment() throws {
        let base = "https://example.invalid/a/b.mp3?x=1"
        #expect(try identity(base) == identity(base + "#part"))
        #expect(try identity(base) == .direct(base))
        #expect(try identity(base) != identity("https://example.invalid/a/b.mp3?x=2"))
        #expect(try identity(base) != identity("https://EXAMPLE.invalid/a/b.mp3?x=1"))
        #expect(try identity(base) != identity("http://example.invalid/a/b.mp3?x=1"))
    }

    @Test func identityOfTheTextNotDecoded() throws {
        let text = "https://www.youtube.com/watch?%76=\(Self.id)"
        #expect(try identity(text) == direct(text))
    }
}
