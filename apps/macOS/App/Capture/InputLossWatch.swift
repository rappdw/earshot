import CoreAudio
import Dispatch
import EarshotCore
import Foundation

/// Calls `onLost` once when the microphone's device reports that it is no
/// longer alive, or when its UID leaves the device list. Registered only while
/// a recording runs; `invalidate()` removes both listeners.
final class InputLossWatch: @unchecked Sendable {
    private struct Registration {
        let object: AudioObjectID
        let selector: AudioObjectPropertySelector
        let block: AudioObjectPropertyListenerBlock
    }

    private let device: AudioObjectID
    private let uid: String
    private let onLost: @Sendable () -> Void
    private let queue = DispatchQueue(label: "earshot.capture.loss")
    private let lock = NSLock()
    private var registrations: [Registration] = []
    private var fired = false
    private var invalidated = false
    private static let logger = AppLogger.app("capture")

    init(device: AudioObjectID, uid: String, onLost: @escaping @Sendable () -> Void) {
        self.device = device
        self.uid = uid
        self.onLost = onLost
        let targets: [(AudioObjectID, AudioObjectPropertySelector)] = [
            (device, kAudioDevicePropertyDeviceIsAlive),
            (AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices),
        ]
        var added: [Registration] = []
        for (object, selector) in targets {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.check()
            }
            var addr = CoreAudioHAL.address(selector)
            let status = AudioObjectAddPropertyListenerBlock(object, &addr, queue, block)
            if status == noErr {
                added.append(Registration(object: object, selector: selector, block: block))
            } else {
                Self.logger.error("loss listener not added, status \(status)")
            }
        }
        lock.withLock { registrations = added }
    }

    /// True when the device is not alive or its UID is not in the device list.
    private func isGone() -> Bool {
        let alive = try? CoreAudioHAL.get(device, kAudioDevicePropertyDeviceIsAlive, initial: UInt32(1),
                                          operation: "device is alive")
        if let alive, alive == 0 { return true }
        return !CoreAudioHAL.allDevices().contains { $0.uid == uid }
    }

    private func check() {
        let skip = lock.withLock { invalidated || fired }
        guard !skip, isGone() else { return }
        let first = lock.withLock { () -> Bool in
            if invalidated || fired { return false }
            fired = true
            return true
        }
        if first {
            Self.logger.error("the microphone is gone")
            onLost()
        }
    }

    /// Removes the listeners. Idempotent.
    func invalidate() {
        let removing = lock.withLock { () -> [Registration] in
            invalidated = true
            let current = registrations
            registrations = []
            return current
        }
        for registration in removing {
            var addr = CoreAudioHAL.address(registration.selector)
            let status = AudioObjectRemovePropertyListenerBlock(registration.object, &addr, queue, registration.block)
            if status != noErr { Self.logger.error("loss listener not removed, status \(status)") }
        }
    }

    deinit { invalidate() }
}
