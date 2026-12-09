import Foundation
import EarshotCore

/// A temp "group container" with a Shares folder, and handoffs written as raw JSON the way
/// the extension writes them (never through ShareHandoff.encoded, so the tests do not
/// depend on the code they check).
final class ShareFiles: @unchecked Sendable {
    static let shareTime = "2026-11-28T09:00:00Z"

    let container: URL
    let folder: URL

    /// `createFolder: false` is an app that has not been set up since it was installed.
    init(createFolder: Bool = true) throws {
        container = try RepoFiles.temporaryDirectory()
        folder = ShareInbox.folder(inGroupContainer: container)
        if createFolder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    func cleanup() { try? FileManager.default.removeItem(at: container) }

    var inbox: ShareInbox { ShareInbox(folder: folder) }

    /// Writes <id>.json and returns the id.
    @discardableResult
    func writeHandoff(id: String = UUID().uuidString, url: String = LinkHarness.youtube,
                      sharedAt: String = ShareFiles.shareTime, jobID: String? = nil,
                      prompt: String? = nil, language: String? = nil, name: String? = nil) throws -> String {
        let object: [String: Any] = [
            "id": id, "initial_prompt": prompt.map { $0 as Any } ?? NSNull(),
            "job_id": jobID.map { $0 as Any } ?? NSNull(), "language": language.map { $0 as Any } ?? NSNull(),
            "schema": 1, "shared_at": sharedAt, "url": url,
        ]
        let data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.sortedKeys, .withoutEscapingSlashes])
        try data.write(to: folder.appendingPathComponent(name ?? id + ".json"))
        return id
    }

    func write(_ text: String, named name: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    func write(_ data: Data, named name: String) throws {
        try data.write(to: folder.appendingPathComponent(name))
    }

    /// Every name in the Shares folder, sorted.
    func inboxNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    func read(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }

    /// The one handoff file as a JSON object; nil when there is not exactly one.
    func onlyHandoff() -> [String: Any]? {
        let names = inboxNames().filter { $0.hasSuffix(".json") }
        guard names.count == 1, let data = read(names[0]) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The name of the one handoff file.
    func onlyHandoffName() -> String? {
        let names = inboxNames().filter { $0.hasSuffix(".json") }
        return names.count == 1 ? names[0] : nil
    }
}

/// The refusal texts of contract section 19 (413, 415 and 422), read from apps/contract/api-v1.md.
/// A copy of the table parser in LinkFixedTextTests, which keeps its own private.
enum ContractRefusals {
    struct Row { let status: Int; let text: String }

    static func rows() throws -> [Row] {
        let contract = try String(contentsOf: RepoFiles.contract, encoding: .utf8)
        let lines = contract.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix("## 19. POST /v1/links") }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.endIndex
        var out: [Row] = []
        for line in lines[start..<end] where line.hasPrefix("| ") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 4 else { continue }
            let place = cells[1].replacingOccurrences(of: "`", with: "")
            var text = cells[2]
            guard let status = Int(place), [413, 415, 422].contains(status),
                  text.hasPrefix("`"), text.hasSuffix("`"), text.count > 2 else { continue }
            text.removeFirst()
            text.removeLast()
            out.append(Row(status: status, text: text))
        }
        return out
    }
}

/// Records the folders a protect closure was called with.
final class ShareProtectLog: @unchecked Sendable {
    private let lock = NSLock()
    private var folders: [URL] = []
    private var failing = false

    struct Refused: Error {}

    var calls: [URL] { lock.withLock { folders } }

    var closure: @Sendable (URL) throws -> Void {
        { [self] url in
            let fail = lock.withLock { () -> Bool in folders.append(url); return failing }
            if fail { throw Refused() }
        }
    }

    func setFailing(_ value: Bool) { lock.withLock { failing = value } }
}
