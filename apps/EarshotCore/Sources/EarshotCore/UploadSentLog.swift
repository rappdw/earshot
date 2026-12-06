import Foundation

/// When every byte of each running background upload was first sent, by
/// ticket id. Holds upload ids and times only (DESIGN 4.8, step 24m). Not
/// thread-safe: one PhoneTranscriber owns it.
public struct UploadSentLog: Sendable {
    private struct Entry: Codable {
        let sentAt: Int64
        let ticket: UUID

        enum CodingKeys: String, CodingKey {
            case sentAt = "sent_at"
            case ticket
        }
    }

    private struct Document: Codable {
        let uploads: [Entry]
    }

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// [:] when the file is missing, unreadable, or not this format. Times are whole seconds.
    public func load() -> [UUID: Date] {
        guard let data = try? Data(contentsOf: fileURL),
              let document = try? JSONDecoder().decode(Document.self, from: data) else { return [:] }
        var result: [UUID: Date] = [:]
        for entry in document.uploads {
            result[entry.ticket] = Date(timeIntervalSince1970: TimeInterval(entry.sentAt))
        }
        return result
    }

    /// Writes atomically (AtomicFile.write). An empty dictionary removes the
    /// file (a missing file is not an error). Throws when it cannot write.
    public func save(_ entries: [UUID: Date]) throws {
        if entries.isEmpty {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            return
        }
        let sorted = entries.sorted { $0.key.uuidString < $1.key.uuidString }
            .map { Entry(sentAt: Int64($0.value.timeIntervalSince1970.rounded(.down)), ticket: $0.key) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try AtomicFile.write(try encoder.encode(Document(uploads: sorted)), to: fileURL)
    }
}
