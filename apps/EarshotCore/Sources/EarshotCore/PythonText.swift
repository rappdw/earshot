import Foundation

/// Python's `str` rules that file formats depend on, on Unicode scalars.
enum PythonText {
    /// `str.strip()`: removes Python whitespace at both ends.
    static func strip(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var start = 0
        var end = scalars.count
        while start < end, InitialPrompt.isPythonWhitespace(scalars[start]) { start += 1 }
        while end > start, InitialPrompt.isPythonWhitespace(scalars[end - 1]) { end -= 1 }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars[start..<end])
        return String(out)
    }

    /// `"%02d" % n`: zero padded to two characters in all, a negative number's
    /// sign counting as one.
    static func pad(_ n: Int) -> String {
        let digits = String(n.magnitude)
        if n < 0 { return "-" + digits }
        return digits.count >= 2 ? digits : "0" + digits
    }

    /// Text mode reading with universal newlines: CRLF and lone CR become LF.
    static func universalNewlines(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var previousWasCR = false
        for scalar in text.unicodeScalars {
            if scalar == "\r" {
                out.append("\n")
                previousWasCR = true
            } else {
                if !(scalar == "\n" && previousWasCR) { out.append(scalar) }
                previousWasCR = false
            }
        }
        return String(out)
    }
}
