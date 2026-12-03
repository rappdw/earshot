import Foundation
import EarshotCore

@MainActor final class FakePlaybackChannel: PlaybackChannel {
    var duration: Double
    var currentTime: Double = 0
    var isPlaying = false
    var hasFinished = false
    var deviceCurrentTime: Double = 100
    var playResult = true
    private(set) var playCalls: [Double] = []
    private(set) var pauseCount = 0
    private(set) var stopCount = 0

    init(duration: Double) { self.duration = duration }

    func play(atDeviceTime time: Double) -> Bool {
        playCalls.append(time)
        hasFinished = false
        isPlaying = playResult
        return playResult
    }

    func pause() {
        pauseCount += 1
        isPlaying = false
    }

    func stop() {
        stopCount += 1
        isPlaying = false
        hasFinished = false
    }
}
