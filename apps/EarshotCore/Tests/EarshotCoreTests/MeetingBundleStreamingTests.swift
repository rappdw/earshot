import Foundation
import Testing
import EarshotCore

struct MeetingBundleStreamingTests {
    private static let megabyte = 1 << 20
    private static let bigSize = 32 * megabyte + 1

    /// Writes 32 MiB + 1 byte of a pattern in chunks.
    private static func writeBig(to url: URL) throws {
        let chunk = Data((0..<megabyte).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ ($0 >> 10)) })
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        for _ in 0..<32 { try handle.write(contentsOf: chunk) }
        try handle.write(contentsOf: Data([0x5A]))
    }

    private static func sameContents(_ a: URL, _ b: URL) throws -> Bool {
        let x = try FileByteSource(url: a), y = try FileByteSource(url: b)
        guard x.size == y.size else { return false }
        var offset: UInt64 = 0
        while offset < x.size {
            guard try x.read(at: offset, count: megabyte) == y.read(at: offset, count: megabyte) else { return false }
            offset += UInt64(megabyte)
        }
        return true
    }

    @Test func exportReadsInChunks() throws {
        try BundleFixtures.withWorld { w in
            try Self.writeBig(to: w.source.fileURL("far_remote.flac"))
            var recorders: [String: RecordingByteSource] = [:]
            try MeetingBundle.export(w.source, includeAudio: true, to: w.export) { url in
                let recorder = RecordingByteSource(wrapping: try FileByteSource(url: url))
                recorders[url.lastPathComponent] = recorder
                return recorder
            }
            let big = try #require(recorders["far_remote.flac"])
            #expect(big.size == UInt64(Self.bigSize))
            #expect(big.largestRequest <= MeetingBundle.chunkSize)
            #expect(big.requestCount >= 33)
            #expect(big.bytesRead == Self.bigSize)
            for (_, r) in recorders { #expect(r.largestRequest <= MeetingBundle.chunkSize) }
        }
    }

    @Test func importReadsInChunks() throws {
        try BundleFixtures.withWorld { w in
            try Self.writeBig(to: w.source.fileURL("far_remote.flac"))
            try MeetingBundle.export(w.source, includeAudio: true, to: w.export)
            let recorder = RecordingByteSource(wrapping: try FileByteSource(url: w.export))
            let result = try MeetingBundle.importBundle(recorder, into: w.root, context: .business)
            #expect(recorder.largestRequest <= MeetingBundle.chunkSize)
            #expect(recorder.requestCount >= 66)   // two passes over the 33 chunks
            #expect(try Self.sameContents(result.folder.fileURL("far_remote.flac"), w.source.fileURL("far_remote.flac")))
        }
    }
}
