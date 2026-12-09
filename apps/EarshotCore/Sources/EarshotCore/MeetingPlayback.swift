import Foundation

/// The meeting's local audio that the player opens (DESIGN 4.14).
public enum MeetingPlaybackFiles {
    /// far_remote then near_me, each the file find_audio picks, without nils.
    /// Never monitor_stereo.
    public static func files(in folder: URL) -> [URL] {
        [MeetingAudio.find(.far, in: folder), MeetingAudio.find(.near, in: folder)].compactMap { $0 }
    }
}

/// One audio file's player, as MeetingPlayback drives it. The app wraps an
/// AVAudioPlayer; tests use a fake.
@MainActor public protocol PlaybackChannel: AnyObject {
    /// Seconds; a non-finite or negative value counts as 0.
    var duration: Double { get }
    var currentTime: Double { get set }
    var isPlaying: Bool { get }
    /// True after the channel played to its end; false again after play, stop or a set of currentTime.
    var hasFinished: Bool { get }
    /// The output device clock that play(atDeviceTime:) is scheduled on.
    var deviceCurrentTime: Double { get }
    func play(atDeviceTime time: Double) -> Bool
    func pause()
    func stop()
}

public enum PlaybackRefusal: Error, Sendable, Equatable, CaseIterable {
    case recordingInProgress, couldNotStart

    public var message: String {
        switch self {
        case .recordingInProgress: return "Playback is off while a recording is in progress."
        case .couldNotStart: return "\(AppName.display) could not play this recording."
        }
    }
}

/// Plays one or more channels together. Position comes from the injected clock,
/// never from the device clock, which resets when every player stops.
@MainActor public final class MeetingPlayback {
    public static let skipInterval: Double = 15
    public static let startLead: Double = 0.05
    public static let stallGrace: Double = 0.5

    private let channels: [any PlaybackChannel]
    private let clock: any Clock
    private var anchor: Double = 0
    private var anchorWall: Date
    private var started: [Int] = []

    public private(set) var isPlaying = false

    /// nil when channels is empty.
    public init?(channels: [any PlaybackChannel], clock: any Clock) {
        guard !channels.isEmpty else { return nil }
        self.channels = channels
        self.clock = clock
        anchorWall = clock.now()
    }

    private static func clean(_ value: Double) -> Double {
        value.isFinite && value > 0 ? value : 0
    }

    /// The longest channel's duration.
    public var duration: Double { channels.map { Self.clean($0.duration) }.max() ?? 0 }

    public var position: Double {
        let total = duration
        var value = anchor
        if isPlaying { value += max(0, clock.now().timeIntervalSince(anchorWall)) }
        guard value.isFinite else { return 0 }
        return min(max(value, 0), total)
    }

    public var elapsedText: String { RecordingTimeText.elapsed(position) }
    public var totalText: String { RecordingTimeText.elapsed(duration) }

    @discardableResult
    public func play(recordingInProgress: Bool) -> PlaybackRefusal? {
        if recordingInProgress { return .recordingInProgress }
        if isPlaying { return nil }
        if anchor >= duration - 0.01 { anchor = 0 }
        return startChannels() ? nil : .couldNotStart
    }

    public func pause() {
        guard isPlaying else { return }
        anchor = position
        for channel in channels { channel.pause() }
        isPlaying = false
    }

    @discardableResult
    public func togglePlay(recordingInProgress: Bool) -> PlaybackRefusal? {
        if isPlaying {
            pause()
            return nil
        }
        return play(recordingInProgress: recordingInProgress)
    }

    public func seek(to seconds: Double) {
        let target = seconds.isFinite ? min(max(seconds, 0), duration) : 0
        if isPlaying {
            for channel in channels { channel.pause() }
            anchor = target
            _ = startChannels()
        } else {
            anchor = target
        }
    }

    public func skip(by delta: Double) {
        seek(to: position + delta)
    }

    @discardableResult
    public func jump(to seconds: Double, recordingInProgress: Bool) -> PlaybackRefusal? {
        if recordingInProgress { return .recordingInProgress }
        seek(to: seconds)
        if !isPlaying { return play(recordingInProgress: false) }
        return nil
    }

    public func halt() {
        anchor = position
        for channel in channels { channel.stop() }
        isPlaying = false
    }

    /// Call about four times a second while playing; detects the end and a system stop.
    public func tick() {
        guard isPlaying else { return }
        let live = started.map { channels[$0] }
        let nonePlaying = !live.contains { $0.isPlaying }
        if live.allSatisfy({ $0.hasFinished }) || (position >= duration && nonePlaying) {
            for channel in channels { channel.stop() }
            anchor = duration
            isPlaying = false
        } else if clock.now() >= anchorWall.addingTimeInterval(Self.stallGrace), nonePlaying {
            let times = live.filter { !$0.hasFinished }.map { Self.clean($0.currentTime) }
            let resumed = times.max().map { min($0, duration) } ?? position
            anchor = resumed
            isPlaying = false
        }
    }

    /// Starts every channel that still has audio at the anchor, on one device time.
    private func startChannels() -> Bool {
        let deviceTime = channels[0].deviceCurrentTime + Self.startLead
        var begun: [Int] = []
        for (index, channel) in channels.enumerated() where anchor < Self.clean(channel.duration) {
            channel.currentTime = anchor
            if channel.play(atDeviceTime: deviceTime) { begun.append(index) }
        }
        if begun.isEmpty {
            for channel in channels { channel.stop() }
            started = []
            isPlaying = false
            return false
        }
        started = begun
        anchorWall = clock.now().addingTimeInterval(Self.startLead)
        isPlaying = true
        return true
    }
}
