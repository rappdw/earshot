import Foundation

public enum RecordingPhaseName: String, Sendable, CaseIterable { case idle, recording, paused, interrupted }

public enum RecordingPhase: Sendable, Equatable {
    case idle
    case recording
    /// Paused by the user.
    case paused
    /// Paused by the system.
    case interrupted(autoResume: Bool)

    public var name: RecordingPhaseName {
        switch self {
        case .idle: return .idle
        case .recording: return .recording
        case .paused: return .paused
        case .interrupted: return .interrupted
        }
    }
}

public enum RecordingStopReason: String, Sendable, CaseIterable {
    case manual
    /// Recovered after the app was killed.
    case interrupted
    case lowStorage = "low-storage"
    case recorderExited = "recorder-exited"
}

public enum RecordingNotice: String, Sendable, CaseIterable {
    case waitingForInterruption, tapResumeAfterInterruption, couldNotResume, storageLow,
         stoppedLowStorage, stoppedRecorderFailed, recoveredAfterClose

    public var message: String {
        switch self {
        case .waitingForInterruption:
            return "Recording is paused while another app uses the microphone. It continues when that ends."
        case .tapResumeAfterInterruption:
            return "Recording is paused because another app used the microphone. Tap Resume to continue."
        case .couldNotResume:
            return "\(AppName.display) could not restart the microphone. It tries again when you open \(AppName.display), or tap Resume."
        case .storageLow:
            return "Storage is almost full. \(AppName.display) stops the recording before it runs out."
        case .stoppedLowStorage:
            return "The recording stopped because storage is almost full. What was recorded is saved."
        case .stoppedRecorderFailed:
            return "The recording stopped because the microphone or the file failed. What was recorded is saved."
        case .recoveredAfterClose:
            return "A recording that was cut short when \(AppName.display) closed has been saved."
        }
    }
}

public enum RecordingStartError: Error, Sendable, Equatable, CustomStringConvertible, CaseIterable {
    case alreadyRecording, microphoneDenied, notEnoughSpace, couldNotStartMicrophone, couldNotCreateFolder

    public var message: String {
        switch self {
        case .alreadyRecording:
            return "A recording is already running."
        case .microphoneDenied:
            return "\(AppName.display) is not allowed to use the microphone. Tap Open Settings and turn on Microphone."
        case .notEnoughSpace:
            return "There is not enough free space to record. Free at least 200 MB and try again."
        case .couldNotStartMicrophone:
            return "\(AppName.display) could not start the microphone. If a call is active, end it and try again."
        case .couldNotCreateFolder:
            return "\(AppName.display) could not create the meeting folder."
        }
    }

    public var description: String { message }
}

public enum MicrophonePermission: String, Sendable, CaseIterable { case undetermined, denied, granted }

public enum MicrophoneGate: Sendable, Equatable {
    case ask, refuse, proceed

    public static func decide(_ permission: MicrophonePermission) -> MicrophoneGate {
        switch permission {
        case .undetermined: return .ask
        case .denied: return .refuse
        case .granted: return .proceed
        }
    }
}

public enum RecordingStorage {
    public static let minimumBytesToStart: Int64 = 200_000_000
    public static let lowBelowBytes: Int64 = 200_000_000
    public static let stopBelowBytes: Int64 = 50_000_000
    /// 10 s of audio.
    public static let checkEveryFrames: Int64 = 160_000

    public enum Level: Sendable, Equatable { case ok, low, critical }

    /// nil (unknown) is ok; below stopBelowBytes is critical; below lowBelowBytes is low.
    public static func level(availableBytes: Int64?) -> Level {
        guard let bytes = availableBytes else { return .ok }
        if bytes < stopBelowBytes { return .critical }
        if bytes < lowBelowBytes { return .low }
        return .ok
    }

    /// nil is allowed.
    public static func canStart(availableBytes: Int64?) -> Bool {
        guard let bytes = availableBytes else { return true }
        return bytes >= minimumBytesToStart
    }
}

public enum RecordingTimeText {
    /// Whole seconds, floored: "M:SS" under an hour, "H:MM:SS" from one hour.
    /// Negative and non-finite values give "0:00".
    public static func elapsed(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 1 else { return "0:00" }
        let total = Int(min(seconds, 359_999 * 3600 + 3599).rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        let ss = secs < 10 ? "0\(secs)" : "\(secs)"
        if hours == 0 { return "\(minutes):\(ss)" }
        let mm = minutes < 10 ? "0\(minutes)" : "\(minutes)"
        return "\(hours):\(mm):\(ss)"
    }
}

public enum PhoneMeetingsLocation {
    public static let folderName = "Meetings"

    /// applicationSupport/Meetings
    public static func root(applicationSupport: URL) -> URL {
        applicationSupport.appendingPathComponent(folderName, isDirectory: true)
    }

    public static let uploadStagingFolderName = "Uploads"

    /// applicationSupport/Uploads. Not inside Meetings, so the library never sees it.
    public static func uploadStaging(applicationSupport: URL) -> URL {
        applicationSupport.appendingPathComponent(uploadStagingFolderName, isDirectory: true)
    }

    public static let outgoingFolderName = "Outgoing"

    /// temporaryDirectory/Outgoing: the files of a share in progress.
    public static func outgoing(temporaryDirectory: URL) -> URL {
        temporaryDirectory.appendingPathComponent(outgoingFolderName, isDirectory: true)
    }

    public static let deletionQueueFileName = ".earmark-deletions.json"

    /// root/.earmark-deletions.json. Hidden, so the library never sees it.
    public static func deletionQueue(root: URL) -> URL {
        root.appendingPathComponent(deletionQueueFileName)
    }

    public static let uploadSentLogFileName = ".earshot-upload-sent.json"

    /// root/.earshot-upload-sent.json. Hidden, so the library never sees it.
    public static func uploadSentLog(root: URL) -> URL {
        root.appendingPathComponent(uploadSentLogFileName)
    }

    public static let linkLedgerFileName = ".earshot-links.json"

    /// root/.earshot-links.json: the links not yet made into meetings. Hidden,
    /// so the library never sees it.
    public static func linkLedger(root: URL) -> URL {
        root.appendingPathComponent(linkLedgerFileName)
    }

    public static let summaryWarmStampFileName = ".earshot-summary-warm.json"

    /// root/.earshot-summary-warm.json. Hidden, so the library never sees it.
    public static func summaryWarmStamp(root: URL) -> URL {
        root.appendingPathComponent(summaryWarmStampFileName)
    }

    /// root/name as a MeetingFolder, or nil when `name` is empty, holds "/" or
    /// NUL, starts with "." (so ".", ".." and hidden names), or is not an
    /// existing directory. Folder names that come from the screen go through here.
    public static func folder(named name: String, in root: URL) -> MeetingFolder? {
        guard !name.isEmpty, !name.hasPrefix("."),
              !name.unicodeScalars.contains(where: { $0 == "/" || $0.value == 0 }) else { return nil }
        let url = root.appendingPathComponent(name, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return MeetingFolder(url: url)
    }
}
