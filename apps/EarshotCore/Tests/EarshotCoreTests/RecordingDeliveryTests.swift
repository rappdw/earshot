import Foundation
import Testing
import EarshotCore

struct RecordingDeliveryTests {
    private final class Env {
        let base: URL
        let staging: MacRecordingStaging
        let root: URL
        var meetingsRoot: MeetingsRoot { MeetingsRoot(url: root) }

        init() throws {
            base = try RepoFiles.temporaryDirectory()
            staging = MacRecordingStaging(url: base.appendingPathComponent("Recordings", isDirectory: true))
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }

        /// A staged recording with one file; `unfinished` adds the marker.
        @discardableResult
        func stage(_ name: String, in destination: RecordingDestination = .context(.business),
                   unfinished: Bool = false, payload: String = "audio") throws -> StagedRecording {
            let url = staging.parent(for: destination).appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(payload.utf8).write(to: url.appendingPathComponent("far_remote.flac"))
            try Data("{}".utf8).write(to: url.appendingPathComponent("meeting.json"))
            if unfinished { try Data().write(to: url.appendingPathComponent(".earshot-recording")) }
            return StagedRecording(destination: destination, folder: MeetingFolder(url: url))
        }

        func names(_ url: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        }
    }

    private let name = "2026-11-28_090000_weekly-sync"

    @Test func deliversIntoContextFolder() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot)
        let target = env.root.appendingPathComponent("business/\(name)", isDirectory: true)
        #expect(outcome == .delivered(MeetingFolder(url: target)))
        #expect(env.names(target) == ["far_remote.flac", "meeting.json"])
        #expect(!FileManager.default.fileExists(atPath: staged.folder.url.path))
        #expect(env.names(env.root.appendingPathComponent("business")) == [name])
    }

    @Test func deliversToMeetingsFolderItself() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name, in: .meetingsFolder)
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot)
        #expect(outcome == .delivered(MeetingFolder(url: env.root.appendingPathComponent(name, isDirectory: true))))
        #expect(env.names(env.root) == [name])
    }

    @Test func deliveryCreatesMissingContextFolder() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name, in: .context(.personal))
        #expect(!FileManager.default.fileExists(atPath: env.root.appendingPathComponent("personal").path))
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot)
        guard case .delivered = outcome else {
            Issue.record("not delivered")
            return
        }
        #expect(env.names(env.root.appendingPathComponent("personal")) == [name])
    }

    @Test func missingRootIsFolderUnavailable() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name, payload: "precious")
        try FileManager.default.removeItem(at: env.root)
        #expect(RecordingDelivery.deliver(staged, to: env.meetingsRoot) == .folderUnavailable)
        #expect(!FileManager.default.fileExists(atPath: env.root.path))
        #expect(env.names(staged.folder.url) == ["far_remote.flac", "meeting.json"])
        let bytes = try Data(contentsOf: staged.folder.url.appendingPathComponent("far_remote.flac"))
        #expect(bytes == Data("precious".utf8))
    }

    @Test func rootThatIsAFileIsUnavailable() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage(name)
        try FileManager.default.removeItem(at: env.root)
        try Data("x".utf8).write(to: env.root)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.folderUnavailable)
        #expect(report.delivered.isEmpty)
        #expect(report.waitingCount == 1)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [name])
    }

    @Test func deliverAllWithoutRootKeepsRecordings() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage(name)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: nil)
        #expect(report == DeliveryReport(delivered: [], folderUnavailable: true, failedCount: 0, waitingCount: 1))
        #expect(env.names(env.staging.parent(for: .context(.business))) == [name])
    }

    @Test func deliverAllWithoutRootAndNothingWaitingIsNotUnavailable() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage(name, unfinished: true)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: nil)
        #expect(report == DeliveryReport(delivered: [], folderUnavailable: false, failedCount: 0, waitingCount: 0))
    }

    @Test func unfinishedRecordingIsNotDelivered() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage(name, unfinished: true)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report == DeliveryReport(delivered: [], folderUnavailable: false, failedCount: 0, waitingCount: 0))
        #expect(env.names(env.staging.parent(for: .context(.business))) == [name])
        #expect(env.names(env.root) == [])
    }

    @Test func collisionGetsNextFreeName() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business.appendingPathComponent(name, isDirectory: true),
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: business.appendingPathComponent("2026-11-28_090000", isDirectory: true),
                                                withIntermediateDirectories: true)
        let slugged = try env.stage(name)
        let outcome = RecordingDelivery.deliver(slugged, to: env.meetingsRoot)
        #expect(outcome == .delivered(MeetingFolder(url: business.appendingPathComponent("\(name)-2", isDirectory: true))))
        // The folder that was already there is untouched.
        #expect(env.names(business.appendingPathComponent(name)) == [])

        let plain = try env.stage("2026-11-28_090000")
        let plainOutcome = RecordingDelivery.deliver(plain, to: env.meetingsRoot)
        #expect(plainOutcome == .delivered(MeetingFolder(url: business.appendingPathComponent("2026-11-28_090000_2",
                                                                                              isDirectory: true))))
    }

    @Test func leftoverIncomingWithSourceIsRemoved() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage(name)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: hidden.appendingPathComponent("far_remote.flac"))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.count == 1)
        #expect(env.names(business) == [name])
        #expect(env.names(business.appendingPathComponent(name)) == ["far_remote.flac", "meeting.json"])
        let bytes = try Data(contentsOf: business.appendingPathComponent(name).appendingPathComponent("far_remote.flac"))
        #expect(bytes == Data("audio".utf8))
    }

    @Test func cleanUpRemovesAnInterruptedCopyAndKeepsTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: hidden.appendingPathComponent("far_remote.flac"))
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(business) == [])
        #expect(env.names(staged.folder.url) == ["far_remote.flac", "meeting.json"])
    }

    @Test func deliverReplacesAStaleHiddenCopy() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: hidden.appendingPathComponent("stale.bin"))
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot)
        let target = business.appendingPathComponent(name, isDirectory: true)
        #expect(outcome == .delivered(MeetingFolder(url: target)))
        #expect(env.names(target) == ["far_remote.flac", "meeting.json"])
        #expect(env.names(business) == [name])
    }

    @Test func deliverAllKeepsAndReportsAnOrphanedIncomingFolder() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("whole".utf8).write(to: hidden.appendingPathComponent("far_remote.flac"))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.isEmpty)
        #expect(report.orphanedCount == 1)
        #expect(env.names(business) == [".earshot-incoming-\(name)"])
        #expect(env.names(hidden) == ["far_remote.flac"])
    }

    @Test func leftoverIncomingWithoutSourceIsKept() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("whole".utf8).write(to: hidden.appendingPathComponent("far_remote.flac"))
        #expect(RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging) == 1)
        #expect(env.names(business) == [".earshot-incoming-\(name)"])
        let bytes = try Data(contentsOf: hidden.appendingPathComponent("far_remote.flac"))
        #expect(bytes == Data("whole".utf8))
    }

    @Test func leftoverIncomingInTheMeetingsFolderItselfIsKept() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let hidden = env.root.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        #expect(RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging) == 1)
        #expect(env.names(env.root) == [".earshot-incoming-\(name)"])
    }

    // MARK: Kill windows. The full audio exists exactly once at the end.

    /// How many places hold the full audio: staged folders plus visible meeting folders.
    private func copiesOfAudio(_ env: Env, _ payload: String) -> Int {
        let fm = FileManager.default
        var count = 0
        let parents = [env.root, env.root.appendingPathComponent("business"),
                       env.root.appendingPathComponent("personal"),
                       env.staging.parent(for: .context(.business))]
        for parent in parents {
            for entry in env.names(parent) where !entry.hasPrefix(".") {
                let file = parent.appendingPathComponent(entry).appendingPathComponent("far_remote.flac")
                if let data = fm.contents(atPath: file.path), data == Data(payload.utf8) { count += 1 }
            }
        }
        return count
    }

    private func hiddenFolders(_ env: Env) -> [String] {
        env.names(env.root.appendingPathComponent("business")).filter { $0.hasPrefix(".") }
    }

    private func writeMarker(_ staged: StagedRecording, destination: String = "business", final: String) throws {
        try Data("\(destination)\n\(final)".utf8)
            .write(to: staged.folder.url.appendingPathComponent(".earshot-delivering"))
    }

    /// A meeting folder in business/ with the same file names and sizes as the
    /// staged recording and different bytes.
    private func unrelatedFolder(_ env: Env, named folder: String) throws -> URL {
        let url = env.root.appendingPathComponent("business").appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(String(repeating: "X", count: 14).utf8).write(to: url.appendingPathComponent("far_remote.flac"))
        try Data("{}".utf8).write(to: url.appendingPathComponent("meeting.json"))
        return url
    }

    @Test func killAfterPartialCopyDeliversTheSourceOnce() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("the-fu".utf8).write(to: hidden.appendingPathComponent("far_remote.flac"))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.count == 1)
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(hiddenFolders(env).isEmpty)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [])
    }

    @Test func killAfterFullCopyBeforeRenameDeliversOnce() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.copyItem(at: env.staging.parent(for: .context(.business))
            .appendingPathComponent(name), to: hidden)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.count == 1)
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(hiddenFolders(env).isEmpty)
    }

    @Test func killAfterRenameBeforeSourceRemovalRemovesTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: staged.folder.url, to: business.appendingPathComponent(name))
        try writeMarker(staged, final: name)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        // It is not delivered a second time under another name.
        #expect(report.delivered.isEmpty)
        #expect(env.names(business) == [name])
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [])
    }

    @Test func killWhileTheSourceIsBeingRemovedFinishesTheRemoval() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: staged.folder.url, to: business.appendingPathComponent(name))
        try writeMarker(staged, final: name)
        // The removal got as far as deleting one file.
        try FileManager.default.removeItem(at: staged.folder.url.appendingPathComponent("meeting.json"))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.isEmpty)
        #expect(env.names(business) == [name])
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [])
    }

    @Test func aSimilarUnrelatedFolderIsNotTheDeliveredOne() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let unrelated = try unrelatedFolder(env, named: name)
        // No marker: whatever is in the meetings folder, this was never delivered.
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        #expect(report.delivered.map(\.name) == ["\(name)-2"])
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(env.names(business) == [name, "\(name)-2"])
        let untouched = try Data(contentsOf: unrelated.appendingPathComponent("far_remote.flac"))
        #expect(untouched == Data(String(repeating: "X", count: 14).utf8))
        #expect(!FileManager.default.fileExists(atPath: staged.folder.url.path))
    }

    @Test func aSimilarUnrelatedFolderWithASuffixIsNotTheDeliveredOne() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        try env.stage(name, payload: payload)
        _ = try unrelatedFolder(env, named: "\(name)-7")
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.map(\.name) == [name])
        #expect(copiesOfAudio(env, payload) == 1)
    }

    @Test func aMarkerNamingADifferentFolderKeepsTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let unrelated = try unrelatedFolder(env, named: name)
        try writeMarker(staged, final: name)
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url).contains("far_remote.flac"))
        #expect(copiesOfAudio(env, payload) == 1)
        let untouched = try Data(contentsOf: unrelated.appendingPathComponent("far_remote.flac"))
        #expect(untouched == Data(String(repeating: "X", count: 14).utf8))
    }

    @Test func aMarkerNamingAFolderWithDifferentSizesKeepsTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let other = business.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("the-fu".utf8).write(to: other.appendingPathComponent("far_remote.flac"))
        try Data("{}".utf8).write(to: other.appendingPathComponent("meeting.json"))
        try writeMarker(staged, final: name)
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url).contains("far_remote.flac"))
        #expect(copiesOfAudio(env, payload) == 1)
    }

    @Test func aMarkerNamingAnIncomingFolderIsNeverDelivered() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        let hiddenName = ".earshot-incoming-\(name)"
        try FileManager.default.copyItem(at: staged.folder.url, to: business.appendingPathComponent(hiddenName))
        try writeMarker(staged, final: hiddenName)
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url).contains("far_remote.flac"))
    }

    @Test func aMarkerForAnotherDestinationNamesNothing() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: staged.folder.url, to: business.appendingPathComponent(name))
        try writeMarker(staged, destination: "personal", final: name)
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url).contains("far_remote.flac"))
    }

    @Test func killAfterTheMarkerBeforeTheRenameDeliversOnce() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        let hidden = business.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.copyItem(at: staged.folder.url, to: hidden)
        try writeMarker(staged, final: name)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.map(\.name) == [name])
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(hiddenFolders(env).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: staged.folder.url.path))
        // No marker is left in the delivered meeting.
        #expect(env.names(business.appendingPathComponent(name)) == ["far_remote.flac", "meeting.json"])
    }

    @Test func aSymlinkInPlaceOfTheFinalFolderKeepsTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        // The link points back at the staged folder itself.
        try FileManager.default.createSymbolicLink(at: business.appendingPathComponent(name),
                                                   withDestinationURL: staged.folder.url)
        try writeMarker(staged, final: name)
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url).contains("far_remote.flac"))
        // The audio is in the staged folder (the link only reads it back).
        let bytes = try Data(contentsOf: staged.folder.url.appendingPathComponent("far_remote.flac"))
        #expect(bytes == Data(payload.utf8))
    }

    @Test func aSymlinkToAnIdenticalFolderIsNotAFinalFolder() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let elsewhere = env.base.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.copyItem(at: staged.folder.url, to: elsewhere)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: business.appendingPathComponent(name),
                                                   withDestinationURL: elsewhere)
        try writeMarker(staged, final: name)
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url).contains("far_remote.flac"))
    }

    @Test func aSymlinkedFileInTheFinalFolderKeepsTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let final = business.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: final, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: final.appendingPathComponent("far_remote.flac"),
                                                   withDestinationURL: staged.folder.url.appendingPathComponent("far_remote.flac"))
        try Data("{}".utf8).write(to: final.appendingPathComponent("meeting.json"))
        try writeMarker(staged, final: name)
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url).contains("far_remote.flac"))
        // The audio is in the staged folder (the link only reads it back).
        let bytes = try Data(contentsOf: staged.folder.url.appendingPathComponent("far_remote.flac"))
        #expect(bytes == Data(payload.utf8))
    }

    @Test func aMarkerTemporaryFileDoesNotReachTheMeeting() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        try Data().write(to: staged.folder.url.appendingPathComponent("..earshot-delivering.tmp-ABC"))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.map(\.name) == [name])
        #expect(env.names(env.root.appendingPathComponent("business/\(name)")) == ["far_remote.flac", "meeting.json"])
    }

    @Test func deliverAloneKeepsAMarkerTemporaryFileOutOfTheMeeting() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        try Data().write(to: staged.folder.url.appendingPathComponent("..earshot-delivering.tmp-ABC"))
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot)
        let target = env.root.appendingPathComponent("business/\(name)", isDirectory: true)
        #expect(outcome == .delivered(MeetingFolder(url: target)))
        #expect(env.names(target) == ["far_remote.flac", "meeting.json"])
    }

    @Test func cleanUpRemovesAMarkerTemporaryFile() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        try Data().write(to: staged.folder.url.appendingPathComponent("..earshot-delivering.tmp-ABC"))
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(staged.folder.url) == ["far_remote.flac", "meeting.json"])
    }

    @Test func aMarkerTemporaryFileDoesNotStopTheSourceFromMatching() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: staged.folder.url, to: business.appendingPathComponent(name))
        try writeMarker(staged, final: name)
        try Data().write(to: staged.folder.url.appendingPathComponent("..earshot-delivering.tmp-ABC"))
        RecordingDelivery.cleanUpIncoming(in: env.meetingsRoot, staging: env.staging)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [])
        #expect(copiesOfAudio(env, payload) == 1)
    }

    @Test(arguments: 0...4)
    func aKillAtAnyPointOfTheSourceRemovalLeavesTheAudioOnce(stopAfter: Int) throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: staged.folder.url, to: business.appendingPathComponent(name))
        try writeMarker(staged, final: name)

        // The removal is cut off after `stopAfter` items: two files, the marker, the folder.
        var removed = 0
        RecordingDelivery.removeStagedSource(staged.folder.url) { _ in
            defer { removed += 1 }
            return removed < stopAfter
        }
        let left = env.names(staged.folder.url)
        let otherFiles = left.filter { $0 != ".earshot-delivering" }
        // The marker stays until every other file is gone.
        if !otherFiles.isEmpty { #expect(left.contains(".earshot-delivering")) }

        // The next launch: cleanup, then a delivery pass.
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.isEmpty)
        #expect(env.names(business) == [name])
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [])
    }

    @Test func theMarkerNamesTheFinalFolderBeforeTheSourceGoes() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        _ = try unrelatedFolder(env, named: name)
        var seen: String?
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot, afterRename: { source, _ in
            let data = FileManager.default.contents(atPath: source.appendingPathComponent(".earshot-delivering").path)
            seen = data.map { String(decoding: $0, as: UTF8.self) }
        })
        guard case .delivered = outcome else {
            Issue.record("not delivered")
            return
        }
        #expect(seen == "business\n\(name)-2")
    }

    @Test func aStaleMarkerDoesNotReachTheDeliveredMeeting() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        try writeMarker(staged, final: "\(name)-3")
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot)
        let target = env.root.appendingPathComponent("business/\(name)", isDirectory: true)
        #expect(outcome == .delivered(MeetingFolder(url: target)))
        #expect(env.names(target) == ["far_remote.flac", "meeting.json"])
    }

    @Test func aSourceEmptiedByAnInterruptedRemovalIsDropped() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        for file in ["far_remote.flac", "meeting.json"] {
            try FileManager.default.removeItem(at: staged.folder.url.appendingPathComponent(file))
        }
        try writeMarker(staged, final: name)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.isEmpty)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [])
        #expect(env.names(env.root.appendingPathComponent("business")) == [])
    }

    @Test func aSizeMismatchKeepsTheSourceAndFailsDelivery() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let payload = "the-full-audio"
        let staged = try env.stage(name, payload: payload)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot) { source, destination in
            try FileManager.default.copyItem(at: source, to: destination)
            // A copy that came out short.
            try Data("the-fu".utf8).write(to: destination.appendingPathComponent("far_remote.flac"))
        }
        #expect(report.failedCount == 1)
        #expect(report.delivered.isEmpty)
        #expect(report.waitingCount == 1)
        #expect(copiesOfAudio(env, payload) == 1)
        #expect(env.names(staged.folder.url) == ["far_remote.flac", "meeting.json"])
        #expect(env.names(env.root.appendingPathComponent("business")) == [])
        // The next pass, with a good copy, delivers it.
        let next = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(next.delivered.count == 1)
        #expect(copiesOfAudio(env, payload) == 1)
    }

    @Test func aMissingFileInTheCopyFailsDelivery() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot) { source, destination in
            try FileManager.default.copyItem(at: source, to: destination)
            try FileManager.default.removeItem(at: destination.appendingPathComponent("meeting.json"))
        }
        #expect(outcome == .failed)
        #expect(env.names(staged.folder.url) == ["far_remote.flac", "meeting.json"])
        #expect(hiddenFolders(env).isEmpty)
    }

    @Test func aFailedCopyKeepsTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let staged = try env.stage(name)
        let outcome = RecordingDelivery.deliver(staged, to: env.meetingsRoot) { _, _ in throw CocoaError(.fileWriteUnknown) }
        #expect(outcome == .failed)
        #expect(env.names(staged.folder.url) == ["far_remote.flac", "meeting.json"])
    }

    @Test func deliveryOrderIsStable() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage("2026-11-28_090000_b", in: .meetingsFolder)
        try env.stage("2026-11-28_090000_z", in: .context(.personal))
        try env.stage("2026-11-28_090000_y", in: .context(.business))
        try env.stage("2026-11-28_090000_a", in: .context(.business))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.delivered.map(\.name) == [
            "2026-11-28_090000_a", "2026-11-28_090000_y", "2026-11-28_090000_z", "2026-11-28_090000_b"])
        #expect(report.waitingCount == 0)
        #expect(!report.folderUnavailable)
        #expect(report.failedCount == 0)
        #expect(env.names(env.staging.parent(for: .context(.business))) == [])
    }

    @Test func stopsAfterFolderUnavailable() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage("2026-11-28_090000_a", in: .context(.business))
        try env.stage("2026-11-28_090000_b", in: .context(.personal))
        // business/ cannot be made (a file is in its place); personal/ could be.
        try Data("x".utf8).write(to: env.root.appendingPathComponent("business"))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.folderUnavailable)
        #expect(report.delivered.isEmpty)
        #expect(report.waitingCount == 2)
        #expect(env.names(env.root.appendingPathComponent("personal")) == [])
        // Once the folder is usable, the next pass delivers both.
        try FileManager.default.removeItem(at: env.root.appendingPathComponent("business"))
        let next = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(next.delivered.count == 2)
        #expect(next.waitingCount == 0)
        #expect(!next.folderUnavailable)
    }

    @Test func allNamesTakenFailsAndKeepsTheSource() throws {
        let env = try Env()
        defer { env.cleanUp() }
        let business = env.root.appendingPathComponent("business", isDirectory: true)
        let parsed = try #require(MeetingFolderName(parsing: name))
        var taken = [name]
        for n in 2...99 { taken.append(parsed.withCollisionSuffix(n).description) }
        for taken in taken {
            try FileManager.default.createDirectory(at: business.appendingPathComponent(taken, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
        try env.stage(name)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: env.meetingsRoot)
        #expect(report.failedCount == 1)
        #expect(report.delivered.isEmpty)
        #expect(!report.folderUnavailable)
        // The recording is still staged; nothing visible was replaced.
        #expect(env.names(env.staging.parent(for: .context(.business))) == [name])
        #expect(env.names(business).count == 99)
    }

    @Test func destinationNamesRoundTrip() {
        #expect(RecordingDestination.allCases.map(\.stagingFolderName) == ["business", "personal", "root"])
        for destination in RecordingDestination.allCases {
            #expect(RecordingDestination(stagingFolderName: destination.stagingFolderName) == destination)
        }
        #expect(RecordingDestination(stagingFolderName: "other") == nil)
        #expect(RecordingDestination(nil) == .meetingsFolder)
        #expect(RecordingDestination(.personal) == .context(.personal))
        #expect(RecordingDestination.meetingsFolder.context == nil)
    }

    @Test func stagingListsNonHiddenDirectoriesInOrder() throws {
        let env = try Env()
        defer { env.cleanUp() }
        try env.stage("b", in: .meetingsFolder)
        try env.stage("a", in: .context(.personal))
        try env.stage("d", in: .context(.business))
        try env.stage(".hidden", in: .context(.business))
        try env.stage("c", in: .context(.business))
        try Data("x".utf8).write(to: env.staging.parent(for: .context(.business)).appendingPathComponent("file"))
        #expect(env.staging.recordings().map(\.folder.name) == ["c", "d", "a", "b"])
    }
}
