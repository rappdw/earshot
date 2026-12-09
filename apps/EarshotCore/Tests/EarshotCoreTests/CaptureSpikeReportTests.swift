import Testing
import EarshotCore

struct CaptureSpikeReportTests {
    private func file(_ name: String, rate: Double = 16000, channels: Int = 1, format: String = "flac",
                      seconds: Double = 62.3, peak: Double = -12, rms: Double = -38.2) -> CaptureSpikeReport.FileSummary {
        .init(fileName: name, sampleRate: rate, channelCount: channels, formatName: format,
              frames: Int(seconds * rate), level: AudioLevel(rmsDB: rms, peakDB: peak))
    }

    private func alignment(offsets: [Double], problems: [String] = []) -> AlignmentReport {
        let pairs = offsets.enumerated().map { OnsetPair(farSeconds: Double($0.offset) * 2, nearSeconds: Double($0.offset) * 2 + $0.element / 1000) }
        let spread = offsets.isEmpty ? nil : offsets.max()! - offsets.min()!
        return AlignmentReport(farOnsets: pairs.map(\.farSeconds), nearOnsets: pairs.map(\.nearSeconds), pairs: pairs,
                               unpairedFar: 0, nearDurationSeconds: 62.3, farDurationSeconds: 62.3,
                               spreadMs: spread, problems: problems)
    }

    private func goodCall() -> CaptureSpikeReport {
        CaptureSpikeReport(
            mode: .call,
            header: [.init(key: "app", value: "0.1.0 (1)"), .init(key: "macOS", value: "Version 26.0")],
            files: [file("near_me.flac"), file("far_remote.flac", peak: -20, rms: -40)],
            alignment: alignment(offsets: [23.1, 24.0, 23.6, 23.9, 24.2]),
            exclusion: ExclusionReport(testedSeconds: 4.6, farRmsDB: -100, nearRmsDB: -31.9, problems: []),
            diagnostics: [.init(key: "overloads", value: "0")])
    }

    @Test func passingCallRendersResultPass() {
        let r = goodCall()
        #expect(r.passed)
        #expect(r.render().split(separator: "\n").map(String.init) == [
            "SoundMargin capture spike",
            "app: 0.1.0 (1)",
            "macOS: Version 26.0",
            "mode: call",
            "file near_me.flac: 16000 Hz, 1 ch, flac, 62.3 s, peak -12.0 dBFS, rms -38.2 dBFS",
            "file far_remote.flac: 16000 Hz, 1 ch, flac, 62.3 s, peak -20.0 dBFS, rms -40.0 dBFS",
            "alignment: 5 pings paired, 0 unpaired, offsets ms 23.1 24.0 23.6 23.9 24.2, spread 1.1 ms",
            "exclusion: 4.6 s of test tone, far -100.0 dBFS, near -31.9 dBFS",
            "diag overloads: 0",
            "RESULT: PASS",
        ])
    }

    @Test func wrongRateChannelsOrFormatFail() {
        var r = goodCall()
        r.files[0] = file("near_me.flac", rate: 48000, channels: 2, format: "caff")
        #expect(!r.passed)
        let text = r.render()
        #expect(text.contains("RESULT: FAIL"))
        #expect(r.problems.contains("near_me.flac has sample rate 48000 Hz, need 16000 Hz"))
        #expect(r.problems.contains("near_me.flac has 2 channels, need 1"))
        #expect(r.problems.contains("near_me.flac is caff, need flac"))
        #expect(text.contains("problem: near_me.flac has 2 channels, need 1"))
    }

    @Test func silentFileFails() {
        var r = goodCall()
        r.files[1] = file("far_remote.flac", peak: -80, rms: -90)
        #expect(r.problems == ["far_remote.flac is silent (peak -80.0 dBFS)"])
    }

    @Test func missingNearFailsACall() {
        var r = goodCall()
        r.files.removeFirst()
        r.missingFiles = ["near_me.flac"]
        #expect(r.problems == ["near_me.flac is missing"])
        #expect(r.render().contains("missing: near_me.flac"))
    }

    @Test func inPersonNeedsOnlyFar() {
        let r = CaptureSpikeReport(mode: .inPerson, files: [file("far_remote.flac")])
        #expect(r.passed)
        let text = r.render()
        #expect(text.contains("mode: in-person"))
        #expect(!text.contains("clocking:"))
        #expect(!text.contains("alignment:"))
    }

    @Test func callWithoutAlignmentFails() {
        var r = goodCall()
        r.alignment = nil
        #expect(r.problems == ["alignment was not measured"])
    }

    @Test func alignmentProblemsAreIncluded() {
        var r = goodCall()
        r.alignment = alignment(offsets: [], problems: ["found 0 pings on both channels, need at least 3"])
        #expect(r.problems == ["found 0 pings on both channels, need at least 3"])
        #expect(r.render().contains("alignment: 0 pings paired, 0 unpaired, offsets ms none\n"))
    }

    @Test func exclusionProblemsAreIncluded() {
        var r = goodCall()
        r.exclusion = ExclusionReport(testedSeconds: 4.6, farRmsDB: -20, nearRmsDB: nil,
                                      problems: ["far channel heard the app's own test tone at -20.0 dBFS"])
        #expect(!r.passed)
        let text = r.render()
        #expect(text.contains("exclusion: 4.6 s of test tone, far -20.0 dBFS\n"))
        #expect(text.contains("problem: far channel heard the app's own test tone at -20.0 dBFS"))
    }

    @Test func renderHasNoEmDash() {
        var r = goodCall()
        r.files[0] = file("near_me.flac", rate: 8000, peak: -90)
        r.missingFiles = ["x.flac"]
        r.alignment = nil
        #expect(!r.render().contains("\u{2014}"))
        #expect(!goodCall().render().contains("\u{2014}"))
    }

    @Test func exclusionIsCheckedForCallsOnly() {
        #expect(!CaptureSpikeReport.checksExclusion(mode: .inPerson, toneIntervals: [0...5]))
        #expect(!CaptureSpikeReport.checksExclusion(mode: .call, toneIntervals: []))
        #expect(CaptureSpikeReport.checksExclusion(mode: .call, toneIntervals: [0...5]))
    }
}
