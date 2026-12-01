import EarshotCore
import Foundation

/// What a request got back, in Foundation types only, so tests can read it
/// without naming an EarshotCore type.
struct HTTPAnswer: Sendable, Equatable {
    struct Field: Sendable, Equatable {
        let name: String
        let value: String
    }

    let status: Int
    /// Sorted by lowercased name, then value.
    let headers: [Field]
    let body: Data
}

enum TransportBody: Sendable, Equatable {
    case none
    case data(Data)
    case file(URL)
}

/// Refuses every redirect: the 3xx comes back as the answer.
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// EarshotCore's `HTTPTransport` over an ephemeral `URLSession`: no cache, no
/// cookies, no credential store, every redirect refused, file bodies streamed
/// from disk.
final class URLSessionTransport: HTTPTransport, Sendable {
    static let defaultTimeout: TimeInterval = 60

    let session: URLSession
    private let redirects = NoRedirectDelegate()

    /// `protocolClasses` is for tests (StubURLProtocol); the app passes nothing.
    init(protocolClasses: [AnyClass] = []) {
        session = URLSession(configuration: Self.makeConfiguration(protocolClasses: protocolClasses),
                             delegate: redirects, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    static func makeConfiguration(protocolClasses: [AnyClass] = []) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        if !protocolClasses.isEmpty {
            configuration.protocolClasses = protocolClasses + (configuration.protocolClasses ?? [])
        }
        return configuration
    }

    /// Content-Length is dropped (any case): URLSession reserves it and sets it
    /// from the file or data it sends.
    static func urlRequest(method: String, url: URL,
                           headers: [(name: String, value: String)],
                           timeout: TimeInterval?) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout ?? defaultTimeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        for header in headers where header.name.lowercased() != "content-length" {
            request.addValue(header.value, forHTTPHeaderField: header.name)
        }
        return request
    }

    /// Any HTTP status is returned. URLError .cancelled becomes
    /// CancellationError; every other error is rethrown unchanged, so a TLS
    /// failure still reaches the connection check as a URLError.
    func perform(_ request: URLRequest, body: TransportBody) async throws -> HTTPAnswer {
        let result: (Data, URLResponse)
        do {
            switch body {
            case .none:
                result = try await session.data(for: request, delegate: redirects)
            case .data(let data):
                result = try await session.upload(for: request, from: data, delegate: redirects)
            case .file(let url):
                result = try await session.upload(for: request, fromFile: url, delegate: redirects)
            }
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
        guard let http = result.1 as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return HTTPAnswer(status: http.statusCode, headers: Self.answerHeaders(http), body: result.0)
    }

    static func answerHeaders(_ response: HTTPURLResponse) -> [HTTPAnswer.Field] {
        var fields: [HTTPAnswer.Field] = []
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String else { continue }
            fields.append(HTTPAnswer.Field(name: name, value: "\(value)"))
        }
        return fields.sorted {
            let left = $0.name.lowercased(), right = $1.name.lowercased()
            return left == right ? $0.value < $1.value : left < right
        }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let body: TransportBody
        switch request.body {
        case .none: body = .none
        case .bytes(let data): body = .data(data)
        case .file(let url): body = .file(url)
        }
        let answer = try await perform(
            Self.urlRequest(method: request.method.rawValue, url: request.url,
                            headers: request.headers.fields, timeout: request.timeout),
            body: body)
        return HTTPResponse(status: answer.status,
                            headers: HTTPHeaders(answer.headers.map { (name: $0.name, value: $0.value) }),
                            body: answer.body)
    }
}
