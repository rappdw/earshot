import CoreAudio
import EarshotCore
import Foundation

/// MacCaptureInput over AudioCapture: the chosen microphone on its own device
/// and, for a call, the system-audio tap, delivered to the recorder as 16 kHz
/// mono Int16.
final class MacAudioInput: MacCaptureInput, @unchecked Sendable {
    private let lock = NSLock()
    private var capture: AudioCapture?
    private static let logger = AppLogger.app("recording")

    init() {}

    /// Blocking; may wait on a permission prompt. Never call on the main actor.
    func startCapture(mode: CaptureMode, microphone: MicrophoneChoice,
                      sink: any MacCaptureSink) throws -> MacCaptureDevices {
        let configuration = AudioCapture.Configuration(
            mode: mode, microphone: microphone, output: .sink(sink),
            onInputLost: { source in sink.inputLost(source) })
        let started = AudioCapture(configuration: configuration)
        do {
            try started.start()
        } catch {
            throw Self.startError(for: error)
        }
        lock.withLock { capture = started }
        return MacCaptureDevices(microphone: started.microphoneName,
                                 microphoneNotice: started.microphoneNotice,
                                 microphoneUID: started.microphoneUID)
    }

    /// Reads the HAL now. Held by the caller for one decision only; never logged.
    func audioActivity() -> AudioActivitySnapshot {
        AudioActivitySnapshot(
            processes: CoreAudioHAL.processInputUses(), devices: CoreAudioHAL.allDevices(),
            defaultUID: CoreAudioHAL.defaultInputDevice().flatMap { try? CoreAudioHAL.deviceUID($0) },
            ownPID: Int32(getpid()))
    }

    /// Blocking (see AudioCapture.switchMicrophone). False when not recording.
    func switchMicrophone(to device: AudioDeviceInfo) -> Bool {
        let current = lock.withLock { capture }
        return current?.switchMicrophone(toUID: device.uid) ?? false
    }

    /// Stops the devices; the resampler tails reach the sink before this returns.
    func stopCapture() {
        let current = lock.withLock { () -> AudioCapture? in
            let c = capture
            capture = nil
            return c
        }
        guard let current else { return }
        do {
            let output = try current.stop()
            func count(_ key: String) -> Int {
                Int(output.diagnostics.first { $0.key == key }?.value ?? "") ?? 0
            }
            let overloads = count("overloads")
            let zeroRuns = count("far exact-zero runs over 2 s")
            Self.logger.info("capture ended, overloads \(overloads), far zero runs \(zeroRuns)")
        } catch {
            Self.logger.error("capture stop failed")
        }
    }

    static func startError(for error: Error) -> MacRecordingStartError {
        if let known = error as? MacRecordingStartError { return known }
        guard let capture = error as? AudioCaptureError else { return .couldNotStartCapture(status: 0) }
        switch capture {
        case .microphoneNotAuthorized: return .microphoneDenied
        case .systemAudioNotAuthorized: return .systemAudioDenied
        case .tapCreationFailed(let status), .aggregateCreationFailed(let status),
             .ioProcCreationFailed(let status), .deviceStartFailed(let status):
            return .couldNotStartCapture(status: status)
        default: return .couldNotStartCapture(status: 0)
        }
    }
}
