import Foundation

/// Why a Mac recording could not start. Every message is a fixed sentence;
/// only a device name chosen by the user is placed in one.
public enum MacRecordingStartError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyRecording, microphoneDenied, noMicrophone
    case microphoneNotConnected(name: String)
    case systemAudioDenied
    case couldNotStartCapture(status: Int32)
    case couldNotCreateFolder

    public var message: String {
        switch self {
        case .alreadyRecording:
            return "A recording is already running."
        case .microphoneDenied:
            return "earshot is not allowed to use the microphone. Allow it in System Settings, Privacy and Security, Microphone."
        case .noMicrophone:
            return "There is no microphone to record from. Connect one, or choose one in earshot's Settings."
        case .microphoneNotConnected(let name):
            return "The microphone \"\(name)\" is not connected. Connect it, or choose another one in earshot's Settings. Nothing was recorded."
        case .systemAudioDenied:
            return "earshot is not allowed to record system audio. Allow it in System Settings, Privacy and Security, Screen and System Audio Recording, then try again."
        case .couldNotStartCapture(let status):
            return "earshot could not start recording (status \(status))."
        case .couldNotCreateFolder:
            return "earshot could not create the recording folder."
        }
    }

    public var description: String { message }
}

/// A line shown after a recording that ended on its own or needs attention.
public enum MacRecordingNotice: String, Sendable, CaseIterable {
    case microphoneStopped, systemAudioStopped, fileFailed, macWentToSleep,
         waitingForMeetingsFolder, deliveryFailed, recoveredAfterClose, unfinishedCopyKept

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
            return "earshot cannot find the meetings folder. Your recording is kept in earshot until you choose the folder again."
        case .deliveryFailed:
            return "earshot could not move a recording into the meetings folder. It tries again the next time a recording stops or earshot starts."
        case .recoveredAfterClose:
            return "A recording that was cut short when earshot closed has been saved."
        case .unfinishedCopyKept:
            return "earshot found an unfinished copy of a recording in the meetings folder, in a hidden folder whose name starts with .earshot-incoming-. earshot left it alone. Check it before you delete it."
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
                                     accessibilityLabel: "earshot", isRecording: false)
        case .starting:
            return MenuBarAppearance(symbolName: "record.circle", text: "Starting",
                                     accessibilityLabel: "earshot, starting a recording", isRecording: true)
        case .recording(let seconds):
            let elapsed = RecordingTimeText.elapsed(seconds)
            return MenuBarAppearance(symbolName: "record.circle.fill", text: elapsed,
                                     accessibilityLabel: "earshot, recording, \(elapsed)", isRecording: true)
        case .saving:
            return MenuBarAppearance(symbolName: "waveform", text: "Saving",
                                     accessibilityLabel: "earshot, saving a recording", isRecording: false)
        }
    }
}

/// The menu's fields. An untouched destination follows the settings; one the
/// user chose is kept until the recording is over.
public struct RecorderForm: Sendable, Equatable {
    public var title: String
    public var mode: CaptureMode
    public private(set) var destination: RecordingDestination
    public private(set) var destinationEdited: Bool

    public static func initial(settings: EarshotSettings) -> RecorderForm {
        RecorderForm(title: "", mode: .call, destination: RecordingDestination(settings.defaultContext),
                     destinationEdited: false)
    }

    public mutating func choose(_ destination: RecordingDestination) {
        self.destination = destination
        destinationEdited = true
    }

    /// An unedited destination follows the settings; an edited one is kept.
    public mutating func refresh(settings: EarshotSettings) {
        guard !destinationEdited else { return }
        destination = RecordingDestination(settings.defaultContext)
    }

    /// After a recording: title "", destination from settings, edited false; mode kept.
    public mutating func reset(settings: EarshotSettings) {
        title = ""
        destination = RecordingDestination(settings.defaultContext)
        destinationEdited = false
    }
}
