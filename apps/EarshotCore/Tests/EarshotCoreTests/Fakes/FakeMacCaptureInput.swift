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
    private var snapshots: [AudioActivitySnapshot] = []
    private var lastSnapshot = AudioActivitySnapshot.empty
    private var reads = 0
    private var switchScript = SwitchScript.succeed(gapFrames: 0)
    private var targets: [String] = []
    private var uidOnStart = "test-mic"
    private var duringSwitchHook: (@Sendable () -> Void)?

    enum SwitchScript: Sendable { case succeed(gapFrames: Int), fail }

    let microphoneName = "Test Microphone"

    init(clock: FakeClock? = nil) { self.clock = clock }

    var starts: Int { lock.withLock { startCount } }
    var stops: Int { lock.withLock { stopCount } }
    var mode: CaptureMode? { lock.withLock { lastModeSeen } }
    var microphone: MicrophoneChoice? { lock.withLock { lastMicrophoneSeen } }
    var sink: (any MacCaptureSink)? { lock.withLock { lastSink } }

    /// The snapshots audioActivity returns, in order. Once the queue is empty the
    /// last one repeats; before any is scripted the answer is .empty.
    func scriptActivity(_ list: [AudioActivitySnapshot]) {
        lock.withLock {
            snapshots = list
            if list.isEmpty { lastSnapshot = .empty }
        }
    }
    var activityReads: Int { lock.withLock { reads } }

    /// What switchMicrophone does. The default is .succeed(gapFrames: 0).
    func scriptSwitch(_ script: SwitchScript) { lock.withLock { switchScript = script } }
    /// The uids switchMicrophone was asked for, in order.
    var switchTargets: [String] { lock.withLock { targets } }
    /// Runs inside switchMicrophone, before the scripted outcome (a switch pending).
    func onSwitch(_ hook: (@Sendable () -> Void)?) { lock.withLock { duringSwitchHook = hook } }
    /// The microphoneUID the next startCapture returns.
    var microphoneUIDOnStart: String {
        get { lock.withLock { uidOnStart } }
        set { lock.withLock { uidOnStart = newValue } }
    }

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
        return MacCaptureDevices(microphone: microphoneName, microphoneNotice: notice,
                                 microphoneUID: lock.withLock { uidOnStart })
    }

    func audioActivity() -> AudioActivitySnapshot {
        lock.withLock {
            reads += 1
            if !snapshots.isEmpty { lastSnapshot = snapshots.removeFirst() }
            return lastSnapshot
        }
    }

    func switchMicrophone(to device: AudioDeviceInfo) -> Bool {
        let step = lock.withLock { () -> (SwitchScript, (any MacCaptureSink)?, (@Sendable () -> Void)?) in
            targets.append(device.uid)
            return (switchScript, lastSink, duringSwitchHook)
        }
        step.2?()
        switch step.0 {
        case .succeed(let gap):
            step.1?.nearSourceChanged(gapFrames: gap)
            return true
        case .fail:
            return false
        }
    }

    func stopCapture() { lock.withLock { stopCount += 1 } }
}
