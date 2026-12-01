import EarshotCore
import Foundation

/// Where one channel's mono Float32 samples go after the timeline, downmix and
/// alignment. Used only on the capture's writer queue.
protocol CaptureChannelOutput: AnyObject {
    /// Mono, at the device rate.
    func append(_ samples: [Float]) throws
    /// Flushes and closes. Idempotent.
    func finish() throws
}

extension ChannelFileWriter: CaptureChannelOutput {}

/// The recorder's output: resamples to 16 kHz mono Int16 and hands the result
/// to the sink. finish() delivers the resampler's tail.
final class RecorderChannelOutput: CaptureChannelOutput {
    private let channel: MeetingChannel
    private let resampler: PCM16Resampler
    private let sink: any MacCaptureSink
    private var finished = false

    init(channel: MeetingChannel, inputRate: Double, sink: any MacCaptureSink) throws {
        self.channel = channel
        self.resampler = try PCM16Resampler(inputRate: inputRate)
        self.sink = sink
    }

    func append(_ samples: [Float]) throws {
        guard !finished else { return }
        let converted = resampler.convert(samples)
        if !converted.isEmpty { sink.append(converted, channel: channel) }
    }

    func finish() throws {
        guard !finished else { return }
        finished = true
        let tail = resampler.flush()
        if !tail.isEmpty { sink.append(tail, channel: channel) }
    }
}
