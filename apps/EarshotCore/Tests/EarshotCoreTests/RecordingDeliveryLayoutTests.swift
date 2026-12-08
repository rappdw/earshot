import Foundation
import Testing
import EarshotCore

struct RecordingDeliveryLayoutTests {
    private final class Env {
        let base: URL
        let staging: MacRecordingStaging
        let root: URL
        let work: URL
        let drive: URL
        let archive: URL

        init() throws {
            base = try RepoFiles.temporaryDirectory()
            staging = MacRecordingStaging(url: base.appendingPathComponent("Recordings", isDirectory: true))
            root = base.appendingPathComponent("Meetings", isDirectory: true)
            work = base.appendingPathComponent("Work", isDirectory: true)
            drive = base.appendingPathComponent("Drive", isDirectory: true)
            archive = base.appendingPathComponent("Archive", isDirectory: true)
            for url in [root, work, drive, archive] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }

        func cleanUp() { try? FileManager.default.removeItem(at: base) }

        func chosen(_ id: String, _ url: URL?) -> ChosenFolder { ChosenFolder(id: id, url: url, displayPath: "~/x") }

        func layout(business: ChosenFolder? = nil, businessEarlier: [ChosenFolder] = [],
                    personal: ChosenFolder? = nil) -> MeetingsLayout {
            MeetingsLayout(meetingsFolder: root, contexts: [
                ContextFolders(context: .business, current: business.map { .chosen($0) } ?? .standard,
                               earlier: businessEarlier),
                ContextFolders(context: .personal, current: personal.map { .chosen($0) } ?? .standard)])
        }

        @discardableResult
        func stage(_ name: String, in destination: RecordingDestination = .context(.business),
                   marker: String? = nil, payload: String = "audio") throws -> StagedRecording {
            let url = staging.parent(for: destination).appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(payload.utf8).write(to: url.appendingPathComponent("far_remote.flac"))
            try Data("{}".utf8).write(to: url.appendingPathComponent("meeting.json"))
            if let marker { try Data(marker.utf8).write(to: url.appendingPathComponent(".earshot-delivering")) }
            return StagedRecording(destination: destination, folder: MeetingFolder(url: url))
        }

        func names(_ url: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        }

        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    }

    private let name = "2026-11-28_090000_weekly-sync"
    private let businessID = ContextLayoutIDs.business
    private let personalID = ContextLayoutIDs.personal

    /// The marker text the delivery wrote, read at the moment between the rename and the removal.
    private func markerSeen(_ staged: StagedRecording, layout: MeetingsLayout) -> (DeliveryOutcome, String?) {
        var seen: String?
        let outcome = RecordingDelivery.deliver(staged, to: layout, afterRename: { source, _ in
            seen = (try? Data(contentsOf: source.appendingPathComponent(".earshot-delivering")))
                .map { String(decoding: $0, as: UTF8.self) }
        })
        return (outcome, seen)
    }

    // MARK: The default layout

    @Test func standardMarkerIsUnchangedTwoLines() throws {
        let env = try Env(); defer { env.cleanUp() }
        let (outcome, marker) = markerSeen(try env.stage(name), layout: .standard(env.root))
        #expect(outcome == .delivered(MeetingFolder(url: env.root.appendingPathComponent("business/\(name)", isDirectory: true))))
        #expect(marker == "business\n\(name)")
        let (_, personal) = markerSeen(try env.stage(name, in: .context(.personal)), layout: .standard(env.root))
        #expect(personal == "personal\n\(name)")
        let (_, top) = markerSeen(try env.stage(name, in: .meetingsFolder), layout: .standard(env.root))
        #expect(top == "root\n\(name)")
        // A standard layout and the root form behave the same.
        let again = try env.stage("2026-11-28_100000_other")
        #expect(RecordingDelivery.deliver(again, to: MeetingsRoot(url: env.root))
                == .delivered(MeetingFolder(url: env.root.appendingPathComponent("business/2026-11-28_100000_other", isDirectory: true))))
    }

    @Test func standardRecordingsStillGoToTheStandardFoldersWhenNothingIsChosen() throws {
        let env = try Env(); defer { env.cleanUp() }
        try env.stage(name)
        try env.stage(name, in: .context(.personal))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: .standard(env.root))
        #expect(report.delivered.count == 2)
        #expect(report.unavailableContexts.isEmpty)
        #expect(env.names(env.root.appendingPathComponent("business")) == [name])
        #expect(env.names(env.root.appendingPathComponent("personal")) == [name])
        #expect(env.names(env.work).isEmpty)
    }

    @Test func aLiteralNilStillMeansNoRoot() throws {
        let env = try Env(); defer { env.cleanUp() }
        try env.stage(name)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: nil)
        #expect(report.folderUnavailable)
        #expect(report.waitingCount == 1)
        let none: MeetingsLayout? = nil
        let again = RecordingDelivery.deliverAll(from: env.staging, to: none)
        #expect(again.folderUnavailable)
        #expect(again.unavailableContexts.isEmpty)
    }

    // MARK: A chosen folder

    @Test func deliversToTheChosenCurrentFolder() throws {
        let env = try Env(); defer { env.cleanUp() }
        let staged = try env.stage(name)
        let layout = env.layout(business: env.chosen(businessID, env.work))
        let outcome = RecordingDelivery.deliver(staged, to: layout)
        #expect(outcome == .delivered(MeetingFolder(url: env.work.appendingPathComponent(name, isDirectory: true))))
        #expect(env.names(env.work.appendingPathComponent(name)) == ["far_remote.flac", "meeting.json"])
        #expect(!env.exists(staged.folder.url))
        #expect(!env.exists(env.root.appendingPathComponent("business")))
    }

    @Test func chosenMarkerHasTheLocationLine() throws {
        let env = try Env(); defer { env.cleanUp() }
        let layout = env.layout(business: env.chosen(businessID, env.work), personal: env.chosen(personalID, env.drive))
        let (_, business) = markerSeen(try env.stage(name), layout: layout)
        #expect(business == "business\n\(name)\nbusiness@\(businessID)")
        let (_, personal) = markerSeen(try env.stage(name, in: .context(.personal)), layout: layout)
        #expect(personal == "personal\n\(name)\npersonal@\(personalID)")
        // The meetings folder itself keeps the two-line form whatever is chosen.
        let (_, top) = markerSeen(try env.stage("2026-11-28_110000_top", in: .meetingsFolder), layout: layout)
        #expect(top == "root\n2026-11-28_110000_top")
    }

    @Test func afterAChangeTheNextDeliveryGoesToTheNewFolder() throws {
        let env = try Env(); defer { env.cleanUp() }
        let first = env.layout(business: env.chosen(businessID, env.work))
        let second = env.layout(business: env.chosen(ContextLayoutIDs.other, env.archive),
                                businessEarlier: [env.chosen(businessID, env.work)])
        #expect(RecordingDelivery.deliver(try env.stage(name), to: first)
                == .delivered(MeetingFolder(url: env.work.appendingPathComponent(name, isDirectory: true))))
        // A recording started under the first layout but delivered under the second goes to the second.
        let late = try env.stage("2026-11-28_100000_late")
        #expect(RecordingDelivery.deliver(late, to: second)
                == .delivered(MeetingFolder(url: env.archive.appendingPathComponent("2026-11-28_100000_late", isDirectory: true))))
        #expect(env.names(env.work) == [name])
        #expect(env.names(env.archive) == ["2026-11-28_100000_late"])
    }

    @Test func aChosenFolderIsNeverCreated() throws {
        let env = try Env(); defer { env.cleanUp() }
        let gone = env.base.appendingPathComponent("Unplugged/Meetings", isDirectory: true)
        let staged = try env.stage(name)
        let layout = env.layout(business: env.chosen(businessID, gone))
        #expect(RecordingDelivery.deliver(staged, to: layout) == .contextFolderUnavailable(.business))
        #expect(!env.exists(env.base.appendingPathComponent("Unplugged")))
        #expect(env.exists(staged.folder.url))
        #expect(!env.exists(env.root.appendingPathComponent("business")))
    }

    @Test func aMeetingsFolderThatIsGoneStaysFolderUnavailable() throws {
        let env = try Env(); defer { env.cleanUp() }
        let staged = try env.stage(name)
        try FileManager.default.removeItem(at: env.root)
        let layout = env.layout(business: env.chosen(businessID, env.work))
        #expect(RecordingDelivery.deliver(staged, to: layout) == .folderUnavailable)
        let report = RecordingDelivery.deliverAll(from: env.staging, to: layout)
        #expect(report.folderUnavailable)
        #expect(env.exists(staged.folder.url))
    }

    // MARK: Unreachable current folders

    @Test func unavailableContextIsSkippedOthersDelivered() throws {
        let env = try Env(); defer { env.cleanUp() }
        let business = try env.stage(name)
        try env.stage(name, in: .context(.personal))
        try env.stage("2026-11-28_100000_top", in: .meetingsFolder)
        let layout = env.layout(business: env.chosen(businessID, nil))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: layout)
        #expect(report.unavailableContexts == [.business])
        #expect(!report.folderUnavailable)
        #expect(report.failedCount == 0)
        #expect(report.delivered.count == 2)
        #expect(report.waitingCount == 1)
        #expect(env.exists(business.folder.url))
        #expect(env.names(env.root.appendingPathComponent("personal")) == [name])
        #expect(env.names(env.root).contains("2026-11-28_100000_top"))
        // Two waiting recordings of the same context name it once.
        try env.stage("2026-11-28_120000_again")
        #expect(RecordingDelivery.deliverAll(from: env.staging, to: layout).unavailableContexts == [.business])
    }

    @Test func theStagedRecordingIsDeliveredWhenTheFolderIsBack() throws {
        let env = try Env(); defer { env.cleanUp() }
        try env.stage(name)
        let away = env.layout(business: env.chosen(businessID, nil))
        #expect(RecordingDelivery.deliverAll(from: env.staging, to: away).waitingCount == 1)
        let back = env.layout(business: env.chosen(businessID, env.work))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: back)
        #expect(report.delivered.map(\.name) == [name])
        #expect(report.waitingCount == 0)
        #expect(env.names(env.work) == [name])
    }

    // MARK: Markers

    @Test func markerNamingAnUnreachableFolderIsLeftAlone() throws {
        let env = try Env(); defer { env.cleanUp() }
        let staged = try env.stage(name, marker: "business\n\(name)\nbusiness@\(businessID)")
        // The id is in the layout, but its folder cannot be reached: delivering again would duplicate.
        let layout = env.layout(business: env.chosen(ContextLayoutIDs.other, env.archive),
                                businessEarlier: [env.chosen(businessID, nil)])
        #expect(RecordingDelivery.cleanUpIncoming(in: layout, staging: env.staging) == 0)
        #expect(env.exists(staged.folder.url.appendingPathComponent(".earshot-delivering")))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: layout)
        #expect(report.unavailableContexts == [.business])
        #expect(report.delivered.isEmpty)
        #expect(env.exists(staged.folder.url.appendingPathComponent(".earshot-delivering")))
        #expect(env.names(env.archive).isEmpty)
    }

    @Test func markerNamingAForgottenFolderIsDeliveredAgain() throws {
        let env = try Env(); defer { env.cleanUp() }
        let staged = try env.stage(name, marker: "business\n\(name)\nbusiness@\(businessID)")
        // The id is not in the layout at all (it was removed in Settings).
        let layout = env.layout(business: env.chosen(ContextLayoutIDs.other, env.archive))
        RecordingDelivery.cleanUpIncoming(in: layout, staging: env.staging)
        #expect(env.exists(staged.folder.url))
        #expect(!env.exists(staged.folder.url.appendingPathComponent(".earshot-delivering")))
        let report = RecordingDelivery.deliverAll(from: env.staging, to: layout)
        #expect(report.delivered.map(\.name) == [name])
        #expect(env.names(env.archive) == [name])
    }

    @Test func aMarkedCompleteCopyInAChosenFolderRemovesTheSource() throws {
        let env = try Env(); defer { env.cleanUp() }
        let layout = env.layout(business: env.chosen(businessID, env.work))
        let staged = try env.stage(name)
        // A kill between the rename and the removal: the copy is in place and the marker names it.
        _ = RecordingDelivery.deliver(staged, to: layout, afterRename: { _, _ in })
        let again = try env.stage(name, marker: "business\n\(name)\nbusiness@\(businessID)")
        RecordingDelivery.cleanUpIncoming(in: layout, staging: env.staging)
        #expect(!env.exists(again.folder.url))
        #expect(env.names(env.work) == [name])
        // The same marker names nothing in a layout where the folder is current but empty: delivered again.
        let other = try Env(); defer { other.cleanUp() }
        let kept = try other.stage(name, marker: "business\n\(name)\nbusiness@\(businessID)")
        let otherLayout = other.layout(business: other.chosen(businessID, other.work))
        RecordingDelivery.cleanUpIncoming(in: otherLayout, staging: other.staging)
        #expect(other.exists(kept.folder.url))
        #expect(!other.exists(kept.folder.url.appendingPathComponent(".earshot-delivering")))
    }

    @Test func aTwoLineMarkerStillMeansTheStandardFolder() throws {
        let env = try Env(); defer { env.cleanUp() }
        let layout = env.layout(business: env.chosen(businessID, env.work))
        let standard = env.root.appendingPathComponent("business/\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: standard, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: standard.appendingPathComponent("far_remote.flac"))
        try Data("{}".utf8).write(to: standard.appendingPathComponent("meeting.json"))
        let staged = try env.stage(name, marker: "business\n\(name)")
        RecordingDelivery.cleanUpIncoming(in: layout, staging: env.staging)
        #expect(!env.exists(staged.folder.url))
    }

    @Test func badMarkersAreNoMarker() throws {
        let env = try Env(); defer { env.cleanUp() }
        let layout = env.layout(business: env.chosen(businessID, env.work), personal: env.chosen(personalID, env.drive))
        let bad = [
            "business\n\(name)\nbusiness",                         // a standard key is never the third line
            "business\n\(name)\npersonal@\(personalID)",           // another context's folder
            "business\n\(name)\nbusiness@XYZ",                     // not an id
            "business\n\(name)\nbusiness@\(businessID)\nextra",    // four lines
            "personal\n\(name)\nbusiness@\(businessID)",           // first line is not the staging name
        ]
        for (index, text) in bad.enumerated() {
            let staged = try env.stage("2026-11-28_09000\(index)_x", marker: text)
            RecordingDelivery.cleanUpIncoming(in: layout, staging: env.staging)
            #expect(env.exists(staged.folder.url), "source kept")
            #expect(!env.exists(staged.folder.url.appendingPathComponent(".earshot-delivering")), "marker removed")
            #expect(!RecordingDelivery.isDelivering(folderName: name, locationKey: "business@\(businessID)", staging: env.staging))
        }
    }

    @Test func isDeliveringMatchesOnlyTheMarkedLocation() throws {
        let env = try Env(); defer { env.cleanUp() }
        try env.stage("2026-11-28_090000_a", marker: "business\n\(name)\nbusiness@\(businessID)")
        try env.stage("2026-11-28_090001_b", in: .context(.personal), marker: "personal\n\(name)")
        let staging = env.staging
        #expect(RecordingDelivery.isDelivering(folderName: name, locationKey: "business@\(businessID)", staging: staging))
        // The same folder name in the standard business folder is a different meeting.
        #expect(!RecordingDelivery.isDelivering(folderName: name, locationKey: "business", staging: staging))
        #expect(!RecordingDelivery.isDelivering(folderName: name, locationKey: nil, staging: staging))
        #expect(!RecordingDelivery.isDelivering(folderName: name, locationKey: "business@\(ContextLayoutIDs.other)", staging: staging))
        #expect(RecordingDelivery.isDelivering(folderName: name, locationKey: "personal", staging: staging))
        #expect(RecordingDelivery.isDelivering(folderName: name, destination: .context(.personal), staging: staging))
        #expect(!RecordingDelivery.isDelivering(folderName: name, destination: .context(.business), staging: staging))
        #expect(!RecordingDelivery.isDelivering(folderName: "other", locationKey: "personal", staging: staging))
    }

    // MARK: Hidden copies

    @Test func incomingCopyInAnEarlierFolderIsCleaned() throws {
        let env = try Env(); defer { env.cleanUp() }
        let staged = try env.stage(name)
        // A copy cut short before the folder changed lies in what is now an earlier folder.
        let hidden = env.archive.appendingPathComponent(".earshot-incoming-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("part".utf8).write(to: hidden.appendingPathComponent("far_remote.flac"))
        let layout = env.layout(business: env.chosen(businessID, env.work),
                                businessEarlier: [env.chosen(ContextLayoutIDs.other, env.archive)])
        #expect(RecordingDelivery.cleanUpIncoming(in: layout, staging: env.staging) == 0)
        #expect(!env.exists(hidden))
        #expect(env.exists(staged.folder.url))
        // An unreachable earlier folder is not looked in; a hidden folder with no source is kept and counted.
        let orphan = env.work.appendingPathComponent(".earshot-incoming-nothing-staged", isDirectory: true)
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        #expect(RecordingDelivery.cleanUpIncoming(in: layout, staging: env.staging) == 1)
        #expect(env.exists(orphan))
    }
}
