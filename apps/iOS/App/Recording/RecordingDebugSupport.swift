#if DEBUG
import EarshotCore
import Foundation

/// A RecordingInput with no microphone. Tests deliver a synthetic sine on demand.
final class TestRecordingInput: RecordingInput, @unchecked Sendable {
    let deviceName = "iPhone Microphone"

    func startCapture() throws {}
    func stopCapture() {}
    func endCapture() {}

    /// 440 Hz at half scale, 16 kHz mono, in 0.1 s chunks.
    static func deliver(seconds: Double, to recorder: MeetingRecorder) {
        let total = Int((seconds * 16_000).rounded())
        var written = 0
        while written < total {
            let count = min(1_600, total - written)
            let chunk = (0..<count).map { index -> Int16 in
                let phase = 2 * Double.pi * 440 * Double(written + index) / 16_000
                return Int16(16_384 * sin(phase))
            }
            recorder.append(chunk)
            written += count
        }
    }
}

extension RecorderModel {
    /// A fake input, the real FLACFileEncoder and DeviceFileProtection, in `root`.
    /// `permission` is a MicrophonePermission raw value: granted, denied or undetermined.
    static func forTesting(root: URL, freeBytes: Int64?, permission: String) -> RecorderModel {
        let logger = AppLogger.app("recording")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? DeviceFileProtection.protectFolder(root)
        let fixed = MicrophonePermission(rawValue: permission) ?? .undetermined
        let access = MicrophoneAccess(current: { fixed }, request: {})
        let model = make(root: root, input: TestRecordingInput(), encoder: FLACFileEncoder(),
                         access: access, freeSpace: FreeSpaceReader(source: { freeBytes }),
                         logger: logger)
        return model
    }

    /// Appends `seconds` of sine to the running recording.
    func deliverForTesting(seconds: Double) {
        TestRecordingInput.deliver(seconds: seconds, to: recorder)
    }

    var meetingsRootForTesting: URL { root }
}
#endif
