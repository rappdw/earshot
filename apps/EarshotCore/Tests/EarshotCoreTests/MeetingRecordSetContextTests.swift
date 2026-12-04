import Foundation
import Testing
import EarshotCore

struct MeetingRecordSetContextTests {
    private func record(_ json: String) throws -> MeetingRecord {
        try MeetingRecord(data: Data(json.utf8))
    }

    @Test func setsInPlace() throws {
        var r = try record(#"{"title": "A", "context": "business", "files": {"far_remote": "far_remote.flac"}, "x": 1}"#)
        r.setContext(.personal)
        #expect(r.json.keys == ["title", "context", "files", "x"])
        #expect(r.context == .personal)
    }

    @Test func appendsLastWhenAbsent() throws {
        var r = try record(#"{"title": "A", "files": {}, "future": [1]}"#)
        r.setContext(.business)
        #expect(r.json.keys == ["title", "files", "future", "context"])
        #expect(r.context == .business)
    }

    @Test func nilRemoves() throws {
        var r = try record(#"{"title": "A", "context": "personal", "files": {}}"#)
        r.setContext(nil)
        #expect(r.json.keys == ["title", "files"])
        #expect(r.context == nil)
        r.setContext(nil)
        #expect(r.json.keys == ["title", "files"])
    }

    @Test func nullAndOtherValuesAreReplacedOrRemoved() throws {
        var a = try record(#"{"context": null, "title": "A"}"#)
        a.setContext(.business)
        #expect(a.json.keys == ["context", "title"])
        #expect(a.context == .business)
        var b = try record(#"{"context": "meeting", "title": "A"}"#)
        b.setContext(nil)
        #expect(b.json.keys == ["title"])
    }

    @Test func otherFieldsKeepOrder() throws {
        var r = try record(#"{"b": 2, "title": "A", "a": {"z": 1, "y": 2}, "context": "business", "c": null}"#)
        let before = r
        r.setContext(.personal)
        #expect(r.json.keys == before.json.keys)
        for key in before.json.keys where key != "context" {
            #expect(r.json[key] == before.json[key])
        }
    }
}
