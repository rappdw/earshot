import Foundation

/// The plain-text result of a capture spike run. It holds no sample data.
public struct CaptureSpikeReport: Sendable, Equatable {
    public struct FileSummary: Sendable, Equatable {
        public var fileName: String
        public var sampleRate: Double
        public var channelCount: Int
        /// "flac", or a 4-char code otherwise.
        public var formatName: String
        public var frames: Int
        /// Over the whole file.
        public var level: AudioLevel

        public init(fileName: String, sampleRate: Double, channelCount: Int, formatName: String,
                    frames: Int, level: AudioLevel) {
            self.fileName = fileName
            self.sampleRate = sampleRate
            self.channelCount = channelCount
            self.formatName = formatName
            self.frames = frames
            self.level = level
        }

        public var durationSeconds: Double { sampleRate > 0 ? Double(frames) / sampleRate : 0 }
    }

    public struct Line: Sendable, Equatable {
        public var key: String
        public var value: String

        public init(key: String, value: String) {
            self.key = key
            self.value = value
        }
    }

    public var mode: CaptureMode
    public var header: [Line]
    public var files: [FileSummary]
    public var missingFiles: [String]
    /// Calls only.
    public var alignment: AlignmentReport?
    /// When a tone was played.
    public var exclusion: ExclusionReport?
    public var diagnostics: [Line]

    public init(mode: CaptureMode, header: [Line] = [], files: [FileSummary] = [],
                missingFiles: [String] = [], alignment: AlignmentReport? = nil,
                exclusion: ExclusionReport? = nil, diagnostics: [Line] = []) {
        self.mode = mode
        self.header = header
        self.files = files
        self.missingFiles = missingFiles
        self.alignment = alignment
        self.exclusion = exclusion
        self.diagnostics = diagnostics
    }

    public static let minFilePeakDB: Double = -40

    /// The tone check applies to calls with at least one tone interval. In person
    /// there is no tap, so the room mic always hears the tone.
    public static func checksExclusion(mode: CaptureMode, toneIntervals: [ClosedRange<Double>]) -> Bool {
        mode == .call && !toneIntervals.isEmpty
    }

    /// Missing files, then per-file format and loudness problems, then alignment
    /// (calls), then exclusion.
    public var problems: [String] {
        var out: [String] = []
        for name in missingFiles { out.append("\(name) is missing") }
        let expectedRate = Double(CaptureLayout.sampleRate)
        for f in files {
            if f.sampleRate != expectedRate {
                out.append("\(f.fileName) has sample rate \(String(format: "%.0f", f.sampleRate)) Hz, need \(CaptureLayout.sampleRate) Hz")
            }
            if f.channelCount != 1 {
                out.append("\(f.fileName) has \(f.channelCount) channels, need 1")
            }
            if f.formatName != CaptureLayout.fileExtension {
                out.append("\(f.fileName) is \(f.formatName), need \(CaptureLayout.fileExtension)")
            }
            if f.level.peakDB < Self.minFilePeakDB {
                out.append("\(f.fileName) is silent (peak \(String(format: "%.1f", f.level.peakDB)) dBFS)")
            }
        }
        if mode == .call {
            if let alignment {
                out.append(contentsOf: alignment.problems)
            } else {
                out.append("alignment was not measured")
            }
        }
        if let exclusion { out.append(contentsOf: exclusion.problems) }
        return out
    }

    public var passed: Bool { problems.isEmpty }

    public func render() -> String {
        var lines: [String] = ["\(AppName.display) capture spike"]
        for h in header { lines.append("\(h.key): \(h.value)") }
        lines.append("mode: \(mode.rawValue)")
        for f in files {
            let rate = String(format: "%.0f", f.sampleRate)
            let seconds = String(format: "%.1f", f.durationSeconds)
            let peak = String(format: "%.1f", f.level.peakDB)
            let rms = String(format: "%.1f", f.level.rmsDB)
            lines.append("file \(f.fileName): \(rate) Hz, \(f.channelCount) ch, \(f.formatName), \(seconds) s, peak \(peak) dBFS, rms \(rms) dBFS")
        }
        for name in missingFiles { lines.append("missing: \(name)") }
        if let a = alignment {
            let offsets = a.pairs.isEmpty
                ? "none"
                : a.pairs.map { String(format: "%.1f", $0.offsetMs) }.joined(separator: " ")
            var line = "alignment: \(a.pairs.count) pings paired, \(a.unpairedFar) unpaired, offsets ms \(offsets)"
            if let spread = a.spreadMs { line += String(format: ", spread %.1f ms", spread) }
            lines.append(line)
        }
        if let e = exclusion {
            var line = String(format: "exclusion: %.1f s of test tone, far %.1f dBFS", e.testedSeconds, e.farRmsDB)
            if let near = e.nearRmsDB { line += String(format: ", near %.1f dBFS", near) }
            lines.append(line)
        }
        for d in diagnostics { lines.append("diag \(d.key): \(d.value)") }
        let all = problems
        lines.append(all.isEmpty ? "RESULT: PASS" : "RESULT: FAIL")
        for p in all { lines.append("problem: \(p)") }
        return lines.joined(separator: "\n")
    }
}
