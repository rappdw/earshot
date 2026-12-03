import EarshotCore
import Foundation
import Observation

/// The one player both apps share. It owns at most one MeetingPlayback and
/// copies its state for the views. The decisions are in EarshotCore.
@MainActor @Observable
final class PlaybackModel {
    enum Availability: Equatable { case none, loading, noAudio, unplayable, ready }

    /// The loaded meeting's key (the iPhone's folder name, the Mac's key).
    private(set) var key: String?
    private(set) var availability = Availability.none
    private(set) var isPlaying = false
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var elapsedText = RecordingTimeText.elapsed(0)
    private(set) var totalText = RecordingTimeText.elapsed(0)
    /// A PlaybackRefusal's message; cleared by the next successful action.
    private(set) var refusalText: String?

    var canPlay: Bool { availability == .ready && !recordingInProgress() }

    @ObservationIgnored private let clock: any Clock
    @ObservationIgnored private let recordingInProgress: @MainActor () -> Bool
    @ObservationIgnored private let activateSession: @MainActor () -> Bool
    @ObservationIgnored private let deactivateSession: @MainActor () -> Void
    @ObservationIgnored private let makeChannel: @MainActor (URL) throws -> any PlaybackChannel
    @ObservationIgnored private var playback: MeetingPlayback?
    @ObservationIgnored private var loadedFiles: [URL] = []
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var tickTask: Task<Void, Never>?

    init(clock: any Clock = SystemClock(),
         recordingInProgress: @escaping @MainActor () -> Bool,
         activateSession: @escaping @MainActor () -> Bool = { true },
         deactivateSession: @escaping @MainActor () -> Void = {},
         makeChannel: @escaping @MainActor (URL) throws -> any PlaybackChannel = { try AudioPlayerChannel(url: $0) }) {
        self.clock = clock
        self.recordingInProgress = recordingInProgress
        self.activateSession = activateSession
        self.deactivateSession = deactivateSession
        self.makeChannel = makeChannel
    }

    // MARK: Loading

    /// The same key and the same files: nothing happens. Otherwise the old
    /// meeting is closed and one channel is built per file.
    func load(key: String, files: [URL]) {
        if self.key == key, loadedFiles == files, availability != .none { return }
        close()
        self.key = key
        loadedFiles = files
        guard !files.isEmpty else {
            availability = .noAudio
            return
        }
        var channels: [any PlaybackChannel] = []
        for file in files {
            do {
                channels.append(try makeChannel(file))
            } catch {
                availability = .unplayable
                return
            }
        }
        guard let made = MeetingPlayback(channels: channels, clock: clock) else {
            availability = .noAudio
            return
        }
        playback = made
        availability = .ready
        sync()
    }

    /// Stops and drops the channels and releases the session. Only when `key`
    /// is the loaded one; a nil key always closes.
    func close(key: String? = nil) {
        if let key, key != self.key { return }
        playback?.halt()
        stopTicking()
        playback = nil
        loadedFiles = []
        self.key = nil
        availability = .none
        refusalText = nil
        deactivate()
        sync()
    }

    // MARK: Controls

    func togglePlay() {
        if playback?.isPlaying == true { pause() } else { play() }
    }

    func play() {
        start { $0.play(recordingInProgress: self.recordingInProgress()) }
    }

    func pause() {
        playback?.pause()
        sync()
    }

    func seek(to seconds: Double) {
        playback?.seek(to: seconds)
        sync()
    }

    func skip(by delta: Double) {
        playback?.skip(by: delta)
        sync()
    }

    /// Seeks, and starts playing when stopped.
    func jump(to seconds: Double) {
        start { $0.jump(to: seconds, recordingInProgress: self.recordingInProgress()) }
    }

    /// Record was pressed: playback stops and the session is released; the
    /// meeting stays loaded.
    func recordingWillStart() {
        halt()
    }

    /// The iPhone went to the background: the same as recordingWillStart.
    func enteredBackground() {
        halt()
    }

    // MARK: Private

    private func halt() {
        playback?.halt()
        stopTicking()
        deactivate()
        sync()
    }

    private func start(_ action: (MeetingPlayback) -> PlaybackRefusal?) {
        guard let playback else { return }
        if recordingInProgress() {
            refusalText = PlaybackRefusal.recordingInProgress.message
            return
        }
        if !sessionActive {
            guard activateSession() else {
                refusalText = PlaybackRefusal.couldNotStart.message
                return
            }
            sessionActive = true
        }
        if let refusal = action(playback) {
            refusalText = refusal.message
            if !playback.isPlaying { deactivate() }
        } else {
            refusalText = nil
        }
        sync()
        startTicking()
    }

    private func deactivate() {
        guard sessionActive else { return }
        sessionActive = false
        deactivateSession()
    }

    private func sync() {
        isPlaying = playback?.isPlaying ?? false
        position = playback?.position ?? 0
        duration = playback?.duration ?? 0
        elapsedText = playback?.elapsedText ?? RecordingTimeText.elapsed(0)
        totalText = playback?.totalText ?? RecordingTimeText.elapsed(0)
    }

    /// While playing, a task ticks four times a second. It ends when playback stops.
    private func startTicking() {
        guard tickTask == nil, playback?.isPlaying == true else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.playback?.tick()
                self.sync()
                if self.playback?.isPlaying != true {
                    self.tickTask = nil
                    return
                }
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }
}
