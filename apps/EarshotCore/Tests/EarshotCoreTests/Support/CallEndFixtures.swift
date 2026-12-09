import Foundation
import EarshotCore

/// Snapshots for the end-of-call tests. Process ids and devices are invented.
enum CallEndFixtures {
    static let ownPID: Int32 = 100

    static func process(_ pid: Int32, input: Bool, output: Bool) -> AudioProcessInputUse {
        AudioProcessInputUse(pid: pid, isRunningInput: input, isRunningOutput: output,
                             inputDevices: input ? [ReportedAudioDevice(uid: "test-mic")] : [])
    }

    static func snapshot(_ processes: [AudioProcessInputUse]) -> AudioActivitySnapshot {
        AudioActivitySnapshot(processes: processes, devices: FollowFixtures.all, defaultUID: "test-mic",
                              ownPID: ownPID)
    }

    /// Each pid runs microphone input (and output when `output`).
    static func holding(_ pids: [Int32], output: Bool = false) -> AudioActivitySnapshot {
        snapshot(pids.map { process($0, input: true, output: output) })
    }

    /// Each pid plays audio only.
    static func playing(_ pids: [Int32]) -> AudioActivitySnapshot {
        snapshot(pids.map { process($0, input: false, output: true) })
    }

    /// No other process object.
    static let quiet = snapshot([])

    /// Only earshot's own process, running input when `holding`.
    static func own(holding: Bool) -> AudioActivitySnapshot {
        snapshot([process(ownPID, input: holding, output: holding)])
    }
}
