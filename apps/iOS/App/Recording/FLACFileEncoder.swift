import AVFAudio
import EarshotCore
import Foundation

/// Encodes the capture WAV into FLAC with the writer the Mac spike proved
/// (ExtAudioFile, 16 kHz mono).
final class FLACFileEncoder: FLACEncoding {
    init() {}

    func encodeFLAC(from wav: URL, to destination: URL) throws -> Int64 {
        let source = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard source.fileFormat.sampleRate == 16_000, source.fileFormat.channelCount == 1 else {
            throw ChannelFileError(operation: "check source format", status: -1)
        }
        let writer = try ChannelFileWriter(url: destination, inputSampleRate: 16_000)
        do {
            let chunk: AVAudioFrameCount = 65_536
            if let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: chunk) {
                while source.framePosition < source.length {
                    try source.read(into: buffer, frameCount: chunk)
                    let count = Int(buffer.frameLength)
                    guard count > 0, let channels = buffer.floatChannelData else { break }
                    try writer.append(Array(UnsafeBufferPointer(start: channels[0], count: count)))
                }
            }
            try writer.finish()
        } catch {
            try? writer.finish()
            throw error
        }
        let written = try AVAudioFile(forReading: destination)
        return Int64(written.length)
    }
}
