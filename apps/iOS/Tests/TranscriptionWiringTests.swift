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
}
