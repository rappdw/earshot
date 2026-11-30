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

/// How the two call channels are clocked. `combined` reads the mic and the
/// system-audio tap through one aggregate device, so both arrive for the same
/// frames. `separate` reads each on its own device and aligns them on host time.
public enum CaptureClocking: String, Sendable, CaseIterable {
    case combined, separate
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
}

public enum CaptureLayout {
    public static let sampleRate = 16_000
    public static let fileExtension = "flac"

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
