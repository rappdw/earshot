import Foundation

/// A channel earmark did not transcribe, as a message the UI can show.
public struct ChannelSkipNotice: Sendable, Equatable {
    public static let callChannelSilent = "The call channel was silent."
    public static let microphoneSilent = "Your microphone was silent."
    public static let channelSkipped = "A channel was skipped."

    /// As stored.
    public let channel: String
    /// As stored; untrusted, show as text.
    public let reason: String

    public init(channel: String, reason: String) {
        self.channel = channel
        self.reason = reason
    }

    /// far gives callChannelSilent, near gives microphoneSilent, anything else channelSkipped.
    public var message: String {
        switch channel {
        case "far": return Self.callChannelSilent
        case "near": return Self.microphoneSilent
        default: return Self.channelSkipped
        }
    }
}

extension TranscriptDocument {
    /// transcript.json from a call's merged answer (DESIGN 4.2). `nearSpeaker`
    /// labels the near channel; the far channel is always REMOTE.
    public static func fromCall(title: String, transcript: EarmarkTranscript,
                                nearSpeaker: String, requestedLanguage: String?,
                                generatedAt: String) -> TranscriptDocument {
        var segments: [TranscriptSegment] = []
        for s in transcript.segments {
            let speaker: String
            switch s.channel {
            case "near": speaker = nearSpeaker
            case "far": speaker = SpeakerLabel.remote
            default: speaker = "?"
            }
            segments.append(TranscriptSegment(speaker: speaker, channel: s.channel,
                                              start: s.start, end: s.end,
                                              text: PythonText.strip(s.text)))
        }
        let sorted = segments.enumerated().sorted { a, b in
            let ka = a.element.start ?? 0.0, kb = b.element.start ?? 0.0
            return ka != kb ? ka < kb : a.offset < b.offset
        }.map(\.element)

        var transcribed: [String] = []
        var skipped = ChannelMap<String>()
        var languages = ChannelMap<String>()
        var durations = ChannelMap<Double>()
        if let channels = transcript.channels {
            for channel in MeetingChannel.allCases {
                guard let report = channels[channel] else { continue }
                let name = channel.rawValue
                if report.status == .skipped {
                    let reason = report.reason.flatMap { $0.isEmpty ? nil : $0 }
                    skipped[name] = reason ?? "no reason given"
                } else {
                    transcribed.append(name)
                    languages[name] = report.language ?? ""
                    if let d = report.durationSeconds { durations[name] = d }
                }
            }
        }

        let language = [requestedLanguage, languages["far"]]
            .compactMap { $0 }.first { !$0.isEmpty } ?? languages.first ?? ""

        return TranscriptDocument(
            title: title, language: language, languages: languages,
            channels: TranscriptChannels(transcribed: transcribed, skipped: skipped,
                                         harmonizedDrops: max(0, transcript.harmonize?.dropped ?? 0),
                                         durations: durations),
            warnings: transcript.warnings, generatedAt: generatedAt, segments: sorted)
    }

    /// One notice per entry of channels.skipped, in that order. Works on any
    /// transcript.json, the CLI's included.
    public var channelSkipNotices: [ChannelSkipNotice] {
        channels.skipped.entries.map { ChannelSkipNotice(channel: $0.channel, reason: $0.value) }
    }
}

extension MeetingFolder {
    /// fromCall with this folder's title and the user's label for near. far is
    /// REMOTE whatever meeting.json's mode says.
    public func makeCallTranscript(_ transcript: EarmarkTranscript, userName: String?,
                                   requestedLanguage: String?, generatedAt: String) -> TranscriptDocument {
        TranscriptDocument.fromCall(title: transcriptTitle(), transcript: transcript,
                                    nearSpeaker: SpeakerLabel.near(userName: userName),
                                    requestedLanguage: requestedLanguage, generatedAt: generatedAt)
    }
}
