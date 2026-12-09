import Foundation

public enum AppPlatform: String, Sendable, CaseIterable { case iPhone, mac }

public enum SetupNotice: Sendable, Equatable {
    case tokenMissing
    case tokenRejected
    case keychainUnavailable(TokenStoreError)
    case meetingsFolderMissing
    case meetingsFolderUnavailable

    public var message: String {
        switch self {
        case .tokenMissing:
            return "No earmark token is stored on this device. Enter your token."
        case .tokenRejected:
            return "earmark no longer accepts the stored token. Enter a new one from the operator."
        case .keychainUnavailable(let error):
            return error.messageWithHint
        case .meetingsFolderMissing:
            return "Choose the folder where \(AppName.display) keeps your meetings."
        case .meetingsFolderUnavailable:
            return "\(AppName.display) can no longer open the meetings folder. It may have been moved or deleted. Choose it again."
        }
    }
}

public enum AppRoute: Sendable, Equatable {
    case loading
    case setup(SetupMode, notice: SetupNotice?)
    case chooseMeetingsFolder(notice: SetupNotice)
    case ready
}

public enum AppRouting {
    /// Which screen to show at launch, in order: no usable server address is
    /// first-run setup; a token the Keychain cannot read or one that is absent
    /// is the token screen; on the Mac a missing or lost folder is the folder
    /// chooser; otherwise ready.
    public static func launch(serverURLText: String?, token: StoredTokenState,
                              meetingsFolder: MeetingsFolderStatus) -> AppRoute {
        guard let text = serverURLText, EarmarkEndpoint(string: text) != nil else {
            return .setup(.firstRun, notice: nil)
        }
        switch token {
        case .unreadable(let error):
            return .setup(.replaceToken, notice: .keychainUnavailable(error))
        case .absent:
            return .setup(.replaceToken, notice: .tokenMissing)
        case .present:
            break
        }
        switch meetingsFolder {
        case .notChosen: return .chooseMeetingsFolder(notice: .meetingsFolderMissing)
        case .unavailable: return .chooseMeetingsFolder(notice: .meetingsFolderUnavailable)
        case .notNeeded, .available: return .ready
        }
    }

    /// Anything but a setup route goes to the token screen. A setup route is
    /// returned unchanged.
    public static func afterTokenRejected(_ current: AppRoute) -> AppRoute {
        switch current {
        case .setup: return current
        case .loading, .ready, .chooseMeetingsFolder:
            return .setup(.replaceToken, notice: .tokenRejected)
        }
    }

    /// A setup route is returned unchanged; anything else becomes
    /// .chooseMeetingsFolder(notice: .meetingsFolderUnavailable).
    public static func afterMeetingsFolderLost(_ current: AppRoute) -> AppRoute {
        switch current {
        case .setup: return current
        case .loading, .ready, .chooseMeetingsFolder:
            return .chooseMeetingsFolder(notice: .meetingsFolderUnavailable)
        }
    }
}
