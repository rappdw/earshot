import Foundation

public enum MeetingChannel: String, Sendable, Codable, CaseIterable {
    /// CaseIterable order is the CLI's job order.
    case near, far

    public var audioBaseName: String {
        switch self {
        case .near: return "near_me"
        case .far: return "far_remote"
        }
    }
}

public enum SpeakerLabel {
    public static let you = "YOU", remote = "REMOTE", room = "ROOM"

    /// The user's name stripped of Python whitespace, or YOU when that is empty or nil.
    public static func near(userName: String?) -> String {
        let name = PythonText.strip(userName ?? "")
        return name.isEmpty ? you : name
    }

    /// ROOM or REMOTE.
    public static func far(isInPerson: Bool) -> String { isInPerson ? room : remote }

    public static func label(for channel: MeetingChannel, isInPerson: Bool, userName: String?) -> String {
        switch channel {
        case .near: return near(userName: userName)
        case .far: return far(isInPerson: isInPerson)
        }
    }
}

public enum MeetingAudio {
    /// find_audio's order: the .wav first, because a folder with both is an
    /// interrupted clean by the retired command-line tool, whose .flac may be cut short.
    public static let extensions = ["wav", "flac"]

    /// The first "<base>.<ext>" in `folder` that exists and is not a directory
    /// (symlinks followed), else nil.
    public static func find(_ channel: MeetingChannel, in folder: URL) -> URL? {
        for ext in extensions {
            let url = folder.appendingPathComponent("\(channel.audioBaseName).\(ext)")
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                return url
            }
        }
        return nil
    }
}
