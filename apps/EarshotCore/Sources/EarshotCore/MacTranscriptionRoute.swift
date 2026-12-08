import Foundation

/// Which earmark job a Mac recording goes to (DESIGN 4.11).
public enum MacTranscriptionRoute: Sendable, Equatable {
    /// Both channels to POST /v1/calls, slot "call".
    case call(near: URL, far: URL)
    /// One channel to POST /v1/transcriptions, slot = channel.rawValue, with that speaker.
    case single(channel: MeetingChannel, audio: URL, speaker: String)
    /// Nothing to send.
    case none

    /// The route for a folder. Reads only file sizes.
    /// usable(c) = folder.audio(c) exists as a file of at least LibraryPending.minimumAudioBytes.
    /// 1. record.isInPerson: usable(.far) ? .single(.far, ROOM) : .none
    /// 2. usable(.near) && usable(.far): .call
    /// 3. usable(.far): .single(.far, REMOTE)
    /// 4. usable(.near): .single(.near, SpeakerLabel.near(userName:))
    /// 5. .none
    public static func choose(folder: MeetingFolder, record: MeetingRecord,
                              userName: String?) -> MacTranscriptionRoute {
        choose(folder: folder, isInPerson: record.isInPerson, userName: userName)
    }

    /// The same rules with the mode given: used for meetings whose record
    /// may be missing (the CLI's), which count as calls.
    public static func choose(folder: MeetingFolder, isInPerson: Bool,
                              userName: String?) -> MacTranscriptionRoute {
        let near = usableAudio(folder, .near)
        let far = usableAudio(folder, .far)
        if isInPerson {
            guard let far else { return .none }
            return .single(channel: .far, audio: far, speaker: SpeakerLabel.room)
        }
        if let near, let far { return .call(near: near, far: far) }
        if let far { return .single(channel: .far, audio: far, speaker: SpeakerLabel.remote) }
        if let near {
            return .single(channel: .near, audio: near, speaker: SpeakerLabel.near(userName: userName))
        }
        return .none
    }

    /// "call", "far" or "near"; nil for .none.
    public var slotName: String? {
        switch self {
        case .call: return MeetingJobStateFile.callChannel
        case .single(let channel, _, _): return channel.rawValue
        case .none: return nil
        }
    }

    /// Sum of the route's audio file sizes; nil for .none.
    public var audioBytes: Int64? {
        switch self {
        case .call(let near, let far): return Self.size(of: near) + Self.size(of: far)
        case .single(_, let audio, _): return Self.size(of: audio)
        case .none: return nil
        }
    }

    private static func usableAudio(_ folder: MeetingFolder, _ channel: MeetingChannel) -> URL? {
        guard let url = folder.audio(channel), size(of: url) >= LibraryPending.minimumAudioBytes else { return nil }
        return url
    }

    private static func size(of url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

/// Where the Mac keeps what transcription needs, inside the app's container.
public enum MacTranscriptionLocation {
    public static let folderName = "Transcription"

    /// applicationSupport/Transcription
    public static func folder(applicationSupport: URL) -> URL {
        applicationSupport.appendingPathComponent(folderName, isDirectory: true)
    }

    /// applicationSupport/Transcription/Uploads
    public static func uploadStaging(applicationSupport: URL) -> URL {
        folder(applicationSupport: applicationSupport).appendingPathComponent("Uploads", isDirectory: true)
    }

    /// applicationSupport/Transcription/earmark-deletions.json
    public static func deletionQueue(applicationSupport: URL) -> URL {
        folder(applicationSupport: applicationSupport).appendingPathComponent("earmark-deletions.json")
    }

    /// applicationSupport/Transcription/summary-warm.json
    public static func summaryWarmStamp(applicationSupport: URL) -> URL {
        folder(applicationSupport: applicationSupport).appendingPathComponent("summary-warm.json")
    }
}
