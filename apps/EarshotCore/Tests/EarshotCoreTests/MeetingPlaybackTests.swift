import Foundation
import Testing
import EarshotCore

@MainActor struct MeetingPlaybackTests {
    private let clock = FakeClock()

    private func make(_ durations: [Double]) -> (MeetingPlayback, [FakePlaybackChannel]) {
        let channels = durations.map { FakePlaybackChannel(duration: $0) }
        return (MeetingPlayback(channels: channels, clock: clock)!, channels)
    }

    @Test func emptyChannelsGiveNil() {
        #expect(MeetingPlayback(channels: [], clock: clock) == nil)
    }

    @Test func startsChannelsOnOneDeviceTime() {
        let (p, c) = make([10, 8])
        c[0].deviceCurrentTime = 50
        #expect(p.play(recordingInProgress: false) == nil)
        #expect(p.isPlaying)
        #expect(c[0].playCalls == [50.05])
        #expect(c[1].playCalls == [50.05])
        #expect(c.allSatisfy { $0.currentTime == 0 })
    }

    @Test func shorterChannelNotStartedPastItsEnd() {
        let (p, c) = make([10, 4])
        p.seek(to: 6)
        #expect(p.play(recordingInProgress: false) == nil)
        #expect(c[0].playCalls.count == 1)
        #expect(c[1].playCalls.isEmpty)
        #expect(c[0].currentTime == 6)
    }

    @Test func seekWhilePlayingRestartsTogether() {
        let (p, c) = make([10, 10])
        p.play(recordingInProgress: false)
        clock.advance(by: 2)
        p.seek(to: 7)
        #expect(c.allSatisfy { $0.pauseCount == 1 && $0.currentTime == 7 && $0.playCalls.count == 2 })
        #expect(c[0].playCalls == c[1].playCalls)
        #expect(p.isPlaying)
        #expect(p.position == 7)
    }

    @Test func seekWhilePausedOnlyMoves() {
        let (p, c) = make([10])
        p.seek(to: 4)
        #expect(c[0].playCalls.isEmpty)
        #expect(!p.isPlaying)
        #expect(p.position == 4)
    }

    @Test func seekAndSkipClamp() {
        let (p, _) = make([100])
        p.seek(to: -5)
        #expect(p.position == 0)
        p.seek(to: 500)
        #expect(p.position == 100)
        p.seek(to: .nan)
        #expect(p.position == 0)
        p.seek(to: .infinity)
        #expect(p.position == 0)
        p.skip(by: -15)
        #expect(p.position == 0)
        p.seek(to: 95)
        p.skip(by: 15)
        #expect(p.position == 100)
    }

    @Test func skipFifteen() {
        let (p, _) = make([100])
        p.seek(to: 20)
        p.skip(by: MeetingPlayback.skipInterval)
        #expect(p.position == 35)
        p.skip(by: -MeetingPlayback.skipInterval)
        #expect(p.position == 20)
    }

    @Test func pauseKeepsPosition() {
        let (p, c) = make([60])
        p.play(recordingInProgress: false)
        clock.advance(by: 3.05)   // the 0.05 s start lead has passed too
        #expect(p.position == 3)
        p.pause()
        #expect(!p.isPlaying)
        #expect(c[0].pauseCount == 1)
        clock.advance(by: 10)
        #expect(p.position == 3)
        #expect(p.elapsedText == "0:03")
    }

    @Test func positionDoesNotMoveBeforeTheLeadElapses() {
        let (p, _) = make([60])
        p.play(recordingInProgress: false)
        #expect(p.position == 0)
    }

    @Test func playAtEndStartsFromZero() {
        let (p, c) = make([10])
        p.seek(to: 10)
        p.play(recordingInProgress: false)
        #expect(c[0].currentTime == 0)
        #expect(p.isPlaying)
    }

    @Test func couldNotStartWhenNoneStart() {
        let (p, c) = make([10, 10])
        c.forEach { $0.playResult = false }
        #expect(p.play(recordingInProgress: false) == .couldNotStart)
        #expect(!p.isPlaying)
        #expect(c.allSatisfy { $0.stopCount == 1 })
    }

    @Test func playRefusedWhileRecordingTouchesNothing() {
        let (p, c) = make([10])
        #expect(p.play(recordingInProgress: true) == .recordingInProgress)
        #expect(p.togglePlay(recordingInProgress: true) == .recordingInProgress)
        #expect(!p.isPlaying)
        #expect(c[0].playCalls.isEmpty && c[0].pauseCount == 0 && c[0].stopCount == 0)
    }

    @Test func jumpRefusedWhileRecording() {
        let (p, c) = make([60])
        p.seek(to: 5)
        #expect(p.jump(to: 30, recordingInProgress: true) == .recordingInProgress)
        #expect(p.position == 5)
        #expect(c[0].playCalls.isEmpty)
    }

    @Test func jumpSeeksAndStartsWhenStopped() {
        let (p, c) = make([60])
        #expect(p.jump(to: 30, recordingInProgress: false) == nil)
        #expect(p.isPlaying)
        #expect(c[0].currentTime == 30)
        #expect(c[0].playCalls.count == 1)
        // Already playing: it moves, and does not start twice.
        #expect(p.jump(to: 40, recordingInProgress: false) == nil)
        #expect(c[0].currentTime == 40)
        #expect(p.isPlaying)
    }

    @Test func togglePlays() {
        let (p, _) = make([60])
        #expect(p.togglePlay(recordingInProgress: false) == nil)
        #expect(p.isPlaying)
        #expect(p.togglePlay(recordingInProgress: false) == nil)
        #expect(!p.isPlaying)
    }

    @Test func haltStopsAndKeepsPosition() {
        let (p, c) = make([60])
        p.play(recordingInProgress: false)
        clock.advance(by: 5.05)
        p.halt()
        #expect(!p.isPlaying)
        #expect(c[0].stopCount == 1)
        #expect(p.position == 5)
    }

    @Test func tickEndsWhenAllFinished() {
        let (p, c) = make([10, 6])
        p.play(recordingInProgress: false)
        clock.advance(by: 1)
        c.forEach { $0.hasFinished = true; $0.isPlaying = false }
        p.tick()
        #expect(!p.isPlaying)
        #expect(p.position == 10)
        #expect(p.elapsedText == p.totalText)
    }

    @Test func tickKeepsPlayingWhileAChannelPlays() {
        let (p, c) = make([10, 6])
        p.play(recordingInProgress: false)
        clock.advance(by: 1)
        c[1].hasFinished = true
        c[1].isPlaying = false
        p.tick()
        #expect(p.isPlaying)
    }

    @Test func tickSeesSystemStop() {
        let (p, c) = make([60])
        p.play(recordingInProgress: false)
        clock.advance(by: 4)
        c[0].isPlaying = false   // the system stopped it
        c[0].currentTime = 3.5
        p.tick()
        #expect(!p.isPlaying)
        #expect(p.position == 3.5)
    }

    @Test func tickWaitsForGrace() {
        let (p, c) = make([60])
        p.play(recordingInProgress: false)
        c[0].isPlaying = false   // not started yet, as a scheduled start looks
        clock.advance(by: 0.3)
        p.tick()
        #expect(p.isPlaying)
        clock.advance(by: 0.3)
        p.tick()
        #expect(!p.isPlaying)
    }

    @Test func tickWhenPausedDoesNothing() {
        let (p, c) = make([60])
        p.tick()
        #expect(c[0].stopCount == 0 && c[0].pauseCount == 0)
    }

    @Test func textsUseElapsedFormat() {
        let (p, _) = make([3725, 100])
        #expect(p.duration == 3725)
        #expect(p.totalText == "1:02:05")
        #expect(p.elapsedText == "0:00")
        p.seek(to: 75)
        #expect(p.elapsedText == "1:15")
    }

    @Test func badDurationsCountAsZero() {
        let (p, _) = make([.nan, -3, 12])
        #expect(p.duration == 12)
        let (q, _) = make([.infinity])
        #expect(q.duration == 0)
        #expect(q.position == 0)
    }

    @Test func refusalMessages() {
        #expect(PlaybackRefusal.recordingInProgress.message == "Playback is off while a recording is in progress.")
        #expect(PlaybackRefusal.couldNotStart.message == "SoundMargin could not play this recording.")
    }
}
