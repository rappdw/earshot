import Foundation

public enum LogLevel: String, Sendable, CaseIterable { case debug, info, error }

/// A log line. Only literals, integers, doubles, booleans and String-backed
/// CaseIterable enums can be interpolated. A String cannot, so a token, a path,
/// a title or any earmark text cannot reach a log line. The guarantee is
/// compile-time.
public struct LogMessage: ExpressibleByStringInterpolation, Sendable, Equatable {
    public let text: String

    public init(stringLiteral value: StaticString) {
        text = value.description
    }

    public init(stringInterpolation: Interpolation) {
        text = stringInterpolation.text
    }

    public struct Interpolation: StringInterpolationProtocol {
        fileprivate var text = ""

        public init(literalCapacity: Int, interpolationCount: Int) {
            text.reserveCapacity(literalCapacity)
        }

        public mutating func appendLiteral(_ literal: StaticString) {
            text += literal.description
        }

        public mutating func appendInterpolation<T: BinaryInteger>(_ value: T) {
            text += String(value)
        }

        public mutating func appendInterpolation(_ value: Double) {
            text += String(value)
        }

        public mutating func appendInterpolation(_ value: Bool) {
            text += value ? "true" : "false"
        }

        public mutating func appendInterpolation<T: RawRepresentable & CaseIterable>(_ value: T)
            where T.RawValue == String {
            text += value.rawValue
        }
    }
}

public struct LogEntry: Sendable, Equatable {
    public let level: LogLevel
    public let category: String
    public let message: String

    public init(level: LogLevel, category: String, message: String) {
        self.level = level
        self.category = category
        self.message = message
    }
}

public protocol LogSink: Sendable { func write(_ entry: LogEntry) }

public struct AppLogger: Sendable {
    public let category: String
    private let sink: any LogSink

    public init(category: String, sink: any LogSink) {
        self.category = category
        self.sink = sink
    }

    public func debug(_ message: LogMessage) { write(.debug, message) }
    public func info(_ message: LogMessage) { write(.info, message) }
    public func error(_ message: LogMessage) { write(.error, message) }

    private func write(_ level: LogLevel, _ message: LogMessage) {
        sink.write(LogEntry(level: level, category: category, message: message.text))
    }
}

/// Keeps the newest `limit` entries in memory (tests, a later diagnostics view).
public final class MemoryLogSink: LogSink, @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var stored: [LogEntry] = []

    public init(limit: Int = 1000) {
        self.limit = max(0, limit)
    }

    public func write(_ entry: LogEntry) {
        lock.withLock {
            stored.append(entry)
            if stored.count > limit { stored.removeFirst(stored.count - limit) }
        }
    }

    public var entries: [LogEntry] { lock.withLock { stored } }
}
