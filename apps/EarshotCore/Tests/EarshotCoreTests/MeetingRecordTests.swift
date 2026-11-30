import Foundation
import Testing
import EarshotCore

struct MeetingRecordTests {
    private static let started = utc(1795852800)     // 2026-11-28T09:00:00+0100
    private static let ended = utc(1795855512)       // 09:45:12+0100

    private func cliCase(_ name: String) throws -> JSONObject {
        try #require(try MeetingFixtures.cases("cli_meeting").first { $0.string("name") == name })
    }

    private func record(_ name: String) throws -> MeetingRecord {
        try MeetingRecord(data: try MeetingFixtures.data("cli/\(name)/meeting.json"))
    }

    @Test func decodesCLICallFixture() throws {
        let rec = try record("call")
        let want = try cliCase("call").object("record")
        #expect(rec.title == "Weekly \"sync\" \\ plan2")
        #expect(rec.profile == want.string("profile"))
        #expect(rec.mode == .call)
        #expect(rec.modeText == "call")
        #expect(!rec.isInPerson)
        #expect(rec.farDevice == want.string("far_device"))
        #expect(rec.nearDevice == want.string("near_device"))
        #expect(rec.sampleRate == 48000)
        #expect(rec.farChannels == "2")
        #expect(rec.nearChannels == "1")
        #expect(rec.startedAtText == want.string("started_at"))
        #expect(rec.startedAt == Self.started)
        #expect(rec.endedAt == Self.ended)
        #expect(rec.durationSeconds == 2712)
        #expect(rec.stopReason == "manual")
        #expect(rec.files == MeetingRecord.Files(farRemote: "far_remote.wav", nearMe: "near_me.wav", monitorStereo: nil))
    }

    @Test func decodesCLIInPersonFixture() throws {
        let rec = try record("in-person")
        #expect(rec.isInPerson)
        #expect(rec.mode == .inPerson)
        #expect(rec.nearDevice == nil)
        #expect(rec.nearChannels == nil)
        #expect(rec.farDevice == "Example Microphone")
        #expect(rec.files?.nearMe == nil)
        #expect(rec.files?.farRemote == "far_remote.wav")
        #expect(rec.stopReason == "silence")
        #expect(rec.durationSeconds == 605)
    }

    @Test func decodesLegacyRecords() throws {
        let empty = try MeetingRecord(data: Data("{}".utf8))
        #expect(empty.mode == .call)
        #expect(empty.title == nil)
        #expect(empty.files == nil)
        let legacy = try MeetingRecord(data: Data("{\"duration_sec\": 3600, \"mode\": \"call\"}".utf8))
        #expect(legacy.mode == .call)
        #expect(legacy.durationSeconds == 3600)
        #expect(try MeetingRecord(data: Data("{\"mode\": \"\"}".utf8)).mode == .call)
        #expect(try MeetingRecord(data: Data("{\"mode\": \"In-Person\"}".utf8)).mode == .other("In-Person"))
        #expect(try MeetingRecord(data: Data("{\"mode\": \"In-Person\"}".utf8)).isInPerson == false)
    }

    @Test func wrongTypesReadAsNil() throws {
        let rec = try MeetingRecord(data: Data("""
        {"far_channels": 2, "title": 5, "files": "x", "sample_rate": "48000", "duration_sec": "9", "mode": null}
        """.utf8))
        #expect(rec.farChannels == "2")
        #expect(rec.title == nil)
        #expect(rec.files == nil)
        #expect(rec.sampleRate == nil)
        #expect(rec.durationSeconds == nil)
        #expect(rec.modeText == nil)
        let noFar = try MeetingRecord(data: Data("{\"files\": {\"near_me\": \"near_me.wav\"}}".utf8))
        #expect(noFar.files == nil)
    }

    @Test func parsesBothTimestampForms() throws {
        let a = try MeetingRecord(data: Data("{\"started_at\": \"2026-11-28T09:00:00+0100\"}".utf8))
        let b = try MeetingRecord(data: Data("{\"started_at\": \"2026-11-28T09:00:00+01:00\"}".utf8))
        #expect(a.startedAt == Self.started)
        #expect(b.startedAt == Self.started)
        #expect(try MeetingRecord(data: Data("{\"started_at\": \"soon\"}".utf8)).startedAt == nil)
    }

    @Test func newRecordingMatchesCLIBytes() throws {
        for name in ["call", "in-person"] {
            let c = try cliCase(name)
            let r = c.object("record")
            let f = r.object("files")
            let offset = try #require(c["utc_offset_seconds"]?.numberValue?.intValue)
            let started = try #require(MeetingTime.parse(r.string("started_at")))
            let ended = try #require(MeetingTime.parse(r.string("ended_at")))
            let rec = MeetingRecord.newRecording(
                title: r.string("title"), mode: MeetingMode(rawValue: r.string("mode")), profile: r.string("profile"),
                farDevice: r.string("far_device"), nearDevice: r["near_device"]?.stringValue,
                sampleRate: r["sample_rate"]?.numberValue?.intValue ?? 0,
                farChannels: r["far_channels"]?.numberValue?.intValue ?? 0,
                nearChannels: r["near_channels"]?.numberValue?.intValue,
                startedAt: started, endedAt: ended, durationSeconds: r["duration_sec"]?.numberValue?.intValue,
                stopReason: r.string("stop_reason"),
                files: .init(farRemote: f.string("far_remote"), nearMe: f["near_me"]?.stringValue,
                             monitorStereo: f["monitor_stereo"]?.stringValue),
                timeZone: zone(offset))
            try MeetingFixtures.expect(rec.encoded(), equals: "cli/\(name)/meeting.json")
        }
    }

    @Test func newRecordingHasEveryCLIKeyInOrder() throws {
        let cli = try record("call").json
        let cliInPerson = try record("in-person").json
        let started = Self.started
        let call = MeetingRecord.newRecording(
            title: "Standup", mode: .call, profile: "iphone", farDevice: "Phone", nearDevice: "Phone mic",
            sampleRate: 16000, farChannels: 1, nearChannels: 1, startedAt: started, endedAt: nil,
            durationSeconds: nil, stopReason: nil,
            files: .init(farRemote: "far_remote.flac", nearMe: "near_me.flac"), timeZone: zone(0))
        let inPerson = MeetingRecord.newRecording(
            title: nil, mode: .inPerson, profile: "mac", farDevice: "Mic", nearDevice: nil,
            sampleRate: 16000, farChannels: 1, nearChannels: nil, startedAt: started, endedAt: nil,
            durationSeconds: nil, stopReason: nil, files: .init(farRemote: "far_remote.flac"), timeZone: zone(0))
        for (made, reference) in [(call, cli), (inPerson, cliInPerson)] {
            #expect(made.json.keys == reference.keys)
            #expect(made.json["files"]?.objectValue?.keys == reference["files"]?.objectValue?.keys)
            for key in reference.keys {
                let a = made.json[key], b = reference[key]
                if a?.isNull == true { continue }
                switch b {
                case .string?: #expect(a?.stringValue != nil, "\(key)")
                case .number?: #expect(a?.numberValue != nil, "\(key)")
                case .object?: #expect(a?.objectValue != nil, "\(key)")
                default: break
                }
            }
        }
        #expect(call.json["ended_at"]?.isNull == true)
        #expect(call.json["duration_sec"]?.isNull == true)
        #expect(call.json["stop_reason"]?.isNull == true)
        #expect(call.farChannels == "1")
        #expect(call.json["far_channels"]?.stringValue == "1")
        #expect(inPerson.title == "")
        #expect(inPerson.json["near_device"]?.isNull == true)
        #expect(inPerson.files?.nearMe == nil)
        #expect(call.startedAt == started)
    }

    @Test func unknownFieldsSurviveRewrite() throws {
        var json = try record("call").json
        json["extra_nested"] = .object(JSONObject([("a", .array([.int(1), .null]))]))
        // an unknown key in the middle: rebuild the object with entries around "mode"
        var middle = JSONObject()
        for e in json.entries {
            middle[e.key] = e.value
            if e.key == "mode" {
                middle["big"] = .number(JSONNumber(text: "12345678901234567890")!)
                middle["fixed"] = .number(JSONNumber(text: "1.50")!)
                middle["exp"] = .number(JSONNumber(text: "1E5")!)
                middle["k\u{E9}y"] = .array([.string("x")])
            }
        }
        var rec = MeetingRecord(json: middle)
        let originalKeys = rec.json.keys
        rec.setTitle("Renamed")
        let reread = try MeetingRecord(data: rec.encoded())
        #expect(reread.json.keys == originalKeys)
        #expect(reread.title == "Renamed")
        for key in originalKeys where key != "title" {
            #expect(reread.json[key] == middle[key], "\(key)")
        }
        #expect(reread.json["big"]?.numberValue?.text == "12345678901234567890")
        #expect(reread.json["fixed"]?.numberValue?.text == "1.50")
        #expect(reread.json["exp"]?.numberValue?.text == "1E5")
    }

    @Test func setEndedKeepsPositions() throws {
        var rec = MeetingRecord.newRecording(
            title: "T", mode: .call, profile: "mac", farDevice: "a", nearDevice: "b", sampleRate: 16000,
            farChannels: 1, nearChannels: 1, startedAt: Self.started, endedAt: nil, durationSeconds: nil,
            stopReason: nil, files: .init(farRemote: "far_remote.flac"), timeZone: zone(3600))
        let keys = rec.json.keys
        rec.setEnded(at: Self.ended, durationSeconds: 2712, stopReason: "manual", timeZone: zone(3600))
        #expect(rec.json.keys == keys)
        #expect(rec.endedAtText == "2026-11-28T09:45:12+0100")
        #expect(rec.durationSeconds == 2712)
        #expect(rec.stopReason == "manual")
        #expect(rec.title == "T")
    }

    @Test func fieldSubscriptAppendsNewKeys() throws {
        var rec = try record("call")
        let keys = rec.json.keys
        rec[field: "note"] = .string("hello")
        #expect(rec.json.keys == keys + ["note"])
        #expect(rec[field: "note"] == .string("hello"))
        rec[field: "profile"] = .string("mac")
        #expect(rec.json.keys == keys + ["note"])
        #expect(rec.profile == "mac")
        rec[field: "note"] = nil
        #expect(rec.json.keys == keys)
    }

    @Test func titleLosesControlCharacters() {
        var rec = MeetingRecord(json: JSONObject())
        rec.setTitle("a\tb\u{1}c\nd")
        #expect(rec.title == "abcd")
    }

    @Test func nonObjectTopLevelIsUnreadable() {
        #expect(throws: MeetingFolderError.self) { try MeetingRecord(data: Data("[1]".utf8)) }
        #expect(throws: JSONParseError.self) { try MeetingRecord(data: Data("{".utf8)) }
    }
}
