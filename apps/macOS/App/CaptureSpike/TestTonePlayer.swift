#if DEBUG
import AVFAudio
import EarshotCore
import Foundation
import os

/// Plays a 440 Hz tone at -12 dBFS from the app, to check that the app's own
/// audio is left out of the system-audio tap. The engine runs from `prepare()`
/// and renders zeros while the tone is off, so the app is a Core Audio process
/// before any tap is made.
final class TestTonePlayer: @unchecked Sendable {
    private final class Phase: @unchecked Sendable {
        var value = 0.0
    }

    private let engine = AVAudioEngine()
    private let enabled = OSAllocatedUnfairLock(initialState: false)
    private var node: AVAudioSourceNode?
    private static let logger = AppLogger.app("capture")

    /// Starts the engine, outputting zeros. Returns false if it could not start.
    @discardableResult
    func prepare() -> Bool {
        if node != nil { return engine.isRunning }
        let sampleRate = engine.outputNode.inputFormat(forBus: 0).sampleRate
        guard sampleRate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return false
        }
        let enabled = self.enabled
        let phase = Phase()
        let step = 2 * Double.pi * 440 / sampleRate
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let on = enabled.withLock { $0 }
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                var local = phase.value
                for frame in 0..<Int(frameCount) {
                    data[frame] = on ? Float(0.25 * sin(local)) : 0
                    local += step
                    if local > 2 * Double.pi { local -= 2 * Double.pi }
                }
                phase.value = local
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        node = source
        do {
            try engine.start()
            return true
        } catch {
            Self.logger.error("test tone engine did not start")
            return false
        }
    }

    func setEnabled(_ on: Bool) {
        enabled.withLock { $0 = on }
    }

    func stop() {
        setEnabled(false)
        engine.stop()
        if let node {
            engine.detach(node)
            self.node = nil
        }
    }
}
#endif
