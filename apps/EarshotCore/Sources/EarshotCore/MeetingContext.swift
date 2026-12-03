import Foundation

public enum MeetingContext: String, Sendable, Codable, CaseIterable {
    case business, personal

    /// "Business" or "Personal".
    public var title: String {
        switch self {
        case .business: return "Business"
        case .personal: return "Personal"
        }
    }

    /// infer_context_from_dir: `meetingFolder` equal to or under personalRoot
    /// gives .personal; else under businessRoot gives .business; else nil.
    /// Paths are compared as standardized path components, case-sensitively.
    public static func infer(meetingFolder: URL, personalRoot: URL?, businessRoot: URL?) -> MeetingContext? {
        let meeting = components(meetingFolder)
        if let personalRoot, isUnder(meeting, root: components(personalRoot)) { return .personal }
        if let businessRoot, isUnder(meeting, root: components(businessRoot)) { return .business }
        return nil
    }

    private static func components(_ url: URL) -> [[Unicode.Scalar]] {
        url.standardizedFileURL.pathComponents.map { Array($0.unicodeScalars) }
    }

    private static func isUnder(_ path: [[Unicode.Scalar]], root: [[Unicode.Scalar]]) -> Bool {
        path.count >= root.count && Array(path[..<root.count]) == root
    }
}

/// A meetings folder holding business/ and personal/.
public struct MeetingsRoot: Sendable, Hashable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func folder(for context: MeetingContext) -> URL {
        url.appendingPathComponent(context.rawValue, isDirectory: true)
    }

    public func context(of meetingFolder: URL) -> MeetingContext? {
        MeetingContext.infer(meetingFolder: meetingFolder,
                             personalRoot: folder(for: .personal),
                             businessRoot: folder(for: .business))
    }

    /// Creates a new meeting folder under folder(for: context), or directly
    /// in `url` when context is nil. Creates the context folder if missing.
    public func createMeeting(context: MeetingContext?, startedAt: Date, title: String?,
                              timeZone: TimeZone) throws -> MeetingFolder {
        let parent = context.map { folder(for: $0) } ?? url
        return try MeetingFolder.create(in: parent, startedAt: startedAt, title: title, timeZone: timeZone)
    }
}
