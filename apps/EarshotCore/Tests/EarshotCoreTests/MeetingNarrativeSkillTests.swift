import Foundation
import Testing
import EarshotCore

/// skills/meeting-narrative/SKILL.md tells Claude what the apps write. These
/// tests tie its words to EarshotCore's constants, so a renamed label or file
/// fails here instead of leaving the skill out of date.
struct MeetingNarrativeSkillTests {
    private func skill() throws -> String {
        let url = RepoFiles.repoRoot.appendingPathComponent("skills/meeting-narrative/SKILL.md")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func requireToken(_ token: String, in text: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(text.contains(token), "the skill does not contain \(token)", sourceLocation: sourceLocation)
    }

    @Test func skillIsWhereThePluginLooks() throws {
        let text = try skill()
        let front = text.components(separatedBy: "\n---").first ?? ""
        #expect(text.hasPrefix("---\n"))
        #expect(front.contains("name: meeting-narrative"))
    }

    @Test func namesEverySpeakerLabelTheAppsWrite() throws {
        let text = try skill()
        for label in [SpeakerLabel.you, SpeakerLabel.remote, SpeakerLabel.room, LinkMeeting.speaker] {
            requireToken("`\(label)`", in: text)
        }
    }

    @Test func namesEveryMode() throws {
        let text = try skill()
        for mode in [MeetingMode.call, .inPerson, .link] {
            requireToken("\"\(mode.rawValue)\"", in: text)
        }
    }

    @Test func namesTheRecordingPointer() throws {
        let text = try skill()
        var prefix = RecordingPointer.prefix
        while prefix.hasSuffix(" ") { prefix.removeLast() }
        requireToken("`" + prefix + "`", in: text)
    }

    @Test func namesTheMixMarker() throws {
        // No constant carries the key; the fixture of a call sent as a mix anchors it.
        let url = RepoFiles.fixtures.appendingPathComponent("call-transcript/mix.transcript.json")
        let root = try JSONText.parse(try Data(contentsOf: url))
        let channels = try #require(root.objectValue?["channels"]?.objectValue)
        #expect(channels["near_audio"] != nil)
        requireToken("`near_audio`", in: try skill())
    }

    @Test func namesTheEarlierTranscriptCopies() throws {
        requireToken(MeetingFolder.keptTranscriptBaseName, in: try skill())
    }

    @Test func namesTheContextFolders() throws {
        let text = try skill()
        for context in [MeetingContext.business, .personal] {
            requireToken("`\(context.rawValue)/`", in: text)
        }
    }
}
