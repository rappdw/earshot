import Foundation

public enum SetupMode: String, Sendable, CaseIterable {
    case firstRun       // address and token; on the Mac also the meetings folder
    case replaceToken   // token only; the address is the stored one, read-only
    case changeServer   // address and token; a blank token keeps the stored one
}

public enum TokenProblem: Error, Sendable, Equatable, CaseIterable {
    case empty
    case invalid

    public var message: String {
        switch self {
        case .empty: return "Enter the token from the operator."
        case .invalid: return "This is not a valid token. Copy it again from the operator's message."
        }
    }
}

public enum SetupIssue: Error, Sendable, Equatable {
    case address(ServerAddressProblem)
    case token(TokenProblem)
    case connection(ConnectionFailure)
    case keychain(TokenStoreError)
    case meetingsFolderNotWritable
    case meetingsFolderNotKept

    /// Plain text. Never the address, the token or earmark's own words.
    public var message: String {
        switch self {
        case .address(let problem): return problem.message
        case .token(let problem): return problem.message
        case .connection(let failure): return failure.message
        case .keychain(let error): return error.messageWithHint
        case .meetingsFolderNotWritable: return "\(AppName.display) cannot write to this folder. Choose another one."
        case .meetingsFolderNotKept: return "\(AppName.display) could not keep access to this folder. Choose it again."
        }
    }
}

public enum SetupTokenSource: Sendable, Equatable {
    case entered(EarmarkToken)
    case stored                          // read from the TokenStore when checking
}

public struct SetupCheckRequest: Sendable, Equatable {
    public let endpoint: EarmarkEndpoint
    public let token: SetupTokenSource
    /// The form's generation when the check began.
    public let generation: Int

    public init(endpoint: EarmarkEndpoint, token: SetupTokenSource, generation: Int) {
        self.endpoint = endpoint
        self.token = token
        self.generation = generation
    }
}

public enum SetupStatus: Sendable, Equatable {
    case editing
    case checking(SetupCheckRequest)
    case accepted(SetupCheckRequest, ConnectionInfo)
    case failed(SetupIssue)

    var caseName: String {
        switch self {
        case .editing: return "editing"
        case .checking: return "checking"
        case .accepted: return "accepted"
        case .failed: return "failed"
        }
    }
}

/// The setup screen's state. Save is possible only after a check of exactly
/// the fields as they are now.
public struct SetupForm: Sendable, Equatable, CustomStringConvertible, CustomReflectable {
    public static let acceptedMessage = "earmark accepted the address and the token."
    public static let linkNotice =
        "This address came from a setup link. Check that it is the address the operator gave you, then enter your token."

    public let mode: SetupMode
    public let platform: AppPlatform
    public let hasStoredToken: Bool

    /// A change to a different value bumps `generation`, sets status to
    /// .editing and clears saveIssue.
    public var addressText: String {
        didSet { if addressText != oldValue { invalidate() } }
    }
    public var tokenText: String {
        didSet { if tokenText != oldValue, !isSettling { invalidate() } }
    }
    public private(set) var status: SetupStatus
    public private(set) var generation: Int
    /// The last Save failure; cleared by an edit, a new check or a folder choice.
    public private(set) var saveIssue: SetupIssue?
    public private(set) var meetingsFolderPath: String?
    public private(set) var meetingsFolderBookmark: Data?
    /// The normalized address a link put in the field; nil when none.
    public private(set) var linkedAddressText: String?
    private let hasStoredAddress: Bool
    private var isSettling = false

    public init(mode: SetupMode, platform: AppPlatform, storedAddress: String?, hasStoredToken: Bool) {
        self.mode = mode
        self.platform = platform
        self.hasStoredToken = hasStoredToken
        self.addressText = storedAddress ?? ""
        self.hasStoredAddress = !(storedAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.tokenText = ""
        self.status = .editing
        self.generation = 0
        self.saveIssue = nil
        self.meetingsFolderPath = nil
        self.meetingsFolderBookmark = nil
        self.linkedAddressText = nil
    }

    public var isAddressEditable: Bool { mode != .replaceToken || !hasStoredAddress }
    public var isTokenOptional: Bool { mode == .changeServer && hasStoredToken }
    public var needsMeetingsFolder: Bool { platform == .mac && mode == .firstRun }

    public var canCheck: Bool {
        if case .checking = status { return false }
        return true
    }

    public var canSave: Bool { readyToSave != nil }

    public var readyToSave: SetupCheckRequest? {
        guard case .accepted(let request, _) = status else { return nil }
        if needsMeetingsFolder && meetingsFolderBookmark == nil { return nil }
        return request
    }

    public var message: String? {
        if let saveIssue { return saveIssue.message }
        if case .failed(let issue) = status { return issue.message }
        return nil
    }

    public var acceptedText: String? {
        if case .accepted = status, saveIssue == nil { return Self.acceptedMessage }
        return nil
    }

    /// Validates the address, then the token. A problem becomes .failed and
    /// nothing is sent. Otherwise the form is .checking and the request is
    /// returned.
    public mutating func beginCheck() -> SetupCheckRequest? {
        saveIssue = nil
        let endpoint: EarmarkEndpoint
        switch ServerAddress.parse(addressText) {
        case .failure(let problem):
            status = .failed(.address(problem))
            return nil
        case .success(let parsed):
            endpoint = parsed
        }
        let source: SetupTokenSource
        if tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard isTokenOptional else {
                status = .failed(.token(.empty))
                return nil
            }
            source = .stored
        } else if let token = EarmarkToken(tokenText) {
            source = .entered(token)
        } else {
            status = .failed(.token(.invalid))
            return nil
        }
        let request = SetupCheckRequest(endpoint: endpoint, token: source, generation: generation)
        status = .checking(request)
        return request
    }

    /// Ignored unless the form is still checking this very request.
    public mutating func finishCheck(_ request: SetupCheckRequest, result: Result<ConnectionInfo, SetupIssue>) {
        guard case .checking(let current) = status, current == request else { return }
        switch result {
        case .success(let info): status = .accepted(request, info)
        case .failure(let issue): status = .failed(issue)
        }
    }

    /// Back to .editing if the form is still checking this request.
    public mutating func cancelCheck(_ request: SetupCheckRequest) {
        guard case .checking(let current) = status, current == request else { return }
        status = .editing
    }

    /// Only in .firstRun: sets addressText to endpoint.description (an edit like
    /// any other: a different value bumps generation and undoes a check) and
    /// remembers it. Returns false and changes nothing in any other mode.
    public mutating func fillAddressFromLink(_ endpoint: EarmarkEndpoint) -> Bool {
        guard mode == .firstRun else { return false }
        addressText = endpoint.description
        linkedAddressText = endpoint.description
        return true
    }

    /// linkNotice while addressText equals linkedAddressText, else nil.
    public var linkNoticeText: String? {
        guard let linkedAddressText, addressText == linkedAddressText else { return nil }
        return Self.linkNotice
    }

    public mutating func chooseMeetingsFolder(path: String, bookmark: Data) {
        meetingsFolderPath = path
        meetingsFolderBookmark = bookmark
        saveIssue = nil
    }

    public mutating func meetingsFolderFailed(_ issue: SetupIssue) { saveIssue = issue }

    public mutating func saveFailed(_ issue: SetupIssue) { saveIssue = issue }

    /// After a successful save: the token text is dropped without undoing the check.
    public mutating func didSave() {
        isSettling = true
        tokenText = ""
        isSettling = false
        saveIssue = nil
    }

    private mutating func invalidate() {
        generation += 1
        status = .editing
        saveIssue = nil
    }

    private var tokenSummary: String {
        tokenText.isEmpty ? "[empty]" : "[redacted]"
    }

    public var description: String {
        "SetupForm(mode: \(mode.rawValue), address: \(addressText), token: \(tokenSummary), status: \(status.caseName))"
    }

    public var customMirror: Mirror {
        Mirror(self, children: [
            (label: "mode", value: mode.rawValue as Any),
            (label: "address", value: addressText as Any),
            (label: "token", value: tokenSummary as Any),
            (label: "status", value: status.caseName as Any),
        ], displayStyle: .struct)
    }
}
