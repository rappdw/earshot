import EarshotCore
import Foundation

struct CaptureAnalysisResult: Sendable {
    let passed: Bool
    let problems: [String]
    let offsetsMs: [Double]
    let reportText: String
}

/// Reads a capture folder back and builds the report. Everything that decides
/// pass or fail lives in EarshotCore; this only reads files.
enum CaptureAnalysis {
    static func analyze(folder: URL, isCall: Bool, clocking: String?,
                        toneIntervals: [ClosedRange<Double>],
                        header: [(String, String)],
                        diagnostics: [(String, String)],
                        measureAlignment: Bool = true) throws -> CaptureAnalysisResult {
        let mode: CaptureMode = isCall ? .call : .inPerson
        var files: [CaptureSpikeReport.FileSummary] = []
        var missing: [String] = []
        var samples: [MeetingChannel: [Float]] = [:]
        var extraDiagnostics: [CaptureSpikeReport.Line] = []

        for track in CaptureLayout.tracks(for: mode) {
            let url = folder.appendingPathComponent(track.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else {
                missing.append(track.fileName)
                continue
            }
            do {
                let contents = try AudioFileReader.read(url)
                samples[track.channel] = contents.samples
                files.append(CaptureSpikeReport.FileSummary(
                    fileName: track.fileName,
                    sampleRate: contents.sampleRate,
                    channelCount: contents.channelCount,
                    formatName: contents.formatName,
                    frames: contents.samples.count,
                    level: AudioLevel.measure(contents.samples)))
            } catch {
                missing.append(track.fileName)
                extraDiagnostics.append(.init(key: "read error \(track.fileName)",
                                              value: String(describing: type(of: error))))
            }
        }

        var alignment: AlignmentReport?
        if isCall, measureAlignment, let near = samples[.near], let far = samples[.far] {
            alignment = AlignmentProbe.measure(near: near, far: far, sampleRate: CaptureLayout.sampleRate)
        }
        var exclusion: ExclusionReport?
        if !toneIntervals.isEmpty, let far = samples[.far] {
            exclusion = ExclusionCheck.measure(far: far, near: samples[.near], sampleRate: CaptureLayout.sampleRate,
                                               toneIntervals: toneIntervals)
        }

        let report = CaptureSpikeReport(
            mode: mode,
            clocking: isCall ? clocking.flatMap { CaptureClocking(rawValue: $0) } : nil,
            header: header.map { CaptureSpikeReport.Line(key: $0.0, value: $0.1) },
            files: files,
            missingFiles: missing,
            alignment: alignment,
            exclusion: exclusion,
            diagnostics: diagnostics.map { CaptureSpikeReport.Line(key: $0.0, value: $0.1) } + extraDiagnostics)
        return CaptureAnalysisResult(passed: report.passed, problems: report.problems,
                                     offsetsMs: alignment?.pairs.map(\.offsetMs) ?? [],
                                     reportText: report.render())
    }
}
