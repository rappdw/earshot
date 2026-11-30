import Foundation
import Testing
import EarshotCore

struct PortableSHA256Tests {
    @Test func matchesHashlib() throws {
        let cases = try RequestKeyCases.load().sha256
        for c in cases {
            #expect(PortableSHA256.hexDigest(c.bytes) == c.digest, "\(c.name)")
        }
    }

    @Test func nistVectors() {
        func hex(_ s: String) -> String { PortableSHA256.hexDigest(Array(s.utf8)) }
        #expect(hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        #expect(hex("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu")
                == "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1")
        #expect(PortableSHA256.hexDigest(repeatElement(UInt8(0x61), count: 1_000_000))
                == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    @Test func digestIsThirtyTwoBytes() {
        #expect(PortableSHA256.digest([UInt8]()).count == 32)
    }

    @Test func fixtureIsNotVacuous() throws {
        let c = try RequestKeyCases.load()
        #expect(c.sha256.count >= 131)
        #expect(c.transcription.count >= 12)
        #expect(c.summary.count >= 6)
        #expect(Set(c.transcription.map(\.name)).count == c.transcription.count)
        #expect(c.transcription.contains { $0.key == "ddb7cfc0ce7f9260" })
    }
}
