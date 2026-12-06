import Foundation
import Testing
import EarshotCore

struct UploadSentLogTests {
    private func log() throws -> (UploadSentLog, URL) {
        let dir = try RepoFiles.temporaryDirectory()
        return (UploadSentLog(fileURL: dir.appendingPathComponent(".earshot-upload-sent.json")), dir)
    }

    @Test func missingFileLoadsEmpty() throws {
        let (log, dir) = try log()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(log.load().isEmpty)
    }

    @Test func roundTripsInWholeSeconds() throws {
        let (log, dir) = try log()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = UUID(), b = UUID()
        let base = FakeClock.defaultStart
        try log.save([a: base.addingTimeInterval(1.9), b: base.addingTimeInterval(61.9)])
        let loaded = log.load()
        #expect(loaded == [a: base.addingTimeInterval(1), b: base.addingTimeInterval(61)])
    }

    @Test func fileHoldsOnlyIdsAndTimes() throws {
        let (log, dir) = try log()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try log.save([id: FakeClock.defaultStart])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: log.fileURL)) as? [String: Any])
        #expect(Set(object.keys) == ["uploads"])
        let uploads = try #require(object["uploads"] as? [[String: Any]])
        #expect(uploads.count == 1)
        #expect(Set(uploads[0].keys) == ["sent_at", "ticket"])
        #expect(uploads[0]["ticket"] as? String == id.uuidString)
    }

    @Test func unreadableFileLoadsEmpty() throws {
        let (log, dir) = try log()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not json".utf8).write(to: log.fileURL)
        #expect(log.load().isEmpty)
        try Data(#"{"uploads":[{"sent_at":1,"ticket":"nope"}]}"#.utf8).write(to: log.fileURL)
        #expect(log.load().isEmpty)
    }

    @Test func savingEmptyRemovesTheFile() throws {
        let (log, dir) = try log()
        defer { try? FileManager.default.removeItem(at: dir) }
        try log.save([:])   // no file: no error
        try log.save([UUID(): FakeClock.defaultStart])
        #expect(FileManager.default.fileExists(atPath: log.fileURL.path))
        try log.save([:])
        #expect(!FileManager.default.fileExists(atPath: log.fileURL.path))
    }

    @Test func locationIsHiddenInMeetingsRoot() throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        let url = PhoneMeetingsLocation.uploadSentLog(root: h.root)
        #expect(url == h.root.appendingPathComponent(".earshot-upload-sent.json"))
        _ = try h.meeting()
        try UploadSentLog(fileURL: url).save([UUID(): FakeClock.defaultStart])
        let scan = try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: PhoneHarness.utc).scan()
        #expect(scan.entries.count == 1)
    }
}
