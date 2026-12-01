import Foundation
import Testing
import EarshotCore

struct UploadTicketTests {
    private let staging = URL(fileURLWithPath: "/tmp/earshot-staging-test/staging")
    private let created = Date(timeIntervalSince1970: 1_795_856_400.75)
    private let uuid = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    private func upload(named name: String = "body.multipart", in dir: URL? = nil) -> PreparedUpload {
        let url = (dir ?? staging).appendingPathComponent(name)
        let request = HTTPRequest(method: .post, url: URL(string: "https://earmark.example.invalid/v1/transcriptions")!,
                                  body: .file(url))
        return PreparedUpload(request: request, bodyURL: url, contentLength: 10)
    }

    private func ticket() -> UploadTicket {
        UploadTicket(upload: upload(), meeting: "2026-11-28 0900 Standup", slot: "far",
                     stagingDirectory: staging, createdAt: created, id: uuid)!
    }

    @Test func ticketRequiresBodyInStagingDirectory() {
        #expect(ticket().bodyFileName == "body.multipart")
        let elsewhere = URL(fileURLWithPath: "/tmp/earshot-staging-test/other")
        #expect(UploadTicket(upload: upload(in: elsewhere), meeting: "m", slot: "far",
                             stagingDirectory: staging, createdAt: created) == nil)
        let nested = staging.appendingPathComponent("deeper")
        #expect(UploadTicket(upload: upload(in: nested), meeting: "m", slot: "far",
                             stagingDirectory: staging, createdAt: created) == nil)
        // Same folder spelled another way still counts.
        let dotted = URL(fileURLWithPath: "/tmp/earshot-staging-test/x/../staging")
        #expect(UploadTicket(upload: upload(in: dotted), meeting: "m", slot: "far",
                             stagingDirectory: staging, createdAt: created) != nil)
        #expect(UploadTicket(upload: upload(), meeting: "", slot: "far",
                             stagingDirectory: staging, createdAt: created) == nil)
        #expect(UploadTicket(upload: upload(), meeting: "m", slot: "",
                             stagingDirectory: staging, createdAt: created) == nil)
    }

    @Test func roundTripThroughTaskDescription() {
        let original = ticket()
        let text = original.taskDescription
        #expect(text.hasPrefix(UploadTicket.prefix))
        #expect(UploadTicket(taskDescription: text) == original)
        #expect(original.createdAt == Date(timeIntervalSince1970: 1_795_856_400))
        #expect(original.bodyURL(in: staging) == staging.appendingPathComponent("body.multipart"))
        // Sorted keys, whole seconds.
        #expect(text.contains("\"created_at\":1795856400"))
        let keys = ["body_file", "created_at", "id", "meeting", "slot"]
        let positions = keys.compactMap { text.range(of: "\"\($0)\"")?.lowerBound }
        #expect(positions.count == keys.count)
        #expect(positions == positions.sorted())
    }

    @Test func rejectsForeignOrDamagedDescriptions() {
        let good = ticket().taskDescription
        #expect(UploadTicket(taskDescription: nil) == nil)
        #expect(UploadTicket(taskDescription: "") == nil)
        #expect(UploadTicket(taskDescription: String(good.dropFirst(UploadTicket.prefix.count))) == nil)
        #expect(UploadTicket(taskDescription: UploadTicket.prefix + "{not json") == nil)
        #expect(UploadTicket(taskDescription: UploadTicket.prefix + "{}") == nil)
        let emptyMeeting = good.replacingOccurrences(of: "2026-11-28 0900 Standup", with: "")
        #expect(UploadTicket(taskDescription: emptyMeeting) == nil)
        let emptySlot = good.replacingOccurrences(of: "\"far\"", with: "\"\"")
        #expect(UploadTicket(taskDescription: emptySlot) == nil)
    }

    @Test func rejectsUnsafeBodyFileNames() {
        let good = ticket().taskDescription
        let bad = ["", ".", "..", "a/b", "a\\\\b", "a\\u0000b", String(repeating: "a", count: 256)]
        for name in bad {
            let text = good.replacingOccurrences(of: "body.multipart", with: name)
            #expect(UploadTicket(taskDescription: text) == nil, "file name \(name.debugDescription)")
        }
        // 255 bytes is fine.
        let longest = good.replacingOccurrences(of: "body.multipart", with: String(repeating: "a", count: 255))
        #expect(UploadTicket(taskDescription: longest) != nil)
        // Creation refuses the same names.
        for name in [".", "..", "a\\b"] {
            #expect(UploadTicket(upload: upload(named: name), meeting: "m", slot: "far",
                                 stagingDirectory: staging, createdAt: created) == nil)
        }
    }
}
