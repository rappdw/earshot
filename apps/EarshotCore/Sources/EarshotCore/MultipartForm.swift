import Foundation

/// A `multipart/form-data` body, written to a file so a platform uploader can
/// stream it. Byte-identical to the framing of `submit_transcription` of
/// the retired command-line tool.
public struct MultipartForm: Sendable {
    public enum Part: Sendable, Equatable {
        case text(name: String, value: String)
        case file(name: String, filename: String, contentType: String, url: URL)
    }

    /// "earshot-" + 32 lowercase hex digits from a random UUID.
    public static func makeBoundary() -> String {
        "earshot-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    public let boundary: String
    public private(set) var parts: [Part] = []

    private static let chunkSize = 1 << 20

    /// Throws invalidForm unless 1...70 ASCII letters, digits, "-" or "_".
    public init(boundary: String = MultipartForm.makeBoundary()) throws {
        let scalars = boundary.unicodeScalars
        guard (1...70).contains(scalars.count),
              scalars.allSatisfy({ Self.isAlnum($0) || $0 == "-" || $0 == "_" })
        else { throw EarmarkRequestError.invalidForm("the boundary is not valid") }
        self.boundary = boundary
    }

    public mutating func append(_ part: Part) { parts.append(part) }

    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    /// Writes the whole body to `destination` (replacing it), streaming each
    /// file in 1 MiB chunks, checking cancellation between chunks. Returns the
    /// bytes written. Deletes the partial file on any failure.
    public func write(to destination: URL) async throws -> Int64 {
        try validate()
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        guard fm.createFile(atPath: destination.path, contents: nil) else {
            throw EarmarkRequestError.stagingFailed("could not create the upload file")
        }
        do {
            let out = try FileHandle(forWritingTo: destination)
            defer { try? out.close() }
            var written: Int64 = 0
            func put(_ string: String) throws {
                let data = Data(string.utf8)
                try out.write(contentsOf: data)
                written += Int64(data.count)
            }
            for part in parts {
                try Task.checkCancellation()
                try put("--\(boundary)\r\n")
                switch part {
                case .text(let name, let value):
                    try put("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
                    try put(value)
                    try put("\r\n")
                case .file(let name, let filename, let contentType, let url):
                    try put("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(Self.sanitize(filename))\"\r\n")
                    try put("Content-Type: \(contentType)\r\n\r\n")
                    written += try await copy(file: url, field: name, to: out)
                    try put("\r\n")
                }
            }
            try put("--\(boundary)--\r\n")
            return written
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    private func copy(file url: URL, field: String, to out: FileHandle) async throws -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let input = try? FileHandle(forReadingFrom: url)
        else { throw EarmarkRequestError.fileMissing(field: field) }
        defer { try? input.close() }
        var remaining = size
        while remaining > 0 {
            try Task.checkCancellation()
            let want = Int(min(Int64(Self.chunkSize), remaining))
            guard let chunk = try input.read(upToCount: want), !chunk.isEmpty else {
                throw EarmarkRequestError.fileChanged(field: field)
            }
            try out.write(contentsOf: chunk)
            remaining -= Int64(chunk.count)
        }
        if let extra = try input.read(upToCount: 1), !extra.isEmpty {
            throw EarmarkRequestError.fileChanged(field: field)
        }
        return size
    }

    private func validate() throws {
        for part in parts {
            switch part {
            case .text(let name, let value):
                try Self.checkName(name)
                if value.contains(boundary) {
                    throw EarmarkRequestError.invalidForm("a text value contains the boundary")
                }
            case .file(let name, _, let contentType, _):
                try Self.checkName(name)
                let scalars = contentType.unicodeScalars
                guard (1...100).contains(scalars.count), scalars.allSatisfy({
                    Self.isAlnum($0) || "/.+-".unicodeScalars.contains($0)
                }) else { throw EarmarkRequestError.invalidForm("the content type is not valid") }
            }
        }
    }

    private static func checkName(_ name: String) throws {
        let scalars = name.unicodeScalars
        guard (1...64).contains(scalars.count),
              scalars.allSatisfy({ isAlnum($0) || $0 == "_" })
        else { throw EarmarkRequestError.invalidForm("a field name is not valid") }
    }

    private static func isAlnum(_ s: Unicode.Scalar) -> Bool {
        (0x30...0x39).contains(s.value) || (0x41...0x5A).contains(s.value) || (0x61...0x7A).contains(s.value)
    }

    /// Each scalar outside ASCII letters, digits, ".", "-" and "_" becomes "_".
    static func sanitize(_ filename: String) -> String {
        var view = String.UnicodeScalarView()
        for s in filename.unicodeScalars {
            view.append(isAlnum(s) || s == "." || s == "-" || s == "_" ? s : "_")
        }
        let out = String(view)
        return out.isEmpty ? "audio" : out
    }
}
