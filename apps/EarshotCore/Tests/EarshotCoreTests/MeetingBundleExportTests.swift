import Foundation
import Testing
import EarshotCore

struct MeetingBundleExportTests {
    private static let withAudio = ["meeting.json", "transcript.json", "transcript.md", "notes.md",
                                    "near_me.flac", "far_remote.flac"]

    @Test func exportWithAudioHoldsTextAndAudio() throws {
        try BundleFixtures.withWorld { w in
            let returned = try MeetingBundle.export(w.source, includeAudio: true, to: w.export)
            let inspected = try MeetingBundle.inspect(at: w.export)
            #expect(inspected.entries.map(\.file.rawValue) == Self.withAudio)
            #expect(returned == inspected)
            #expect(inspected.hasAudio)
            for entry in inspected.entries {
                let size = try Data(contentsOf: w.source.fileURL(entry.file.rawValue)).count
                #expect(entry.size == UInt64(size))
            }
            #expect(inspected.folderName.description == BundleFixtures.folderName)
        }
    }

    @Test func exportWithoutAudioHoldsTextOnly() throws {
        try BundleFixtures.withWorld { w in
            try MeetingBundle.export(w.source, includeAudio: false, to: w.export)
            let inspected = try MeetingBundle.inspect(at: w.export)
            #expect(inspected.entries.map(\.file.rawValue) == Array(Self.withAudio.prefix(4)))
            #expect(!inspected.hasAudio)
        }
    }

    @Test func exportedEntriesAreStoredUnderTheFolder() throws {
        try BundleFixtures.withWorld { w in
            let data = try BundleAssertions.exportedBytes(w)
            let entries = BundleAssertions.centralDirectory(data)
            #expect(entries.map(\.name) == Self.withAudio.map { "\(BundleFixtures.folderName)/\($0)" })
            for e in entries {
                #expect(e.method == 0)
                #expect(e.flags == 0x0800)
                #expect(e.compressed == e.size)
            }
        }
    }

    @Test func exportPicksWavBeforeFlac() throws {
        try BundleFixtures.withWorld { w in
            try BundleFixtures.contents(of: "far_remote.wav").write(to: w.source.fileURL("far_remote.wav"))
            try MeetingBundle.export(w.source, includeAudio: true, to: w.export)
            let names = try MeetingBundle.inspect(at: w.export).entries.map(\.file.rawValue)
            #expect(names.contains("far_remote.wav"))
            #expect(!names.contains("far_remote.flac"))
            #expect(names.contains("near_me.flac"))
        }
    }

    #if os(macOS) || os(Linux)
    @Test(.enabled(if: BundleFixtures.tool("unzip") != nil))
    func unzipAcceptsExport() throws {
        let unzip = try #require(BundleFixtures.tool("unzip"))
        try BundleFixtures.withWorld { w in
            try MeetingBundle.export(w.source, includeAudio: true, to: w.export)
            func run(_ arguments: [String]) throws -> (Int32, String) {
                let process = Process()
                process.executableURL = unzip
                process.arguments = arguments + [w.export.path]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                try process.run()
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return (process.terminationStatus, String(decoding: output, as: UTF8.self))
            }
            let (status, _) = try run(["-t"])
            #expect(status == 0)
            let (listStatus, listing) = try run(["-Z1"])
            #expect(listStatus == 0)
            let names = listing.split(separator: "\n").map(String.init)
            #expect(names == Self.withAudio.map { "\(BundleFixtures.folderName)/\($0)" })
        }
    }
    #endif

    @Test(arguments: [true, false])
    func exportNeverIncludesStateOrUnknownFiles(includeAudio: Bool) throws {
        try BundleFixtures.withWorld { w in
            try MeetingBundle.export(w.source, includeAudio: includeAudio, to: w.export)
            let names = BundleAssertions.centralDirectory(try Data(contentsOf: w.export)).map(\.name)
            for forbidden in [".earmark.json", ".earmark-summary.json", ".earshot-ignore", "other.txt",
                              ".meeting.json.tmp-x", "monitor_stereo.flac"] {
                #expect(!names.contains { $0.hasSuffix(forbidden) })
            }
        }
    }

    private func expectNothingLeft(_ w: BundleFixtures.World) throws {
        #expect(!FileManager.default.fileExists(atPath: w.export.path))
        #expect(try BundleAssertions.fileNames(w.dir).filter { $0.contains(".tmp-") }.isEmpty)
    }

    @Test func exportRefusesFolderWithoutRecord() throws {
        try BundleFixtures.withWorld { w in
            try FileManager.default.removeItem(at: w.source.fileURL("meeting.json"))
            let error = BundleAssertions.bundleError { try MeetingBundle.export(w.source, includeAudio: true, to: w.export) }
            #expect(error == .missingRecord)
            try expectNothingLeft(w)
        }
    }

    @Test func exportRefusesUnreadableRecord() throws {
        try BundleFixtures.withWorld { w in
            try Data("[1]".utf8).write(to: w.source.fileURL("meeting.json"))
            let error = BundleAssertions.bundleError { try MeetingBundle.export(w.source, includeAudio: true, to: w.export) }
            if case .unreadableRecord? = error {} else { Issue.record("got \(String(describing: error))") }
            try expectNothingLeft(w)
        }
    }

    @Test func exportRefusesInvalidFolderName() throws {
        try BundleFixtures.withWorld { w in
            let odd = try BundleFixtures.meeting(in: w.dir, name: "old meeting")
            let error = BundleAssertions.bundleError { try MeetingBundle.export(odd, includeAudio: true, to: w.export) }
            #expect(error == .invalidFolderName)
            try expectNothingLeft(w)
        }
    }

    @Test func exportRefusesOversizeFile() throws {
        try BundleFixtures.withWorld { w in
            let limits = MeetingBundleLimits(textBytes: 10)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.export(w.source, includeAudio: true, to: w.export, limits: limits)
            }
            #expect(error == .entryTooLarge(.transcriptJSON))
            try expectNothingLeft(w)
        }
    }

    private final class ShrinkingSource: ByteSource {
        let size: UInt64 = 100
        func read(at offset: UInt64, count: Int) throws -> Data { Data(repeating: 1, count: min(count, 10)) }
    }

    @Test func exportDetectsFileThatShrinksWhileRead() throws {
        try BundleFixtures.withWorld { w in
            let error = BundleAssertions.bundleError {
                try MeetingBundle.export(w.source, includeAudio: true, to: w.export) { url -> any ByteSource in
                    if url.lastPathComponent == "notes.md" { return ShrinkingSource() }
                    return try FileByteSource(url: url)
                }
            }
            #expect(error == .sourceChanged(.notes))
            try expectNothingLeft(w)
        }
    }

    @Test func exportReplacesDestination() throws {
        try BundleFixtures.withWorld { w in
            try Data("old".utf8).write(to: w.export)
            try MeetingBundle.export(w.source, includeAudio: false, to: w.export)
            let inspected = try MeetingBundle.inspect(at: w.export)
            #expect(inspected.entries.count == 4)
            #expect(try BundleAssertions.fileNames(w.dir).filter { $0.contains(".tmp-") }.isEmpty)
        }
    }

    @Test func fileNameUsesTheFolderName() throws {
        #expect(MeetingBundle.fileName(for: MeetingFolder(url: URL(fileURLWithPath: "/x/\(BundleFixtures.folderName)")))
                == "\(BundleFixtures.folderName).earshotmeeting")
    }
}
