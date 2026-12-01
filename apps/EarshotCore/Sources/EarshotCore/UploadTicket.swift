import Foundation

/// What a background upload carries in its `taskDescription`, so the app can
/// tell after a relaunch which meeting and job slot an answer belongs to.
public struct UploadTicket: Sendable, Equatable, Codable {
    public static let prefix = "earshot-upload/1 "
    public let id: UUID
    /// The caller's reference to the meeting. Step 14 uses the job's request
    /// key, never a folder name or a title: the description is handed to the
    /// system's transfer service. Opaque here, non-empty.
    public let meeting: String
    /// The job state slot, for example "far". Opaque here, non-empty.
    public let slot: String
    /// The body's file name inside the staging directory.
    public let bodyFileName: String
    public let createdAt: Date

    /// nil unless `upload.bodyURL` sits directly in `stagingDirectory`
    /// (compared after `standardizedFileURL`), `meeting` and `slot` are
    /// non-empty, and the file name is valid.
    public init?(upload: PreparedUpload, meeting: String, slot: String,
                 stagingDirectory: URL, createdAt: Date, id: UUID = UUID()) {
        let body = upload.bodyURL.standardizedFileURL
        let staging = stagingDirectory.standardizedFileURL
        guard body.deletingLastPathComponent().path == staging.path,
              !meeting.isEmpty, !slot.isEmpty,
              Self.isValidFileName(body.lastPathComponent) else { return nil }
        self.id = id
        self.meeting = meeting
        self.slot = slot
        self.bodyFileName = body.lastPathComponent
        self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
    }

    private enum CodingKeys: String, CodingKey {
        case id, meeting, slot
        case bodyFileName = "body_file"
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let meeting = try c.decode(String.self, forKey: .meeting)
        let slot = try c.decode(String.self, forKey: .slot)
        let file = try c.decode(String.self, forKey: .bodyFileName)
        guard !meeting.isEmpty, !slot.isEmpty, Self.isValidFileName(file) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "invalid upload ticket"))
        }
        self.id = try c.decode(UUID.self, forKey: .id)
        self.meeting = meeting
        self.slot = slot
        self.bodyFileName = file
        self.createdAt = Date(timeIntervalSince1970: TimeInterval(try c.decode(Int64.self, forKey: .createdAt)))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(meeting, forKey: .meeting)
        try c.encode(slot, forKey: .slot)
        try c.encode(bodyFileName, forKey: .bodyFileName)
        try c.encode(Int64(createdAt.timeIntervalSince1970.rounded(.down)), forKey: .createdAt)
    }

    /// `prefix` + JSON (sorted keys, dates as whole seconds since 1970).
    public var taskDescription: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(self)) ?? Data()
        return Self.prefix + String(decoding: data, as: UTF8.self)
    }

    /// nil for nil, a missing prefix, bad JSON, or any field that fails validation.
    public init?(taskDescription: String?) {
        guard let taskDescription, taskDescription.hasPrefix(Self.prefix) else { return nil }
        let json = String(taskDescription.dropFirst(Self.prefix.count))
        guard let ticket = try? JSONDecoder().decode(UploadTicket.self, from: Data(json.utf8)) else {
            return nil
        }
        self = ticket
    }

    /// stagingDirectory/bodyFileName.
    public func bodyURL(in stagingDirectory: URL) -> URL {
        stagingDirectory.appendingPathComponent(bodyFileName)
    }

    /// Non-empty, not "." or "..", no "/", "\" or NUL, at most 255 UTF-8 bytes.
    static func isValidFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 255 else { return false }
        return !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0.value == 0 }
    }
}
