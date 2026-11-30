import Foundation
import Testing
@testable import EarshotMac

@Suite struct CaptureAnalysisTests {
    private let rate = 48_000.0
    private let pingTimes = [1.0, 3.0, 5.0, 7.0, 9.0]

    private func writeCall(nearDelay: Double, into folder: URL) throws {
        let far = SyntheticSignal.pings(at: pingTimes, seconds: 11, rate: rate, amp: 0.5)
        let near = SyntheticSignal.delayed(far, by: nearDelay, rate: rate)
        try ChannelFileWriterTests.write(near, rate: rate, to: folder.appendingPathComponent("near_me.flac"))
        try ChannelFileWriterTests.write(far, rate: rate, to: folder.appendingPathComponent("far_remote.flac"))
    }

    private func analyze(_ folder: URL, isCall: Bool = true) throws -> CaptureAnalysisResult {
        try CaptureAnalysis.analyze(folder: folder, isCall: isCall, clocking: isCall ? "combined" : nil,
                                    toneIntervals: [], header: [("app", "test")], diagnostics: [("overloads", "0")])
    }

    @Test func alignedCallPasses() throws {
        let folder = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeCall(nearDelay: 0.040, into: folder)
        let result = try analyze(folder)
        #expect(result.passed, "problems \(result.problems)\n\(result.reportText)")
        #expect(result.offsetsMs.count == 5, "offsets \(result.offsetsMs)\n\(result.reportText)")
        for offset in result.offsetsMs {
            #expect(abs(offset - 40) <= 2, "offset \(offset) ms, offsets \(result.offsetsMs)")
        }
        #expect(result.reportText.contains("RESULT: PASS"), "\(result.reportText)")
        #expect(result.reportText.contains("diag overloads: 0"))
    }

    @Test func misalignedCallFails() throws {
        let folder = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeCall(nearDelay: 0.250, into: folder)
        let result = try analyze(folder)
        #expect(!result.passed, "\(result.reportText)")
        #expect(result.problems.contains { $0.contains("250") },
                "offsets \(result.offsetsMs), problems \(result.problems)\n\(result.reportText)")
        #expect(result.reportText.contains("RESULT: FAIL"), "\(result.reportText)")
    }

    @Test func inPersonNeedsOnlyFar() throws {
        let folder = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let far = SyntheticSignal.sine(freq: 440, amp: 0.3, seconds: 2, rate: rate)
        try ChannelFileWriterTests.write(far, rate: rate, to: folder.appendingPathComponent("far_remote.flac"))
        let result = try analyze(folder, isCall: false)
        #expect(result.passed, "problems \(result.problems)\n\(result.reportText)")
        #expect(result.offsetsMs.isEmpty, "offsets \(result.offsetsMs)")
    }

    @Test func missingFileIsReported() throws {
        let folder = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let far = SyntheticSignal.sine(freq: 440, amp: 0.3, seconds: 2, rate: rate)
        try ChannelFileWriterTests.write(far, rate: rate, to: folder.appendingPathComponent("far_remote.flac"))
        let result = try analyze(folder)
        #expect(!result.passed, "\(result.reportText)")
        #expect(result.problems.contains("near_me.flac is missing"), "problems \(result.problems)")
        #expect(result.reportText.contains("missing: near_me.flac"), "\(result.reportText)")
    }

    @Test func alignmentCanBeSkipped() throws {
        let folder = try ChannelFileWriterTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeCall(nearDelay: 0.040, into: folder)
        let result = try CaptureAnalysis.analyze(
            folder: folder, isCall: true, clocking: "combined", toneIntervals: [],
            header: [("app", "test")], diagnostics: [("overloads", "0")], measureAlignment: false)
        #expect(result.problems == ["alignment was not measured"], "\(result.problems)\n\(result.reportText)")
        #expect(result.offsetsMs.isEmpty, "offsets \(result.offsetsMs)")
        #expect(result.reportText.contains("problem: alignment was not measured"), "\(result.reportText)")
    }
}
