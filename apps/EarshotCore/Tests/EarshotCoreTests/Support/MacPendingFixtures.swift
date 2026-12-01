import Foundation
import Testing
import EarshotCore

/// Builders for meetings the CLI and the iPhone made, to be taken by the
/// pending view's Transcribe.
extension MacTranscriberHarness {
    /// A 44-byte WAV header (the data chunk declares nothing).
    static func wavHeader(rate: Int, channels: Int) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16((v >> 16) & 0xFFFF) }
        var b = [UInt8]()
        b += Array("RIFF".utf8) + le32(0) + Array("WAVE".utf8)
        b += Array("fmt ".utf8) + le32(16) + le16(1) + le16(channels) + le32(rate)
        b += le32(rate * channels * 2) + le16(channels * 2) + le16(16)
        b += Array("data".utf8) + le32(0)
        return Data(b)
    }

    /// A 42-byte FLAC prefix with a valid STREAMINFO block header.
    static func flacHeader(rate: Int, channels: Int, frames: UInt64 = 16_000) -> Data {
        var b = [UInt8](repeating: 0, count: 42)
        b[0...3] = ArraySlice(Array("fLaC".utf8))
        b[4] = 0x80
        b[7] = 34
        b[18] = UInt8((rate >> 12) & 0xFF)
        b[19] = UInt8((rate >> 4) & 0xFF)
        b[20] = UInt8(((rate & 0x0F) << 4) | (((channels - 1) & 0x07) << 1))
        b[21] = UInt8((frames >> 32) & 0x0F)
        b[22] = UInt8((frames >> 24) & 0xFF)
        b[23] = UInt8((frames >> 16) & 0xFF)
        b[24] = UInt8((frames >> 8) & 0xFF)
        b[25] = UInt8(frames & 0xFF)
        return Data(b)
    }

    private static func padded(_ header: Data, to size: Int = 4096) -> Data {
        header + Data(repeating: 0x2A, count: max(0, size - header.count))
    }

    /// An old modification time, so the CLI is not taken to be still recording.
    private func age(_ folder: MeetingFolder) throws {
        for name in ["near_me.wav", "far_remote.wav", "near_me.flac", "far_remote.flac"]
        where exists(folder, name) {
            try FileManager.default.setAttributes(
                [.modificationDate: clock.now().addingTimeInterval(-86_400)],
                ofItemAtPath: folder.fileURL(name).path)
        }
    }

    /// A CLI call: near_me.wav and far_remote.wav of 4096 bytes, 48 kHz stereo headers.
    @discardableResult
    func cliWavCall(context: String? = "business", title: String? = "Vendor call") throws -> MeetingFolder {
        let folder = try callMeeting(context: context, title: title, format: "wav", profile: "obsbot")
        for name in ["near_me.wav", "far_remote.wav"] {
            try Self.padded(Self.wavHeader(rate: 48_000, channels: 2)).write(to: folder.fileURL(name))
        }
        try age(folder)
        return folder
    }

    /// A CLI in-person recording: far channel only.
    @discardableResult
    func cliWavInPerson() throws -> MeetingFolder {
        let folder = try inPersonMeeting(format: "wav", profile: "obsbot")
        try Self.padded(Self.wavHeader(rate: 48_000, channels: 2)).write(to: folder.fileURL("far_remote.wav"))
        try age(folder)
        return folder
    }

    /// A CLI call with only the far channel's audio.
    @discardableResult
    func cliFarOnlyCall() throws -> MeetingFolder {
        let folder = try cliWavCall()
        try FileManager.default.removeItem(at: folder.fileURL("near_me.wav"))
        return folder
    }

    /// A CLI call with only the near channel's audio.
    @discardableResult
    func cliNearOnly() throws -> MeetingFolder {
        let folder = try cliWavCall()
        try FileManager.default.removeItem(at: folder.fileURL("far_remote.wav"))
        return folder
    }

    /// A CLI folder with both channels and no meeting.json.
    @discardableResult
    func cliMeetingWithoutRecord() throws -> MeetingFolder {
        let folder = try cliWavCall()
        try FileManager.default.removeItem(at: folder.fileURL("meeting.json"))
        return folder
    }

    /// An iPhone recording: in person, far_remote.flac with the given STREAMINFO.
    @discardableResult
    func iPhoneFLACMeeting(rate: Int = 16_000, channels: Int = 1) throws -> MeetingFolder {
        let folder = try iPhoneMeeting()
        try Self.padded(Self.flacHeader(rate: rate, channels: channels)).write(to: folder.fileURL("far_remote.flac"))
        try age(folder)
        return folder
    }

    /// Every regular file in the folder, by name, with its bytes.
    func snapshot(_ folder: MeetingFolder) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for name in listing(folder) {
            result[name] = try Data(contentsOf: folder.fileURL(name))
        }
        return result
    }

    /// Every regular file in the folder, by name, with its modification date.
    func mtimes(_ folder: MeetingFolder) throws -> [String: Date] {
        var result: [String: Date] = [:]
        for name in listing(folder) {
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.fileURL(name).path)
            result[name] = attributes[.modificationDate] as? Date
        }
        return result
    }

    /// Saves a state the way the CLI writes it: no phase and no started_at (read as waiting).
    func saveCLIState(_ folder: MeetingFolder, slot: String, key: String, jobID: JobID = TestEnv.jobID) throws {
        let object: [String: Any] = ["jobs": [slot: ["job_id": jobID.rawValue, "key": key,
                                                     "submitted_at": "2026-11-28T10:00:00+01:00"]]]
        try JSONSerialization.data(withJSONObject: object).write(to: folder.fileURL(".earmark.json"))
    }
}
