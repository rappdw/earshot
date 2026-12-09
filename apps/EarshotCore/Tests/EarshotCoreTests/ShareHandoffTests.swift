import Foundation
import Testing
import EarshotCore

struct ShareHandoffTests {
    private static let id = "6F1C2D8E-0A4B-4C5D-9E7F-112233445566"
    private static let job = JobID("9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90")!
    private static let shared = Date(timeIntervalSince1970: 1_795_856_400)   // 2026-11-28T09:00:00Z

    private func link(_ text: String = "https://youtu.be/k3Jx9Qp2LmA?si=a/b") throws -> LinkAddress {
        guard case .success(let address) = LinkAddress.check(text) else { throw CocoaError(.fileReadCorruptFile) }
        return address
    }

    private func handoff(job: JobID? = nil, prompt: String? = nil, language: String? = nil) throws -> ShareHandoff {
        ShareHandoff(id: Self.id, link: try link(), sharedAt: Self.shared, initialPrompt: prompt,
                     language: language, jobID: job)
    }

    private func text(_ handoff: ShareHandoff) throws -> String {
        String(decoding: try handoff.encoded(), as: UTF8.self)
    }

    @Test func formatIsPinned() throws {
        #expect(try text(handoff()) ==
            #"{"id":"6F1C2D8E-0A4B-4C5D-9E7F-112233445566","initial_prompt":null,"job_id":null,"language":null,"schema":1,"shared_at":"2026-11-28T09:00:00Z","url":"https://youtu.be/k3Jx9Qp2LmA?si=a/b"}"#)
        #expect(try text(handoff(job: Self.job, prompt: "Alex, earmark", language: "en")) ==
            #"{"id":"6F1C2D8E-0A4B-4C5D-9E7F-112233445566","initial_prompt":"Alex, earmark","job_id":"9e2d4f6a8b0c1d3e5f7a9b1c3d5e7f90","language":"en","schema":1,"shared_at":"2026-11-28T09:00:00Z","url":"https://youtu.be/k3Jx9Qp2LmA?si=a/b"}"#)
    }

    @Test func keysAreExactly() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: try handoff().encoded()) as? [String: Any])
        #expect(Set(object.keys) == ["id", "initial_prompt", "job_id", "language", "schema", "shared_at", "url"])
    }

    @Test func sharedAtIsWholeSeconds() throws {
        let item = ShareHandoff(id: Self.id, link: try link(), sharedAt: Self.shared.addingTimeInterval(0.9),
                                initialPrompt: nil, language: nil)
        #expect(item.sharedAt == Self.shared)
        #expect(try text(item).contains(#""shared_at":"2026-11-28T09:00:00Z""#))
    }

    @Test func roundTrip() throws {
        for item in [try handoff(), try handoff(job: Self.job, prompt: "Alex, earmark", language: "en")] {
            #expect(ShareHandoff.decode(try item.encoded()) == item)
        }
        var later = try handoff()
        later.jobID = Self.job
        #expect(ShareHandoff.decode(try later.encoded())?.jobID == Self.job)
        #expect(later.options == LinkOptions(initialPrompt: nil, language: nil))
    }

    @Test func decodeRefuses() throws {
        let good = try text(handoff())
        #expect(ShareHandoff.decode(Data(good.utf8)) != nil)
        func refused(_ json: String, _ why: String) {
            #expect(ShareHandoff.decode(Data(json.utf8)) == nil, Comment(rawValue: why))
        }
        refused("not json", "not JSON")
        refused("[]", "not an object")
        refused(good.replacingOccurrences(of: #""schema":1"#, with: #""schema":2"#), "schema 2")
        refused(good.replacingOccurrences(of: Self.id, with: "not-a-uuid"), "bad id")
        refused(good.replacingOccurrences(of: Self.id, with: "../x"), "path id")
        refused(good.replacingOccurrences(of: "https://youtu.be", with: "ftp://youtu.be"), "ftp url")
        refused(good.replacingOccurrences(of: "2026-11-28T09:00:00Z", with: "yesterday"), "bad date")
        refused(good.replacingOccurrences(of: #""job_id":null"#, with: #""job_id":"bad id!""#), "bad job id")
        refused(good.replacingOccurrences(of: #""job_id":null"#, with: #""job_id":5"#), "job id type")
        refused(good.replacingOccurrences(of: #""initial_prompt":null"#, with: #""initial_prompt":5"#), "prompt type")
        refused(good.replacingOccurrences(of: #""language":null"#, with: #""language":[]"#), "language type")
    }

    @Test func otherKeysAreIgnored() throws {
        let good = try text(handoff()).replacingOccurrences(of: #""id":"#, with: #""extra":1,"id":"#)
        #expect(ShareHandoff.decode(Data(good.utf8)) != nil)
    }
}
