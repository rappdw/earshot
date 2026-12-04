import Foundation
import Testing
import EarshotCore

struct MacTranscriberMoveTests {
    private struct Taken {
        let folder: MeetingFolder
        let oldKey: String
        let newKey: String
        let transcriber: MacTranscriber
    }

    /// A meeting the user asked to transcribe while earmark is unreachable, so the
    /// request and a held status are in memory.
    private func requestedMeeting(_ h: MacTranscriberHarness, failing: Bool = false) async throws -> Taken {
        let folder = try h.callMeeting(context: "business", title: "Alex sync", profile: "obsbot")
        if failing {
            h.transport.setHandler { _ in JobScript.error(422, "bad") }
        } else {
            h.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        }
        let transcriber = h.transcriber(converter: FakeUploadConverter())
        let key = h.id(folder)
        await transcriber.transcribe(id: key)
        await transcriber.waitForIdle()
        #expect(await transcriber.isRequested(id: key))
        return Taken(folder: folder, oldKey: key, newKey: "personal/" + folder.name, transcriber: transcriber)
    }

    private func relocate(_ h: MacTranscriberHarness, _ t: Taken) throws {
        try FileManager.default.moveItem(at: t.folder.url, to: h.root.appendingPathComponent(t.newKey))
    }

    private func reserveBoth(_ t: Taken) async {
        #expect(await t.transcriber.reserveForDeletion(id: t.oldKey))
        #expect(await t.transcriber.reserveForDeletion(id: t.newKey))
    }

    private func endBoth(_ t: Taken) async {
        await t.transcriber.endReservation(id: t.oldKey)
        await t.transcriber.endReservation(id: t.newKey)
    }

    @Test func requestFollowsMove() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let t = try await requestedMeeting(h)
        await reserveBoth(t)
        try relocate(h, t)
        await t.transcriber.moved(from: t.oldKey, to: t.newKey)
        await endBoth(t)
        #expect(await t.transcriber.isRequested(id: t.newKey))
        #expect(await t.transcriber.isRequested(id: t.oldKey) == false)
    }

    @Test func passDuringMoveKeepsRequest() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let t = try await requestedMeeting(h)
        await reserveBoth(t)
        try relocate(h, t)
        // A pass between the rename and moved(from:to:) sees neither key's old folder.
        await t.transcriber.runPass()
        await t.transcriber.waitForIdle()
        #expect(await t.transcriber.isRequested(id: t.oldKey))
        await t.transcriber.moved(from: t.oldKey, to: t.newKey)
        await endBoth(t)
        #expect(await t.transcriber.isRequested(id: t.newKey))
    }

    @Test func heldStatusFollows() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let t = try await requestedMeeting(h, failing: true)
        #expect(await t.transcriber.items().first?.status != nil)
        await reserveBoth(t)
        try relocate(h, t)
        await t.transcriber.runPass()
        await t.transcriber.moved(from: t.oldKey, to: t.newKey)
        await endBoth(t)
        // A failure is held until the user retries: the pass after the move
        // shows it under the new key and sends nothing.
        let before = h.transport.requests.count
        await t.transcriber.runPass()
        await t.transcriber.waitForIdle()
        #expect(h.transport.requests.count == before)
        let items = await t.transcriber.items()
        #expect(items.map(\.id) == [t.newKey])
        guard case .failed = try #require(items.first).status else {
            Issue.record("expected the held failure under the new key")
            return
        }
    }

    @Test func oldRowGoesNotNeeded() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let t = try await requestedMeeting(h)
        #expect(await t.transcriber.items().map(\.id) == [t.oldKey])
        await reserveBoth(t)
        try relocate(h, t)
        await t.transcriber.moved(from: t.oldKey, to: t.newKey)
        await endBoth(t)
        #expect(h.statuses(of: t.oldKey).last == .notNeeded)
        #expect(await t.transcriber.items().isEmpty)
        await t.transcriber.runPass()
        await t.transcriber.waitForIdle()
        #expect(await t.transcriber.items().map(\.id) == [t.newKey])
    }
}
