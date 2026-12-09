import Foundation
import Testing
import EarshotCore

struct MacMeetingMoveLayoutTests {
    private let businessID = ContextLayoutIDs.business
    private let personalID = ContextLayoutIDs.personal
    private let name = "2026-11-28_090000_weekly-sync"

    private func mover(_ h: MacTranscriberHarness, _ layout: MeetingsLayout,
                       script: RenameScript? = nil) -> MacMeetingMover {
        h.layoutOverride = layout
        let transcriber = h.transcriber()
        let summarizer = h.macSummarizer(log: MacSummaryLog(), layout: layout)
        let step: @Sendable (String, String) -> Int32
        if let script {
            step = { script.run($0, $1) }
        } else {
            step = { rename($0, $1) }
        }
        return MacMeetingMover(layout: layout, staging: h.macStaging, timeZone: MacTranscriberHarness.utc,
                               clock: h.clock, transcriber: transcriber, summarizer: summarizer,
                               renameItem: step)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: Destinations

    @Test func movesToTheChosenCurrentFolder() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let layout = h.layout(business: h.chosen(businessID, work))
        let folder = try h.namedCall(name, in: h.root, title: "Sync")
        let m = mover(h, layout)
        let moved = try await m.move(key: name, to: .context(.business))
        #expect(moved == MacMeetingMoved(oldKey: name, newKey: "business@\(businessID)/\(name)", recordUpdated: true))
        #expect(!exists(folder.url))
        let there = work.appendingPathComponent(name, isDirectory: true)
        #expect(exists(there.appendingPathComponent("far_remote.flac")))
        #expect(try MeetingFolder(url: there).readRecord()?.context == .business)
        #expect(MacMeetingsLocation.folder(key: moved.newKey, in: layout)?.url.standardizedFileURL == there.standardizedFileURL)
        #expect(!exists(h.root.appendingPathComponent("business").appendingPathComponent(name)))
    }

    @Test func earlierFolderMeetingMovesToItsOwnContextsCurrent() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let layout = h.layout(business: h.chosen(businessID, work))
        let standard = h.root.appendingPathComponent("business", isDirectory: true)
        try h.namedCall(name, in: standard)
        let m = mover(h, layout)
        let oldKey = "business/\(name)"
        #expect(m.refusal(key: oldKey, to: .context(.business)) == nil)
        let moved = try await m.move(key: oldKey, to: .context(.business))
        #expect(moved.newKey == "business@\(businessID)/\(name)")
        #expect(!exists(standard.appendingPathComponent(name)))
        #expect(exists(work.appendingPathComponent(name)))
    }

    @Test func alreadyThereMeansTheCurrentLocation() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let layout = h.layout(business: h.chosen(businessID, work))
        try h.namedCall(name, in: work)
        try h.namedCall("2026-11-28_100000_std", in: h.root.appendingPathComponent("business"))
        try h.namedCall("2026-11-28_110000_top", in: h.root)
        let m = mover(h, layout)
        #expect(m.refusal(key: "business@\(businessID)/\(name)", to: .context(.business)) == .alreadyThere)
        #expect(m.refusal(key: "business/2026-11-28_100000_std", to: .context(.business)) == nil)
        #expect(m.refusal(key: "2026-11-28_110000_top", to: .meetingsFolder) == .alreadyThere)
        // On the standard layout it is the old rule.
        let plain = mover(h, .standard(h.root))
        #expect(plain.refusal(key: "business/2026-11-28_100000_std", to: .context(.business)) == .alreadyThere)
        let report = await m.move(keys: ["business@\(businessID)/\(name)"], to: .context(.business))
        #expect(report.unchanged == ["business@\(businessID)/\(name)"])
        #expect(report.moved.isEmpty)
    }

    @Test func standardDestinationFolderIsStillCreated() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        try FileManager.default.removeItem(at: h.root.appendingPathComponent("personal"))
        try h.namedCall(name, in: h.root)
        let m = mover(h, .standard(h.root))
        let moved = try await m.move(key: name, to: .context(.personal))
        #expect(moved.newKey == "personal/\(name)")
        #expect(exists(h.root.appendingPathComponent("personal/\(name)")))
    }

    // MARK: The one rename

    @Test func moveIsOneRename() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let layout = h.layout(business: h.chosen(businessID, work))
        try h.namedCall(name, in: h.root)
        let script = RenameScript()
        _ = try await mover(h, layout, script: script).move(key: name, to: .context(.business))
        #expect(script.calls.count == 1)
        #expect(script.calls.first?.from == h.root.appendingPathComponent(name).path)
        #expect(script.calls.first?.to == work.appendingPathComponent(name).path)
    }

    @Test func otherVolumeIsRefusedWithTheDiskMessage() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Drive")
        let layout = h.layout(business: h.chosen(businessID, work))
        let folder = try h.namedCall(name, in: h.root)
        let before = h.tree()
        let script = RenameScript([.fail(EXDEV)])
        let m = mover(h, layout, script: script)
        await #expect(throws: MacMeetingMoveError.otherVolume) { try await m.move(key: name, to: .context(.business)) }
        #expect(MacMeetingMoveError.otherVolume.message
                == "That folder is on another disk, so SoundMargin cannot move the meeting there safely. Nothing was changed.")
        #expect(script.calls.count == 1)
        #expect(exists(folder.url))
        #expect(h.tree() == before)
        #expect(!exists(work.appendingPathComponent(name)))
        let report = await mover(h, layout, script: RenameScript([.fail(EXDEV)])).move(keys: [name], to: .context(.business))
        #expect(report.message == MacMeetingMoveError.otherVolume.message)
    }

    // MARK: Unavailable destinations

    @Test func destinationUnavailableRefusesTheMove() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let layout = h.layout(business: h.chosen(businessID, nil))
        let folder = try h.namedCall(name, in: h.root)
        let script = RenameScript()
        let m = mover(h, layout, script: script)
        #expect(m.destinationRefusal(.context(.business)) == .destinationUnavailable)
        #expect(m.destinationRefusal(.context(.personal)) == nil)
        #expect(m.destinationRefusal(.meetingsFolder) == nil)
        #expect(m.refusal(key: name, to: .context(.business)) == .destinationUnavailable)
        await #expect(throws: MacMeetingMoveError.destinationUnavailable) {
            try await m.move(key: name, to: .context(.business))
        }
        #expect(script.calls.isEmpty)
        #expect(exists(folder.url))
        // A missing key is still notFound, and the other context keeps working.
        #expect(m.refusal(key: "nothing", to: .context(.business)) == .notFound)
        let moved = try await m.move(key: name, to: .context(.personal))
        #expect(moved.newKey == "personal/\(name)")
        let report = await mover(h, layout).move(keys: ["nothing", moved.newKey], to: .context(.business))
        #expect(report.refused.map(\.error) == [.notFound, .destinationUnavailable])
    }

    @Test func chosenDestinationIsNeverCreated() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let gone = h.dir.appendingPathComponent("Unplugged/Meetings", isDirectory: true)
        let layout = h.layout(business: h.chosen(businessID, gone))
        let folder = try h.namedCall(name, in: h.root)
        let m = mover(h, layout)
        // The folder had a URL when the layout was made, and is missing by the time of the move.
        await #expect(throws: MacMeetingMoveError.destinationUnavailable) {
            try await m.move(key: name, to: .context(.business))
        }
        #expect(!exists(h.dir.appendingPathComponent("Unplugged")))
        #expect(exists(folder.url))
    }

    // MARK: Same names

    @Test func movingOneOfTwoSameNamedReportsNameTaken() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let work = try h.chosenFolder("Work")
        let layout = h.layout(business: h.chosen(businessID, work))
        let earlier = try h.namedCall(name, in: h.root.appendingPathComponent("business"))
        let current = try h.namedCall(name, in: work)
        let before = h.tree()
        let m = mover(h, layout)
        #expect(m.refusal(key: "business/\(name)", to: .context(.business)) == .nameTaken)
        await #expect(throws: MacMeetingMoveError.nameTaken) {
            try await m.move(key: "business/\(name)", to: .context(.business))
        }
        #expect(h.tree() == before)
        #expect(exists(earlier.url))
        #expect(exists(current.url))
    }

    // MARK: The menu

    @Test func earlierFolderMeetingHasItsContextEnabled() {
        let root = URL(fileURLWithPath: "/m", isDirectory: true)
        let layout = MeetingsLayout(meetingsFolder: root, contexts: [
            ContextFolders(context: .business, current: .chosen(ChosenFolder(id: businessID, url: root, displayPath: "x")))])
        func enabled(_ keys: [String], _ layout: MeetingsLayout) -> [String: Bool] {
            Dictionary(uniqueKeysWithValues: MeetingMoveMenu.choices(forKeys: keys, layout: layout).map { ($0.id, $0.isEnabled) })
        }
        // In the standard business folder, which is earlier now: Business is enabled.
        #expect(enabled(["business/x"], layout) == ["business": true, "personal": true, "root": true])
        // In the current business folder: Business is disabled.
        #expect(enabled(["business@\(businessID)/x"], layout) == ["business": false, "personal": true, "root": true])
        #expect(enabled(["business@\(businessID)/x", "business/y"], layout)["business"] == true)
        #expect(enabled(["x"], layout) == ["business": true, "personal": true, "root": false])
        #expect(enabled([], layout) == ["business": false, "personal": false, "root": false])
        #expect(enabled(["../x"], layout) == ["business": false, "personal": false, "root": false])
        // The standard layout gives what the keys-only form gives.
        let standard = MeetingsLayout.standard(root)
        for keys in [["business/x"], ["personal/x", "business/y"], ["x"], []] {
            #expect(MeetingMoveMenu.choices(forKeys: keys, layout: standard) == MeetingMoveMenu.choices(forKeys: keys))
        }
    }
}
