import Foundation
import Testing
import EarshotCore

struct AppLoggerTests {
    private func logged(_ body: (AppLogger) -> Void) -> [LogEntry] {
        let sink = MemoryLogSink()
        body(AppLogger(category: "test", sink: sink))
        return sink.entries
    }

    @Test func rendersOnlySafeValues() {
        let status: Int32 = -50
        let unsigned: UInt32 = 4_294_967_295
        let count = 3
        let level = 1.5
        let flag = true
        let mode = CaptureMode.allCases[0]
        let text: LogMessage = "status \(status) unsigned \(unsigned) count \(count) level \(level) flag \(flag) off \(false) mode \(mode)"
        #expect(text.text == "status -50 unsigned 4294967295 count 3 level 1.5 flag true off false mode \(mode.rawValue)")
        let literal: LogMessage = "plain text"
        #expect(literal.text == "plain text")
        let number: LogMessage = "n=\(7)"
        #expect(number.text == "n=7")
    }

    @Test func writesLevelCategoryAndMessage() {
        let entries = logged { logger in
            logger.debug("one")
            logger.info("two \(2)")
            logger.error("three")
        }
        #expect(entries == [
            LogEntry(level: .debug, category: "test", message: "one"),
            LogEntry(level: .info, category: "test", message: "two 2"),
            LogEntry(level: .error, category: "test", message: "three"),
        ])
    }

    @Test func memorySinkKeepsNewest() {
        let sink = MemoryLogSink(limit: 3)
        let logger = AppLogger(category: "c", sink: sink)
        for n in 1...5 { logger.info("n \(n)") }
        #expect(sink.entries.map(\.message) == ["n 3", "n 4", "n 5"])
        let empty = MemoryLogSink(limit: 0)
        AppLogger(category: "c", sink: empty).info("dropped")
        #expect(empty.entries.isEmpty)
    }
}
