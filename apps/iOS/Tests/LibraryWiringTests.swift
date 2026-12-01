import Foundation
import Testing
import UIKit
@testable import EarshotiOS

@Suite(.serialized) @MainActor struct LibraryWiringTests {
    private let jobText = "3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01"

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// A meeting folder with a record, a transcript and, when asked, a summary job state.
    @discardableResult
    private func makeMeeting(in root: URL, name: String = "2026-11-28_090000_weekly", withJob: Bool = false,
                             unfinished: Bool = false) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let record = #"{"title": "Weekly sync", "custom": 1, "mode": "in-person", "started_at": "2026-11-28T09:00:00Z"}"#
        try Data(record.utf8).write(to: folder.appendingPathComponent("meeting.json"))
        try Data(#"{"schema": 1, "segments": []}"#.utf8).write(to: folder.appendingPathComponent("transcript.json"))
        if withJob {
            let state = #"{"key": "k", "phase": "waiting", "job_id": "\#(jobText)"}"#
            try Data(state.utf8).write(to: folder.appendingPathComponent(".earmark-summary.json"))
        }
        if unfinished {
            try Data().write(to: folder.appendingPathComponent(".earshot-recording"))
        }
        return folder
    }

    @Test func notesLoadVerbatim() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeMeeting(in: root)
        let model = LibraryModel.forTesting(root: root)
        #expect(await model.notesText(folderName: folder.lastPathComponent) == .none)

        let text = "## Summary\r\nSee [doc](https://e.invalid/x) and <a href=\"https://e.invalid/y\">y</a>\r\n"
        try Data(text.utf8).write(to: folder.appendingPathComponent("notes.md"))
        #expect(await model.notesText(folderName: folder.lastPathComponent) == .text(text))

        try Data([0x68, 0xFF, 0x69]).write(to: folder.appendingPathComponent("notes.md"))
        #expect(await model.notesText(folderName: folder.lastPathComponent) == .unreadable)
        #expect(await model.notesText(folderName: "..") == .none)
    }

    @Test func notesViewHasNoLinks() {
        let text = "See [doc](https://e.invalid/x) and https://e.invalid/y and **bold** <b>tag</b>"
        let view = TranscriptTextView.makeTextView(text: text)
        #expect(!view.isEditable)
        #expect(view.isSelectable)
        #expect(view.dataDetectorTypes == [])
        #expect(view.text == text)
        let attributed = view.attributedText ?? NSAttributedString()
        let linkFound = (0..<attributed.length).contains { index in
            attributed.attribute(.link, at: index, effectiveRange: nil) != nil
        }
        #expect(!linkFound)
    }

    @Test func renameRewritesTitle() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeMeeting(in: root)
        let model = LibraryModel.forTesting(root: root)
        let result = await model.rename(folderName: folder.lastPathComponent, to: "  Budget review \t")
        #expect(result == .done)
        let data = try Data(contentsOf: folder.appendingPathComponent("meeting.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["title"] as? String == "Budget review")
        #expect(json["custom"] as? Int == 1)
        #expect(FileManager.default.fileExists(atPath: folder.path))

        let empty = await model.rename(folderName: folder.lastPathComponent, to: "   ")
        #expect(empty == .refused("Enter a title."))
        #expect(model.canRename("Budget"))
        #expect(!model.canRename("  \t"))
    }

    @Test func deleteRemovesFolderAndQueuesJobs() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeMeeting(in: root, withJob: true)
        let model = LibraryModel.forTesting(root: root)
        let result = await model.delete(folderName: folder.lastPathComponent)
        #expect(result == .done)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(await model.pendingDeletionsForTesting() == [jobText])
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(left == [".earmark-deletions.json"])
    }

    @Test func deleteRefusesUnfinishedRecording() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeMeeting(in: root, withJob: true, unfinished: true)
        let model = LibraryModel.forTesting(root: root)
        let result = await model.delete(folderName: folder.lastPathComponent)
        #expect(result == .refused("This recording is still being saved. Try again when it is finished."))
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(await model.pendingDeletionsForTesting().isEmpty)

        let missing = await model.delete(folderName: "no-such-meeting")
        #expect(missing == .refused("This meeting is no longer on this iPhone."))
    }
}
