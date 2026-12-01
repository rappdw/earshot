import Foundation
import Testing
import EarshotCore

/// A MacRecorder on a temporary staging folder with fakes. Call `cleanUp()` last.
final class MacRecorderHarness: @unchecked Sendable {
    let base: URL
    let staging: MacRecordingStaging
    let meetingsRoot: URL
    let clock = FakeClock()
    let input: FakeMacCaptureInput
    let encoder = FakeFLACEncoder()
    let logs = MemoryLogSink()
    let timeZone = TimeZone(identifier: "UTC")!

    private let lock = NSLock()
    private var requests: [(reason: RecordingStopReason, notice: MacRecordingNotice)] = []
    private var stepHook: (@Sendable (MacRecorderStartStep) -> Void)?

    private(set) var recorder: MacRecorder!

    init(maxDataBytes: Int64 = WAVRecording.maxDataBytes) throws {
        base = try RepoFiles.temporaryDirectory()
        staging = MacRecordingStaging(url: base.appendingPathComponent("Recordings", isDirectory: true))
        meetingsRoot = base.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: meetingsRoot, withIntermediateDirectories: true)
        input = FakeMacCaptureInput(clock: clock)
        recorder = MacRecorder(
            staging: staging, input: input, clock: clock, timeZone: timeZone,
            logger: AppLogger(category: "mac-recording-test", sink: logs),
            maxDataBytes: maxDataBytes,
            onStopRequest: { [unowned self] reason, notice in
                self.lock.withLock { self.requests.append((reason, notice)) }
            },
            onStartStep: { [unowned self] step in
                let hook = self.lock.withLock { self.stepHook }
                hook?(step)
            })
    }

    /// Runs `hook` at each point inside `start` where the staged folder changes.
    func onStartStep(_ hook: @escaping @Sendable (MacRecorderStartStep) -> Void) {
        lock.withLock { stepHook = hook }
    }

    var stopRequests: [(reason: RecordingStopReason, notice: MacRecordingNotice)] { lock.withLock { requests } }

    func request(mode: CaptureMode = .call, title: String = "Weekly sync",
                 destination: RecordingDestination = .context(.business),
                 microphone: MicrophoneChoice = .systemDefault) -> MacRecordingRequest {
        MacRecordingRequest(mode: mode, title: title, destination: destination, microphone: microphone)
    }

    /// 16 kHz Int16 sine through `recorder.append`, in 0.1 s pieces.
    func push(seconds: Double, channel: MeetingChannel) {
        let total = Int((seconds * 16_000).rounded())
        let all = sineSamples(seconds: seconds)
        var offset = 0
        while offset < total {
            let end = min(total, offset + 1_600)
            recorder.append(Array(all[offset..<end]), channel: channel)
            offset = end
        }
    }

    func stagedFolder(_ destination: RecordingDestination = .context(.business)) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: staging.parent(for: destination).path)) ?? []).sorted()
    }

    func folderURL(_ name: String, in destination: RecordingDestination = .context(.business)) -> URL {
        staging.parent(for: destination).appendingPathComponent(name, isDirectory: true)
    }

    func record(at folder: MeetingFolder) throws -> MeetingRecord {
        let read = try folder.readRecord()
        return try #require(read)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: base)
    }
}
