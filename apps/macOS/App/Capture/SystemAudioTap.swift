import CoreAudio
import EarshotCore
import Foundation
import os

/// One private process tap and the private aggregate device that exposes it as
/// input. Lists are set only in the creation dictionary, never edited after.
final class SystemAudioTap {
    enum Layout {
        /// The mic is the aggregate's main sub-device and the tap is drift compensated.
        case withMicrophone(uid: String)
        /// The tap alone, as Chromium ships it.
        case tapOnly
    }

    let aggregateID: AudioObjectID
    let tapID: AudioObjectID
    private var destroyed = false
    private static let logger = Logger(subsystem: "earshot", category: "capture")

    /// Does not start anything. Throws tapCreationFailed or aggregateCreationFailed.
    init(layout: Layout, excluding processObjects: [AudioObjectID]) throws {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: processObjects)
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.name = "earshot"

        var newTap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &newTap)
        guard tapStatus == noErr else {
            Self.logger.error("process tap creation failed, status \(tapStatus)")
            throw AudioCaptureError.tapCreationFailed(tapStatus)
        }

        let tapUID = (try? CoreAudioHAL.getString(newTap, kAudioTapPropertyUID, operation: "tap UID"))
            ?? description.uuid.uuidString

        var composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "earshot capture",
            kAudioAggregateDeviceUIDKey: InputDeviceChoice.ownAggregateUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true,
                ] as [String: Any],
            ],
        ]
        if case .withMicrophone(let micUID) = layout {
            composition[kAudioAggregateDeviceMainSubDeviceKey] = micUID
            composition[kAudioAggregateDeviceSubDeviceListKey] = [
                [
                    kAudioSubDeviceUIDKey: micUID,
                    kAudioSubDeviceDriftCompensationKey: false,
                ] as [String: Any],
            ]
        }

        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(composition as CFDictionary, &newAggregate)
        guard aggregateStatus == noErr else {
            Self.logger.error("aggregate creation failed, status \(aggregateStatus)")
            _ = AudioHardwareDestroyProcessTap(newTap)
            throw AudioCaptureError.aggregateCreationFailed(aggregateStatus)
        }

        self.tapID = newTap
        self.aggregateID = newAggregate
    }

    /// Reads the tap's description and writes it back. A failure means the
    /// system-audio permission is missing: without it a tap delivers silence.
    func probePermission() -> Bool {
        var addr = CoreAudioHAL.address(kAudioTapPropertyDescription)
        var size = UInt32(MemoryLayout<Unmanaged<CATapDescription>?>.size)
        var current: Unmanaged<CATapDescription>?
        let readStatus = AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &current)
        guard readStatus == noErr, let current else { return false }
        let object = current.takeRetainedValue()
        var reference = Unmanaged.passUnretained(object)
        let writeStatus = AudioObjectSetPropertyData(tapID, &addr, 0, nil,
                                                     UInt32(MemoryLayout<Unmanaged<CATapDescription>>.size),
                                                     &reference)
        return writeStatus == noErr
    }

    /// The aggregate first, then the tap. Safe to call twice.
    func destroy() {
        guard !destroyed else { return }
        destroyed = true
        let aggregateStatus = AudioHardwareDestroyAggregateDevice(aggregateID)
        let tapStatus = AudioHardwareDestroyProcessTap(tapID)
        if aggregateStatus != noErr || tapStatus != noErr {
            Self.logger.error("teardown statuses \(aggregateStatus) \(tapStatus)")
        }
    }
}
