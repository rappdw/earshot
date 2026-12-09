import Foundation

/// Why a Mac recording could not start. Every message is a fixed sentence;
/// only a device name chosen by the user is placed in one.
public enum MacRecordingStartError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyRecording, microphoneDenied, noMicrophone
    case microphoneNotConnected(name: String)
    case systemAudioDenied
    case couldNotStartCapture(status: Int32)
    case couldNotCreateFolder
    /// The chosen current folder of the context cannot be reached (an unplugged disk).
    case contextFolderUnavailable(MeetingContext)

    public var message: String {
        switch self {
        case .alreadyRecording:
            return "A recording is already running."
        case .microphoneDenied:
            return "\(AppName.display) is not allowed to use the microphone. Allow it in System Settings, Privacy and Security, Microphone."
        case .noMicrophone:
            return "There is no microphone to record from. Connect one, or choose one in \(AppName.display)'s Settings."
        case .microphoneNotConnected(let name):
            return "The microphone \"\(name)\" is not connected. Connect it, or choose another one in \(AppName.display)'s Settings. Nothing was recorded."
        case .systemAudioDenied:
            return "\(AppName.display) is not allowed to record system audio. Allow it in System Settings, Privacy and Security, Screen and System Audio Recording, then try again."
        case .couldNotStartCapture(let status):
            return "\(AppName.display) could not start recording (status \(status))."
        case .couldNotCreateFolder:
            return "\(AppName.display) could not create the recording folder."
        case .contextFolderUnavailable(let context):
            return "The \(context.title) folder cannot be found. Reconnect its disk, or choose another folder for \(context.title) in \(AppName.display)'s Settings. Nothing was recorded."
        }
    }

    public var description: String { message }
}

/// A line shown after a recording that ended on its own or needs attention.
public enum MacRecordingNotice: String, Sendable, CaseIterable {
    case microphoneStopped, systemAudioStopped, fileFailed, macWentToSleep,
         waitingForMeetingsFolder, deliveryFailed, recoveredAfterClose, unfinishedCopyKept,
         waitingForContextFolder

    public var message: String {
        switch self {
        case .microphoneStopped:
            return "The recording stopped because the microphone stopped sending audio. It may have been disconnected. What was recorded is saved."
        case .systemAudioStopped:
            return "The recording stopped because system audio stopped arriving. What was recorded is saved."
        case .fileFailed:
            return "The recording stopped because its file could not be written. What was recorded is saved."
        case .macWentToSleep:
            return "The recording stopped because the Mac went to sleep. What was recorded is saved."
        case .waitingForMeetingsFolder:
            return "\(AppName.display) cannot find the meetings folder. Your recording is kept in \(AppName.display) until you choose the folder again."
        case .deliveryFailed:
            return "\(AppName.display) could not move a recording into the meetings folder. It tries again the next time a recording stops or \(AppName.display) starts."
        case .recoveredAfterClose:
            return "A recording that was cut short when \(AppName.display) closed has been saved."
        case .unfinishedCopyKept:
            return "\(AppName.display) found an unfinished copy of a recording in the meetings folder, in a hidden folder whose name starts with \(RecordingDelivery.incomingPrefix). \(AppName.display) left it alone. Check it before you delete it."
        case .waitingForContextFolder:
            return ContextFolderNotice.waitingForContextFolder
        }
    }
}

public enum RecorderActivity: Sendable, Equatable {
    case idle, starting, recording(elapsedSeconds: Double), saving
}

/// What the menu-bar item shows.
public struct MenuBarAppearance: Sendable, Equatable {
    public let symbolName: String
    /// Shown next to the symbol.
    public let text: String?
    public let accessibilityLabel: String
    public let isRecording: Bool

    public init(symbolName: String, text: String?, accessibilityLabel: String, isRecording: Bool) {
        self.symbolName = symbolName
        self.text = text
        self.accessibilityLabel = accessibilityLabel
        self.isRecording = isRecording
    }

    public static func of(_ activity: RecorderActivity) -> MenuBarAppearance {
        switch activity {
        case .idle:
            return MenuBarAppearance(symbolName: "waveform", text: nil,
                                     accessibilityLabel: AppName.display, isRecording: false)
        case .starting:
            return MenuBarAppearance(symbolName: "record.circle", text: "Starting",
                                     accessibilityLabel: "\(AppName.display), starting a recording", isRecording: true)
        case .recording(let seconds):
            let elapsed = RecordingTimeText.elapsed(seconds)
            return MenuBarAppearance(symbolName: "record.circle.fill", text: elapsed,
                                     accessibilityLabel: "\(AppName.display), recording, \(elapsed)", isRecording: true)
        case .saving:
            return MenuBarAppearance(symbolName: "waveform", text: "Saving",
                                     accessibilityLabel: "\(AppName.display), saving a recording", isRecording: false)
        }
    }
}

/// The menu's fields (step 24f): the destination is a sticky
/// RecordingChoice and survives a recording; only the title is cleared.
public struct RecorderForm: Sendable, Equatable {
    public var title: String
    public var mode: CaptureMode
    public private(set) var destinationChoice: RecordingChoice<RecordingDestination>

    /// business, personal or the meetings folder itself.
    public var destination: RecordingDestination { destinationChoice.value }
    /// Whether the user picked a destination in this process.
    public var destinationEdited: Bool { destinationChoice.isChosen }

    public static func initial(settings: EarshotSettings) -> RecorderForm {
        RecorderForm(title: "", mode: .call,
                     destinationChoice: RecordingChoice(start: RecordingChoices.macStart(settings)))
    }

    @discardableResult
    public mutating func choose(_ destination: RecordingDestination, locked: Bool) -> Bool {
        destinationChoice.choose(destination, locked: locked)
    }

    /// An unchosen destination follows the settings; a chosen one is kept.
    public mutating func refresh(settings: EarshotSettings, locked: Bool) {
        destinationChoice.refresh(start: RecordingChoices.macStart(settings), locked: locked)
    }

    /// After a recording: title "". Mode and destination are kept.
    public mutating func recordingEnded() {
        title = ""
    }
}

/// A warning shown while a recording runs; it never stops the recording.
public enum MacRecordingWarning: Sendable, Equatable {
    case silentMicrophone(deviceName: String)
    /// An explicit choice is silent and another app uses a different microphone.
    case silentMicrophoneOtherInUse(deviceName: String, otherName: String)

    public var message: String {
        switch self {
        case .silentMicrophone(let name):
            return "\(name) has sent no sound for 30 seconds, so your side of the call is not being heard. \(AppName.display) is still recording. Check the microphone (is the Mac's lid closed?), or stop and choose another microphone in \(AppName.display)'s Settings."
        case .silentMicrophoneOtherInUse(let name, let other):
            return "\(name) has sent no sound for 30 seconds, so your side of the call is not being heard. Another app is using \(other). \(AppName.display) is still recording."
        }
    }

    public static let notificationTitle = "Your side of the call is not being heard"

    public var notificationBody: String {
        switch self {
        case .silentMicrophone(let name):
            return "\(name) has sent no sound for 30 seconds. \(AppName.display) is still recording. Open \(AppName.display) in the menu bar to see more."
        case .silentMicrophoneOtherInUse(let name, let other):
            return "\(name) has sent no sound for 30 seconds. Another app is using \(other). Open \(AppName.display) in the menu bar to switch to it."
        }
    }

    public static func switchButtonTitle(deviceName: String) -> String {
        "Switch to \(deviceName)"
    }
}
