import Foundation
import Testing
import EarshotCore

/// Int16 samples at 16 kHz, amplitude 16384 unless given.
func sineSamples(seconds: Double, amplitude: Double = 16384, frequency: Double = 440) -> [Int16] {
    let count = Int((seconds * 16_000).rounded())
    return (0..<count).map { Int16(amplitude * sin(2 * Double.pi * frequency * Double($0) / 16_000)) }
}

/// A MeetingRecorder on a temporary root with fakes. Call `cleanUp()` last.
final class RecorderHarness: @unchecked Sendable {
    let root: URL
    let input = FakeRecordingInput()
    let encoder = FakeFLACEncoder()
    let clock = FakeClock()
    let logs = MemoryLogSink()
    let timeZone = TimeZone(identifier: "UTC")!

    private let lock = NSLock()
    private var free: Int64? = 10_000_000_000
    private var protectedCalls: [(url: URL, names: [String])] = []
    private var stopReasons: [RecordingStopReason] = []

    private(set) var recorder: MeetingRecorder!

    init(maxDataBytes: Int64 = WAVRecording.maxDataBytes) throws {
        root = try RepoFiles.temporaryDirectory().appendingPathComponent("Meetings", isDirectory: true)
        recorder = MeetingRecorder(
            root: root, input: input, clock: clock, timeZone: timeZone,
            availableBytes: { [unowned self] in self.lock.withLock { self.free } },
            protectFolder: { [unowned self] url in
                let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
                self.lock.withLock { self.protectedCalls.append((url, names)) }
            },
            logger: AppLogger(category: "recording-test", sink: logs),
            maxDataBytes: maxDataBytes,
            onStopRequest: { [unowned self] reason in self.lock.withLock { self.stopReasons.append(reason) } })
    }

    func setFree(_ bytes: Int64?) { lock.withLock { free = bytes } }
    var protections: [(url: URL, names: [String])] { lock.withLock { protectedCalls } }
    var stopRequests: [RecordingStopReason] { lock.withLock { stopReasons } }

    /// The folders directly under the root.
    var folders: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    }

    func folderURL(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }

    func record(in name: String) throws -> MeetingRecord {
        try #require(try MeetingFolder(url: folderURL(name)).readRecord())
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }
}
