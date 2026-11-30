import Foundation

/// A strict test-side `multipart/form-data` parser.
struct MultipartParser {
    struct Part {
        let headers: [String: String]
        let name: String
        let filename: String?
        let body: Data
    }

    struct Malformed: Error, CustomStringConvertible {
        let description: String
    }

    static func parse(_ body: Data, contentType: String) throws -> [Part] {
        let prefixMarker = "multipart/form-data; boundary="
        guard contentType.hasPrefix(prefixMarker) else { throw Malformed(description: "content type") }
        let boundary = String(contentType.dropFirst(prefixMarker.count))
        let opening = Data("--\(boundary)\r\n".utf8)
        let closing = Data("\r\n--\(boundary)--\r\n".utf8)
        let between = Data("\r\n--\(boundary)\r\n".utf8)
        guard body.starts(with: opening) else { throw Malformed(description: "does not start with the boundary") }
        guard body.count >= opening.count + closing.count,
              body.suffix(closing.count) == closing
        else { throw Malformed(description: "does not end with the closing boundary") }
        let inner = body.subdata(in: opening.count..<(body.count - closing.count))
        var chunks: [Data] = []
        var rest = inner
        while let r = rest.range(of: between) {
            chunks.append(rest.subdata(in: 0..<r.lowerBound))
            rest = rest.subdata(in: r.upperBound..<rest.count)
        }
        chunks.append(rest)
        return try chunks.map(parsePart)
    }

    private static func parsePart(_ chunk: Data) throws -> Part {
        guard let split = chunk.range(of: Data("\r\n\r\n".utf8)) else {
            throw Malformed(description: "part without a header block")
        }
        let head = String(decoding: chunk.subdata(in: 0..<split.lowerBound), as: UTF8.self)
        let payload = chunk.subdata(in: split.upperBound..<chunk.count)
        var headers: [String: String] = [:]
        for line in head.components(separatedBy: "\r\n") {
            guard let colon = line.firstIndex(of: ":") else { throw Malformed(description: "bad header line") }
            headers[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let disposition = headers["Content-Disposition"] else {
            throw Malformed(description: "no Content-Disposition")
        }
        guard let name = quoted("name", in: disposition) else { throw Malformed(description: "no name") }
        return Part(headers: headers, name: name, filename: quoted("filename", in: disposition), body: payload)
    }

    private static func quoted(_ key: String, in disposition: String) -> String? {
        for piece in disposition.components(separatedBy: "; ") where piece.hasPrefix("\(key)=\"") && piece.hasSuffix("\"") {
            return String(piece.dropFirst(key.count + 2).dropLast())
        }
        return nil
    }
}
