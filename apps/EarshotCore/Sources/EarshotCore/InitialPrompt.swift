import Foundation

public enum InitialPrompt {
    public static let maxCharacters = 1000

    public struct Trimmed: Sendable, Equatable {
        public let text: String?
        public let wasTrimmed: Bool
    }

    /// `trim_prompt` of the retired command-line tool, on Unicode scalars (Python
    /// counted code points; pinned by Tests/Fixtures/trim-prompt-cases.json). Keeps the tail, cutting at a word boundary. `cap` >= 1.
    public static func trim(_ text: String?, cap: Int = maxCharacters) -> Trimmed {
        precondition(cap >= 1, "cap must be at least 1")
        guard let text else { return Trimmed(text: nil, wasTrimmed: false) }
        var scalars = Array(text.unicodeScalars)
        while let last = scalars.last, isPythonWhitespace(last) { scalars.removeLast() }
        var start = 0
        while start < scalars.count, isPythonWhitespace(scalars[start]) { start += 1 }
        scalars.removeFirst(start)
        if scalars.isEmpty { return Trimmed(text: nil, wasTrimmed: false) }
        if scalars.count <= cap { return Trimmed(text: string(scalars[...]), wasTrimmed: false) }

        var cut = scalars[(scalars.count - cap)...]
        if let sp = cut.firstIndex(of: " ") {
            let offset = sp - cut.startIndex
            if offset < cap / 2 { cut = cut[(sp + 1)...] }
        }
        while let first = cut.first, first == " " || first == "," || first == ";" {
            cut = cut.dropFirst()
        }
        return Trimmed(text: string(cut), wasTrimmed: true)
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// The 29 scalars of Python's `str.isspace`.
    static func isPythonWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x1C...0x1F, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A,
             0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }
}
