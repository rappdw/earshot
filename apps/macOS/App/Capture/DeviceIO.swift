import CoreAudio
import Foundation
import os

/// One IO proc on one device. The handler runs on the HAL IO thread: it must
/// copy and hand off, nothing more.
final class DeviceIO: @unchecked Sendable {
    typealias Handler = (_ input: UnsafePointer<AudioBufferList>, _ time: AudioTimeStamp) -> Void

    private let device: AudioObjectID
    private var procID: AudioDeviceIOProcID?
    private var started = false
    private var stopped = false
    private let overloads = OSAllocatedUnfairLock(initialState: 0)
    private let listenerQueue = DispatchQueue(label: "earshot.capture.overload")
    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private static let logger = Logger(subsystem: "earshot", category: "capture")

    /// Creates the IO proc. On a first use this can trigger the system
    /// permission prompt and block until it is answered or about 60 s pass.
    init(device: AudioObjectID, handler: @escaping Handler) throws {
        self.device = device
        var newProc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&newProc, device, nil) {
            _, inputData, inputTime, outputData, _ in
            // Silence any output buffers, then pass the input on.
            let outputs = UnsafeMutableAudioBufferListPointer(outputData)
            for buffer in outputs {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            handler(inputData, inputTime.pointee)
        }
        guard status == noErr, let newProc else {
            Self.logger.error("IO proc creation failed, status \(status)")
            throw AudioCaptureError.ioProcCreationFailed(status)
        }
        self.procID = newProc

        var addr = CoreAudioHAL.address(kAudioDeviceProcessorOverload)
        let counter = overloads
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            counter.withLock { $0 += 1 }
        }
        if AudioObjectAddPropertyListenerBlock(device, &addr, listenerQueue, block) == noErr {
            listenerBlock = block
        }
    }

    func start() throws {
        guard let procID else { throw AudioCaptureError.notRunning }
        let status = AudioDeviceStart(device, procID)
        guard status == noErr else {
            Self.logger.error("device start failed, status \(status)")
            throw AudioCaptureError.deviceStartFailed(status)
        }
        started = true
    }

    /// Stops the device, destroys the IO proc and removes the listener. Safe to call twice.
    func stop() {
        guard !stopped else { return }
        stopped = true
        if let procID {
            if started { _ = AudioDeviceStop(device, procID) }
            _ = AudioDeviceDestroyIOProcID(device, procID)
        }
        procID = nil
        if let listenerBlock {
            var addr = CoreAudioHAL.address(kAudioDeviceProcessorOverload)
            _ = AudioObjectRemovePropertyListenerBlock(device, &addr, listenerQueue, listenerBlock)
        }
        listenerBlock = nil
    }

    var overloadCount: Int { overloads.withLock { $0 } }
}
