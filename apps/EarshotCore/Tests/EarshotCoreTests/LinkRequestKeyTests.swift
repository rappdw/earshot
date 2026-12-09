import Foundation
import Testing
import EarshotCore

struct LinkRequestKeyTests {
    private func sha(_ text: String) -> String {
        String(PortableSHA256.hexDigest(Array(text.utf8)).prefix(16))
    }

    @Test func formula() {
        #expect(RequestKey.link(url: "https://youtu.be/x", prompt: "Alex", language: "en")
                == sha("link|https://youtu.be/x|Alex|en"))
        #expect(RequestKey.link(url: "https://youtu.be/x", prompt: nil, language: nil)
                == sha("link|https://youtu.be/x||"))
        #expect(RequestKey.link(url: "u", prompt: nil, language: nil).count == RequestKey.length)
    }

    @Test func changesWithEachInput() {
        let base = RequestKey.link(url: "https://a.example/x", prompt: "p", language: "en")
        #expect(base != RequestKey.link(url: "https://a.example/y", prompt: "p", language: "en"))
        #expect(base != RequestKey.link(url: "https://a.example/x", prompt: "q", language: "en"))
        #expect(base != RequestKey.link(url: "https://a.example/x", prompt: "p", language: "de"))
        #expect(base != RequestKey.link(url: "https://a.example/x", prompt: nil, language: "en"))
        #expect(base != RequestKey.call(near: AudioIdentity(fileName: "a", size: 1, modifiedSeconds: 1),
                                        far: AudioIdentity(fileName: "a", size: 1, modifiedSeconds: 1),
                                        prompt: "p", language: "en", harmonize: true))
    }

    @Test func trimmedPromptAndLowercasedLanguage() throws {
        guard case .success(let address) = LinkAddress.check("https://example.org/a") else {
            Issue.record("link refused"); return
        }
        let a = try LinkJob(link: address, options: LinkOptions(initialPrompt: "  Alex \n", language: "EN")).requestKey()
        let b = try LinkJob(link: address, options: LinkOptions(initialPrompt: "Alex", language: "en")).requestKey()
        #expect(a == b)
        #expect(a == RequestKey.link(url: address.text, prompt: "Alex", language: "en"))
        #expect(throws: EarmarkRequestError.self) {
            try LinkJob(link: address, options: LinkOptions(language: "xx")).requestKey()
        }
    }
}
