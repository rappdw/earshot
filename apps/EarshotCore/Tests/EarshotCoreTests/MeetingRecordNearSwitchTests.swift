import Foundation
import Testing
import EarshotCore

struct MeetingRecordNearSwitchTests {
    private func record() -> MeetingRecord {
        MeetingRecord.newRecording(
            title: "Weekly sync", mode: .call, profile: "mac", farDevice: "System audio",
            nearDevice: "MacBook Air Microphone", sampleRate: 16_000, farChannels: 1, nearChannels: 1,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000), endedAt: nil, durationSeconds: nil,
            stopReason: nil, files: MeetingRecord.Files(farRemote: "far_remote.wav", nearMe: "near_me.wav"),
            timeZone: TimeZone(identifier: "UTC")!)
    }

    @Test func setNearSwitchKeepsKeyOrder() {
        var r = record()
        let before = r.json.keys
        r.setNearSwitch(to: "USB Camera", from: "MacBook Air Microphone", atSeconds: 74)
        #expect(r.json.keys == before + ["near_device_at_start", "near_switch_sec"])
        #expect(r.json["near_device"] == .string("USB Camera"))
        #expect(r.json["near_device_at_start"] == .string("MacBook Air Microphone"))
        #expect(r.json["near_switch_sec"] == .int(74))
        let text = String(decoding: r.encoded(), as: UTF8.self)
        #expect(text.contains("\"near_device\": \"USB Camera\""))
        #expect(text.contains("\"near_switch_sec\": 74"))
    }

    @Test func readers() throws {
        var r = record()
        #expect(r.nearDeviceAtStart == nil)
        #expect(r.nearSwitchSeconds == nil)
        r.setNearSwitch(to: "USB Camera", from: "MacBook Air Microphone", atSeconds: 74)
        #expect(r.nearDevice == "USB Camera")
        #expect(r.nearDeviceAtStart == "MacBook Air Microphone")
        #expect(r.nearSwitchSeconds == 74)
        let again = try MeetingRecord(data: r.encoded())
        #expect(again.nearDeviceAtStart == "MacBook Air Microphone")
        #expect(again.nearSwitchSeconds == 74)
    }

    @Test func noSwitchHasNoNewKeys() {
        let r = record()
        #expect(!r.json.keys.contains("near_device_at_start"))
        #expect(!r.json.keys.contains("near_switch_sec"))
    }

    @Test func firstPreviousIsKept() {
        var r = record()
        r.setNearSwitch(to: "USB Camera", from: "MacBook Air Microphone", atSeconds: 5)
        r.setNearSwitch(to: "Desk Mic", from: "USB Camera", atSeconds: 9)
        #expect(r.nearDeviceAtStart == "MacBook Air Microphone")
        #expect(r.nearDevice == "Desk Mic")
    }

    @Test func otherKeysDoNotMove() throws {
        var r = record()
        r.setEnded(at: Date(timeIntervalSince1970: 1_800_000_100), durationSeconds: 100, stopReason: "manual",
                   timeZone: TimeZone(identifier: "UTC")!)
        let before = r.json.keys
        r.setNearSwitch(to: "USB Camera", from: "X", atSeconds: 1)
        #expect(Array(r.json.keys.prefix(before.count)) == before)
    }
}
