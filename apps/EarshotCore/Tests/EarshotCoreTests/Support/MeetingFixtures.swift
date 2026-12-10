import Foundation
import Testing
import EarshotCore

/// Tests/Fixtures/meeting-folder/: hand-written cases.json, and everything else
/// written by the retired command-line tool's Python, frozen since step 25
/// (apps/ci/frozen_fixtures.py).
enum MeetingFixtures {
    static var directory: URL { RepoFiles.fixtures.appendingPathComponent("meeting-folder") }

    static func data(_ relativePath: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(relativePath))
    }

    static func json(_ relativePath: String) throws -> JSONValue {
        try JSONText.parse(try data(relativePath))
    }

    static func cases() throws -> JSONObject {
        guard case .object(let o) = try json("cases.json") else { throw CocoaError(.fileReadCorruptFile) }
        return o
    }

    static func cases(_ key: String) throws -> [JSONObject] {
        try cases().array(key).compactMap(\.objectValue)
    }

    /// Fails with the first differing offset and the fixture path, never the contents.
    static func expect(_ actual: Data, equals relativePath: String,
                       sourceLocation: SourceLocation = #_sourceLocation) throws {
        let expected = try data(relativePath)
        if actual == expected { return }
        var offset = 0
        let a = [UInt8](actual), e = [UInt8](expected)
        while offset < a.count, offset < e.count, a[offset] == e[offset] { offset += 1 }
        Issue.record("bytes differ from \(relativePath) at offset \(offset) (\(a.count) vs \(e.count) bytes)",
                     sourceLocation: sourceLocation)
    }

    static func expect(_ actual: String, equals relativePath: String,
                       sourceLocation: SourceLocation = #_sourceLocation) throws {
        try expect(Data(actual.utf8), equals: relativePath, sourceLocation: sourceLocation)
    }

    /// A new meeting folder named `name` under `parent`, with meeting.json from `meeting` when given.
    static func makeFolder(in parent: URL, named name: String, meeting: JSONValue?) throws -> MeetingFolder {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let meeting {
            try Data(JSONText.pythonDump(meeting).utf8).write(to: url.appendingPathComponent("meeting.json"))
        }
        return MeetingFolder(url: url)
    }

    static func channelMap(_ value: JSONValue?) -> ChannelMap<String> {
        var map = ChannelMap<String>()
        for e in value?.objectValue?.entries ?? [] { if let s = e.value.stringValue { map[e.key] = s } }
        return map
    }

    /// The document write_outputs was given: `meta` and `segments` of a writer case.
    static func writerDocument(_ c: JSONObject, title: String) -> TranscriptDocument {
        let meta = c.object("meta")
        let channels = meta.object("channels")
        var durations = ChannelMap<Double>()
        for e in channels.object("duration_s").entries { durations[e.key] = e.value.numberValue?.doubleValue }
        let segments = c.array("segments").compactMap(\.objectValue).map { s in
            TranscriptSegment(speaker: s.string("speaker"), channel: s["channel"]?.stringValue,
                              start: s["start"]?.numberValue?.doubleValue,
                              end: s["end"]?.numberValue?.doubleValue, text: s.string("text"))
        }
        return TranscriptDocument(
            title: title, language: meta.string("language"),
            languages: channelMap(meta["languages"]),
            channels: TranscriptChannels(
                transcribed: channels.array("transcribed").compactMap(\.stringValue),
                skipped: channelMap(channels["skipped"]),
                harmonizedDrops: channels["harmonized_drops"]?.numberValue?.intValue ?? 0,
                durations: durations),
            warnings: meta.array("warnings").compactMap(\.stringValue),
            generatedAt: meta.string("generated_at"), segments: segments)
    }

    /// The channel answers of a pipeline case, in the case's order.
    static func pipelineResults(_ c: JSONObject, folder: MeetingFolder) throws -> [ChannelResult] {
        var results: [ChannelResult] = []
        let userName = c["my_name"]?.stringValue
        for entry in c.object("channels").entries {
            guard let channel = MeetingChannel(rawValue: entry.key), let o = entry.value.objectValue else { continue }
            let speaker = folder.speakerLabel(for: channel, userName: userName)
            if o.string("status") == "skipped" {
                results.append(ChannelResult(channel: channel, speaker: speaker,
                                             outcome: .skipped(reason: o["error"]?.stringValue)))
            } else {
                let bytes = Data(JSONText.pythonDump(o["transcript"] ?? .null).utf8)
                let transcript = try JSONDecoder().decode(EarmarkTranscript.self, from: bytes)
                results.append(ChannelResult(channel: channel, speaker: speaker,
                                             outcome: .transcribed(transcript, jobLanguage: o["job_language"]?.stringValue)))
            }
        }
        return results
    }
}

extension JSONObject {
    func string(_ key: String) -> String { self[key]?.stringValue ?? "" }
    func object(_ key: String) -> JSONObject { self[key]?.objectValue ?? JSONObject() }
    func array(_ key: String) -> [JSONValue] { self[key]?.arrayValue ?? [] }
}

func utc(_ epoch: Double) -> Date { Date(timeIntervalSince1970: epoch) }
func zone(_ seconds: Int) -> TimeZone { TimeZone(secondsFromGMT: seconds)! }

/// Bytes of a file, for byte-level comparisons.
func fileBytes(_ url: URL) throws -> Data { try Data(contentsOf: url) }

/// Makes a hard link `link` to `url`, so a later check can tell a rename (the link keeps the old bytes) from an overwrite.
func hardLink(_ url: URL, as link: URL) throws {
    try FileManager.default.linkItem(at: url, to: link)
}
