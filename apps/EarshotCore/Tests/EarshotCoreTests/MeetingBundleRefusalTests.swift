import Foundation
import Testing
import EarshotCore

struct MeetingBundleRefusalTests {
    private static let f = BundleFixtures.folderName
    private static let record = BundleFixtures.contents(of: "meeting.json")

    /// Imports `bytes` into a world's business/ and asserts the error and that nothing changed.
    private func expectRefused(_ bytes: Data, _ expected: MeetingBundleError,
                               limits: MeetingBundleLimits = .standard) throws {
        try BundleFixtures.withWorld { w in
            let before = try BundleFixtures.snapshot(w.root.url)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(DataByteSource(bytes), into: w.root, context: .business, limits: limits)
            }
            #expect(error == expected)
            #expect(try BundleFixtures.snapshot(w.root.url) == before)
            // The same archive is refused by inspect, with the same error.
            #expect(BundleAssertions.bundleError { _ = try MeetingBundle.inspect(DataByteSource(bytes), limits: limits) } == expected)
        }
    }

    private func zip(_ files: [(String, Data)]) -> RawZip { RawZip.bundle(files: files) }

    struct NameCase: Sendable, CustomTestStringConvertible {
        let label: String
        let names: [[UInt8]]
        var testDescription: String { label }
        init(_ label: String, _ names: [String]) { self.label = label; self.names = names.map { Array($0.utf8) } }
        init(_ label: String, bytes: [[UInt8]]) { self.label = label; self.names = bytes }
    }

    static let unsafeNames: [NameCase] = [
        NameCase("dotdot folder", ["../x/meeting.json"]),
        NameCase("dotdot", ["\(f)/../meeting.json"]),
        NameCase("dot", ["\(f)/./meeting.json"]),
        NameCase("absolute", ["/\(f)/meeting.json"]),
        NameCase("empty component", ["\(f)//meeting.json"]),
        NameCase("nested", ["\(f)/sub/meeting.json"]),
        NameCase("top level", ["meeting.json"]),
        NameCase("backslash", ["\(f)\\meeting.json"]),
        NameCase("NUL", ["\(f)/meeting.json\u{0}"]),
        NameCase("control", ["\(f)/meeting\u{7}.json"]),
        NameCase("dotdot only file", ["\(f)/.."]),
        NameCase("invalid UTF-8", bytes: [Array(f.utf8) + [0x2F, 0xFF, 0xFE]]),
        NameCase("second folder", ["\(f)/meeting.json", "2026-11-29_090000_x/notes.md"]),
    ]

    @Test(arguments: unsafeNames)
    func refusesUnsafePath(_ c: NameCase) throws {
        let entries = c.names.map { RawZip.Entry(name: "", nameBytes: $0, data: Self.record) }
        try expectRefused(RawZip(entries: entries).build(), .unsafePath)
    }

    @Test(arguments: ["notes/meeting.json", "2026-11-28_090000_Caf\u{e9}/meeting.json",
                      "2026-11-28_090000_a b/meeting.json",
                      "2026-11-28_090000_" + String(repeating: "a", count: 213) + "/meeting.json"])
    func refusesInvalidFolderName(_ name: String) throws {
        let bytes = RawZip(entries: [RawZip.Entry(name: name, data: Self.record)]).build()
        try expectRefused(bytes, .invalidFolderName)
    }

    @Test(arguments: ["evil.sh", "Meeting.json", ".earmark.json", ".earmark-summary.json", ".earshot-ignore",
                      "monitor_stereo.flac", "far_remote.mp3"])
    func refusesUnknownFile(_ name: String) throws {
        try expectRefused(zip([("meeting.json", Self.record), (name, Data([1, 2, 3]))]).build(), .unknownFile)
    }

    @Test func refusesDuplicateEntry() throws {
        try expectRefused(zip([("meeting.json", Self.record), ("meeting.json", Self.record)]).build(),
                          .duplicateEntry(.record))
    }

    @Test func refusesTwoAudioFilesForOneChannel() throws {
        try expectRefused(zip([("meeting.json", Self.record), ("far_remote.wav", Data([1])),
                               ("far_remote.flac", Data([2]))]).build(), .conflictingAudio(.far))
    }

    @Test func refusesCompressedEntry() throws {
        var z = zip([("meeting.json", Self.record), ("far_remote.flac", Data([1, 2, 3]))])
        z.entries[1].method = 8
        try expectRefused(z.build(), .compressed(.farFLAC))
    }

    @Test func refusesEncryptedEntry() throws {
        var z = zip([("meeting.json", Self.record), ("far_remote.flac", Data([1, 2, 3]))])
        z.entries[1].flags = 0x0801
        try expectRefused(z.build(), .encrypted(.farFLAC))
    }

    @Test(arguments: [0, 1])
    func refusesCRCMismatch(_ index: Int) throws {
        var z = zip([("meeting.json", Self.record), ("far_remote.flac", Data([1, 2, 3]))])
        z.entries[index].crc = RawZip.bitwiseCRC(z.entries[index].data) ^ 1
        let file: MeetingBundleFile = index == 0 ? .record : .farFLAC
        try expectRefused(z.build(), .crcMismatch(file))
    }

    @Test func refusesEntryOverLimit() throws {
        let limits = MeetingBundleLimits(audioBytes: 1000)
        let over = zip([("meeting.json", Self.record), ("far_remote.flac", Data(repeating: 7, count: 1001))]).build()
        try expectRefused(over, .entryTooLarge(.farFLAC), limits: limits)
        let exact = zip([("meeting.json", Self.record), ("far_remote.flac", Data(repeating: 7, count: 1000))]).build()
        #expect(try MeetingBundle.inspect(DataByteSource(exact), limits: limits).entries.count == 2)
    }

    @Test func refusesTotalOverLimit() throws {
        let limits = MeetingBundleLimits(totalBytes: 1500)
        let bytes = zip([("meeting.json", Self.record), ("near_me.flac", Data(repeating: 1, count: 800)),
                         ("far_remote.flac", Data(repeating: 2, count: 800))]).build()
        try expectRefused(bytes, .totalTooLarge, limits: limits)
    }

    @Test func refusesTooManyEntries() throws {
        var z = zip([("meeting.json", Self.record)])
        z.declaredEntryCount = 17
        try expectRefused(z.build(), .tooManyEntries)
    }

    @Test func refusesMissingRecord() throws {
        try expectRefused(zip([("notes.md", Data("x".utf8))]).build(), .missingRecord)
        try expectRefused(RawZip(entries: []).build(), .missingRecord)
    }

    @Test(arguments: [Data("{".utf8), Data("[1]".utf8), Data([0xFF, 0xFE]),
                      Data([0xEF, 0xBB, 0xBF]) + Data("{}".utf8), Data("{\"zzsecretzz\": ".utf8),
                      Data("[\"zzsecretzz\"]".utf8)])
    func refusesUndecodableRecord(_ bytes: Data) throws {
        let archive = zip([("meeting.json", bytes)]).build()
        try BundleFixtures.withWorld { w in
            let before = try BundleFixtures.snapshot(w.root.url)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(DataByteSource(archive), into: w.root, context: .business)
            }
            guard case .unreadableRecord? = error else { Issue.record("got \(String(describing: error))"); return }
            let text = error?.description ?? ""
            #expect(!text.contains("zzsecretzz"))
            #expect(!text.contains("[1]"))
            #expect(try BundleFixtures.snapshot(w.root.url) == before)
        }
    }

    @Test func refusesMalformedArchive() throws {
        let valid = zip([("meeting.json", Self.record), ("notes.md", Data("x".utf8))])
        let notABundle: (MeetingBundleError?) -> Bool = { if case .notABundle? = $0 { return true } else { return false } }
        func check(_ bytes: Data, _ label: String) throws {
            try BundleFixtures.withWorld { w in
                let before = try BundleFixtures.snapshot(w.root.url)
                let error = BundleAssertions.bundleError {
                    try MeetingBundle.importBundle(DataByteSource(bytes), into: w.root, context: .business)
                }
                #expect(notABundle(error), "\(label): got \(String(describing: error))")
                #expect(try BundleFixtures.snapshot(w.root.url) == before)
            }
        }
        try check(Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), "random bytes")
        try check(Data(), "empty file")
        try check(valid.build().dropLast(10), "cut short")
        var renamed = valid
        renamed.entries[1].localName = "\(Self.f)/notes.mx"
        try check(renamed.build(), "local name differs")
        var shared = valid
        shared.entries[1].centralOffset = 0
        try check(shared.build(), "two entries one header")
        var bigger = valid
        bigger.entries[1].declaredSize = UInt32(bigger.entries[1].data.count + 5000)
        try check(bigger.build(), "declared size larger than data")
    }

    @Test func refusesUnsupportedArchive() throws {
        var locator = zip([("meeting.json", Self.record)])
        locator.zip64Locator = true
        var descriptor = zip([("meeting.json", Self.record), ("notes.md", Data("x".utf8))])
        descriptor.entries[1].flags = 0x0808
        var symlink = zip([("meeting.json", Self.record), ("notes.md", Data("x".utf8))])
        symlink.entries[1].externalAttributes = 0xA1FF_0000
        for (label, z) in [("zip64", locator), ("data descriptor", descriptor), ("symlink", symlink)] {
            try BundleFixtures.withWorld { w in
                let before = try BundleFixtures.snapshot(w.root.url)
                let error = BundleAssertions.bundleError {
                    try MeetingBundle.importBundle(DataByteSource(z.build()), into: w.root, context: .business)
                }
                if case .unsupported? = error {} else { Issue.record("\(label): got \(String(describing: error))") }
                #expect(try BundleFixtures.snapshot(w.root.url) == before)
            }
        }
    }

    @Test func errorTextsNeverEchoEntryNames() {
        let text = MeetingBundleError.unknownFile.description + MeetingBundleError.unsafePath.description
        #expect(!text.contains("evil"))
        #expect(MeetingBundleError.crcMismatch(.notes).description == "notes.md in this bundle is damaged")
        #expect(MeetingBundleError.conflictingAudio(.near).description
                == "this bundle holds two audio files for the near channel")
    }
}
