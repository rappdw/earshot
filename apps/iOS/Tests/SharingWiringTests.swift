import Foundation
import Testing
import UIKit
@testable import EarshotiOS

@Suite(.serialized) @MainActor struct SharingWiringTests {
    private static let name = "2026-11-28_090000_weekly-sync"

    private struct Places {
        let root: URL
        let outgoing: URL
    }

    private func makePlaces() throws -> Places {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return Places(root: root, outgoing: base.appendingPathComponent("Outgoing", isDirectory: true))
    }

    private func remove(_ places: Places) {
        try? FileManager.default.removeItem(at: places.root.deletingLastPathComponent())
    }

    /// A transcribed meeting with far_remote.flac, transcript.md and notes.md.
    @discardableResult
    private func makeMeeting(in root: URL, name: String = SharingWiringTests.name,
                             startedAt: String = "2026-11-28T09:00:00Z",
                             unfinished: Bool = false) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let record = #"{"title": "Weekly sync", "mode": "in-person", "started_at": "\#(startedAt)", "ended_at": "2026-11-28T10:00:00Z", "duration_sec": 3600}"#
        try Data(record.utf8).write(to: folder.appendingPathComponent("meeting.json"))
        try Data(#"{"schema": 1, "segments": []}"#.utf8).write(to: folder.appendingPathComponent("transcript.json"))
        try Data("# Weekly sync\r\nSee [doc](https://e.invalid/x)\r\n".utf8).write(to: folder.appendingPathComponent("transcript.md"))
        try Data("## Summary\nAlex spoke.\n".utf8).write(to: folder.appendingPathComponent("notes.md"))
        try Data(count: 2048).write(to: folder.appendingPathComponent("far_remote.flac"))
        if unfinished {
            try Data().write(to: folder.appendingPathComponent(".earshot-recording"))
        }
        return folder
    }

    @Test func shareSheetExcludesServicesKeepsAirDrop() {
        let controller = ShareSheet.makeController(items: [], completion: {})
        let excluded = controller.excludedActivityTypes ?? []
        let expected: [UIActivity.ActivityType] = [
            .mail, .message, .postToFacebook, .postToTwitter, .postToWeibo, .postToTencentWeibo,
            .postToFlickr, .postToVimeo, .sharePlay, .collaborationInviteWithLink, .collaborationCopyLink,
            .addToReadingList, .saveToCameraRoll, .openInIBooks, .copyToPasteboard, .print, .markupAsPDF,
            .assignToContact, .addToHomeScreen]
        #expect(excluded.count == 19)
        #expect(Set(excluded) == Set(expected))
        #expect(!excluded.contains(.airDrop))
        #expect(controller.excludedActivitySectionTypes.contains(.peopleSuggestions))
    }

    @Test func bundleIsPreparedAndRemoved() async throws {
        let places = try makePlaces()
        defer { remove(places) }
        try makeMeeting(in: places.root)
        let share = ShareModel.forTesting(root: places.root, outgoing: places.outgoing)
        let result = await share.prepare(folderName: Self.name, kind: .bundle, includeAudio: true)
        guard case .ready(let urls) = result else {
            Issue.record("the bundle was not prepared")
            return
        }
        let url = try #require(urls.first)
        #expect(urls.count == 1)
        #expect(url.lastPathComponent == Self.name + ".earshotmeeting")
        #expect(FileManager.default.fileExists(atPath: url.path))
        let parent = url.deletingLastPathComponent()
        let parentExcluded = try DeviceFileProtection.isExcludedFromBackup(parent)
        let outgoingExcluded = try DeviceFileProtection.isExcludedFromBackup(places.outgoing)
        #expect(parentExcluded)
        #expect(outgoingExcluded)
        #expect(!share.isPreparing)

        await share.finished()
        #expect(!FileManager.default.fileExists(atPath: parent.path))
        #expect(FileManager.default.fileExists(atPath: places.outgoing.path))
        await share.finished()
        #expect(FileManager.default.fileExists(atPath: places.outgoing.path))
    }

    @Test func textIsPreparedAndRemoved() async throws {
        let places = try makePlaces()
        defer { remove(places) }
        let folder = try makeMeeting(in: places.root)
        let share = ShareModel.forTesting(root: places.root, outgoing: places.outgoing)
        let result = await share.prepare(folderName: Self.name, kind: .text, includeAudio: false)
        guard case .ready(let urls) = result else {
            Issue.record("the text was not prepared")
            return
        }
        #expect(urls.map(\.lastPathComponent) == [Self.name + "-transcript.md", Self.name + "-notes.md"])
        let transcript = try Data(contentsOf: urls[0])
        let transcriptSource = try Data(contentsOf: folder.appendingPathComponent("transcript.md"))
        let notes = try Data(contentsOf: urls[1])
        let notesSource = try Data(contentsOf: folder.appendingPathComponent("notes.md"))
        #expect(transcript == transcriptSource)
        #expect(notes == notesSource)

        await share.finished()
        for url in urls { #expect(!FileManager.default.fileExists(atPath: url.path)) }
        #expect(!FileManager.default.fileExists(atPath: urls[0].deletingLastPathComponent().path))
    }

    @Test func refusalIsAMessage() async throws {
        let places = try makePlaces()
        defer { remove(places) }
        try makeMeeting(in: places.root, unfinished: true)
        let share = ShareModel.forTesting(root: places.root, outgoing: places.outgoing)
        let unfinished = await share.prepare(folderName: Self.name, kind: .text, includeAudio: false)
        #expect(unfinished == .refused("This recording is still being saved. Try again when it is finished."))
        let missing = await share.prepare(folderName: "..", kind: .bundle, includeAudio: false)
        #expect(missing == .refused("This meeting is no longer on this iPhone."))
    }

    @Test func retentionRemovesExpiredAudio() async throws {
        let places = try makePlaces()
        defer { remove(places) }
        let folder = try makeMeeting(in: places.root, startedAt: "2026-01-01T09:00:00Z")
        let kept = ["meeting.json", "transcript.json", "transcript.md", "notes.md"]
        var before: [String: Data] = [:]
        for file in kept { before[file] = try Data(contentsOf: folder.appendingPathComponent(file)) }
        let model = RetentionModel.forTesting(root: places.root)
        let removed = await model.sweepForTesting(days: 14)
        #expect(removed == 1)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("far_remote.flac").path))
        for file in kept {
            let after = try Data(contentsOf: folder.appendingPathComponent(file))
            #expect(after == before[file])
        }
    }

    @Test func shareTypeIsDeclared() throws {
        let info = try #require(Bundle.main.infoDictionary)
        let types = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let identifier = try #require(types.first?["UTTypeIdentifier"] as? String)
        #expect(types.count == 1)
        #expect(identifier.hasSuffix(".earshot.meeting-bundle"))
        #expect(!identifier.contains("$("))
        let bundleID = try #require(Bundle.main.bundleIdentifier)
        let prefix = try #require(bundleID.components(separatedBy: ".earshot.ios").first)
        #expect(identifier.hasPrefix(prefix))
    }
}
