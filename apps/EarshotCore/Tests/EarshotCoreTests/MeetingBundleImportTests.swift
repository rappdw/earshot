import Foundation
import Testing
import EarshotCore

struct MeetingBundleImportTests {
    private static let audioNames = ["meeting.json", "transcript.json", "transcript.md", "notes.md",
                                     "near_me.flac", "far_remote.flac"]

    private func expectIdentical(_ imported: URL, to source: MeetingFolder, names: [String]) throws {
        #expect(try BundleAssertions.fileNames(imported) == names.sorted())
        for name in names {
            #expect(try Data(contentsOf: imported.appendingPathComponent(name)) == Data(contentsOf: source.fileURL(name)))
        }
    }

    @Test func roundTripWithAudio() throws {
        try BundleFixtures.withWorld { w in
            try MeetingBundle.export(w.source, includeAudio: true, to: w.export)
            let result = try MeetingBundle.importBundle(at: w.export, into: w.root, context: .business)
            let expected = w.root.folder(for: .business).appendingPathComponent(BundleFixtures.folderName)
            #expect(result.folder.url.standardizedFileURL.path == expected.standardizedFileURL.path)
            #expect(result.renamedFrom == nil)
            try expectIdentical(expected, to: w.source, names: Self.audioNames)
            // No staging folder is left beside it.
            #expect(try BundleAssertions.fileNames(w.root.folder(for: .business))
                    == ["2026-01-02_030405_other", BundleFixtures.folderName])
        }
    }

    @Test func roundTripWithoutAudio() throws {
        try BundleFixtures.withWorld { w in
            try MeetingBundle.export(w.source, includeAudio: false, to: w.export)
            let result = try MeetingBundle.importBundle(at: w.export, into: w.root, context: .personal)
            #expect(!result.contents.hasAudio)
            try expectIdentical(w.root.folder(for: .personal).appendingPathComponent(BundleFixtures.folderName),
                                to: w.source, names: Array(Self.audioNames.prefix(4)))
        }
    }

    @Test func roundTripWithoutContext() throws {
        try BundleFixtures.withWorld { w in
            try MeetingBundle.export(w.source, includeAudio: true, to: w.export)
            try MeetingBundle.importBundle(at: w.export, into: w.root, context: nil)
            try expectIdentical(w.root.url.appendingPathComponent(BundleFixtures.folderName),
                                to: w.source, names: Self.audioNames)
        }
    }

    @Test func standardLimitsAreThePlanned() {
        let l = MeetingBundleLimits.standard
        #expect(l.recordBytes == 1_048_576)
        #expect(l.textBytes == 67_108_864)
        #expect(l.audioBytes == 2_147_483_648)
        #expect(l.totalBytes == 4_000_000_000)
        #expect(l.maxEntries == 16)
    }

    @Test func importsBundleFromIndependentWriter() throws {
        try BundleFixtures.withWorld { w in
            var zip = RawZip(entries: [])
            let folder = BundleFixtures.folderName
            zip.entries.append(RawZip.Entry(name: "\(folder)/", madeBy: 0, externalAttributes: 0))
            for name in ["notes.md", "near_me.flac", "meeting.json"] {
                zip.entries.append(RawZip.Entry(name: "\(folder)/\(name)", data: BundleFixtures.contents(of: name),
                                                madeBy: 0, externalAttributes: 0))
            }
            let result = try MeetingBundle.importBundle(DataByteSource(zip.build()), into: w.root, context: .business)
            #expect(result.contents.entries.map(\.file.rawValue) == ["notes.md", "near_me.flac", "meeting.json"])
            try expectIdentical(result.folder.url, to: w.source, names: ["notes.md", "near_me.flac", "meeting.json"])
        }
    }

    @Test func importCleansUpWhenArchiveChanges() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            let far = BundleFixtures.contents(of: "far_remote.flac")
            let at = try #require(bundle.range(of: far)).lowerBound
            var changed = bundle
            changed[at] ^= 0xFF

            let probe = RecordingByteSource(wrapping: SwitchingByteSource(first: bundle, then: bundle, switchAfterReads: .max))
            _ = try MeetingBundle.inspect(probe)
            let k = probe.requestCount
            #expect(k > 0)

            let source = SwitchingByteSource(first: bundle, then: changed, switchAfterReads: k)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(source, into: w.root, context: .personal)
            }
            #expect(error == .crcMismatch(.farFLAC))
            #expect(try BundleAssertions.fileNames(w.root.folder(for: .personal)) == [])
        }
    }

    @Test func inspectDoesNotWrite() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            let before = try BundleFixtures.snapshot(w.dir)
            _ = try MeetingBundle.inspect(DataByteSource(bundle))
            #expect(try BundleFixtures.snapshot(w.dir) == before)
        }
    }

    @Test func folderNameRule() {
        #expect(MeetingBundle.isValidFolderName("2026-11-28_090000"))
        #expect(MeetingBundle.isValidFolderName("2026-11-28_090000_a-b_c9"))
        #expect(!MeetingBundle.isValidFolderName("2026-11-28_090000_A"))
        #expect(!MeetingBundle.isValidFolderName("2026-11-28_090000_a.b"))
        #expect(!MeetingBundle.isValidFolderName("2026-11-28_090000_" + String(repeating: "a", count: 213)))
        #expect(MeetingBundle.isValidFolderName("2026-11-28_090000_" + String(repeating: "a", count: 212)))
    }
}
