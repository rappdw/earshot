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

/// The stored default context of a test model: "business", "personal" or nil.
final class DefaultContextBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    init(_ name: String?) { stored = name }

    var name: String? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    var settings: EarshotSettings {
        EarshotSettings(defaultContext: name.flatMap { MeetingContext(rawValue: $0) })
    }
}

extension RecorderModel {
    /// A fake input, the real FLACFileEncoder and DeviceFileProtection, in `root`.
    /// `permission` is a MicrophonePermission raw value: granted, denied or undetermined.
    /// `defaultContext` is the settings' default context ("business", "personal" or nil).
    static func forTesting(root: URL, freeBytes: Int64?, permission: String,
                           defaultContext: String? = "business") -> RecorderModel {
        let logger = AppLogger.app("recording")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? DeviceFileProtection.protectFolder(root)
        let fixed = MicrophonePermission(rawValue: permission) ?? .undetermined
        let access = MicrophoneAccess(current: { fixed }, request: {})
        let box = DefaultContextBox(defaultContext)
        let model = make(root: root, input: TestRecordingInput(), encoder: FLACFileEncoder(),
                         access: access, freeSpace: FreeSpaceReader(source: { freeBytes }),
                         logger: logger, settings: { box.settings })
        model.defaultContextBox = box
        return model
    }

    /// Changes what the model's settings source returns; call refreshContext() to apply.
    func setDefaultContextForTesting(_ name: String?) {
        defaultContextBox?.name = name
    }

    /// Appends `seconds` of sine to the running recording.
    func deliverForTesting(seconds: Double) {
        TestRecordingInput.deliver(seconds: seconds, to: recorder)
    }

    var meetingsRootForTesting: URL { root }

    /// The long-press menu titles of a meeting's row, with " (disabled)" after a
    /// disabled one; [] when there is no such row.
    func rowMenuForTesting(folderName: String, transcriptionInFlight: Bool) -> [String] {
        guard let row = rowForTesting(folderName: folderName) else { return [] }
        return menuItems(for: row, transcriptionInFlight: transcriptionInFlight).map {
            $0.isEnabled ? $0.title : $0.title + " (disabled)"
        }
    }

    func rowForTesting(folderName: String) -> RecordingRow? {
        rows.first { $0.folderName == folderName }
    }
}

/// The record panel as Foundation values, so test code need not name EarshotCore types.
struct PanelSnapshot: Equatable {
    var titles: [String]
    var enabled: [Bool]
    var showsLevel: Bool
}

/// Holds the encode until `release()`, so the model stays in "finishing".
/// `started` yields once, when the encoder is reached.
final class EncodeGate: FLACEncoding, @unchecked Sendable {
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let semaphore = DispatchSemaphore(value: 0)
    private let inner = FLACFileEncoder()

    init() {
        (started, startedContinuation) = AsyncStream<Void>.makeStream()
    }

    /// Lets the encode go on. An extra call is harmless.
    func release() { semaphore.signal() }

    func encodeFLAC(from wav: URL, to destination: URL) throws -> Int64 {
        startedContinuation.yield(())
        semaphore.wait()
        return try inner.encodeFLAC(from: wav, to: destination)
    }
}

extension RecorderModel {
    /// What `panel` shows, as titles, enabled flags and the level bar flag.
    var panelForTesting: PanelSnapshot {
        let value = panel
        return PanelSnapshot(titles: value.items.map { $0.control.title },
                             enabled: value.items.map(\.isEnabled),
                             showsLevel: value.showsLevel)
    }

    /// Like `forTesting` (microphone granted, 10 GB free), but the FLAC encode waits for `gate`.
    static func forTesting(root: URL, gate: EncodeGate,
                           defaultContext: String? = "business") -> RecorderModel {
        let logger = AppLogger.app("recording")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? DeviceFileProtection.protectFolder(root)
        let box = DefaultContextBox(defaultContext)
        let model = make(root: root, input: TestRecordingInput(), encoder: gate,
                         access: MicrophoneAccess(current: { .granted }, request: {}),
                         freeSpace: FreeSpaceReader(source: { 10_000_000_000 }), logger: logger,
                         settings: { box.settings })
        model.defaultContextBox = box
        return model
    }
}
#endif
