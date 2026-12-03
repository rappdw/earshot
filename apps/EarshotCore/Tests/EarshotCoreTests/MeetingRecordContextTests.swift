import Foundation
import Testing
import EarshotCore

struct MeetingRecordContextTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let start = Date(timeIntervalSince1970: 1_795_900_000)

    private func make(context: MeetingContext?) -> MeetingRecord {
        MeetingRecord.newRecording(
            title: "T", mode: .inPerson, profile: "iphone", farDevice: "Mic", nearDevice: nil,
            sampleRate: 16000, farChannels: 1, nearChannels: nil, startedAt: start, endedAt: nil,
            durationSeconds: nil, stopReason: nil, files: MeetingRecord.Files(farRemote: "far_remote.wav"),
            timeZone: utc, context: context)
    }

    @Test func newRecordingAppendsContextLast() {
        let text = String(decoding: make(context: .personal).encoded(), as: UTF8.self)
        #expect(text.hasSuffix("""
              "files": {
                "far_remote": "far_remote.wav",
                "near_me": null,
                "monitor_stereo": null
              },
              "context": "personal"
            }

            """))
    }

    @Test func newRecordingWithoutContextIsUnchanged() {
        let plain = MeetingRecord.newRecording(
            title: "T", mode: .inPerson, profile: "iphone", farDevice: "Mic", nearDevice: nil,
            sampleRate: 16000, farChannels: 1, nearChannels: nil, startedAt: start, endedAt: nil,
            durationSeconds: nil, stopReason: nil, files: MeetingRecord.Files(farRemote: "far_remote.wav"),
            timeZone: utc)
        #expect(make(context: nil).encoded() == plain.encoded())
        #expect(plain.json["context"] == nil)
        #expect(plain.context == nil)
    }

    @Test func roundTripKeepsContextInPlace() throws {
        let text = """
        {"title": "A", "context": "business", "mode": "in-person", "files": {"far_remote": "far_remote.wav", "near_me": null, "monitor_stereo": null}}
        """
        var record = try MeetingRecord(data: Data(text.utf8))
        record.setTitle("B")
        record.setEnded(at: start, durationSeconds: 3, stopReason: "manual", timeZone: utc)
        record.setFiles(MeetingRecord.Files(farRemote: "far_remote.flac"))
        let reread = try MeetingRecord(data: record.encoded())
        #expect(reread.json.keys.prefix(3) == ["title", "context", "mode"])
        #expect(reread.json["context"] == .string("business"))
        #expect(reread.context == .business)
    }

    @Test func contextReadsOnlyExactValues() throws {
        func read(_ value: String?) throws -> MeetingContext? {
            let body = value.map { "{\"context\": \($0)}" } ?? "{}"
            return try MeetingRecord(data: Data(body.utf8)).context
        }
        #expect(try read("\"business\"") == .business)
        #expect(try read("\"personal\"") == .personal)
        #expect(try read(nil) == nil)
        for bad in ["null", "\"Business\"", "\"moon\"", "\"\"", "5", "{}"] {
            #expect(try read(bad) == nil, "\(bad)")
        }
    }
}
