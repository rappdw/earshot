import AudioToolbox
import AVFAudio
import Foundation

/// Reads a finished audio file back for the spike's analysis.
enum AudioFileReader {
    struct Contents {
        let sampleRate: Double
        let channelCount: Int
        /// "flac" when the file's format is FLAC, else its 4-character code.
        let formatName: String
        /// Channel 0, at the file's rate.
        let samples: [Float]
    }

    static func read(_ url: URL) throws -> Contents {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fileFormat = file.fileFormat
        let formatID = fileFormat.streamDescription.pointee.mFormatID
        let chunk: AVAudioFrameCount = 65_536
        var samples: [Float] = []
        if let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) {
            while file.framePosition < file.length {
                try file.read(into: buffer, frameCount: chunk)
                let count = Int(buffer.frameLength)
                guard count > 0, let channels = buffer.floatChannelData else { break }
                samples.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: count))
            }
        }
        return Contents(sampleRate: fileFormat.sampleRate,
                        channelCount: Int(fileFormat.channelCount),
                        formatName: formatID == kAudioFormatFLAC ? "flac" : fourCC(formatID),
                        samples: samples)
    }

    private static func fourCC(_ id: UInt32) -> String {
        let bytes = [UInt8((id >> 24) & 0xFF), UInt8((id >> 16) & 0xFF), UInt8((id >> 8) & 0xFF), UInt8(id & 0xFF)]
        let text = String(bytes: bytes, encoding: .ascii) ?? ""
        return text.isEmpty ? String(id) : text
    }
}
