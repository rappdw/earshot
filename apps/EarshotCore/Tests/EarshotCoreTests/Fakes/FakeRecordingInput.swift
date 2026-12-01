import Foundation
import EarshotCore

struct FakeInputError: Error {}

/// A RecordingInput that records its calls and fails starts on demand.
final class FakeRecordingInput: RecordingInput, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var scriptedFailures = 0

    let deviceName = "Test Microphone"

    /// Every startCapture call, including the ones that threw.
    var starts: Int { lock.withLock { log.filter { $0 == "start" }.count } }
    var stops: Int { lock.withLock { log.filter { $0 == "stop" }.count } }
    var ends: Int { lock.withLock { log.filter { $0 == "end" }.count } }
    /// "start", "stop" and "end", in call order.
    var calls: [String] { lock.withLock { log } }

    /// The next `n` startCapture calls throw.
    func failNextStarts(_ n: Int) { lock.withLock { scriptedFailures = n } }

    func startCapture() throws {
        try lock.withLock {
            log.append("start")
            if scriptedFailures > 0 {
                scriptedFailures -= 1
                throw FakeInputError()
            }
        }
    }

    func stopCapture() { lock.withLock { log.append("stop") } }
    func endCapture() { lock.withLock { log.append("end") } }
}
