import Foundation
import Testing
import UniformTypeIdentifiers

/// What the share extension relies on (DESIGN 4.18, step 24z): loading an attachment as a URL
/// reads only URL or text data, never an image, a movie or a document. Synchronous, loads
/// nothing, so it needs no actor.
struct ShareURLLoadTests {
    @Test func urlReadsOnlyURLOrTextTypes() {
        let readable = NSURL.readableTypeIdentifiersForItemProvider
        #expect(!readable.isEmpty, "NSURL declares readable types")
        for identifier in readable {
            let type = UTType(identifier)
            let ok = type?.conforms(to: .url) == true || type?.conforms(to: .text) == true
            #expect(ok, Comment(rawValue: "NSURL reads \(identifier), which is neither a URL nor text type"))
        }
    }

    @Test func mediaCannotLoadAsURL() throws {
        let types = ["public.jpeg", "public.png", "public.mpeg-4", "com.adobe.pdf"]
        for identifier in types {
            let provider = NSItemProvider(item: Data([0]) as NSData, typeIdentifier: identifier)
            #expect(!provider.canLoadObject(ofClass: URL.self),
                    Comment(rawValue: "a provider registered only as \(identifier) can load as URL"))
        }
        let url = try #require(URL(string: "https://example.invalid/a"))
        let linkProvider = NSItemProvider(object: url as NSURL)
        #expect(linkProvider.canLoadObject(ofClass: URL.self))
    }
}
