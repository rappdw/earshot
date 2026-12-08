import Foundation
import Testing
import EarshotCore

struct SummaryWarmStampTests {
    private func stamp() throws -> (SummaryWarmStamp, URL) {
        let dir = try RepoFiles.temporaryDirectory()
        return (SummaryWarmStamp(fileURL: dir.appendingPathComponent("stamp.json")), dir)
    }

    @Test func roundTripWholeSeconds() throws {
        let (stamp, dir) = try stamp()
        defer { try? FileManager.default.removeItem(at: dir) }
        try stamp.save(Date(timeIntervalSince1970: 1_795_856_400.75))
        #expect(stamp.load() == Date(timeIntervalSince1970: 1_795_856_400))
    }

    @Test func fileIsExactlySentAt() throws {
        let (stamp, dir) = try stamp()
        defer { try? FileManager.default.removeItem(at: dir) }
        try stamp.save(FakeClock.defaultStart)
        #expect(try Data(contentsOf: stamp.fileURL) == Data(#"{"sent_at":1795856400}"#.utf8))
    }

    @Test func missingIsNil() throws {
        let (stamp, dir) = try stamp()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(stamp.load() == nil)
    }

    @Test(arguments: ["garbage", "", "[]", #"{"sent_at":"x"}"#, #"{"sent_at":1.5}"#, #"{"other":1}"#])
    func garbageIsNil(text: String) throws {
        let (stamp, dir) = try stamp()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(text.utf8).write(to: stamp.fileURL)
        #expect(stamp.load() == nil)
    }

    @Test func saveThrowsWhenFolderMissing() throws {
        let (_, dir) = try stamp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let inMissing = SummaryWarmStamp(fileURL: dir.appendingPathComponent("missing/stamp.json"))
        #expect(throws: (any Error).self) { try inMissing.save(FakeClock.defaultStart) }
    }

    @Test func noTemporaryLeft() throws {
        let (stamp, dir) = try stamp()
        defer { try? FileManager.default.removeItem(at: dir) }
        try stamp.save(FakeClock.defaultStart)
        try stamp.save(FakeClock.defaultStart.addingTimeInterval(200))
        #expect(TestEnv.contents(dir) == ["stamp.json"])
    }

    @Test func phoneStampIsHiddenInRoot() {
        let root = URL(fileURLWithPath: "/tmp/Meetings", isDirectory: true)
        let url = PhoneMeetingsLocation.summaryWarmStamp(root: root)
        #expect(url.lastPathComponent.hasPrefix("."))
        #expect(url.lastPathComponent == ".earshot-summary-warm.json")
        #expect(url.deletingLastPathComponent().path == root.path)
    }

    @Test func macStampBesideTheDeletionQueue() {
        let support = URL(fileURLWithPath: "/tmp/Support", isDirectory: true)
        let url = MacTranscriptionLocation.summaryWarmStamp(applicationSupport: support)
        #expect(url.lastPathComponent == "summary-warm.json")
        #expect(url.deletingLastPathComponent() == MacTranscriptionLocation.deletionQueue(applicationSupport: support)
            .deletingLastPathComponent())
    }

    @Test func scanIgnoresStamp() throws {
        let h = try PhoneHarness()
        defer { h.cleanup() }
        try h.meeting()
        let before = try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: PhoneHarness.utc).scan().entries.count
        try SummaryWarmStamp(fileURL: PhoneMeetingsLocation.summaryWarmStamp(root: h.root)).save(FakeClock.defaultStart)
        let after = try MeetingLibrary(roots: [MeetingsRoot(url: h.root)], timeZone: PhoneHarness.utc).scan().entries.count
        #expect(before == 1)
        #expect(after == before)
    }
}
