import AppKit
import Foundation
import SwiftUI
import Testing
@testable import EarshotMac

/// The meeting pane and the rows lay out within the window's minimum size,
/// whatever their text says.
@MainActor @Suite(.serialized) struct LibraryLayoutTests {
    /// The window's minimum height less a generous allowance for the toolbar.
    static let detailBudget: CGFloat = 520 - 80
    private static let tokenText = "test-token-not-real-0003"

    private struct Folders {
        let base: URL
        let root: URL
        let support: URL
        let pasteboardName: String

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("earshot-layout-\(UUID().uuidString)", isDirectory: true)
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            support = base.appendingPathComponent("AppSupport", isDirectory: true)
            pasteboardName = "earshot.test.\(UUID().uuidString)"
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("business", isDirectory: true), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    private func wav(seconds: Int) -> Data {
        let byteRate = 1000
        let dataBytes = byteRate * seconds
        var bytes = [UInt8]()
        bytes += Array("RIFF".utf8) + le32(UInt32(36 + dataBytes)) + Array("WAVE".utf8)
        bytes += Array("fmt ".utf8) + le32(16)
        bytes += [1, 0, 1, 0] + le32(UInt32(byteRate / 2)) + le32(UInt32(byteRate)) + [2, 0, 16, 0]
        bytes += Array("data".utf8) + le32(UInt32(dataBytes))
        var data = Data(bytes)
        data.append(Data(count: dataBytes))
        return data
    }

    /// Words of 3 to 12 letters, joined by spaces, at least `count` characters.
    private func words(_ count: Int) -> String {
        var text = ""
        var length = 3
        while text.count < count {
            text += String(repeating: "a", count: length) + " "
            length = length == 12 ? 3 : length + 1
        }
        return String(text.prefix(count))
    }

    private func meeting(_ folders: Folders, name: String, title: String, reason: String?) throws {
        let url = folders.root.appendingPathComponent("business", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let record = #"{"title": "\#(title)", "mode": "call", "started_at": "2026-11-20T14:00:00Z", "ended_at": "2026-11-20T15:30:00Z", "duration_sec": null}"#
        try Data(record.utf8).write(to: url.appendingPathComponent("meeting.json"))
        let skipped = reason.map { #"{"near": "\#($0)", "far": "\#($0)"}"# } ?? "{}"
        let transcript = #"{"language": "en", "segments": [{"start": 1.0, "end": 3.0, "text": "hello there", "speaker": "REMOTE-1", "words": []}, {"start": 4.0, "end": 6.0, "text": "hi", "speaker": "YOU", "words": []}], "diarization": [], "channels": {"transcribed": [], "skipped": \#(skipped)}}"#
        try Data(transcript.utf8).write(to: url.appendingPathComponent("transcript.json"))
        try wav(seconds: 90).write(to: url.appendingPathComponent("far_remote.wav"))
        try Data("## Summary\n- Budget agreed\n".utf8).write(to: url.appendingPathComponent("notes.md"))
    }

    /// A hosting controller over the open meeting pane, with the player ready.
    private func pane(_ folders: Folders, host: String, name: String) async throws
        -> (NSHostingController<AnyView>, MacLibraryModel) {
        let library = MacLibraryModel.forTesting(
            meetingsRoot: folders.root, applicationSupport: folders.support, host: host,
            protocolClasses: [StubURLProtocol.self], token: Self.tokenText,
            pasteboardName: folders.pasteboardName)
        await library.refreshAndWaitForTesting()
        let key = "business/" + name
        await library.selectAndWaitForTesting(key)
        let detail = try #require(library.detail)
        let playback = PlaybackModel.forTestingSilent(recordingInProgress: { false }, log: PlaybackSessionLog())
        playback.load(key: key, files: detail.playbackFiles)
        #expect(playback.availabilityNameForTesting == "ready")
        let view = MeetingDetailView(model: library, detail: detail, requestRename: {}, requestDelete: {})
            .environment(playback)
        return (NSHostingController(rootView: AnyView(view)), library)
    }

    private func minimumHeight(_ controller: NSHostingController<AnyView>, width: CGFloat) -> CGFloat {
        controller.sizeThatFits(in: CGSize(width: width, height: 0)).height
    }

    @Test func detailMinimumHeightFitsTheMinimumWindow() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "layout-fit.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_layout"
        try meeting(folders, name: name, title: words(400), reason: words(300))
        let (controller, library) = try await pane(folders, host: host, name: name)
        defer { library.releasePasteboardForTesting() }
        for width: CGFloat in [0, 200, 320, 600] {
            #expect(minimumHeight(controller, width: width) <= Self.detailBudget)
        }
    }

    @Test func detailMinimumHeightDoesNotGrowWithText() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "layout-grow.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let worst = "2026-11-20_140000_layout"
        let plain = "2026-11-20_130000_plain"
        try meeting(folders, name: worst, title: words(400), reason: words(300))
        try meeting(folders, name: plain, title: "Short", reason: nil)
        let (worstController, worstLibrary) = try await pane(folders, host: host, name: worst)
        defer { worstLibrary.releasePasteboardForTesting() }
        let (plainController, plainLibrary) = try await pane(folders, host: host, name: plain)
        defer { plainLibrary.releasePasteboardForTesting() }
        let difference = minimumHeight(worstController, width: 200) - minimumHeight(plainController, width: 200)
        #expect(difference <= 160)
    }

    @Test func detailFillsAProposedHeight() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "layout-fill.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_layout"
        try meeting(folders, name: name, title: words(400), reason: words(300))
        let (controller, library) = try await pane(folders, host: host, name: name)
        defer { library.releasePasteboardForTesting() }
        let height = controller.sizeThatFits(in: CGSize(width: 600, height: 900)).height
        #expect(abs(height - 900) <= 0.5)
    }

    @Test func rowHeightIsTheSameWhateverTheStatus() {
        func row(_ status: String, failure: Bool = false, title: String = "Vendor call") -> MacLibraryModel.Row {
            MacLibraryModel.Row(
                id: "business/x", title: title, contextName: "Business", dateText: "20 Nov 2026",
                durationText: "1:30", statusText: status, isFailure: failure,
                hasTranscript: true, hasNotes: false, canDeleteRecording: false)
        }
        func height(_ row: MacLibraryModel.Row) -> CGFloat {
            NSHostingController(rootView: MeetingRowView(row: row))
                .sizeThatFits(in: CGSize(width: 300, height: 10_000)).height
        }
        let long = words(400)
        let heights = [
            height(row("")),
            height(row("Uploading\u{2026}")),
            height(row(long, failure: true)),
            height(row("", title: long)),
        ]
        for value in heights { #expect(abs(value - heights[0]) <= 0.5) }
    }
}

extension LibraryLayoutTests {
    /// A call with both channels, so the offer line and its button show, still fits.
    @Test func detailWithTranscribeAgainLineFitsTheMinimumWindow() async throws {
        let folders = try Folders()
        defer { folders.cleanUp() }
        let host = "layout-again.earmark.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LibraryEarmark.summaries())
        defer { StubURLProtocol.unregister(host: host) }
        let name = "2026-11-20_140000_layout"
        try meeting(folders, name: name, title: words(400), reason: words(300))
        try wav(seconds: 90).write(to: folders.root.appendingPathComponent("business", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true).appendingPathComponent("near_me.wav"))
        let (controller, library) = try await pane(folders, host: host, name: name)
        defer { library.releasePasteboardForTesting() }
        #expect(library.detailLinesForTesting().contains(
            "This transcript was made before SoundMargin transcribed calls from the mix, so some words may appear twice."))
        for width: CGFloat in [0, 200, 320, 600] {
            #expect(minimumHeight(controller, width: width) <= Self.detailBudget)
        }
    }
}
