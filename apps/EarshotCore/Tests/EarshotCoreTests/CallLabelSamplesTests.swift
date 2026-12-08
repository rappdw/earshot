import Foundation
import Testing
import EarshotCore

/// Opt-in check on real call recordings kept outside the repository. Runs only
/// when EARSHOT_LABEL_SAMPLES names a folder holding, per call, near_me.wav,
/// far_remote.wav (16 kHz mono 16-bit) and answer.json (earmark's segments).
/// Prints counts and times only, never any words. A release build is much
/// faster: swift test -c release --filter CallLabelSamplesTests.
struct CallLabelSamplesTests {
    private struct Answer: Decodable {
        struct Segment: Decodable {
            let channel: String?
            let start: Double?
            let end: Double?
            let text: String?
        }
        let segments: [Segment]
    }

    private static func stamp(_ t: Double) -> String {
        let total = Int(max(t, 0))
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "\(pad(total / 3600)):\(pad(total % 3600 / 60)):\(pad(total % 60))"
    }

    @Test func samples() throws {
        guard let root = ProcessInfo.processInfo.environment["EARSHOT_LABEL_SAMPLES"], !root.isEmpty else { return }
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: root).sorted()
        for name in names {
            let folder = rootURL.appendingPathComponent(name, isDirectory: true)
            let answerURL = folder.appendingPathComponent("answer.json")
            guard FileManager.default.fileExists(atPath: answerURL.path) else { continue }
            let analysis = CallAudioAnalysis.analyse(
                microphone: folder.appendingPathComponent("near_me.wav"),
                callAudio: folder.appendingPathComponent("far_remote.wav"), reader: WAVTestReader())
            let answer = try JSONDecoder().decode(Answer.self, from: Data(contentsOf: answerURL))
            func lines(_ channel: String) -> [CallLine] {
                answer.segments.filter { $0.channel == channel && $0.start != nil }.map {
                    CallLine(start: $0.start ?? 0, end: $0.end ?? ($0.start ?? 0), text: $0.text ?? "")
                }
            }
            let out = CallLabels.labelCall(mix: lines("near"), far: lines("far"), local: analysis.local)
            let you = out.filter(\.isYou).map { (Self.stamp($0.start), CallLabels.tokens($0.text).count) }
            let words = out.reduce(0) { $0 + CallLabels.tokens($1.text).count }
            let evidence: String
            if let local = analysis.local {
                evidence = String(format: "%.1f s", Double(local.frames.filter { $0 }.count) * LocalEvidence.frameSeconds)
            } else {
                evidence = "none"
            }
            print("\(name): mix words \(words), YOU words \(you.reduce(0) { $0 + $1.1 }) in \(you.count) runs, "
                  + "local evidence \(evidence)")
            print("  YOU runs: [" + you.map { "('\($0.0)', \($0.1))" }.joined(separator: ", ") + "]")
        }
    }
}
