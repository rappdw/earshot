import Foundation

/// A small ordered map keyed by channel name ("near", "far", or whatever an older file has).
public struct ChannelMap<Value: Sendable & Equatable>: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let channel: String
        public var value: Value
    }

    public private(set) var entries: [Entry]

    public init(_ pairs: [(String, Value)] = []) {
        entries = []
        for (channel, value) in pairs { self[channel] = value }
    }

    /// set replaces an existing channel in place and appends a new one.
    public subscript(channel: String) -> Value? {
        get { entries.first { $0.channel.unicodeScalars.elementsEqual(channel.unicodeScalars) }?.value }
        set {
            guard let newValue else { return }
            if let i = entries.firstIndex(where: { $0.channel.unicodeScalars.elementsEqual(channel.unicodeScalars) }) {
                entries[i].value = newValue
            } else {
                entries.append(Entry(channel: channel, value: newValue))
            }
        }
    }

    public var isEmpty: Bool { entries.isEmpty }
    public var first: Value? { entries.first?.value }
}

public struct TranscriptSegment: Sendable, Equatable {
    public var speaker: String
    public var channel: String?
    public var start: Double?
    public var end: Double?
    public var text: String

    public init(speaker: String, channel: String?, start: Double?, end: Double?, text: String) {
        self.speaker = speaker
        self.channel = channel
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct TranscriptChannels: Sendable, Equatable {
    public var transcribed: [String]
    public var skipped: ChannelMap<String>
    public var harmonizedDrops: Int
    /// "duration_s"
    public var durations: ChannelMap<Double>
    /// "near_audio": "mix" when the near channel earmark heard was the mix of the
    /// two call channels (step 24o); nil on every other transcript.
    public var nearAudio: String?

    public static let mixNearAudio = "mix"

    public init(transcribed: [String] = [], skipped: ChannelMap<String> = ChannelMap(),
                harmonizedDrops: Int = 0, durations: ChannelMap<Double> = ChannelMap(),
                nearAudio: String? = nil) {
        self.transcribed = transcribed
        self.skipped = skipped
        self.harmonizedDrops = harmonizedDrops
        self.durations = durations
        self.nearAudio = nearAudio
    }
}

/// What one channel's earmark job gave.
public struct ChannelResult: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// `jobLanguage` is the job view's language, used when the transcript has none.
        case transcribed(EarmarkTranscript, jobLanguage: String?)
        /// earmark answered status "skipped"; `reason` is the job's error text.
        case skipped(reason: String?)
    }

    public let channel: MeetingChannel
    public let speaker: String
    public let outcome: Outcome

    public init(channel: MeetingChannel, speaker: String, outcome: Outcome) {
        self.channel = channel
        self.speaker = speaker
        self.outcome = outcome
    }
}

/// transcript.json, schema 1.
public struct TranscriptDocument: Sendable, Equatable {
    public static let schemaVersion = 1

    /// As read; always written as 1.
    public var schema: Int?
    public var title: String
    /// "earmark"
    public var backend: String
    /// Always nil from the apps.
    public var model: String?
    public var language: String
    public var languages: ChannelMap<String>
    public var channels: TranscriptChannels
    public var warnings: [String]
    public var generatedAt: String
    public var segments: [TranscriptSegment]

    public init(title: String, model: String? = nil, language: String,
                languages: ChannelMap<String>, channels: TranscriptChannels,
                warnings: [String], generatedAt: String, segments: [TranscriptSegment]) {
        self.schema = Self.schemaVersion
        self.title = title
        self.backend = "earmark"
        self.model = model
        self.language = language
        self.languages = languages
        self.channels = channels
        self.warnings = warnings
        self.generatedAt = generatedAt
        self.segments = segments
    }

    // MARK: Reading

    /// Lenient read of any transcript.json the CLI or the apps wrote (older
    /// ones included). Throws JSONParseError, or MeetingFolderError.unreadable
    /// when the top level is not an object or "segments" is present and not an array.
    public init(data: Data) throws {
        guard case .object(let top) = try JSONText.parse(data) else {
            throw MeetingFolderError.unreadable(file: MeetingFolder.transcriptJSONFileName,
                                                reason: "the top level is not an object")
        }
        var segments: [TranscriptSegment] = []
        if let value = top["segments"] {
            guard case .array(let items) = value else {
                throw MeetingFolderError.unreadable(file: MeetingFolder.transcriptJSONFileName,
                                                    reason: "segments is not an array")
            }
            for item in items {
                guard case .object(let o) = item else { continue }
                segments.append(TranscriptSegment(
                    speaker: o["speaker"]?.stringValue ?? "?",
                    channel: o["channel"]?.stringValue,
                    start: o["start"]?.numberValue?.doubleValue,
                    end: o["end"]?.numberValue?.doubleValue,
                    text: o["text"]?.stringValue ?? ""))
            }
        }
        func stringMap(_ value: JSONValue?) -> ChannelMap<String> {
            var map = ChannelMap<String>()
            for e in value?.objectValue?.entries ?? [] { if let s = e.value.stringValue { map[e.key] = s } }
            return map
        }
        var durations = ChannelMap<Double>()
        let channelsObject = top["channels"]?.objectValue
        for e in channelsObject?["duration_s"]?.objectValue?.entries ?? [] {
            if let n = e.value.numberValue { durations[e.key] = n.doubleValue }
        }
        self.schema = top["schema"]?.numberValue?.intValue
        self.title = top["title"]?.stringValue ?? ""
        self.backend = top["backend"]?.stringValue ?? "earmark"
        self.model = top["model"]?.stringValue
        self.language = top["language"]?.stringValue ?? ""
        self.languages = stringMap(top["languages"])
        self.channels = TranscriptChannels(
            transcribed: (channelsObject?["transcribed"]?.arrayValue ?? []).compactMap(\.stringValue),
            skipped: stringMap(channelsObject?["skipped"]),
            harmonizedDrops: channelsObject?["harmonized_drops"]?.numberValue?.intValue ?? 0,
            durations: durations,
            nearAudio: channelsObject?["near_audio"]?.stringValue)
        self.warnings = (top["warnings"]?.arrayValue ?? []).compactMap(\.stringValue)
        self.generatedAt = top["generated_at"]?.stringValue ?? ""
        self.segments = segments
    }

    // MARK: Writing

    /// The bytes write_outputs puts in transcript.json, as a String.
    public func jsonText() -> String {
        func stringObject(_ map: ChannelMap<String>) -> JSONValue {
            .object(JSONObject(map.entries.map { ($0.channel, JSONValue.string($0.value)) }))
        }
        var channelPairs: [(String, JSONValue)] = [
            ("transcribed", .array(channels.transcribed.map(JSONValue.string))),
            ("skipped", stringObject(channels.skipped)),
            ("harmonized_drops", .int(channels.harmonizedDrops)),
            ("duration_s", .object(JSONObject(channels.durations.entries.map { ($0.channel, JSONValue.double($0.value)) }))),
        ]
        if let nearAudio = channels.nearAudio { channelPairs.append(("near_audio", .string(nearAudio))) }
        let channelsObject = JSONObject(channelPairs)
        let segmentValues: [JSONValue] = segments.map { s in
            .object(JSONObject([
                ("speaker", .string(s.speaker)),
                ("channel", .optional(s.channel)),
                ("start", .optional(s.start)),
                ("end", .optional(s.end)),
                ("text", .string(s.text)),
                ("words", .null),
            ]))
        }
        let top = JSONObject([
            ("schema", .int(Self.schemaVersion)),
            ("title", .string(title)),
            ("backend", .string(backend)),
            ("model", .optional(model)),
            ("language", .string(language)),
            ("languages", stringObject(languages)),
            ("channels", .object(channelsObject)),
            ("warnings", .array(warnings.map(JSONValue.string))),
            ("generated_at", .string(generatedAt)),
            ("segments", .array(segmentValues)),
        ])
        return JSONText.pythonDump(.object(top), indent: 2)
    }

    /// The text write_outputs puts in transcript.md. `folderName` is the heading
    /// when the title is empty.
    public func markdown(folderName: String) -> String {
        var out = "# Transcript - \(title.isEmpty ? folderName : title)\n\n"
        out += "_earmark - lang \(language.isEmpty ? "?" : language) - generated \(generatedAt)_\n\n"
        for segment in segments where !segment.text.isEmpty {
            out += "**[\(Self.timestamp(segment.start))] \(segment.speaker):** \(segment.text)\n\n"
        }
        return out
    }

    /// fmt_ts: "HH:MM:SS"; nil, NaN, infinities and values past Int's range give "00:00:00".
    public static func timestamp(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "00:00:00" }
        let truncated = seconds.rounded(.towardZero)
        guard abs(truncated) < 1e18 else { return "00:00:00" }
        let total = Int(truncated)
        // Python's divmod floors, so a negative total gives a negative hour.
        var hours = total / 3600
        var rest = total % 3600
        if rest < 0 { rest += 3600; hours -= 1 }
        let minutes = rest / 60
        let secs = rest % 60
        return "\(PythonText.pad(hours)):\(PythonText.pad(minutes)):\(PythonText.pad(secs))"
    }

    // MARK: Assembly

    /// run() of the retired command-line tool without harmonization (earmark does that).
    public static func assemble(title: String, results: [ChannelResult],
                                localSkips: ChannelMap<String> = ChannelMap(),
                                requestedLanguage: String?, harmonizedDrops: Int = 0,
                                generatedAt: String) -> TranscriptDocument {
        // near before far, whatever order the caller passed; stable within a channel
        let order = MeetingChannel.allCases
        let ordered = results.enumerated().sorted { a, b in
            let ra = order.firstIndex(of: a.element.channel) ?? 0
            let rb = order.firstIndex(of: b.element.channel) ?? 0
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)

        var segments: [TranscriptSegment] = []
        var languages = ChannelMap<String>()
        var durations = ChannelMap<Double>()
        var warnings: [String] = []
        for result in ordered {
            let channel = result.channel.rawValue
            switch result.outcome {
            case .skipped(let reason):
                let why = reason.flatMap { $0.isEmpty ? nil : $0 } ?? "no reason given"
                warnings.append("\(channel): earmark skipped the job (\(why))")
            case .transcribed(let transcript, let jobLanguage):
                for s in transcript.segments {
                    segments.append(TranscriptSegment(speaker: result.speaker, channel: channel,
                                                      start: s.start, end: s.end,
                                                      text: PythonText.strip(s.text)))
                }
                languages[channel] = [transcript.language, jobLanguage]
                    .compactMap { $0 }.first { !$0.isEmpty } ?? ""
                if let d = transcript.durationSeconds { durations[channel] = d }
                warnings.append(contentsOf: transcript.warnings.map { "\(channel): \($0)" })
            }
        }

        let detected = [requestedLanguage, languages["far"]]
            .compactMap { $0 }.first { !$0.isEmpty } ?? languages.first ?? ""
        let sorted = segments.enumerated().sorted { a, b in
            let ka = a.element.start ?? 0.0, kb = b.element.start ?? 0.0
            return ka != kb ? ka < kb : a.offset < b.offset
        }.map(\.element)

        return TranscriptDocument(
            title: title, language: detected, languages: languages,
            channels: TranscriptChannels(transcribed: ordered.map { $0.channel.rawValue },
                                         skipped: localSkips, harmonizedDrops: harmonizedDrops,
                                         durations: durations),
            warnings: warnings, generatedAt: generatedAt, segments: sorted)
    }
}
