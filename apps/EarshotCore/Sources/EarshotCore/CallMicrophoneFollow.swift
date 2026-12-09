import Foundation

/// What Core Audio says about audio use at one moment. Read by the capture
/// (MacCaptureInput.audioActivity), held for one decision, never stored,
/// logged or shown. Step 24t can read the same snapshot.
public struct AudioActivitySnapshot: Sendable, Equatable {
    public var processes: [AudioProcessInputUse]
    public var devices: [AudioDeviceInfo]
    public var defaultUID: String?
    public var ownPID: Int32

    public init(processes: [AudioProcessInputUse], devices: [AudioDeviceInfo],
                defaultUID: String?, ownPID: Int32) {
        self.processes = processes
        self.devices = devices
        self.defaultUID = defaultUID
        self.ownPID = ownPID
    }

    public static let empty = AudioActivitySnapshot(processes: [], devices: [], defaultUID: nil, ownPID: 0)

    /// Process objects whose pid is not earshot's (for the one count log line).
    public var otherProcessCount: Int { processes.filter { $0.pid != ownPID }.count }
}

/// Why a switch happened; logged as a word.
public enum MicrophoneFollowRule: String, Sendable, CaseIterable {
    /// Automatic, Start found none, an app started using a microphone.
    case appeared
    /// Automatic, silent 30 s, an app uses a different microphone.
    case silent
    /// An explicit choice; the user pressed Switch.
    case offered
}

public enum MicrophoneFollowAction: Sendable, Equatable {
    case none
    case switchTo(AudioDeviceInfo, MicrophoneFollowRule)
}

/// The rule for looking again during a Call recording (step 24w). Pure.
/// Holds device uids and names only, never a snapshot.
public struct CallMicrophoneFollower: Sendable, Equatable {
    public enum Policy: Sendable, Equatable { case automatic, explicit }

    private let startFoundNone: Bool

    /// .automatic gives .automatic; .systemDefault and .device give .explicit.
    public init(choice: MicrophoneChoice, startNotice: CallMicrophoneNotice?,
                currentUID: String, currentName: String) {
        switch choice {
        case .automatic: policy = .automatic
        case .systemDefault, .device: policy = .explicit
        }
        if case .noCallMicrophone? = startNotice { startFoundNone = true } else { startFoundNone = false }
        self.currentUID = currentUID
        self.currentName = currentName
        hasSwitched = false
        pending = nil
        offer = nil
        lookedWhileSilent = false
        refusedUIDs = []
    }

    public let policy: Policy
    public private(set) var currentUID: String
    public private(set) var currentName: String
    /// True after a successful switch; nothing more happens in this recording.
    public private(set) var hasSwitched: Bool
    /// The target of a switch that has been asked for and not finished.
    public private(set) var pending: AudioDeviceInfo?
    /// Explicit policy only: the microphone the warning offers, or nil.
    public private(set) var offer: AudioDeviceInfo?
    /// A look has happened while the near channel was silent.
    public private(set) var lookedWhileSilent: Bool
    /// Devices a switch to which failed in this recording; never tried or offered again.
    public private(set) var refusedUIDs: Set<String>

    /// Whether a look can change anything now.
    public func needsLook(nearSilent: Bool) -> Bool {
        guard !hasSwitched, pending == nil else { return false }
        return (policy == .automatic && startFoundNone) || nearSilent
    }

    /// Applies the rules to one snapshot. Sets `pending` when it returns .switchTo.
    public mutating func observe(_ snapshot: AudioActivitySnapshot, nearSilent: Bool) -> MicrophoneFollowAction {
        guard !hasSwitched, pending == nil else { return .none }
        if nearSilent { lookedWhileSilent = true }
        let found = CallMicrophone.inUse(snapshot.processes, devices: snapshot.devices,
                                         defaultUID: snapshot.defaultUID, ownPID: snapshot.ownPID)
        let usable = found.filter { !refusedUIDs.contains($0.uid) }
        let others = usable.filter { $0.uid != currentUID }
        switch policy {
        case .automatic:
            offer = nil
            if startFoundNone, let best = usable.first, best.uid != currentUID {
                pending = best
                return .switchTo(best, .appeared)
            }
            if nearSilent, let other = others.first {
                pending = other
                return .switchTo(other, .silent)
            }
            return .none
        case .explicit:
            offer = nearSilent ? others.first : nil
            return .none
        }
    }

    /// The user pressed Switch: .switchTo(offer, .offered) and sets `pending`, or .none.
    public mutating func acceptOffer() -> MicrophoneFollowAction {
        guard !hasSwitched, pending == nil, let offer else { return .none }
        pending = offer
        return .switchTo(offer, .offered)
    }

    /// Ends `pending`. Success: current becomes the target, hasSwitched, offer nil.
    /// Failure: the target's uid joins refusedUIDs; offer nil if it was the target.
    public mutating func switchFinished(succeeded: Bool) {
        guard let target = pending else { return }
        pending = nil
        if succeeded {
            currentUID = target.uid
            currentName = target.name
            hasSwitched = true
            offer = nil
        } else {
            refusedUIDs.insert(target.uid)
            if offer?.uid == target.uid { offer = nil }
        }
    }
}

/// The near file across a switch of microphone.
public enum NearSwitchGap {
    public static let maxGapFrames = 80_000      // 5 s at 16 kHz
    public static let maxOverlapFrames = 1_600   // 0.1 s

    /// Host-time ns just after a buffer: firstSampleNanos + frames / sampleRate * 1e9, rounded.
    /// Saturates instead of trapping.
    public static func endNanos(firstSampleNanos: UInt64, frames: Int, sampleRate: Double) -> UInt64 {
        guard frames > 0, sampleRate.isFinite, sampleRate > 0 else { return firstSampleNanos }
        let duration = (Double(frames) / sampleRate * 1e9).rounded()
        guard duration.isFinite else { return firstSampleNanos }
        let step = UInt64(min(duration, 1e18))
        let (sum, overflow) = firstSampleNanos.addingReportingOverflow(step)
        return overflow ? UInt64.max : sum
    }

    /// round((next - previousEnd) / 1e9 * 16000), computed in Double, clamped to
    /// [-maxOverlapFrames, maxGapFrames]; 0 when not finite. Above 0: zeros to
    /// write. Below 0: frames of the new audio to drop.
    public static func frames(previousEndNanos: UInt64, nextStartNanos: UInt64) -> Int {
        let raw = ((Double(nextStartNanos) - Double(previousEndNanos)) / 1e9
                   * Double(CaptureLayout.sampleRate)).rounded()
        guard raw.isFinite else { return 0 }
        return Int(min(Double(maxGapFrames), max(Double(-maxOverlapFrames), raw)))
    }
}
