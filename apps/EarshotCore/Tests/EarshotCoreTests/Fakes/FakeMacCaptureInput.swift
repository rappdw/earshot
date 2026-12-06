import Foundation
import EarshotCore

/// A MacCaptureInput that records its calls and fails starts on demand.
final class FakeMacCaptureInput: MacCaptureInput, @unchecked Sendable {
    private let lock = NSLock()
    private let clock: FakeClock?
    private var startCount = 0
    private var stopCount = 0
    private var scriptedFailure: MacRecordingStartError?
    private var untypedFailure = false
    private var advance: TimeInterval = 0
    private var lastModeSeen: CaptureMode?
    private var lastMicrophoneSeen: MicrophoneChoice?
    private var lastSink: (any MacCaptureSink)?
    private var scriptedNotice: CallMicrophoneNotice?

    let microphoneName = "Test Microphone"

    init(clock: FakeClock? = nil) { self.clock = clock }

    var starts: Int { lock.withLock { startCount } }
    var stops: Int { lock.withLock { stopCount } }
    var mode: CaptureMode? { lock.withLock { lastModeSeen } }
    var microphone: MicrophoneChoice? { lock.withLock { lastMicrophoneSeen } }
    var sink: (any MacCaptureSink)? { lock.withLock { lastSink } }

    /// The next startCapture throws `error`.
    func failNextStart(with error: MacRecordingStartError) { lock.withLock { scriptedFailure = error } }

    /// The next startCapture returns `notice` in its MacCaptureDevices.
    func noticeOnNextStart(_ notice: CallMicrophoneNotice?) { lock.withLock { scriptedNotice = notice } }

    /// The next startCapture throws an error that is not a MacRecordingStartError.
    func failNextStartWithUnknownError() { lock.withLock { untypedFailure = true } }

    /// The clock moves by `seconds` during startCapture, as a permission prompt would.
    func advanceClockOnStart(by seconds: TimeInterval) { lock.withLock { advance = seconds } }

    func startCapture(mode: CaptureMode, microphone: MicrophoneChoice,
                      sink: any MacCaptureSink) throws -> MacCaptureDevices {
        let unknown = lock.withLock { () -> Bool in
            let current = untypedFailure
            untypedFailure = false
            return current
        }
        let step = lock.withLock { () -> (failure: MacRecordingStartError?, advance: TimeInterval) in
            startCount += 1
            lastModeSeen = mode
            lastMicrophoneSeen = microphone
            lastSink = sink
            let failure = scriptedFailure
            scriptedFailure = nil
            return (failure, advance)
        }
        let notice = lock.withLock { () -> CallMicrophoneNotice? in
            let current = scriptedNotice
            scriptedNotice = nil
            return current
        }
        if step.advance != 0 { clock?.advance(by: step.advance) }
        if unknown { throw FakeInputError() }
        if let failure = step.failure { throw failure }
        return MacCaptureDevices(microphone: microphoneName, microphoneNotice: notice)
    }

    func stopCapture() { lock.withLock { stopCount += 1 } }
}
