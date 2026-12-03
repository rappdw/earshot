import AVFAudio
import EarshotCore
import Foundation

/// One AVAudioPlayer behind EarshotCore's PlaybackChannel. It holds no logic:
/// MeetingPlayback decides what to start, seek and stop.
@MainActor
final class AudioPlayerChannel: NSObject, PlaybackChannel, AVAudioPlayerDelegate {
    private let player: AVAudioPlayer
    private(set) var hasFinished = false

    init(url: URL) throws {
        player = try AVAudioPlayer(contentsOf: url)
        super.init()
        player.delegate = self
        player.prepareToPlay()
    }

    var duration: Double { player.duration }

    var currentTime: Double {
        get { player.currentTime }
        set {
            player.currentTime = newValue
            hasFinished = false
        }
    }

    var isPlaying: Bool { player.isPlaying }

    var deviceCurrentTime: Double { player.deviceCurrentTime }

    func play(atDeviceTime time: Double) -> Bool {
        hasFinished = false
        return player.play(atTime: time)
    }

    func pause() {
        player.pause()
    }

    func stop() {
        player.stop()
        hasFinished = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.hasFinished = true }
    }
}
