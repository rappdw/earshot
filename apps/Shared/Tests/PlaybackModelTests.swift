import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

@Suite(.serialized) @MainActor struct PlaybackModelTests {
    private static let recordingText = "Playback is off while a recording is in progress."

    private final class Flag {
        var on = false
    }

    private func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-playback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    /// A 16 kHz mono 16-bit PCM WAV of silence.
    private func wav(seconds: Int) -> Data {
        let dataBytes = 32_000 * seconds
        var bytes = [UInt8]()
        bytes += Array("RIFF".utf8) + le32(UInt32(36 + dataBytes)) + Array("WAVE".utf8)
        bytes += Array("fmt ".utf8) + le32(16)
        bytes += [1, 0, 1, 0] + le32(16_000) + le32(32_000) + [2, 0, 16, 0]
        bytes += Array("data".utf8) + le32(UInt32(dataBytes))
        var data = Data(bytes)
        data.append(Data(count: dataBytes))
        return data
    }

    private func writeWAV(_ dir: URL, _ name: String, seconds: Int) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try wav(seconds: seconds).write(to: url)
        return url
    }

    private func silent(_ flag: Flag = Flag(), log: PlaybackSessionLog = PlaybackSessionLog()) -> PlaybackModel {
        PlaybackModel.forTestingSilent(recordingInProgress: { flag.on }, log: log)
    }

    private let anyFile = URL(fileURLWithPath: "/nonexistent/far_remote.flac")

    // MARK: Real files

    @Test func loadsRealWAVFiles() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let far = try writeWAV(dir, "far_remote.wav", seconds: 2)
        let near = try writeWAV(dir, "near_me.wav", seconds: 3)
        let model = PlaybackModel.forTesting(recordingInProgress: { false })
        model.load(key: "m", files: [far, near])
        #expect(model.availabilityNameForTesting == "ready")
        #expect(model.key == "m")
        #expect(model.totalText == "0:03")
        #expect(model.elapsedText == "0:00")
        #expect(abs(model.duration - 3) < 0.1)
        #expect(!model.isPlaying)
        model.close()
    }

    @Test func noFilesShowsAudioRemoved() {
        let model = PlaybackModel.forTesting(recordingInProgress: { false })
        model.load(key: "m", files: [])
        #expect(model.availabilityNameForTesting == "noAudio")
        #expect(model.key == "m")
        model.play()
        #expect(!model.isPlaying)
    }

    @Test func unreadableFileIsUnplayable() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let bad = dir.appendingPathComponent("far_remote.wav")
        try Data(count: 10).write(to: bad)
        let model = PlaybackModel.forTesting(recordingInProgress: { false })
        model.load(key: "m", files: [bad])
        #expect(model.availabilityNameForTesting == "unplayable")
        model.play()
        #expect(!model.isPlaying)
    }

    // MARK: Loading and closing

    @Test func sameKeyAndFilesKeepsState() {
        let model = silent()
        model.load(key: "m", files: [anyFile])
        model.seek(to: 12)
        #expect(model.position == 12)
        model.load(key: "m", files: [anyFile])
        #expect(model.position == 12)
        model.load(key: "m", files: [anyFile, anyFile])
        #expect(model.position == 0)
        model.load(key: "other", files: [anyFile])
        #expect(model.key == "other")
        #expect(model.position == 0)
    }

    @Test func closeOnlyMatchingKey() {
        let log = PlaybackSessionLog()
        let model = silent(log: log)
        model.load(key: "m", files: [anyFile])
        model.play()
        #expect(model.isPlaying)
        model.close(key: "other")
        #expect(model.key == "m")
        #expect(model.isPlaying)
        model.close(key: "m")
        #expect(model.key == nil)
        #expect(!model.isPlaying)
        #expect(model.availabilityNameForTesting == "none")
        #expect(log.deactivations == 1)
        model.load(key: "n", files: [anyFile])
        model.close()
        #expect(model.key == nil)
    }

    // MARK: Recording takes priority

    @Test func playRefusedWhileRecording() {
        let flag = Flag()
        flag.on = true
        let log = PlaybackSessionLog()
        let model = silent(flag, log: log)
        model.load(key: "m", files: [anyFile])
        #expect(!model.canPlay)
        model.play()
        #expect(!model.isPlaying)
        #expect(model.refusalText == Self.recordingText)
        model.jump(to: 10)
        #expect(!model.isPlaying)
        #expect(model.position == 0)
        #expect(log.activations == 0)
        flag.on = false
        #expect(model.canPlay)
        model.play()
        #expect(model.isPlaying)
        #expect(model.refusalText == nil)
    }

    @Test func recordingWillStartHalts() {
        let log = PlaybackSessionLog()
        let model = silent(log: log)
        model.load(key: "m", files: [anyFile])
        model.play()
        #expect(model.isPlaying)
        #expect(log.activations == 1)
        model.recordingWillStart()
        #expect(!model.isPlaying)
        #expect(model.key == "m")
        #expect(model.availabilityNameForTesting == "ready")
        #expect(log.deactivations == 1)
    }

    @Test func enteredBackgroundHalts() {
        let log = PlaybackSessionLog()
        let model = silent(log: log)
        model.load(key: "m", files: [anyFile])
        model.enteredBackground()
        #expect(log.deactivations == 0)   // nothing was activated, so nothing is released
        model.play()
        model.enteredBackground()
        #expect(!model.isPlaying)
        #expect(log.deactivations == 1)
        model.enteredBackground()
        #expect(log.deactivations == 1)
    }

    // MARK: Controls

    @Test func sessionFailureIsCouldNotStart() {
        let log = PlaybackSessionLog()
        log.failActivation = true
        let model = silent(log: log)
        model.load(key: "m", files: [anyFile])
        model.play()
        #expect(!model.isPlaying)
        #expect(model.refusalText == "SoundMargin could not play this recording.")
        log.failActivation = false
        model.togglePlay()
        #expect(model.isPlaying)
        #expect(model.refusalText == nil)
        model.togglePlay()
        #expect(!model.isPlaying)
        #expect(log.activations == 2)
    }

    @Test func jumpSeeksAndStarts() {
        let model = silent()
        model.load(key: "m", files: [anyFile])
        model.jump(to: 20)
        #expect(model.isPlaying)
        #expect(model.position >= 20)
        model.jump(to: 40)
        #expect(model.isPlaying)
        #expect(model.position >= 40)
        #expect(model.totalText == "1:00")
    }

    @Test func skipMovesByFifteen() {
        let model = silent()
        model.load(key: "m", files: [anyFile])
        model.seek(to: 20)
        model.skip(by: 15)
        #expect(model.position == 35)
        #expect(model.elapsedText == "0:35")
        model.skip(by: -15)
        model.skip(by: -15)
        #expect(model.position == 5)
        model.skip(by: -15)
        #expect(model.position == 0)
    }
}
