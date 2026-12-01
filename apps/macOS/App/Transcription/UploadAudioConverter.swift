import AVFAudio
import EarshotCore
import Foundation

/// Converts a recording the Mac did not make (the command-line tool's WAV or
/// FLAC, an iPhone FLAC at another rate) to a 16 kHz mono FLAC for upload.
/// Thin: EarshotCore decides what to convert and checks the result's length.
/// The source is only opened for reading.
final class UploadAudioConverter: UploadAudioConverting {
    enum Failure: Error, Equatable { case unreadableSource, couldNotWrite }

    private static let chunkFrames: AVAudioFrameCount = 65_536

    /// Foundation-typed seam the CI test drives. Writes `destination`; on any
    /// failure it is removed.
    func convert(source: URL, destination: URL) throws -> (sourceFrames: Int64, sourceRate: Double, outputFrames: Int64) {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw Failure.unreadableSource
        }
        let sourceRate = file.fileFormat.sampleRate
        let writer: ChannelFileWriter
        do {
            writer = try ChannelFileWriter(url: destination, inputSampleRate: sourceRate)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw Failure.couldNotWrite
        }
        do {
            try copy(file, into: writer)
            try writer.finish()
        } catch let failure as Failure {
            discard(writer, destination)
            throw failure
        } catch {
            discard(writer, destination)
            throw Failure.couldNotWrite
        }
        let written: AVAudioFile
        do {
            written = try AVAudioFile(forReading: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw Failure.couldNotWrite
        }
        return (file.length, sourceRate, written.length)
    }

    func convertForUpload(from source: URL, to destination: URL) throws -> UploadConversionReport {
        do {
            let result = try convert(source: source, destination: destination)
            return UploadConversionReport(sourceFrames: result.sourceFrames, sourceSampleRate: result.sourceRate,
                                          outputFrames: result.outputFrames)
        } catch Failure.couldNotWrite {
            throw UploadConversionError.couldNotWrite
        } catch {
            throw UploadConversionError.unreadableSource
        }
    }

    /// Reads the file in chunks, averages the channels of each frame into one,
    /// and appends the mono samples.
    private func copy(_ file: AVAudioFile, into writer: ChannelFileWriter) throws {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: Self.chunkFrames) else {
            throw Failure.unreadableSource
        }
        let channelCount = Int(file.processingFormat.channelCount)
        guard channelCount > 0 else { throw Failure.unreadableSource }
        while file.framePosition < file.length {
            do {
                try file.read(into: buffer, frameCount: Self.chunkFrames)
            } catch {
                throw Failure.unreadableSource
            }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let channels = buffer.floatChannelData else { break }
            var mono = [Float](repeating: 0, count: frames)
            for channel in 0..<channelCount {
                let samples = channels[channel]
                for frame in 0..<frames { mono[frame] += samples[frame] }
            }
            if channelCount > 1 {
                let scale = 1 / Float(channelCount)
                for frame in 0..<frames { mono[frame] *= scale }
            }
            do {
                try writer.append(mono)
            } catch {
                throw Failure.couldNotWrite
            }
        }
    }

    private func discard(_ writer: ChannelFileWriter, _ destination: URL) {
        try? writer.finish()
        try? FileManager.default.removeItem(at: destination)
    }
}
