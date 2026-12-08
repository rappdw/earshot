import Foundation
import EarshotCore

/// What a 16-bit PCM RIFF WAV holds.
struct WAVBytes {
    let sampleRate: Int
    let channels: Int
    let bitsPerSample: Int
    let samples: [Int16]

    /// nil unless `data` is a RIFF WAV with an integer PCM fmt chunk and a data chunk.
    init?(_ data: Data) {
        let b = [UInt8](data)
        func le16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func le32(_ i: Int) -> Int { le16(i) | le16(i + 2) << 16 }
        guard b.count >= 12, Array(b[0..<4]) == Array("RIFF".utf8), Array(b[8..<12]) == Array("WAVE".utf8) else {
            return nil
        }
        var offset = 12
        var rate = 0, channelCount = 0, bits = 0
        var found = false
        while offset + 8 <= b.count {
            let id = Array(b[offset..<(offset + 4)])
            let length = le32(offset + 4)
            let body = offset + 8
            if id == Array("fmt ".utf8), length >= 16, body + 16 <= b.count {
                channelCount = le16(body + 2)
                rate = le32(body + 4)
                bits = le16(body + 14)
                found = true
            } else if id == Array("data".utf8), found {
                let end = min(b.count, body + length)
                var out: [Int16] = []
                var i = body
                while i + 1 < end {
                    out.append(Int16(bitPattern: UInt16(le16(i))))
                    i += 2
                }
                sampleRate = rate
                channels = channelCount
                bitsPerSample = bits
                samples = out
                return
            }
            offset = body + length + (length % 2)
        }
        return nil
    }
}

/// Reads the 16 kHz 16-bit PCM WAVs of the operator's samples and of the mix.
struct WAVTestReader: CallAudioReading {
    func open(_ url: URL) throws -> any CallAudioStream {
        try WAVTestStream(url)
    }
}

final class WAVTestStream: CallAudioStream {
    private let handle: FileHandle
    private let channels: Int
    private var remaining: Int

    init(_ url: URL) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw CallAudioError.unreadable }
        self.handle = handle
        func fail() -> CallAudioError {
            try? handle.close()
            return .unreadable
        }
        guard let head = try? handle.read(upToCount: 12), head.count == 12,
              Array(head[0..<4]) == Array("RIFF".utf8), Array(head[8..<12]) == Array("WAVE".utf8) else {
            throw fail()
        }
        var channelCount = 0
        var found = false
        var dataBytes = 0
        walk: while true {
            guard let chunkHead = try? handle.read(upToCount: 8), chunkHead.count == 8 else { throw fail() }
            let h = [UInt8](chunkHead)
            let id = Array(h[0..<4])
            let length = Int(h[4]) | Int(h[5]) << 8 | Int(h[6]) << 16 | Int(h[7]) << 24
            if id == Array("fmt ".utf8) {
                guard length >= 16, let body = try? handle.read(upToCount: length), body.count == length else {
                    throw fail()
                }
                let f = [UInt8](body)
                let format = Int(f[0]) | Int(f[1]) << 8
                channelCount = Int(f[2]) | Int(f[3]) << 8
                let rate = Int(f[4]) | Int(f[5]) << 8 | Int(f[6]) << 16 | Int(f[7]) << 24
                let bits = Int(f[14]) | Int(f[15]) << 8
                guard format == 1 || format == 0xFFFE, bits == 16, rate == 16_000, channelCount > 0 else {
                    throw fail()
                }
                found = true
                if length % 2 == 1 { _ = try? handle.read(upToCount: 1) }
            } else if id == Array("data".utf8) {
                guard found else { throw fail() }
                dataBytes = length
                break walk
            } else {
                let skip = length + (length % 2)
                guard let here = try? handle.offset(), (try? handle.seek(toOffset: here + UInt64(skip))) != nil else {
                    throw fail()
                }
            }
        }
        channels = channelCount
        remaining = dataBytes / (2 * channelCount)
    }

    deinit { try? handle.close() }

    func next() throws -> [Float]? {
        guard remaining > 0 else { return nil }
        let frames = min(remaining, 65_536)
        guard let data = try? handle.read(upToCount: frames * channels * 2), data.count >= channels * 2 else {
            remaining = 0
            return nil
        }
        let b = [UInt8](data)
        let got = min(frames, b.count / (channels * 2))
        remaining -= got
        var out = [Float](repeating: 0, count: got)
        for f in 0..<got {
            var total: Float = 0
            for c in 0..<channels {
                let i = (f * channels + c) * 2
                total += Float(Int16(bitPattern: UInt16(b[i]) | UInt16(b[i + 1]) << 8)) / 32768
            }
            out[f] = total / Float(channels)
        }
        return out
    }
}
