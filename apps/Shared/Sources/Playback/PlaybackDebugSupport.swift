#if DEBUG
import EarshotCore
import Foundation

/// A channel that plays nothing: it only keeps the flags the player reads, so
/// a test can run PlaybackModel without an audio device. Debug builds only.
@MainActor
final class SilentPlaybackChannel: PlaybackChannel {
    let duration: Double
    var currentTime = 0.0
    private(set) var isPlaying = false
    let hasFinished = false
    let deviceCurrentTime = 0.0

    init(duration: Double) { self.duration = duration }

    func play(atDeviceTime time: Double) -> Bool {
        isPlaying = true
        return true
    }

    func pause() { isPlaying = false }
    func stop() { isPlaying = false }
}

/// Counts the audio session calls of a test model, and can make activation fail.
@MainActor
final class PlaybackSessionLog {
    private(set) var activations = 0
    private(set) var deactivations = 0
    var failActivation = false

    func activated() -> Bool {
        activations += 1
        return !failActivation
    }

    func deactivated() { deactivations += 1 }
}

extension PlaybackModel {
    /// A model with the system clock, no audio session and real AVAudioPlayer channels.
    static func forTesting(recordingInProgress: @escaping @MainActor () -> Bool) -> PlaybackModel {
        PlaybackModel(recordingInProgress: recordingInProgress)
    }

    /// A model whose channels are silent 60 s players and whose session calls are counted in `log`.
    static func forTestingSilent(recordingInProgress: @escaping @MainActor () -> Bool,
                                 log: PlaybackSessionLog) -> PlaybackModel {
        PlaybackModel(recordingInProgress: recordingInProgress,
                      activateSession: { log.activated() },
                      deactivateSession: { log.deactivated() },
                      makeChannel: { _ in SilentPlaybackChannel(duration: 60) })
    }

    var availabilityNameForTesting: String {
        switch availability {
        case .none: return "none"
        case .loading: return "loading"
        case .noAudio: return "noAudio"
        case .unplayable: return "unplayable"
        case .ready: return "ready"
        }
    }
}
#endif
