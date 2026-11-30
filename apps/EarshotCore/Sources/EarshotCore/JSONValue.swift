import Foundation

/// A JSON number kept as its text, so a read and rewrite changes nothing.
public struct JSONNumber: Sendable, Equatable, CustomStringConvertible {
    public let text: String

    /// nil unless `text` matches JSON's number grammar:
    /// -?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?
    public init?(text: String) {
        guard JSONNumber.isValid(text) else { return nil }
        self.text = text
    }

    public init(_ value: Int) { self.text = String(value) }

    /// nil for NaN and infinities. The text is `value.description`, which is Python's repr.
    public init?(_ value: Double) {
        guard value.isFinite else { return nil }
        self.text = value.description
    }

    public var doubleValue: Double { Double(text) ?? 0 }

    /// The value when `text` is an integer literal (no '.', 'e', 'E') that fits Int.
    public var intValue: Int? {
        if text.contains(".") || text.contains("e") || text.contains("E") { return nil }
        return Int(text)
    }

    public var description: String { text }

    private static func isValid(_ text: String) -> Bool {
        let b = Array(text.utf8)
        var i = 0
        func digit(_ at: Int) -> Bool { at < b.count && b[at] >= 0x30 && b[at] <= 0x39 }
        if i < b.count, b[i] == 0x2D { i += 1 }
        guard digit(i) else { return false }
        if b[i] == 0x30 { i += 1 } else { while digit(i) { i += 1 } }
        if i < b.count, b[i] == 0x2E {
            i += 1
            guard digit(i) else { return false }
            while digit(i) { i += 1 }
        }
        if i < b.count, b[i] == 0x65 || b[i] == 0x45 {
            i += 1
            if i < b.count, b[i] == 0x2B || b[i] == 0x2D { i += 1 }
            guard digit(i) else { return false }
            while digit(i) { i += 1 }
        }
        return i == b.count
    }
}

/// A JSON object that keeps its keys in order.
public struct JSONObject: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var key: String
        public var value: JSONValue
    }

    public private(set) var entries: [Entry]

    public init() { entries = [] }

    /// Later duplicates replace the earlier value and keep the earlier position
    /// (what a Python dict does).
    public init(_ pairs: [(String, JSONValue)]) {
        entries = []
        for (key, value) in pairs { self[key] = value }
    }

    /// For the parser, which has already resolved duplicates.
    init(entries: [Entry]) { self.entries = entries }

    public var keys: [String] { entries.map(\.key) }
    public var isEmpty: Bool { entries.isEmpty }

    private func index(of key: String) -> Int? {
        entries.firstIndex { $0.key.unicodeScalars.elementsEqual(key.unicodeScalars) }
    }

    /// get: the value for the key (keys compared by Unicode scalars).
    /// set: replaces in place; a new key is appended; nil removes.
    public subscript(key: String) -> JSONValue? {
        get { index(of: key).map { entries[$0].value } }
        set {
            if let i = index(of: key) {
                if let newValue { entries[i].value = newValue } else { entries.remove(at: i) }
            } else if let newValue {
                entries.append(Entry(key: key, value: newValue))
            }
        }
    }
}

public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(JSONNumber)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    public var stringValue: String? { if case .string(let s) = self { return s } else { return nil } }
    public var numberValue: JSONNumber? { if case .number(let n) = self { return n } else { return nil } }
    public var objectValue: JSONObject? { if case .object(let o) = self { return o } else { return nil } }
    public var arrayValue: [JSONValue]? { if case .array(let a) = self { return a } else { return nil } }
    public var isNull: Bool { if case .null = self { return true } else { return false } }

    /// .number(JSONNumber(v)) or .null when v is not finite.
    public static func double(_ v: Double) -> JSONValue {
        JSONNumber(v).map(JSONValue.number) ?? .null
    }

    public static func int(_ v: Int) -> JSONValue { .number(JSONNumber(v)) }

    /// .string(v) or .null when v is nil.
    public static func optional(_ v: String?) -> JSONValue { v.map(JSONValue.string) ?? .null }

    /// .number or .null when v is nil or not finite.
    public static func optional(_ v: Double?) -> JSONValue { v.map(JSONValue.double) ?? .null }

    /// .number or .null when v is nil.
    public static func optional(_ v: Int?) -> JSONValue { v.map(JSONValue.int) ?? .null }
}
