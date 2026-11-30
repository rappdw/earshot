import Foundation
import Testing
import EarshotCore

struct RequestKeyTests {
    @Test func transcriptionMatchesPython() throws {
        for c in try RequestKeyCases.load().transcription {
            let identity = AudioIdentity(fileName: c.fileName, size: c.size, modifiedSeconds: c.modifiedSeconds)
            #expect(RequestKey.transcription(audio: identity, prompt: c.prompt, language: c.language) == c.key,
                    "\(c.name)")
        }
    }

    @Test func summaryMatchesPython() throws {
        for c in try RequestKeyCases.load().summary {
            #expect(RequestKey.summary(transcript: c.transcriptText, instructions: c.instructions) == c.key,
                    "\(c.name)")
        }
    }

    @Test func audioIdentityMatchesPythonMtime() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for c in try RequestKeyCases.load().transcription where c.size <= 2048 {
            let url = dir.appendingPathComponent(c.fileName)
            try Data(count: Int(c.size)).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: Double(c.mtimeNs) / 1e9)], ofItemAtPath: url.path)
            let identity = try AudioIdentity(of: url)
            #expect(identity.modifiedSeconds == c.modifiedSeconds, "\(c.name)")
            #expect(identity.size == c.size)
            #expect(identity.fileName == c.fileName)
        }
    }

    @Test func wholeSecondsTruncatesTowardZero() {
        #expect(AudioIdentity.wholeSeconds(1.75) == 1)
        #expect(AudioIdentity.wholeSeconds(-1.5) == -1)
        #expect(AudioIdentity.wholeSeconds(0.999) == 0)
        #expect(AudioIdentity.wholeSeconds(1_795_856_400.75) == 1_795_856_400)
    }

    @Test func keyIsSixteenLowercaseHex() {
        let key = RequestKey.summary(transcript: "t", instructions: "i")
        #expect(key.count == RequestKey.length)
        #expect(key.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })
    }

    @Test func everyInputChangesTheKey() {
        let base = AudioIdentity(fileName: "a.flac", size: 10, modifiedSeconds: 100)
        let reference = RequestKey.transcription(audio: base, prompt: "p", language: "en")
        let variants = [
            RequestKey.transcription(audio: AudioIdentity(fileName: "b.flac", size: 10, modifiedSeconds: 100), prompt: "p", language: "en"),
            RequestKey.transcription(audio: AudioIdentity(fileName: "a.flac", size: 11, modifiedSeconds: 100), prompt: "p", language: "en"),
            RequestKey.transcription(audio: AudioIdentity(fileName: "a.flac", size: 10, modifiedSeconds: 101), prompt: "p", language: "en"),
            RequestKey.transcription(audio: base, prompt: "q", language: "en"),
            RequestKey.transcription(audio: base, prompt: "p", language: "pt"),
        ]
        #expect(Set(variants + [reference]).count == 6)
        let summary = RequestKey.summary(transcript: "t", instructions: "i")
        #expect(RequestKey.summary(transcript: "t2", instructions: "i") != summary)
        #expect(RequestKey.summary(transcript: "t", instructions: "i2") != summary)
    }

    @Test func separatorPositionMatters() {
        // CLI order is (transcript, instructions): "a\0b"+"c" and "a"+"b\0c" differ.
        #expect(RequestKey.summary(transcript: "a\u{0}b", instructions: "c")
                != RequestKey.summary(transcript: "a", instructions: "b\u{0}c"))
    }

    @Test func missingAudioIsRefused() {
        let url = URL(fileURLWithPath: "/nonexistent-earshot-test/none.flac")
        #expect(throws: EarmarkRequestError.fileMissing(field: "file")) { try AudioIdentity(of: url) }
    }
}
