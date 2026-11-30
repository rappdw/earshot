import Foundation
import Testing
import EarshotCore

struct MultipartFormTests {
    private func withTemp<T>(_ body: (URL) async throws -> T) async throws -> T {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        return try await body(dir)
    }

    @Test func makeBoundaryShape() {
        let b = MultipartForm.makeBoundary()
        #expect(b.hasPrefix("earshot-"))
        #expect(b.count == 8 + 32)
        #expect(b.dropFirst(8).allSatisfy { "0123456789abcdef".contains($0) })
        #expect(b != MultipartForm.makeBoundary())
    }

    @Test func contentLengthMatchesBytes() async throws {
        try await withTemp { dir in
            let audio = try TestEnv.writeAudio(Data("flac-bytes".utf8), named: "a.flac", in: dir)
            var form = try MultipartForm(boundary: "BOUND")
            form.append(.text(name: "language", value: "en"))
            form.append(.file(name: "file", filename: "a.flac", contentType: "audio/flac", url: audio))
            let dest = dir.appendingPathComponent("body")
            let count = try await form.write(to: dest)
            let data = try Data(contentsOf: dest)
            #expect(Int64(data.count) == count)
            let parts = try MultipartParser.parse(data, contentType: form.contentType)
            #expect(parts.map(\.name) == ["language", "file"])
            // Every byte is accounted for: framing plus parts.
            #expect(parts[1].body == Data("flac-bytes".utf8))
        }
    }

    @Test func bodyMatchesPythonFraming() async throws {
        try await withTemp { dir in
            let audio = try TestEnv.writeAudio(Data("AB\r\nCD".utf8), named: "a.flac", in: dir)
            var form = try MultipartForm(boundary: "earshot-0123")
            form.append(.text(name: "initial_prompt", value: "caf\u{e9} Alex"))
            form.append(.text(name: "language", value: "en"))
            form.append(.file(name: "file", filename: "a.flac", contentType: "audio/flac", url: audio))
            let dest = dir.appendingPathComponent("body")
            _ = try await form.write(to: dest)
            var expected = Data()
            expected += Data("--earshot-0123\r\nContent-Disposition: form-data; name=\"initial_prompt\"\r\n\r\n".utf8)
            expected += Data("caf\u{e9} Alex".utf8) + Data("\r\n".utf8)
            expected += Data("--earshot-0123\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\nen\r\n".utf8)
            expected += Data("--earshot-0123\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.flac\"\r\nContent-Type: audio/flac\r\n\r\n".utf8)
            expected += Data("AB\r\nCD".utf8)
            expected += Data("\r\n--earshot-0123--\r\n".utf8)
            #expect(try Data(contentsOf: dest) == expected)
        }
    }

    @Test func writesLargeFileInChunks() async throws {
        try await withTemp { dir in
            var big = Data(count: 3 * 1024 * 1024 + 17)
            for i in stride(from: 0, to: big.count, by: 251) { big[i] = UInt8(truncatingIfNeeded: i / 251) }
            let audio = try TestEnv.writeAudio(big, named: "big.wav", in: dir)
            var form = try MultipartForm(boundary: "B1")
            form.append(.file(name: "file", filename: "big.wav", contentType: "audio/wav", url: audio))
            let dest = dir.appendingPathComponent("body")
            let count = try await form.write(to: dest)
            let data = try Data(contentsOf: dest)
            #expect(Int64(data.count) == count)
            let parts = try MultipartParser.parse(data, contentType: form.contentType)
            #expect(parts.count == 1)
            #expect(parts[0].body == big)
        }
    }

    @Test func rejectsBadBoundary() {
        for bad in ["", String(repeating: "a", count: 71), "has space", "quo\"te", "caf\u{e9}", "a\r\nb"] {
            #expect(throws: EarmarkRequestError.self) { try MultipartForm(boundary: bad) }
        }
        #expect(throws: Never.self) { try MultipartForm(boundary: String(repeating: "a", count: 70)) }
    }

    @Test func rejectsBoundaryInsideText() async throws {
        try await withTemp { dir in
            var form = try MultipartForm(boundary: "BOUND")
            form.append(.text(name: "initial_prompt", value: "x BOUND y"))
            let dest = dir.appendingPathComponent("body")
            let error = await TestEnv.thrown { try await form.write(to: dest) }
            #expect(error is EarmarkRequestError)
            #expect(!FileManager.default.fileExists(atPath: dest.path))
        }
    }

    @Test func rejectsBadFieldName() async throws {
        try await withTemp { dir in
            for bad in ["", "a b", "a\"b", "na-me", String(repeating: "a", count: 65)] {
                var form = try MultipartForm(boundary: "BOUND")
                form.append(.text(name: bad, value: "v"))
                let error = await TestEnv.thrown { try await form.write(to: dir.appendingPathComponent("body")) }
                #expect(error is EarmarkRequestError, "name \(bad)")
            }
        }
    }

    @Test func rejectsBadContentType() async throws {
        try await withTemp { dir in
            let audio = try TestEnv.writeAudio(Data("x".utf8), named: "a.flac", in: dir)
            var form = try MultipartForm(boundary: "BOUND")
            form.append(.file(name: "file", filename: "a", contentType: "audio/flac\r\nX: y", url: audio))
            let error = await TestEnv.thrown { try await form.write(to: dir.appendingPathComponent("body")) }
            #expect(error is EarmarkRequestError)
        }
    }

    @Test func fileMissingIsReported() async throws {
        try await withTemp { dir in
            var form = try MultipartForm(boundary: "BOUND")
            form.append(.file(name: "far", filename: "far.flac", contentType: "audio/flac",
                              url: dir.appendingPathComponent("nope.flac")))
            let error = await TestEnv.thrown { try await form.write(to: dir.appendingPathComponent("body")) }
            #expect(error as? EarmarkRequestError == .fileMissing(field: "far"))
        }
    }

    @Test func partialFileRemovedOnFailure() async throws {
        try await withTemp { dir in
            let ok = try TestEnv.writeAudio(Data("abc".utf8), named: "a.flac", in: dir)
            var form = try MultipartForm(boundary: "BOUND")
            form.append(.text(name: "language", value: "en"))
            form.append(.file(name: "near", filename: "a.flac", contentType: "audio/flac", url: ok))
            form.append(.file(name: "far", filename: "b.flac", contentType: "audio/flac",
                              url: dir.appendingPathComponent("missing.flac")))
            let dest = dir.appendingPathComponent("body")
            let error = await TestEnv.thrown { try await form.write(to: dest) }
            #expect(error as? EarmarkRequestError == .fileMissing(field: "far"))
            #expect(!FileManager.default.fileExists(atPath: dest.path))
        }
    }

    @Test func replacesExistingDestination() async throws {
        try await withTemp { dir in
            let dest = dir.appendingPathComponent("body")
            try Data(repeating: 0x7A, count: 5000).write(to: dest)
            var form = try MultipartForm(boundary: "B")
            form.append(.text(name: "language", value: "en"))
            let count = try await form.write(to: dest)
            #expect(Int64(try Data(contentsOf: dest).count) == count)
        }
    }
}
