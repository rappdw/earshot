import Foundation
import EarshotCore

enum TestEnv {
    static let tokenText = "test-token-not-real-0001"
    static let token = EarmarkToken(tokenText)!
    static let rotatedTokenText = "test-token-not-real-0002"
    static let rotatedToken = EarmarkToken(rotatedTokenText)!
    static let endpoint = EarmarkEndpoint(string: "https://earmark.example.invalid")!
    static let jobID = JobID("3f9c2a7e5b1d4c8e9a6f0b2d4e6a8c01")!

    static func client(_ transport: FakeTransport, endpoint: EarmarkEndpoint = TestEnv.endpoint) -> EarmarkClient {
        EarmarkClient(endpoint: endpoint, token: token, transport: transport)
    }

    @discardableResult
    static func writeAudio(_ bytes: Data, named name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    /// The error a body throws, or nil.
    static func thrown<T>(_ body: () async throws -> T) async -> (any Error)? {
        do { _ = try await body(); return nil } catch { return error }
    }

    static func contents(_ dir: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    }
}

