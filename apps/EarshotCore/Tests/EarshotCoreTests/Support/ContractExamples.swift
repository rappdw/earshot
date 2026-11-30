import Foundation

enum ContractExamples {
    struct Missing: Error, CustomStringConvertible {
        let marker: String
        var description: String { "contract marker not found: \(marker)" }
    }

    private static func block(after marker: String) throws -> String {
        let text = try String(contentsOf: RepoFiles.contract, encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        guard let at = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == marker }),
              let open = lines[(at + 1)...].firstIndex(where: { $0.hasPrefix("```") }),
              let close = lines[(open + 1)...].firstIndex(where: { $0.hasPrefix("```") })
        else { throw Missing(marker: marker) }
        return lines[(open + 1)..<close].joined(separator: "\n")
    }

    /// The fenced block after "<!-- api-v1-example:<name> -->".
    static func text(_ name: String) throws -> String {
        try block(after: "<!-- api-v1-example:\(name) -->")
    }

    static func data(_ name: String) throws -> Data { Data(try text(name).utf8) }

    /// The codes in the fenced block after "<!-- api-v1-languages -->".
    static func languageCodes() throws -> [String] {
        try block(after: "<!-- api-v1-languages -->")
            .split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
    }
}
