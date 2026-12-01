import EarshotCore
import os

/// The one file that talks to os.Logger. Every message reaching it was built
/// from a `LogMessage`, which holds only fixed text, numbers, booleans and enum
/// names, so the whole message is marked public.
struct OSLogSink: LogSink {
    let subsystem = "earshot"

    func write(_ entry: LogEntry) {
        let logger = Logger(subsystem: subsystem, category: entry.category)
        switch entry.level {
        case .debug: logger.debug("\(entry.message, privacy: .public)")
        case .info: logger.info("\(entry.message, privacy: .public)")
        case .error: logger.error("\(entry.message, privacy: .public)")
        }
    }
}

extension AppLogger {
    static func app(_ category: String) -> AppLogger {
        AppLogger(category: category, sink: OSLogSink())
    }
}
