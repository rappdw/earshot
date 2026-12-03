import Foundation
import Testing
import UIKit
@testable import EarshotiOS

/// Counts hook calls on the main actor, and what existed when the hook ran.
@MainActor
private final class SavedHook {
    var calls = 0
    var flacCountAtCall = 0
}

@Suite(.serialized) @MainActor struct TranscriptionWiringTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func flacCount(in root: URL) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter {
            FileManager.default.fileExists(atPath: root.appendingPathComponent($0)
                .appendingPathComponent("far_remote.flac").path)
        }.count
    }

    @Test func stopCallsRecordingSaved() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RecorderModel.forTesting(root: root, freeBytes: 10_000_000_000, permission: "granted")
        let hook = SavedHook()
        model.onRecordingSaved = {
            hook.calls += 1
            hook.flacCountAtCall = self.flacCount(in: root)
        }
        await model.startTapped()
        model.deliverForTesting(seconds: 2)
        await model.stopTapped()
        #expect(hook.calls == 1)
        #expect(hook.flacCountAtCall == 1)
    }

    @Test func transcriptTextViewIsReadOnlyPlainText() {
        let text = "[00:00:01] see https://e.invalid/x and **bold** <b>tag</b>"
        let view = TranscriptTextView.makeTextView(text: text)
        #expect(!view.isEditable)
        #expect(view.isSelectable)
        #expect(view.dataDetectorTypes == [])
        #expect(view.text == text)
    }

    @Test func loadedPageSeeksFromItsText() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "2026-11-28_090000_weekly"
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = #"{"schema": 1, "segments": [{"speaker": "ROOM", "start": 5.0, "end": 6.0, "text": "one"},"#
            + #" {"speaker": "ROOM", "start": 65.5, "end": 66.0, "text": "two"}]}"#
        try Data(json.utf8).write(to: folder.appendingPathComponent("transcript.json"))
        let result = await TranscriptionModel.loadTranscriptPage(folderName: name, root: root)
        guard case .page(_, let text, _) = result else {
            Issue.record("the page did not load")
            return
        }
        #expect(text == "[00:00:05] one\n\n[00:01:05] two")
        #expect(result.hasTimestamps)
        #expect(result.seekSeconds(atUTF16Offset: 0) == 5.0)
        let second = (text as NSString).range(of: "[00:01:05]").location
        #expect(result.seekSeconds(atUTF16Offset: second) == 65.5)
        #expect(result.seekSeconds(atUTF16Offset: second + 10) == 65.5)
        #expect(result.seekSeconds(atUTF16Offset: 12) == nil)
        #expect(TranscriptPageResult.unreadable.seekSeconds(atUTF16Offset: 0) == nil)
        #expect(!TranscriptPageResult.unreadable.hasTimestamps)

        let missing = await TranscriptionModel.loadTranscriptPage(folderName: "missing", root: root)
        #expect(missing == .unreadable)
    }

    @Test func tapHandlerKeepsViewPlain() throws {
        let text = "[00:00:01] see https://e.invalid/x and **bold**"
        let coordinator = TranscriptTextView.Coordinator()
        coordinator.onTapOffset = { _ in }
        let view = TranscriptTextView.makeTextView(text: text, coordinator: coordinator)
        #expect(!view.isEditable)
        #expect(view.isSelectable)
        #expect(view.dataDetectorTypes == [])
        #expect(view.text == text)
        var links = 0
        view.attributedText.enumerateAttribute(.link, in: NSRange(location: 0, length: view.attributedText.length)) { value, _, _ in
            if value != nil { links += 1 }
        }
        #expect(links == 0)
        let taps = (view.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }
            .filter { $0.delegate === coordinator }
        #expect(taps.count == 1)
        let tap = try #require(taps.first)
        #expect(tap.cancelsTouchesInView == false)
        let other = UITapGestureRecognizer()
        #expect(coordinator.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: other))
    }
}
