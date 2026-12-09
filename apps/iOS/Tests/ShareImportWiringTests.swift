import Foundation
import Testing
@testable import EarshotiOS

/// The import of shared links over the real URLSession transport and the stub protocol, and
/// real files: nothing leaves the process. Handoffs are written the way the extension writes
/// them. Tests wait on the model's own idle point, never on time.
@MainActor @Suite(.serialized) struct ShareImportWiringTests {
    private static let tokenText = "test-token-not-real-0005"
    private static let linkText = "https://youtu.be/k3Jx9Qp2LmA"
    private static let jobID = LinkEarmark.jobID
    private static let json = LinkEarmark.json
    private static let ledgerEmpty = #"{"links":[],"schema":1}"#

    private func makeRoot() throws -> (root: URL, shares: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-shares-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Meetings", isDirectory: true)
        let shares = base.appendingPathComponent("Shares", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shares, withIntermediateDirectories: true)
        return (root, shares)
    }

    private func remove(_ root: URL) {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    /// <id>.json with a fixed shared_at; `job` nil is a link waiting to be sent.
    @discardableResult
    private func writeHandoff(in shares: URL, job: String?, id: String = UUID().uuidString) throws -> String {
        let object: [String: Any] = [
            "id": id, "initial_prompt": NSNull(), "job_id": job.map { $0 as Any } ?? NSNull(),
            "language": NSNull(), "schema": 1, "shared_at": "2026-12-08T09:00:00Z", "url": Self.linkText,
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        try data.write(to: shares.appendingPathComponent(id + ".json"))
        return id
    }

    private func shareFiles(_ shares: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: shares.path)) ?? []).sorted()
    }

    private func calls(_ host: String) -> [String] {
        StubURLProtocol.requests(host: host).map { $0.method + " " + $0.url.path }
    }

    private func visibleFolders(_ root: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    private func record(_ root: URL, _ folder: String) throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent(folder).appendingPathComponent("meeting.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func sharedJobBecomesAMeeting() async throws {
        let (root, shares) = try makeRoot()
        defer { remove(root) }
        let host = "job.shares.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler())
        defer { StubURLProtocol.unregister(host: host) }

        let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                         token: Self.tokenText, sharesFolder: shares)
        try writeHandoff(in: shares, job: Self.jobID)
        await links.runPassAndWaitForTesting()

        let folders = visibleFolders(root)
        #expect(folders.count == 1)
        let meeting = try record(root, try #require(folders.first))
        #expect(meeting["mode"] as? String == "link")
        #expect(meeting["source_url"] as? String == Self.linkText)
        #expect(!calls(host).contains("POST /v1/links"), "the extension's job is followed, never sent again")
        #expect(!calls(host).contains("GET /v1/whoami"))
        #expect(shareFiles(shares).isEmpty)
        #expect(links.ledgerTextForTesting() == Self.ledgerEmpty)
    }

    @Test func savedLinkIsSentWhenActive() async throws {
        let (root, shares) = try makeRoot()
        defer { remove(root) }
        let host = "saved.shares.example.invalid"
        _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler())
        defer { StubURLProtocol.unregister(host: host) }

        let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                         token: Self.tokenText, sharesFolder: shares)
        try writeHandoff(in: shares, job: nil)
        await links.runPassAndWaitForTesting()

        #expect(calls(host).filter { $0 == "POST /v1/links" }.count == 1)
        let post = try #require(StubURLProtocol.requests(host: host).first { $0.method == "POST" })
        let body = try #require(JSONSerialization.jsonObject(with: post.body) as? [String: Any])
        #expect(body["url"] as? String == Self.linkText)
        #expect(visibleFolders(root).count == 1)
        #expect(shareFiles(shares).isEmpty)
        #expect(links.ledgerTextForTesting() == Self.ledgerEmpty)
    }

    @Test func sharedAndAddedGivesOneItem() async throws {
        // shared, then added: a refusal keeps the item in the list, so Add Link finds it there
        do {
            let (root, shares) = try makeRoot()
            defer { remove(root) }
            let host = "listed.shares.example.invalid"
            _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler(post: .answer(
                status: 422, headers: Self.json, body: Data(#"{"detail": "This links to a whole show."}"#.utf8))))
            defer { StubURLProtocol.unregister(host: host) }
            let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                             token: Self.tokenText, sharesFolder: shares)
            try writeHandoff(in: shares, job: nil)
            await links.runPassAndWaitForTesting()
            #expect(links.rows.count == 1)
            #expect(await links.add(Self.linkText) == .refused("This link is already in the list."))
            #expect(links.rows.count == 1)
            #expect(calls(host).filter { $0 == "POST /v1/links" }.count == 1)
        }
        // added, then shared: the meeting exists, the shared copy is dropped
        do {
            let (root, shares) = try makeRoot()
            defer { remove(root) }
            let host = "made.shares.example.invalid"
            _ = StubURLProtocol.register(host: host, handler: LinkEarmark.handler())
            defer { StubURLProtocol.unregister(host: host) }
            let links = LinkModel.forTesting(root: root, host: host, protocolClasses: [StubURLProtocol.self],
                                             token: Self.tokenText, sharesFolder: shares)
            #expect(await links.add(Self.linkText) == .added)
            await links.waitForIdleForTesting()
            #expect(visibleFolders(root).count == 1)
            try writeHandoff(in: shares, job: Self.jobID)
            await links.runPassAndWaitForTesting()
            #expect(visibleFolders(root).count == 1, "still one item")
            #expect(shareFiles(shares).isEmpty)
            #expect(links.rows.isEmpty)
            #expect(links.ledgerTextForTesting() == Self.ledgerEmpty)
        }
    }
}
