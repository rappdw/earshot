import Foundation
import Testing
import EarshotCore

struct MacTranscriberReservationTests {
    /// Lets the itemChanged callback reach the transcriber it belongs to.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: MacTranscriber?
        var transcriber: MacTranscriber? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    private final class Reservations: @unchecked Sendable {
        private let lock = NSLock()
        private var taken: [Bool] = []
        func add(_ value: Bool) { lock.withLock { taken.append(value) } }
        var all: [Bool] { lock.withLock { taken } }
    }

    @Test func reserveFailsWhileAJobRuns() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.inPersonMeeting()
        try h.save(folder, slot: "far", key: try h.farKey(folder), phase: .waiting)
        let gate = GatedTransport()
        h.overrideTransport = gate
        let transcriber = h.transcriber()
        await transcriber.runPass()
        await gate.waitForRequest()
        let key = h.id(folder)
        let whileRunning = await transcriber.reserveForDeletion(id: key)
        #expect(!whileRunning)
        let other = await transcriber.reserveForDeletion(id: "business/another")
        #expect(other)
        gate.release(with: JobScript.job("failed", error: "bad"))
        await gate.waitForRequest()
        gate.release(with: JobScript.deleted())
        await transcriber.waitForIdle()
        let afterwards = await transcriber.reserveForDeletion(id: key)
        #expect(afterwards)
    }

    @Test func reserveIsIdempotentAndEndIsANoOpWithoutOne() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let transcriber = h.transcriber()
        await transcriber.endReservation(id: "x")
        let first = await transcriber.reserveForDeletion(id: "x")
        let second = await transcriber.reserveForDeletion(id: "x")
        #expect(first)
        #expect(second)
    }

    @Test func passLeavesAReservedMeetingAlone() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let transcriber = h.transcriber()
        let reserved = await transcriber.reserveForDeletion(id: h.id(folder))
        #expect(reserved)
        try h.scriptCallDone()
        await h.settle(transcriber)
        #expect(h.calls.isEmpty)
        #expect(h.statuses(of: folder).isEmpty)
        let items = await transcriber.items()
        #expect(items.isEmpty)
    }

    @Test func passKeepsAReservedMeetingsRow() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        h.transport.setHandler { _ in JobScript.error(422, "bad") }
        let transcriber = h.transcriber()
        await h.settle(transcriber)
        let before = await transcriber.items()
        #expect(before.count == 1)
        let reserved = await transcriber.reserveForDeletion(id: h.id(folder))
        #expect(reserved)
        await h.settle(transcriber)
        let after = await transcriber.items()
        #expect(after == before)
    }

    @Test func endReservationLetsThePassStartIt() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let transcriber = h.transcriber()
        _ = await transcriber.reserveForDeletion(id: h.id(folder))
        await h.settle(transcriber)
        #expect(h.calls.isEmpty)
        await transcriber.endReservation(id: h.id(folder))
        try h.scriptCallDone()
        await h.settle(transcriber)
        #expect(h.calls.contains("POST /v1/calls"))
        #expect(h.statuses(of: folder).last == .done)
    }

    @Test func reserveTakenDuringAnAwaitStopsTheSpawn() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let key = h.id(folder)
        let box = Box()
        let taken = Reservations()
        let transcriber = MacTranscriber(environment: MacTranscriberEnvironment(
            root: { [root = h.root] in root }, stagingDirectory: h.staging, clock: h.clock,
            timeZone: MacTranscriberHarness.utc, logger: AppLogger(category: "test", sink: h.sink),
            makeClient: { [transport = h.transport] in
                EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport)
            },
            settings: { EarshotSettings() },
            notify: { _ in },
            itemChanged: { item in
                // `start` awaits this callback for .uploading, then spawns.
                if item.id == key, item.status == .uploading(percent: nil) {
                    taken.add(await box.transcriber?.reserveForDeletion(id: key) ?? false)
                }
            },
            deletions: h.deletions))
        box.transcriber = transcriber
        try h.scriptCallDone()
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(taken.all == [true])
        #expect(h.calls.isEmpty)
        let working = await transcriber.hasWork
        #expect(!working)
    }

    @Test func reserveTakenDuringAnAwaitStopsTheFinish() async throws {
        let h = try MacTranscriberHarness(); defer { h.cleanup() }
        let folder = try h.callMeeting()
        let key = h.id(folder)
        // A finished transcript with a state still to delete: the pass finishes it.
        try Data(#"{"schema": 1, "segments": []}"#.utf8).write(to: folder.fileURL("transcript.json"))
        try h.save(folder, slot: "call", key: "k", phase: .deleting)
        let box = Box()
        let taken = Reservations()
        let transcriber = MacTranscriber(environment: MacTranscriberEnvironment(
            root: { [root = h.root] in root }, stagingDirectory: h.staging, clock: h.clock,
            timeZone: MacTranscriberHarness.utc, logger: AppLogger(category: "test", sink: h.sink),
            makeClient: { [transport = h.transport] in
                EarmarkClient(endpoint: TestEnv.endpoint, token: TestEnv.token, transport: transport)
            },
            settings: { EarshotSettings() },
            notify: { _ in },
            itemChanged: { item in
                if item.id == key, item.status == .done {
                    taken.add(await box.transcriber?.reserveForDeletion(id: key) ?? false)
                }
            },
            deletions: h.deletions))
        box.transcriber = transcriber
        h.transport.enqueue(JobScript.deleted())
        await transcriber.runPass()
        await transcriber.waitForIdle()
        #expect(taken.all == [true])
        #expect(h.calls.isEmpty)
    }
}
