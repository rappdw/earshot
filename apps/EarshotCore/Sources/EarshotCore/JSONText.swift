import Foundation

public struct JSONParseError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Byte offset into the input.
    public let offset: Int
    /// What was wrong. Never input text.
    public let message: String
    public var description: String { "invalid JSON at byte \(offset): \(message)" }
}

public enum JSONText {
    public static let defaultMaxDepth = 64

    /// RFC 8259, strict: UTF-8 only, no BOM, no NaN or Infinity, no trailing
    /// data, no raw control characters in strings, nesting at most maxDepth.
    public static func parse(_ data: Data, maxDepth: Int = defaultMaxDepth) throws -> JSONValue {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            throw JSONParseError(offset: 0, message: "byte order mark")
        }
        guard String(data: data, encoding: .utf8) != nil else {
            throw JSONParseError(offset: 0, message: "not valid UTF-8")
        }
        var parser = Parser(bytes: bytes, maxDepth: maxDepth)
        return try parser.parseDocument()
    }

    /// What Python's json.dump(value, fh, ensure_ascii=False, indent=indent)
    /// writes. No trailing newline.
    public static func pythonDump(_ value: JSONValue, indent: Int = 2) -> String {
        var out = ""
        dump(value, level: 0, indent: indent, into: &out)
        return out
    }

    // MARK: Writer

    private static func dump(_ value: JSONValue, level: Int, indent: Int, into out: inout String) {
        switch value {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n.text
        case .string(let s): writeString(s, into: &out)
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            let inner = String(repeating: " ", count: indent * (level + 1))
            out += "[\n"
            for (i, item) in items.enumerated() {
                if i > 0 { out += ",\n" }
                out += inner
                dump(item, level: level + 1, indent: indent, into: &out)
            }
            out += "\n" + String(repeating: " ", count: indent * level) + "]"
        case .object(let object):
            if object.isEmpty { out += "{}"; return }
            let inner = String(repeating: " ", count: indent * (level + 1))
            out += "{\n"
            for (i, entry) in object.entries.enumerated() {
                if i > 0 { out += ",\n" }
                out += inner
                writeString(entry.key, into: &out)
                out += ": "
                dump(entry.value, level: level + 1, indent: indent, into: &out)
            }
            out += "\n" + String(repeating: " ", count: indent * level) + "}"
        }
    }

    private static let hex = Array("0123456789abcdef")

    private static func writeString(_ s: String, into out: inout String) {
        var scalars = String.UnicodeScalarView()
        scalars.append("\"")
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x22: scalars.append(contentsOf: "\\\"".unicodeScalars)
            case 0x5C: scalars.append(contentsOf: "\\\\".unicodeScalars)
            case 0x0A: scalars.append(contentsOf: "\\n".unicodeScalars)
            case 0x0D: scalars.append(contentsOf: "\\r".unicodeScalars)
            case 0x09: scalars.append(contentsOf: "\\t".unicodeScalars)
            case 0x08: scalars.append(contentsOf: "\\b".unicodeScalars)
            case 0x0C: scalars.append(contentsOf: "\\f".unicodeScalars)
            case 0x00..<0x20:
                let v = Int(scalar.value)
                scalars.append(contentsOf: "\\u00".unicodeScalars)
                scalars.append(contentsOf: String([hex[v >> 4], hex[v & 0xF]]).unicodeScalars)
            default: scalars.append(scalar)
            }
        }
        scalars.append("\"")
        out += String(scalars)
    }

    // MARK: Parser

    private struct Parser {
        let bytes: [UInt8]
        let maxDepth: Int
        var pos = 0
        var depth = 0

        init(bytes: [UInt8], maxDepth: Int) {
            self.bytes = bytes
            self.maxDepth = maxDepth
        }

        func fail(_ message: String, at offset: Int? = nil) -> JSONParseError {
            JSONParseError(offset: offset ?? pos, message: message)
        }

        mutating func skipWhitespace() {
            while pos < bytes.count, bytes[pos] == 0x20 || bytes[pos] == 0x09
                    || bytes[pos] == 0x0A || bytes[pos] == 0x0D { pos += 1 }
        }

        mutating func parseDocument() throws -> JSONValue {
            skipWhitespace()
            guard pos < bytes.count else { throw fail("empty input") }
            let value = try parseValue()
            skipWhitespace()
            if pos < bytes.count { throw fail("unexpected data after the value") }
            return value
        }

        mutating func parseValue() throws -> JSONValue {
            guard pos < bytes.count else { throw fail("unexpected end of input") }
            switch bytes[pos] {
            case 0x7B: return try parseObject()
            case 0x5B: return try parseArray()
            case 0x22: return .string(try parseString())
            case 0x74: try expect("true"); return .bool(true)
            case 0x66: try expect("false"); return .bool(false)
            case 0x6E: try expect("null"); return .null
            case 0x2D, 0x30...0x39: return try parseNumber()
            default: throw fail("unexpected character")
            }
        }

        mutating func expect(_ word: String) throws {
            let w = Array(word.utf8)
            guard pos + w.count <= bytes.count, Array(bytes[pos..<(pos + w.count)]) == w else {
                throw fail("unexpected character")
            }
            pos += w.count
        }

        mutating func enter() throws {
            depth += 1
            if depth > maxDepth { throw fail("too deeply nested") }
        }

        mutating func parseArray() throws -> JSONValue {
            try enter()
            pos += 1
            var items: [JSONValue] = []
            skipWhitespace()
            if pos < bytes.count, bytes[pos] == 0x5D {
                pos += 1
                depth -= 1
                return .array(items)
            }
            while true {
                skipWhitespace()
                items.append(try parseValue())
                skipWhitespace()
                guard pos < bytes.count else { throw fail("unterminated array") }
                if bytes[pos] == 0x2C { pos += 1; continue }
                if bytes[pos] == 0x5D { pos += 1; break }
                throw fail("unexpected character")
            }
            depth -= 1
            return .array(items)
        }

        mutating func parseObject() throws -> JSONValue {
            try enter()
            pos += 1
            var entries: [JSONObject.Entry] = []
            var index: [[Unicode.Scalar]: Int] = [:]
            skipWhitespace()
            if pos < bytes.count, bytes[pos] == 0x7D {
                pos += 1
                depth -= 1
                return .object(JSONObject())
            }
            while true {
                skipWhitespace()
                guard pos < bytes.count, bytes[pos] == 0x22 else { throw fail("expected a key") }
                let key = try parseString()
                skipWhitespace()
                guard pos < bytes.count, bytes[pos] == 0x3A else { throw fail("expected a colon") }
                pos += 1
                skipWhitespace()
                let value = try parseValue()
                let id = Array(key.unicodeScalars)
                if let i = index[id] {
                    entries[i].value = value
                } else {
                    index[id] = entries.count
                    entries.append(JSONObject.Entry(key: key, value: value))
                }
                skipWhitespace()
                guard pos < bytes.count else { throw fail("unterminated object") }
                if bytes[pos] == 0x2C { pos += 1; continue }
                if bytes[pos] == 0x7D { pos += 1; break }
                throw fail("unexpected character")
            }
            depth -= 1
            return .object(JSONObject(entries: entries))
        }

        mutating func parseNumber() throws -> JSONValue {
            let start = pos
            func isDigit(_ i: Int) -> Bool { i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 }
            if bytes[pos] == 0x2D { pos += 1 }
            guard isDigit(pos) else { throw fail("invalid number") }
            if bytes[pos] == 0x30 {
                pos += 1
                if isDigit(pos) { throw fail("invalid number") }
            } else {
                while isDigit(pos) { pos += 1 }
            }
            if pos < bytes.count, bytes[pos] == 0x2E {
                pos += 1
                guard isDigit(pos) else { throw fail("invalid number") }
                while isDigit(pos) { pos += 1 }
            }
            if pos < bytes.count, bytes[pos] == 0x65 || bytes[pos] == 0x45 {
                pos += 1
                if pos < bytes.count, bytes[pos] == 0x2B || bytes[pos] == 0x2D { pos += 1 }
                guard isDigit(pos) else { throw fail("invalid number") }
                while isDigit(pos) { pos += 1 }
            }
            let text = String(decoding: bytes[start..<pos], as: UTF8.self)
            guard let number = JSONNumber(text: text) else { throw fail("invalid number", at: start) }
            return .number(number)
        }

        mutating func hex4() throws -> UInt32 {
            guard pos + 4 <= bytes.count else { throw fail("bad escape") }
            var v: UInt32 = 0
            for _ in 0..<4 {
                let c = bytes[pos]
                let d: UInt32
                switch c {
                case 0x30...0x39: d = UInt32(c - 0x30)
                case 0x41...0x46: d = UInt32(c - 0x41 + 10)
                case 0x61...0x66: d = UInt32(c - 0x61 + 10)
                default: throw fail("bad escape")
                }
                v = v * 16 + d
                pos += 1
            }
            return v
        }

        /// Reads a string starting at the opening quote. Builds UTF-8 bytes,
        /// so no Character handling is involved.
        mutating func parseString() throws -> String {
            let opening = pos
            pos += 1
            var buffer: [UInt8] = []
            func append(_ scalar: Unicode.Scalar, to buffer: inout [UInt8]) {
                buffer.append(contentsOf: Array(String(Character(scalar)).utf8))
            }
            while true {
                guard pos < bytes.count else { throw fail("unterminated string", at: opening) }
                let c = bytes[pos]
                if c == 0x22 { pos += 1; break }
                if c < 0x20 { throw fail("control character in string") }
                if c != 0x5C { buffer.append(c); pos += 1; continue }
                pos += 1
                guard pos < bytes.count else { throw fail("unterminated string", at: opening) }
                let e = bytes[pos]
                pos += 1
                switch e {
                case 0x22: buffer.append(0x22)
                case 0x5C: buffer.append(0x5C)
                case 0x2F: buffer.append(0x2F)
                case 0x62: buffer.append(0x08)
                case 0x66: buffer.append(0x0C)
                case 0x6E: buffer.append(0x0A)
                case 0x72: buffer.append(0x0D)
                case 0x74: buffer.append(0x09)
                case 0x75:
                    let first = try hex4()
                    if (0xD800...0xDBFF).contains(first) {
                        if pos + 1 < bytes.count, bytes[pos] == 0x5C, bytes[pos + 1] == 0x75 {
                            let save = pos
                            pos += 2
                            let second = try hex4()
                            if (0xDC00...0xDFFF).contains(second) {
                                let v = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                                append(Unicode.Scalar(v) ?? "\u{FFFD}", to: &buffer)
                            } else {
                                append("\u{FFFD}", to: &buffer)
                                pos = save   // reread the second escape on its own
                            }
                        } else {
                            append("\u{FFFD}", to: &buffer)
                        }
                    } else {
                        append(Unicode.Scalar(first) ?? "\u{FFFD}", to: &buffer)
                    }
                default:
                    throw fail("bad escape", at: pos - 1)
                }
            }
            return String(decoding: buffer, as: UTF8.self)
        }
    }
}
