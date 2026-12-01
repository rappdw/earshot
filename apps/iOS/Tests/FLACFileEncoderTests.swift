import Foundation
import Testing
@testable import EarshotiOS

@Suite(.serialized) struct FLACFileEncoderTests {
    /// A 16 kHz mono 16-bit WAV, built by hand: 44-byte header then samples.
    private static func wavData(_ samples: [Int16]) -> Data {
        func le32(_ value: UInt32) -> [UInt8] {
            [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)]
        }
        let dataBytes = UInt32(samples.count * 2)
        var bytes: [UInt8] = []
        bytes.append(contentsOf: Array("RIFF".utf8))
        bytes.append(contentsOf: le32(36 + dataBytes))
        bytes.append(contentsOf: Array("WAVE".utf8))
        bytes.append(contentsOf: Array("fmt ".utf8))
        bytes.append(contentsOf: le32(16))
        bytes.append(contentsOf: [1, 0, 1, 0])
        bytes.append(contentsOf: le32(16_000))
        bytes.append(contentsOf: le32(32_000))
        bytes.append(contentsOf: [2, 0, 16, 0])
        bytes.append(contentsOf: Array("data".utf8))
        bytes.append(contentsOf: le32(dataBytes))
        for sample in samples {
            let bits = UInt16(bitPattern: sample)
            bytes.append(UInt8(bits & 0xFF))
            bytes.append(UInt8(bits >> 8))
        }
        return Data(bytes)
    }

    private static func rmsDB(_ samples: [Float]) -> Double {
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return 20 * log10((sum / Double(samples.count)).squareRoot())
    }

    @Test func encodesWAVTo16kMonoFLAC() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("earshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let source = (0..<24_000).map { Int16(16_384 * sin(2 * Double.pi * 440 * Double($0) / 16_000)) }
        let wav = folder.appendingPathComponent("far_remote.wav")
        try Self.wavData(source).write(to: wav)
        let destination = folder.appendingPathComponent("out.flac")

        let frames = try FLACFileEncoder().encodeFLAC(from: wav, to: destination)

        let contents = try AudioFileReader.read(destination)
        #expect(contents.formatName == "flac")
        #expect(contents.sampleRate == 16_000)
        #expect(contents.channelCount == 1)
        #expect(abs(contents.samples.count - 24_000) <= 1_600)
        #expect(abs(Int(frames) - 24_000) <= 1_600)
        let sourceRMS = Self.rmsDB(source.map { Float($0) / 32_768 })
        let decodedRMS = Self.rmsDB(contents.samples)
        let difference = abs(sourceRMS - decodedRMS)
        #expect(difference <= 1, "RMS differs by \(difference) dB")
    }
}
