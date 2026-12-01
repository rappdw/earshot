import Foundation

/// How a recording is made: a call has two sources, an in-person meeting one.
public enum CaptureMode: String, Sendable, CaseIterable {
    case call
    case inPerson = "in-person"

    public var meetingMode: MeetingMode {
        switch self {
        case .call: return .call
        case .inPerson: return .inPerson
        }
    }
}

public enum CaptureSource: String, Sendable { case microphone, systemAudio }

public struct CaptureTrack: Sendable, Equatable {
    public let channel: MeetingChannel
    public let source: CaptureSource

    public init(channel: MeetingChannel, source: CaptureSource) {
        self.channel = channel
        self.source = source
    }

    /// "<channel.audioBaseName>.flac"
    public var fileName: String { "\(channel.audioBaseName).\(CaptureLayout.fileExtension)" }

    /// "<channel.audioBaseName>.wav": the live recording's file.
    public var recordingFileName: String { "\(channel.audioBaseName).\(CaptureLayout.recordingFileExtension)" }
}

public enum CaptureLayout {
    public static let sampleRate = 16_000
    public static let fileExtension = "flac"
    public static let recordingFileExtension = "wav"

    /// The single source of which files a recording makes, near first.
    /// call: [near/microphone, far/systemAudio]. in-person: [far/microphone],
    /// because the far channel of an in-person meeting is the whole room.
    public static func tracks(for mode: CaptureMode) -> [CaptureTrack] {
        switch mode {
        case .call:
            return [CaptureTrack(channel: .near, source: .microphone),
                    CaptureTrack(channel: .far, source: .systemAudio)]
        case .inPerson:
            return [CaptureTrack(channel: .far, source: .microphone)]
        }
    }
}
