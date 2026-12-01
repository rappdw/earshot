import Foundation
import Testing
import EarshotCore

struct UploadConversionTests {
    private struct Rig {
        let dir: URL
        let staging: URL
        func file(_ name: String, _ data: Data) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try data.write(to: url)
            return url
        }
        func convertFolders() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [])
                .filter { $0.hasPrefix(UploadConversion.folderPrefix) }
        }
    }

    private func withRig(_ body: (Rig) throws -> Void) throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let staging = dir.appendingPathComponent("Uploads", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try body(Rig(dir: dir, staging: staging))
    }

    private static func pad(_ header: Data) -> Data { header + Data(repeating: 1, count: 2000) }

    // MARK: Decision

    @Test func wavIsConverted() throws {
        try withRig { rig in
            let wav = try rig.file("far_remote.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 16_000, channels: 1)))
            #expect(UploadConversion.needsConversion(wav))
        }
    }

    @Test func sixteenKMonoFLACIsSentAsIs() throws {
        try withRig { rig in
            let flac = try rig.file("far_remote.flac", Self.pad(MacTranscriberHarness.flacHeader(rate: 16_000, channels: 1)))
            #expect(!UploadConversion.needsConversion(flac))
            let converter = FakeUploadConverter()
            let prepared = try UploadConversion.prepare([(.far, flac)], converter: converter, stagingDirectory: rig.staging)
            #expect(prepared.files[.far] == flac)
            #expect(prepared.folder == nil)
            #expect(converter.calls.isEmpty)
            #expect(rig.convertFolders().isEmpty)
        }
    }

    @Test func otherRateFLACIsConverted() throws {
        try withRig { rig in
            let flac = try rig.file("a.flac", Self.pad(MacTranscriberHarness.flacHeader(rate: 48_000, channels: 1)))
            #expect(UploadConversion.needsConversion(flac))
        }
    }

    @Test func stereoFLACIsConverted() throws {
        try withRig { rig in
            let flac = try rig.file("a.flac", Self.pad(MacTranscriberHarness.flacHeader(rate: 16_000, channels: 2)))
            #expect(UploadConversion.needsConversion(flac))
        }
    }

    @Test func unreadableHeaderIsConverted() throws {
        try withRig { rig in
            let junk = try rig.file("a.flac", Data(repeating: 0x66, count: 4096))
            #expect(UploadConversion.needsConversion(junk))
            #expect(UploadConversion.needsConversion(rig.dir.appendingPathComponent("missing.flac")))
        }
    }

    // MARK: Prepare

    @Test func convertedFilesGoInAConvertFolder() throws {
        try withRig { rig in
            let near = try rig.file("near_me.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            let far = try rig.file("far_remote.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            let converter = FakeUploadConverter()
            let prepared = try UploadConversion.prepare([(.near, near), (.far, far)], converter: converter,
                                                        stagingDirectory: rig.staging)
            let folder = try #require(prepared.folder)
            #expect(folder.deletingLastPathComponent().standardizedFileURL.path == rig.staging.standardizedFileURL.path)
            #expect(folder.lastPathComponent.hasPrefix("convert-"))
            #expect(prepared.files[.near]?.lastPathComponent == "near.flac")
            #expect(prepared.files[.far]?.lastPathComponent == "far.flac")
            #expect(prepared.files[.near]?.deletingLastPathComponent().path == folder.path)
            let converted = try Data(contentsOf: try #require(prepared.files[.far]))
            #expect(converted == Data("fLaC-converted:far_remote.wav".utf8))
            #expect(converter.calls.map(\.source) == [near, far])
        }
    }

    @Test func onlyTheChannelThatNeedsItIsConverted() throws {
        try withRig { rig in
            let near = try rig.file("near_me.flac", Self.pad(MacTranscriberHarness.flacHeader(rate: 16_000, channels: 1)))
            let far = try rig.file("far_remote.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            let converter = FakeUploadConverter()
            let prepared = try UploadConversion.prepare([(.near, near), (.far, far)], converter: converter,
                                                        stagingDirectory: rig.staging)
            #expect(prepared.files[.near] == near)
            #expect(prepared.files[.far]?.lastPathComponent == "far.flac")
            #expect(converter.sourceNames == ["far_remote.wav"])
        }
    }

    @Test func lengthWithinToleranceIsAccepted() throws {
        try withRig { rig in
            let wav = try rig.file("a.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            for off in [1_600, -1_600] {
                let report = UploadConversionReport(sourceFrames: 48_000, sourceSampleRate: 48_000,
                                                    outputFrames: Int64(16_000 + off))
                let prepared = try UploadConversion.prepare([(.far, wav)], converter: FakeUploadConverter(.report(report)),
                                                            stagingDirectory: rig.staging)
                prepared.remove()
            }
        }
    }

    @Test func lengthMismatchThrowsAndRemovesFolder() throws {
        try withRig { rig in
            let wav = try rig.file("a.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            for off in [1_601, -1_601] {
                let report = UploadConversionReport(sourceFrames: 48_000, sourceSampleRate: 48_000,
                                                    outputFrames: Int64(16_000 + off))
                #expect(throws: UploadConversionError.lengthMismatch) {
                    try UploadConversion.prepare([(.far, wav)], converter: FakeUploadConverter(.report(report)),
                                                 stagingDirectory: rig.staging)
                }
                #expect(rig.convertFolders().isEmpty)
            }
        }
    }

    @Test func zeroSourceFramesIsUnreadable() throws {
        try withRig { rig in
            let wav = try rig.file("a.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            let reports = [UploadConversionReport(sourceFrames: 0, sourceSampleRate: 48_000, outputFrames: 0),
                           UploadConversionReport(sourceFrames: 48_000, sourceSampleRate: 0, outputFrames: 16_000)]
            for report in reports {
                #expect(throws: UploadConversionError.unreadableSource) {
                    try UploadConversion.prepare([(.far, wav)], converter: FakeUploadConverter(.report(report)),
                                                 stagingDirectory: rig.staging)
                }
                #expect(rig.convertFolders().isEmpty)
            }
        }
    }

    @Test func otherConverterErrorIsUnreadable() throws {
        try withRig { rig in
            let wav = try rig.file("a.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            #expect(throws: UploadConversionError.unreadableSource) {
                try UploadConversion.prepare([(.far, wav)], converter: FakeUploadConverter(.failOther),
                                             stagingDirectory: rig.staging)
            }
            #expect(rig.convertFolders().isEmpty)
        }
    }

    @Test func couldNotWritePassesThrough() throws {
        try withRig { rig in
            let wav = try rig.file("a.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            #expect(throws: UploadConversionError.couldNotWrite) {
                try UploadConversion.prepare([(.far, wav)], converter: FakeUploadConverter(.fail(.couldNotWrite)),
                                             stagingDirectory: rig.staging)
            }
            #expect(throws: UploadConversionError.converterMissing) {
                try UploadConversion.prepare([(.far, wav)], converter: NoUploadConverter(),
                                             stagingDirectory: rig.staging)
            }
            #expect(rig.convertFolders().isEmpty)
        }
    }

    @Test func failureOnTheSecondChannelRemovesTheFirstsFile() throws {
        try withRig { rig in
            let near = try rig.file("near_me.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            let far = try rig.file("far_remote.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            // Writes a file for each channel, then fails on the far one.
            final class Once: UploadAudioConverting, @unchecked Sendable {
                func convertForUpload(from source: URL, to destination: URL) throws -> UploadConversionReport {
                    try Data("x".utf8).write(to: destination)
                    if source.lastPathComponent == "far_remote.wav" { throw UploadConversionError.couldNotWrite }
                    return UploadConversionReport(sourceFrames: 48_000, sourceSampleRate: 48_000, outputFrames: 16_000)
                }
            }
            #expect(throws: UploadConversionError.couldNotWrite) {
                try UploadConversion.prepare([(.near, near), (.far, far)], converter: Once(), stagingDirectory: rig.staging)
            }
            #expect(rig.convertFolders().isEmpty)
        }
    }

    @Test func stagingThatCannotHoldTheFolderIsCouldNotWrite() throws {
        try withRig { rig in
            let wav = try rig.file("a.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            let blocked = try rig.file("blocked", Data("a file, not a folder".utf8))
            let converter = FakeUploadConverter()
            #expect(throws: UploadConversionError.couldNotWrite) {
                try UploadConversion.prepare([(.far, wav)], converter: converter, stagingDirectory: blocked)
            }
            #expect(converter.calls.isEmpty)
        }
    }

    @Test func removeLeavesOriginals() throws {
        try withRig { rig in
            let bytes = Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2))
            let wav = try rig.file("a.wav", bytes)
            let prepared = try UploadConversion.prepare([(.far, wav)], converter: FakeUploadConverter(),
                                                        stagingDirectory: rig.staging)
            let folder = try #require(prepared.folder)
            #expect(FileManager.default.fileExists(atPath: folder.path))
            prepared.remove()
            #expect(!FileManager.default.fileExists(atPath: folder.path))
            #expect(try Data(contentsOf: wav) == bytes)
            // One channel converted, one sent as it is: remove takes only the folder.
            let ready = try rig.file("near_me.flac", Self.pad(MacTranscriberHarness.flacHeader(rate: 16_000, channels: 1)))
            let mixed = try UploadConversion.prepare([(.near, ready), (.far, wav)], converter: FakeUploadConverter(),
                                                     stagingDirectory: rig.staging)
            mixed.remove()
            #expect(FileManager.default.fileExists(atPath: ready.path))
            #expect(FileManager.default.fileExists(atPath: wav.path))
            #expect(rig.convertFolders().isEmpty)
            // Nothing converted: remove touches nothing.
            let flac = try rig.file("b.flac", Self.pad(MacTranscriberHarness.flacHeader(rate: 16_000, channels: 1)))
            try UploadConversion.prepare([(.far, flac)], converter: FakeUploadConverter(), stagingDirectory: rig.staging).remove()
            #expect(FileManager.default.fileExists(atPath: flac.path))
        }
    }

    @Test func sweepRemovesOnlyConvertFolders() throws {
        try withRig { rig in
            let fm = FileManager.default
            for name in ["convert-aaa", "convert-bbb"] {
                try fm.createDirectory(at: rig.staging.appendingPathComponent(name), withIntermediateDirectories: true)
                try Data("x".utf8).write(to: rig.staging.appendingPathComponent(name).appendingPathComponent("far.flac"))
            }
            try fm.createDirectory(at: rig.staging.appendingPathComponent("other"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: rig.staging.appendingPathComponent("convert-file"))
            try Data("x".utf8).write(to: rig.staging.appendingPathComponent("body.multipart"))
            UploadConversion.sweepLeftovers(in: rig.staging)
            let left = try fm.contentsOfDirectory(atPath: rig.staging.path).sorted()
            #expect(left == ["body.multipart", "convert-file", "other"])
        }
    }

    @Test func noConverterMissesEverything() throws {
        try withRig { rig in
            let wav = try rig.file("a.wav", Self.pad(MacTranscriberHarness.wavHeader(rate: 48_000, channels: 2)))
            #expect(throws: UploadConversionError.converterMissing) {
                try NoUploadConverter().convertForUpload(from: wav, to: rig.dir.appendingPathComponent("x.flac"))
            }
            #expect(UploadConversionError.allCases.count == 4)
        }
    }
}
