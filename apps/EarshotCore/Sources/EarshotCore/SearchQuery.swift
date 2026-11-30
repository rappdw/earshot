import Foundation

public struct SearchQuery: Sendable, Equatable {
    /// The query as the user typed it, stripped of Python whitespace.
    public let text: String
    private let folded: String

    /// nil when `raw` is empty or only whitespace.
    public init?(_ raw: String) {
        let stripped = PythonText.strip(raw)
        guard !stripped.isEmpty else { return nil }
        self.text = stripped
        self.folded = stripped.lowercased()
    }

    /// True when `line.lowercased()` contains the query lowercased as a run of
    /// Characters (stdlib matching, so the same on every platform).
    public func matches(_ line: String) -> Bool {
        line.lowercased().firstRange(of: folded) != nil
    }
}
