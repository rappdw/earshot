import Foundation
import EarshotCore

/// Records the triggers a transcriber asked to warm the summary model for.
final class WarmTriggerLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [SummaryWarmTrigger] = []

    func record(_ trigger: SummaryWarmTrigger) {
        lock.withLock { recorded.append(trigger) }
    }

    var triggers: [SummaryWarmTrigger] { lock.withLock { recorded } }
}
