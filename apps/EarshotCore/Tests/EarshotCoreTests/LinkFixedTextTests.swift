import Foundation
import Testing
import EarshotCore

/// The fixed texts of contract section 19, read from apps/contract/api-v1.md.
struct LinkFixedTextTests {
    private struct Row { let where_: String; let text: String }

    private func rows() throws -> [Row] {
        let contract = try String(contentsOf: RepoFiles.contract, encoding: .utf8)
        let lines = contract.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.hasPrefix("## 19. POST /v1/links") })
        let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.endIndex
        var out: [Row] = []
        for line in lines[start..<end] where line.hasPrefix("| ") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 4 else { continue }
            let place = cells[1].replacingOccurrences(of: "`", with: "")
            var text = cells[2]
            guard text.hasPrefix("`"), text.hasSuffix("`"), text.count > 2 else { continue }
            text.removeFirst()
            text.removeLast()
            out.append(Row(where_: place, text: text))
        }
        return out
    }

    @Test func tableHasTheExpectedRows() throws {
        let all = try rows()
        #expect(all.filter { $0.where_ == "failed" }.count == 30)
        #expect(all.filter { $0.where_ == "skipped" }.count == 2)
        #expect(all.filter { $0.where_ == "422" }.count == 18)
        #expect(all.filter { $0.where_ == "413" || $0.where_ == "415" }.count == 2)
        #expect(all.count == 54)
    }

    @Test func everyJobTextIsShownVerbatim() async throws {
        let jobs = try rows().filter { $0.where_ == "failed" || $0.where_ == "skipped" }
        #expect(jobs.count == 32)
        for row in jobs {
            let h = try LinkHarness(); defer { h.cleanup() }
            h.server.jobs = [LinkServer.jobView(row.where_, error: row.text)]
            let transcriber = h.transcriber()
            let added = try await h.addAndWait(transcriber)
            let shown = try #require(await transcriber.rows().first)
            #expect(shown.id == added.id)
            #expect(shown.status.text == row.text, Comment(rawValue: row.text))
            #expect(shown.status.isFailure && shown.status.canRetry)
            #expect(h.meetingFolders().isEmpty)
        }
    }

    @Test func everyRefusalTextIsShownVerbatim() async throws {
        let refusals = try rows().filter { ["413", "415", "422"].contains($0.where_) }
        #expect(refusals.count == 20)
        for row in refusals {
            let h = try LinkHarness(); defer { h.cleanup() }
            h.server.post = JobScript.error(Int(row.where_) ?? 0, row.text)
            let transcriber = h.transcriber()
            _ = try await h.addAndWait(transcriber)
            let shown = try #require(await transcriber.rows().first)
            #expect(shown.status.text == row.text, Comment(rawValue: row.text))
            #expect(h.posts.count == 1)
            // a refusal is final: nothing is polled or deleted
            #expect(h.count("DELETE /v1/jobs/\(LinkServer.jobID.rawValue)") == 0)
        }
    }

    @Test func joinedRefusalsAreShownVerbatim() async throws {
        let texts = try rows().filter { $0.where_ == "422" }.map(\.text)
        let joined = texts[0] + "; " + texts[1]
        let h = try LinkHarness(); defer { h.cleanup() }
        h.server.post = JobScript.error(422, joined)
        let transcriber = h.transcriber()
        _ = try await h.addAndWait(transcriber)
        #expect(await transcriber.rows().first?.status.text == joined)
    }
}
