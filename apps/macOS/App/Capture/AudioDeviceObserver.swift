import CoreAudio
import Dispatch
import EarshotCore
import Foundation

/// Calls `onChange` on the main actor when the device list, the default input or
/// the default output changes. Nothing else. Registered only while the Capture
/// Spike window or the Settings microphone picker is open; the owning model
/// calls `invalidate()` when it closes.
@MainActor
final class AudioDeviceObserver {
    private struct Registration {
        let selector: AudioObjectPropertySelector
        let block: AudioObjectPropertyListenerBlock
    }

    private var registrations: [Registration] = []
    private let queue = DispatchQueue.main
    private static let logger = AppLogger.app("capture")

    init(onChange: @escaping @MainActor @Sendable () -> Void) {
        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDefaultOutputDevice,
        ]
        for selector in selectors {
            // Captures only `onChange`, which is Sendable.
            let block: AudioObjectPropertyListenerBlock = { _, _ in
                Task { @MainActor in onChange() }
            }
            var addr = CoreAudioHAL.address(selector)
            let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, block)
            if status == noErr {
                registrations.append(Registration(selector: selector, block: block))
            } else {
                Self.logger.error("device listener not added, status \(status)")
            }
        }
    }

    /// Removes the listeners. Safe to call twice.
    func invalidate() {
        for registration in registrations {
            var addr = CoreAudioHAL.address(registration.selector)
            let status = AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr,
                                                                queue, registration.block)
            if status != noErr { Self.logger.error("device listener not removed, status \(status)") }
        }
        registrations = []
    }
}
