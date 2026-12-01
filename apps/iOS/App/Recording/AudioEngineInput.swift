import AVFAudio
import EarshotCore
import Foundation

/// A failed audio call. Names the call and carries the system's error code
/// only, never a path or a device name.
struct AudioEngineInputError: Error, CustomStringConvertible {
    let operation: String
    let code: Int

    var description: String { "\(operation) failed with code \(code)" }
}

/// Hands one buffer to a converter's input block, once. The block is
/// @Sendable, so the "already given" state cannot be a captured variable.
private final class OneShotInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}

/// Converts the input's own format to 16 kHz mono Int16. Used from the tap's
/// thread only; the converter keeps state between buffers.
private final class TapConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let inputRate: Double

    init(converter: AVAudioConverter, target: AVAudioFormat, inputRate: Double) {
        self.converter = converter
        self.target = target
        self.inputRate = inputRate
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Int16]? {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return nil }
        let capacity = AVAudioFrameCount((Double(frames) * 16_000 / inputRate).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        let shot = OneShotInput(buffer)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            guard let next = shot.take() else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return next
        }
        guard status != .error, error == nil, output.frameLength > 0,
              let channel = output.int16ChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }
}

/// The iPhone's microphone: AVAudioSession, an AVAudioEngine input tap, and an
/// AVAudioConverter to 16 kHz mono Int16. The tap never calls the recorder
/// directly: samples go to a private serial queue first, so engine.stop()
/// cannot wait on the recorder's lock.
final class AudioEngineInput: RecordingInput, @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "earshot.recording.append")
    private let logger: AppLogger
    private weak var recorder: MeetingRecorder?
    private var engine: AVAudioEngine?
    /// Stopped engines are kept until the recording ends, never released from
    /// a configuration-change handler.
    private var retired: [AVAudioEngine] = []

    init(logger: AppLogger) {
        self.logger = logger
    }

    /// Set after both exist; held weakly.
    func attach(_ recorder: MeetingRecorder) {
        lock.withLock { self.recorder = recorder }
    }

    var deviceName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "iPhone"
    }

    func startCapture() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [])
            try? session.setPrefersNoInterruptionsFromSystemAlerts(true)
            try session.setActive(true)
        } catch {
            let code = (error as NSError).code
            logger.error("audio session failed code \(code)")
            throw AudioEngineInputError(operation: "audio session", code: code)
        }
        if let microphone = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            do {
                try session.setPreferredInput(microphone)
            } catch {
                let code = (error as NSError).code
                logger.error("preferred input failed code \(code)")
            }
        }

        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            logger.error("input format is empty")
            throw AudioEngineInputError(operation: "input format", code: 0)
        }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: format, to: target) else {
            logger.error("converter could not be made")
            throw AudioEngineInputError(operation: "converter", code: 0)
        }
        converter.downmix = true
        let tap = TapConverter(converter: converter, target: target, inputRate: format.sampleRate)

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let samples = tap.convert(buffer) else { return }
            self?.deliver(samples)
        }
        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            // Some graphs need an output before they start. The input is never
            // connected to the mixer, so nothing is monitored.
            _ = newEngine.mainMixerNode
            newEngine.prepare()
            do {
                try newEngine.start()
            } catch {
                inputNode.removeTap(onBus: 0)
                let code = (error as NSError).code
                logger.error("engine start failed code \(code)")
                throw AudioEngineInputError(operation: "engine start", code: code)
            }
        }
        lock.withLock {
            if let old = engine { retired.append(old) }
            engine = newEngine
        }
    }

    func stopCapture() {
        let current = lock.withLock { engine }
        guard let current else { return }
        current.inputNode.removeTap(onBus: 0)
        current.stop()
    }

    func endCapture() {
        stopCapture()
        lock.withLock {
            engine = nil
            retired.removeAll()
        }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            let code = (error as NSError).code
            logger.error("audio session release failed code \(code)")
        }
    }

    private func deliver(_ samples: [Int16]) {
        guard let recorder = lock.withLock({ self.recorder }) else { return }
        queue.async { recorder.append(samples) }
    }
}
