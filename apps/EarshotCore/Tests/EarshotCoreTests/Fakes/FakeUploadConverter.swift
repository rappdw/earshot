import Foundation
import EarshotCore

/// A converter that writes a marker file instead of audio. Records its calls.
final class FakeUploadConverter: UploadAudioConverting, @unchecked Sendable {
    enum Mode: Sendable {
        /// Reads the source, writes "fLaC-converted:<source name>" to the destination.
        case convert
        case fail(UploadConversionError)
        /// Throws an error that is not an UploadConversionError.
        case failOther
        /// Writes the marker file but reports this.
        case report(UploadConversionReport)
    }

    struct OtherError: Error {}

    private let lock = NSLock()
    private var current: Mode
    private var log: [(source: URL, destination: URL)] = []

    init(_ mode: Mode = .convert) { current = mode }

    var mode: Mode {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    var calls: [(source: URL, destination: URL)] { lock.withLock { log } }
    var sourceNames: [String] { calls.map { $0.source.lastPathComponent } }

    func convertForUpload(from source: URL, to destination: URL) throws -> UploadConversionReport {
        let used: Mode = lock.withLock {
            log.append((source, destination))
            return current
        }
        let normal = UploadConversionReport(sourceFrames: 48_000, sourceSampleRate: 48_000, outputFrames: 16_000)
        switch used {
        case .fail(let error):
            throw error
        case .failOther:
            throw OtherError()
        case .convert, .report:
            _ = try Data(contentsOf: source)
            try Data(("fLaC-converted:" + source.lastPathComponent).utf8).write(to: destination, options: .withoutOverwriting)
            if case .report(let report) = used { return report }
            return normal
        }
    }
}
