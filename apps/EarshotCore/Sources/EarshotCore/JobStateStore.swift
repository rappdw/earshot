import Foundation

/// Where a runner keeps its state. One runner at a time per store.
public protocol JobStateStore: Sendable {
    /// nil when there is no state, or it cannot be read or decoded.
    func load() throws -> JobState?
    func save(_ state: JobState) throws
    func clear() throws
}

/// The job state files of a meeting folder (DESIGN 4.2).
public struct MeetingJobStateFile: JobStateStore {
    public enum Slot: Sendable, Equatable {
        case transcription(channel: String)   // .earmark.json, jobs[channel]
        case summary                          // .earmark-summary.json, the whole object
    }

    public static let transcriptionFileName = ".earmark.json"
    public static let summaryFileName = ".earmark-summary.json"
    public static let farChannel = "far"
    public static let nearChannel = "near"
    /// The slot channel of a two-channel call sent to /v1/calls.
    public static let callChannel = "call"

    public let folder: URL
    public let slot: Slot

    public init(folder: URL, slot: Slot) {
        self.folder = folder
        self.slot = slot
    }

    public var fileURL: URL {
        switch slot {
        case .transcription: return folder.appendingPathComponent(Self.transcriptionFileName)
        case .summary: return folder.appendingPathComponent(Self.summaryFileName)
        }
    }

    private static let pretty: JSONSerialization.WritingOptions =
        [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

    public func load() throws -> JobState? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        switch slot {
        case .summary:
            return try? JSONDecoder().decode(JobState.self, from: data)
        case .transcription(let channel):
            guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let jobs = top["jobs"] as? [String: Any],
                  let entry = jobs[channel],
                  JSONSerialization.isValidJSONObject(entry),
                  let entryData = try? JSONSerialization.data(withJSONObject: entry)
            else { return nil }
            return try? JSONDecoder().decode(JobState.self, from: entryData)
        }
    }

    public func save(_ state: JobState) throws {
        switch slot {
        case .summary:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(state).write(to: fileURL, options: [.atomic])
        case .transcription(let channel):
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let entry = try JSONSerialization.jsonObject(with: try encoder.encode(state))
            var top = readTop()
            var jobs = top["jobs"] as? [String: Any] ?? [:]
            jobs[channel] = entry
            top["jobs"] = jobs
            try write(top)
        }
    }

    public func clear() throws {
        switch slot {
        case .summary:
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
        case .transcription(let channel):
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
            var top = readTop()
            var jobs = top["jobs"] as? [String: Any] ?? [:]
            jobs.removeValue(forKey: channel)
            if jobs.isEmpty {
                try FileManager.default.removeItem(at: fileURL)
            } else {
                top["jobs"] = jobs
                try write(top)
            }
        }
    }

    private func readTop() -> [String: Any] {
        guard let data = try? Data(contentsOf: fileURL),
              let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [:] }
        return top
    }

    private func write(_ top: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: top, options: Self.pretty)
        try data.write(to: fileURL, options: [.atomic])
    }
}
