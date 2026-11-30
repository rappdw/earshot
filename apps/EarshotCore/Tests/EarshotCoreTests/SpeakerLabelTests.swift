import Foundation
import Testing
import EarshotCore

struct SpeakerLabelTests {
    @Test func nearIsNameOrYou() {
        #expect(SpeakerLabel.near(userName: "Alex") == "Alex")
        #expect(SpeakerLabel.near(userName: "  Alex\u{3000}") == "Alex")
        #expect(SpeakerLabel.near(userName: "  ") == "YOU")
        #expect(SpeakerLabel.near(userName: "") == "YOU")
        #expect(SpeakerLabel.near(userName: nil) == "YOU")
    }

    @Test func farIsRemoteForCallsAndRoomInPerson() {
        #expect(SpeakerLabel.far(isInPerson: false) == "REMOTE")
        #expect(SpeakerLabel.far(isInPerson: true) == "ROOM")
        #expect(SpeakerLabel.label(for: .far, isInPerson: true, userName: "Alex") == "ROOM")
        #expect(SpeakerLabel.label(for: .near, isInPerson: true, userName: "Alex") == "Alex")
    }

    @Test func missingOrOddModeIsACall() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let none = MeetingFolder(url: dir)
        #expect(none.speakerLabel(for: .far, userName: nil) == "REMOTE")
        for body in ["{not json", "{\"mode\": \"In-Person\"}", "{\"mode\": \"\"}", "[]", "{\"mode\": 3}"] {
            try Data(body.utf8).write(to: dir.appendingPathComponent("meeting.json"))
            #expect(none.speakerLabel(for: .far, userName: nil) == "REMOTE", "\(body)")
        }
        try Data("{\"mode\": \"in-person\"}".utf8).write(to: dir.appendingPathComponent("meeting.json"))
        #expect(none.speakerLabel(for: .far, userName: nil) == "ROOM")
        #expect(none.speakerLabel(for: .near, userName: "Alex") == "Alex")
    }

    @Test func pipelineFixturesUseTheLabels() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for c in try MeetingFixtures.cases("pipeline") {
            let folder = try MeetingFixtures.makeFolder(in: dir, named: c.string("folder_name"), meeting: c["meeting"])
            let results = try MeetingFixtures.pipelineResults(c, folder: folder)
            let speakers = Dictionary(uniqueKeysWithValues: results.map { ($0.channel, $0.speaker) })
            switch c.string("name") {
            case "call": #expect(speakers[.near] == "Alex"); #expect(speakers[.far] == "REMOTE")
            case "in-person": #expect(speakers[.far] == "ROOM"); #expect(speakers[.near] == nil)
            default: break
            }
        }
    }
}
