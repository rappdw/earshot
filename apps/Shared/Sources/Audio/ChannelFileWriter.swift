import AudioToolbox
#if os(macOS)
import CoreAudio
#endif
import Foundation

/// A failed audio file call. Carries the status and the name of the call.
struct ChannelFileError: Error, Equatable, CustomStringConvertible {
    let operation: String
    let status: OSStatus

    var description: String { "\(operation) failed with status \(status)" }
}

/// Writes mono Float32 samples to a 16 kHz mono FLAC file. ExtAudioFile converts
/// from the input rate. Not thread-safe: use it from one queue.
final class ChannelFileWriter {
    static let fileSampleRate: Double = 16_000

    private var file: ExtAudioFileRef?
    /// True when the FLAC format was accepted with the 16-bit source flag.
    private(set) var usedSourceBitDepthFlag = true

    init(url: URL, inputSampleRate: Double) throws {
        var ref: ExtAudioFileRef?
        var status = Self.create(url: url, flags: AudioFormatFlags(kAppleLosslessFormatFlag_16BitSourceData), ref: &ref)
        if status != noErr {
            // Some systems may reject the flag: retry without it.
            usedSourceBitDepthFlag = false
            status = Self.create(url: url, flags: 0, ref: &ref)
        }
        guard status == noErr, let ref else {
            throw ChannelFileError(operation: "create file", status: status)
        }

        var client = AudioStreamBasicDescription(
            mSampleRate: inputSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
            mReserved: 0)
        let propStatus = ExtAudioFileSetProperty(ref, kExtAudioFileProperty_ClientDataFormat,
                                                 UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client)
        guard propStatus == noErr else {
            ExtAudioFileDispose(ref)
            throw ChannelFileError(operation: "set client format", status: propStatus)
        }
        self.file = ref
    }

    private static func create(url: URL, flags: AudioFormatFlags, ref: inout ExtAudioFileRef?) -> OSStatus {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: fileSampleRate,
            mFormatID: kAudioFormatFLAC,
            mFormatFlags: flags,
            mBytesPerPacket: 0,
            mFramesPerPacket: 0,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 0,
            mReserved: 0)
        // Let Core Audio fill in the fields it knows. If it cannot, use ours as they are.
        var specifier = asbd
        let specifierSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var infoSize = specifierSize
        _ = AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, specifierSize, &specifier, &infoSize, &asbd)
        return ExtAudioFileCreateWithURL(url as CFURL, kAudioFileFLACType, &asbd, nil,
                                         AudioFileFlags.eraseFile.rawValue, &ref)
    }

    /// Mono samples at the input rate.
    func append(_ samples: [Float]) throws {
        guard let file, !samples.isEmpty else { return }
        var copy = samples
        let frames = UInt32(copy.count)
        let byteCount = UInt32(copy.count * MemoryLayout<Float>.size)
        let status = copy.withUnsafeMutableBytes { raw -> OSStatus in
            var list = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: byteCount, mData: raw.baseAddress))
            return ExtAudioFileWrite(file, frames, &list)
        }
        guard status == noErr else { throw ChannelFileError(operation: "write", status: status) }
    }

    /// Flushes and closes the file. Safe to call twice.
    func finish() throws {
        guard let file else { return }
        self.file = nil
        let status = ExtAudioFileDispose(file)
        guard status == noErr else { throw ChannelFileError(operation: "close file", status: status) }
    }

    deinit {
        if let file { ExtAudioFileDispose(file) }
    }
}
