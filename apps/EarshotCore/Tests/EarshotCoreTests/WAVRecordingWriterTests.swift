import Foundation
import Testing
import EarshotCore

struct WAVRecordingWriterTests {
    private func temporary() throws -> URL { try RepoFiles.temporaryDirectory() }

    private func le32(_ data: Data, _ at: Int) -> UInt32 {
        let b = [UInt8](data)
        return UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24
    }

    @Test func headerIsPinned() {
        let empty: [UInt8] = [
            0x52, 0x49, 0x46, 0x46, 36, 0, 0, 0, 0x57, 0x41, 0x56, 0x45,
            0x66, 0x6D, 0x74, 0x20, 16, 0, 0, 0, 1, 0, 1, 0,
            0x80, 0x3E, 0, 0, 0x00, 0x7D, 0, 0, 2, 0, 16, 0,
            0x64, 0x61, 0x74, 0x61, 0, 0, 0, 0,
        ]
        #expect([UInt8](WAVRecording.header(dataBytes: 0)) == empty)
        var second = empty
        second[4] = 0x24; second[5] = 0x7D      // 32036
        second[40] = 0x00; second[41] = 0x7D    // 32000
        #expect([UInt8](WAVRecording.header(dataBytes: 32000)) == second)
        #expect(WAVRecording.headerSize == 44)
    }

    @Test func headerTracksEveryAppend() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        let writer = try WAVRecordingWriter(creating: url)
        for n in 1...5 {
            try writer.append(sineSamples(seconds: 0.1))
            let bytes = try Data(contentsOf: url)
            let dataSize = UInt32(bytes.count - 44)
            #expect(le32(bytes, 4) == dataSize + 36)
            #expect(le32(bytes, 40) == dataSize)
            #expect(writer.frameCount == Int64(n) * 1600)
            let seconds = try #require(AudioHeader.durationSeconds(of: url))
            #expect(seconds == Double(n * 1600) / 16000)
        }
        try writer.close()
    }

    @Test func repairFixesStaleHeaderAndTornSample() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        let writer = try WAVRecordingWriter(creating: url)
        try writer.append(sineSamples(seconds: 1))
        try writer.close()
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 7, count: 3201))
        try handle.close()
        let frames = try WAVRecording.repair(url)
        #expect(frames == 17_600)
        let bytes = try Data(contentsOf: url)
        #expect(bytes.count == 35_244)
        #expect(le32(bytes, 4) == 35_200 + 36)
        #expect(le32(bytes, 40) == 35_200)
    }

    @Test func repairRefusesForeignFiles() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        var rate48 = [UInt8](WAVRecording.header(dataBytes: 0))
        rate48[24] = 0x80; rate48[25] = 0xBB    // 48000 Hz
        var withList = [UInt8](WAVRecording.header(dataBytes: 0))
        withList.replaceSubrange(36..<44, with: Array("LIST".utf8) + [0, 0, 0, 0])
        let cases: [(String, [UInt8])] = [
            ("rate48", rate48 + [1, 2, 3, 4]),
            ("list", withList + [1, 2, 3, 4]),
            ("flac", Array("fLaC".utf8) + [UInt8](repeating: 0, count: 60)),
            ("short", [UInt8](repeating: 1, count: 10)),
        ]
        for (name, bytes) in cases {
            let url = dir.appendingPathComponent(name)
            try Data(bytes).write(to: url)
            #expect(throws: WAVRecordingError.notARecording) { try WAVRecording.repair(url) }
            #expect(try Data(contentsOf: url) == Data(bytes), "\(name) changed")
        }
    }

    @Test func createRefusesExistingFile() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        try Data("keep".utf8).write(to: url)
        #expect(throws: WAVRecordingError.alreadyExists) { try WAVRecordingWriter(creating: url) }
        #expect(try Data(contentsOf: url) == Data("keep".utf8))
    }

    @Test func appendAfterCloseThrows() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = try WAVRecordingWriter(creating: dir.appendingPathComponent("a.wav"))
        try writer.close()
        #expect(throws: WAVRecordingError.closed) { try writer.append([1, 2, 3]) }
    }

    @Test func closeIsIdempotent() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        let writer = try WAVRecordingWriter(creating: url)
        try writer.append([1, 2])
        try writer.close()
        try writer.close()
        #expect(try Data(contentsOf: url).count == 48)
    }

    @Test func fullWritesNothing() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        let writer = try WAVRecordingWriter(creating: url, maxDataBytes: 8)
        try writer.append([1, 2, 3, 4])
        #expect(throws: WAVRecordingError.full) { try writer.append([5]) }
        #expect(writer.frameCount == 4)
        try writer.close()
        #expect(try Data(contentsOf: url).count == 52)
    }

    @Test func emptyAppendDoesNothing() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        let writer = try WAVRecordingWriter(creating: url)
        try writer.append([])
        try writer.close()
        #expect(try Data(contentsOf: url) == WAVRecording.header(dataBytes: 0))
    }

    @Test func samplesAreLittleEndian() throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        let writer = try WAVRecordingWriter(creating: url)
        try writer.append([0x0102, -2])
        try writer.close()
        #expect([UInt8](try Data(contentsOf: url))[44...] == [0x02, 0x01, 0xFE, 0xFF])
    }
}
