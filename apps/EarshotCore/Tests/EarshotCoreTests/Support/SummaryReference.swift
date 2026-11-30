import Foundation

enum SummaryReference {
    struct Contents: Decodable {
        let failPrefixes: [String]
        let instructionsMaxChars: Int
        let systemPrompt: String

        private enum CodingKeys: String, CodingKey {
            case failPrefixes = "fail_prefixes"
            case instructionsMaxChars = "instructions_max_chars"
            case systemPrompt = "system_prompt"
        }
    }

    /// Decodes RepoFiles.fixtures/summary-reference.json.
    static func load() throws -> Contents {
        let data = try Data(contentsOf: RepoFiles.fixtures.appendingPathComponent("summary-reference.json"))
        return try JSONDecoder().decode(Contents.self, from: data)
    }
}
