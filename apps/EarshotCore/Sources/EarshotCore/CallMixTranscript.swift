import Foundation

extension TranscriptDocument {
    public static let textOnlyWarning =
        "\(AppName.display) could not analyse the audio, so speakers were labelled from the text alone."

    /// transcript.json of a call sent as a mix (DESIGN 4.2, step 24o): the words
    /// of earmark's `near` segments, labelled by CallLabels. `far` segments only
    /// decide labels and are never shown, except when earmark skipped the mix.
    public static func fromMix(title: String, transcript: EarmarkTranscript, analysis: CallAudioAnalysis,
                               nearSpeaker: String, requestedLanguage: String?,
                               generatedAt: String) -> TranscriptDocument {
        var transcribed: [String] = []
        var skipped = ChannelMap<String>()
        var languages = ChannelMap<String>()
        var durations = ChannelMap<Double>()
        var nearSkipped = false
        var farSkipped = false
        if let channels = transcript.channels {
            for channel in MeetingChannel.allCases {
                guard let report = channels[channel] else { continue }
                let name = channel.rawValue
                if report.status == .skipped {
                    let reason = report.reason.flatMap { $0.isEmpty ? nil : $0 }
                    skipped[name] = reason ?? "no reason given"
                    if channel == .near { nearSkipped = true } else { farSkipped = true }
                } else if channel == .near, analysis.microphoneSilence != nil {
                    continue
                } else {
                    transcribed.append(name)
                    languages[name] = report.language ?? ""
                    if let d = report.durationSeconds { durations[name] = d }
                }
            }
        }
        if let silence = analysis.microphoneSilence { skipped["near"] = silence }

        var mix: [CallLine] = []
        var far: [CallLine] = []
        for s in transcript.segments {
            switch s.channel {
            case "near": mix.append(CallLine(start: s.start, end: s.end, text: s.text))
            case "far": far.append(CallLine(start: s.start, end: s.end, text: s.text))
            default: break
            }
        }

        var warnings = transcript.warnings
        let labelled: [CallLabelledSegment]
        if nearSkipped {
            labelled = CallLabels.forced(mix: far, isYou: false)
        } else if farSkipped {
            labelled = CallLabels.forced(mix: mix, isYou: true)
        } else if analysis.microphoneSilence != nil {
            labelled = CallLabels.forced(mix: mix, isYou: false)
        } else {
            labelled = CallLabels.labelCall(mix: mix, far: far, local: analysis.local)
            if analysis.local == nil { warnings.append(textOnlyWarning) }
        }

        let segments = labelled.map { s in
            TranscriptSegment(speaker: s.isYou ? nearSpeaker : SpeakerLabel.remote,
                              channel: s.isYou ? "near" : "far",
                              start: s.start, end: s.end, text: s.text)
        }
        let language = [requestedLanguage, languages["far"]]
            .compactMap { $0 }.first { !$0.isEmpty } ?? languages.first ?? ""

        return TranscriptDocument(
            title: title, language: language, languages: languages,
            channels: TranscriptChannels(transcribed: transcribed, skipped: skipped, harmonizedDrops: 0,
                                         durations: durations, nearAudio: TranscriptChannels.mixNearAudio),
            warnings: warnings, generatedAt: generatedAt, segments: segments)
    }

    /// channels.nearAudio == TranscriptChannels.mixNearAudio
    public var isFromMix: Bool { channels.nearAudio == TranscriptChannels.mixNearAudio }
}

extension MeetingFolder {
    /// fromMix with this folder's transcriptTitle() and SpeakerLabel.near(userName:).
    public func makeMixCallTranscript(_ transcript: EarmarkTranscript, analysis: CallAudioAnalysis,
                                      userName: String?, requestedLanguage: String?,
                                      generatedAt: String) -> TranscriptDocument {
        TranscriptDocument.fromMix(title: transcriptTitle(), transcript: transcript, analysis: analysis,
                                   nearSpeaker: SpeakerLabel.near(userName: userName),
                                   requestedLanguage: requestedLanguage, generatedAt: generatedAt)
    }
}
