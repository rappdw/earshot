import Foundation
import Testing
import EarshotCore

struct ContextFolderChoiceTests {
    private let businessID = ContextLayoutIDs.business
    private let personalID = ContextLayoutIDs.personal

    /// A temporary base holding Meetings/{business,personal} and folders made on demand.
    private final class Dirs {
        let base: URL
        let meetings: URL
        init() throws {
            base = try RepoFiles.temporaryDirectory().resolvingSymlinksInPath()
            meetings = base.appendingPathComponent("Meetings", isDirectory: true)
            for name in ["business", "personal"] {
                try FileManager.default.createDirectory(
                    at: meetings.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: true)
            }
        }
        func cleanUp() { try? FileManager.default.removeItem(at: base) }
        @discardableResult
        func make(_ path: String) throws -> URL {
            let url = base.appendingPathComponent(path, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func layout(business: ChosenFolder? = nil, businessEarlier: [ChosenFolder] = [],
                    personal: ChosenFolder? = nil, personalEarlier: [ChosenFolder] = []) -> MeetingsLayout {
            MeetingsLayout(meetingsFolder: meetings, contexts: [
                ContextFolders(context: .business, current: business.map { .chosen($0) } ?? .standard,
                               earlier: businessEarlier),
                ContextFolders(context: .personal, current: personal.map { .chosen($0) } ?? .standard,
                               earlier: personalEarlier)])
        }
    }

    private func chosen(_ id: String, _ url: URL?) -> ChosenFolder { ChosenFolder(id: id, url: url, displayPath: "~/x") }

    private func refusal(_ decision: ContextFolderDecision) -> ContextFolderRefusal? {
        if case .refused(let reason) = decision { return reason }
        return nil
    }

    // MARK: The brief's three

    @Test func meetingsFolderItselfIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        #expect(ContextFolderChoice.decide(d.meetings, for: .business, layout: d.layout()) == .refused(.meetingsFolder))
    }

    @Test func otherContextsCurrentIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let drive = try d.make("Drive")
        let layout = d.layout(personal: chosen(personalID, drive))
        #expect(ContextFolderChoice.decide(drive, for: .business, layout: layout) == .refused(.otherContext(.personal)))
        #expect(ContextFolderChoice.decide(drive, for: .personal, layout: layout) == .unchanged)
    }

    @Test func otherContextsStandardIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let personal = d.meetings.appendingPathComponent("personal", isDirectory: true)
        #expect(ContextFolderChoice.decide(personal, for: .business, layout: d.layout())
                == .refused(.otherContext(.personal)))
    }

    @Test func otherContextsEarlierIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let old = try d.make("Old")
        let new = try d.make("New")
        let layout = d.layout(personal: chosen(personalID, new), personalEarlier: [chosen(ContextLayoutIDs.other, old)])
        #expect(ContextFolderChoice.decide(old, for: .business, layout: layout) == .refused(.otherContext(.personal)))
    }

    @Test func aMeetingFolderIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let meeting = try d.make("Work/2026-11-28_090000_call")
        try Data("{}".utf8).write(to: meeting.appendingPathComponent("meeting.json"))
        #expect(ContextFolderChoice.decide(meeting, for: .business, layout: d.layout()) == .refused(.isMeeting))
        for file in ["transcript.json", "far_remote.wav", "far_remote.flac"] {
            let other = try d.make("Other-\(file)")
            try Data("x".utf8).write(to: other.appendingPathComponent(file))
            #expect(ContextFolderChoice.decide(other, for: .business, layout: d.layout()) == .refused(.isMeeting))
        }
    }

    @Test func insideAMeetingIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let meeting = try d.make("Work/2026-11-28_090000_call")
        try Data("{}".utf8).write(to: meeting.appendingPathComponent("meeting.json"))
        let inner = try d.make("Work/2026-11-28_090000_call/attachments")
        #expect(ContextFolderChoice.decide(inner, for: .business, layout: d.layout()) == .refused(.isMeeting))
    }

    @Test func theMarkerCheckWalksUpToTheRootAndIgnoresADirectory() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let folder = try d.make("A/B/C")
        var asked: [String] = []
        let decision = ContextFolderChoice.decide(folder, for: .business, layout: d.layout()) { url in
            asked.append(url.path)
            return false
        }
        #expect(decision == .new)
        #expect(asked.first == folder.standardizedFileURL.path)
        #expect(asked.last == "/")
        #expect(asked.count == folder.pathComponents.count)
        // A directory named like a marker file is not a marker.
        let tricky = try d.make("Tricky")
        try FileManager.default.createDirectory(at: tricky.appendingPathComponent("meeting.json"), withIntermediateDirectories: true)
        #expect(ContextFolderChoice.decide(tricky, for: .business, layout: d.layout()) == .new)
    }

    // MARK: Inside and around

    @Test func insideTheMeetingsFolderIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let inside = try d.make("Meetings/archive")
        #expect(ContextFolderChoice.decide(inside, for: .business, layout: d.layout()) == .refused(.insideMeetingsFolder))
        let underStandard = try d.make("Meetings/business/sub")
        #expect(ContextFolderChoice.decide(underStandard, for: .business, layout: d.layout())
                == .refused(.insideMeetingsFolder))
    }

    @Test func ownStandardFolderResetsToStandard() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let standard = d.meetings.appendingPathComponent("business", isDirectory: true)
        let work = try d.make("Work")
        #expect(ContextFolderChoice.decide(standard, for: .business, layout: d.layout(business: chosen(businessID, work)))
                == .standard)
        #expect(ContextFolderChoice.decide(standard, for: .business, layout: d.layout()) == .unchanged)
    }

    @Test func ownCurrentIsUnchanged() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let work = try d.make("Work")
        #expect(ContextFolderChoice.decide(work, for: .business, layout: d.layout(business: chosen(businessID, work)))
                == .unchanged)
    }

    @Test func ownEarlierIsReselected() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let work = try d.make("Work")
        let old = try d.make("Old")
        let layout = d.layout(business: chosen(businessID, work), businessEarlier: [chosen(ContextLayoutIDs.other, old)])
        #expect(ContextFolderChoice.decide(old, for: .business, layout: layout)
                == .reselect(earlierID: ContextLayoutIDs.other))
    }

    @Test func insideAContextFolderIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let work = try d.make("Work")
        let inner = try d.make("Work/Sub")
        let drive = try d.make("Drive")
        let driveInner = try d.make("Drive/Sub")
        let layout = d.layout(business: chosen(businessID, work), personal: chosen(personalID, drive))
        #expect(ContextFolderChoice.decide(driveInner, for: .business, layout: layout)
                == .refused(.insideContextFolder(.personal)))
        #expect(ContextFolderChoice.decide(inner, for: .personal, layout: layout)
                == .refused(.insideContextFolder(.business)))
    }

    @Test func insideOwnCurrentIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let work = try d.make("Work")
        let inner = try d.make("Work/Sub")
        #expect(ContextFolderChoice.decide(inner, for: .business, layout: d.layout(business: chosen(businessID, work)))
                == .refused(.insideContextFolder(.business)))
    }

    @Test func holdingTheMeetingsFolderIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        #expect(ContextFolderChoice.decide(d.base, for: .business, layout: d.layout()) == .refused(.holdsOtherFolders))
    }

    @Test func holdingAChosenFolderIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let drive = try d.make("Parent/Drive")
        let parent = d.base.appendingPathComponent("Parent", isDirectory: true)
        let old = try d.make("Elsewhere/Old")
        let holder = d.base.appendingPathComponent("Elsewhere", isDirectory: true)
        let layout = d.layout(businessEarlier: [chosen(ContextLayoutIDs.other, old)], personal: chosen(personalID, drive))
        #expect(ContextFolderChoice.decide(parent, for: .business, layout: layout) == .refused(.holdsOtherFolders))
        #expect(ContextFolderChoice.decide(holder, for: .personal, layout: layout) == .refused(.holdsOtherFolders))
    }

    @Test func trashIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let trashed = try d.make(".Trash/Meetings")
        #expect(ContextFolderChoice.decide(trashed, for: .business, layout: d.layout()) == .refused(.inTrash))
    }

    // MARK: Comparing folders

    @Test func symlinkToAKnownFolderIsTheSameFolder() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let work = try d.make("Work")
        let link = d.base.appendingPathComponent("WorkLink", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: work)
        let layout = d.layout(business: chosen(businessID, work))
        #expect(ContextFolderChoice.decide(link, for: .business, layout: layout) == .unchanged)
        #expect(ContextFolderChoice.decide(link, for: .personal, layout: layout) == .refused(.otherContext(.business)))
        let toMeetings = d.base.appendingPathComponent("MeetingsLink", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: toMeetings, withDestinationURL: d.meetings)
        #expect(ContextFolderChoice.decide(toMeetings, for: .business, layout: d.layout()) == .refused(.meetingsFolder))
    }

    @Test func caseDifferenceIsTheSameFolder() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let work = try d.make("work")
        let upper = try d.make("WORK")
        let layout = d.layout(business: chosen(businessID, work))
        #expect(ContextFolderChoice.decide(upper, for: .business, layout: layout) == .unchanged)
        #expect(ContextFolderChoice.decide(upper, for: .personal, layout: layout) == .refused(.otherContext(.business)))
    }

    @Test func unreachableFoldersAreNotCompared() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let nowhere = try d.make("Nowhere")
        // A chosen folder with no URL cannot be compared, so a folder at its old
        // place is just a new folder. This is documented, not accidental.
        let layout = d.layout(business: chosen(businessID, nil), businessEarlier: [chosen(ContextLayoutIDs.other, nil)],
                              personal: chosen(personalID, nil))
        #expect(ContextFolderChoice.decide(nowhere, for: .business, layout: layout) == .new)
        #expect(ContextFolderChoice.decide(nowhere, for: .personal, layout: layout) == .new)
    }

    @Test func aPlainNewFolderIsAccepted() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let fresh = try d.make("Work/Meetings")
        #expect(ContextFolderChoice.decide(fresh, for: .business, layout: d.layout()) == .new)
        #expect(ContextFolderChoice.decide(fresh, for: .personal, layout: d.layout()) == .new)
    }

    @Test func refusalsComeInTheDocumentedOrder() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        // The Trash comes before the meetings folder, a meeting before inside the meetings folder.
        let meeting = try d.make("Meetings/2026-11-28_090000_call")
        try Data("{}".utf8).write(to: meeting.appendingPathComponent("meeting.json"))
        #expect(ContextFolderChoice.decide(meeting, for: .business, layout: d.layout()) == .refused(.isMeeting))
        let trashed = d.meetings.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        #expect(ContextFolderChoice.decide(trashed, for: .business, layout: d.layout()) == .refused(.inTrash))
    }

    // MARK: The meetings folder chooser

    @Test func meetingsFolderOverlappingAChosenFolderIsRefused() throws {
        let d = try Dirs(); defer { d.cleanUp() }
        let work = try d.make("Parent/Work")
        let parent = d.base.appendingPathComponent("Parent", isDirectory: true)
        let inner = try d.make("Parent/Work/Sub")
        let other = try d.make("Other")
        let old = try d.make("Old")
        let layout = d.layout(business: chosen(businessID, work), personalEarlier: [chosen(ContextLayoutIDs.other, old)])
        #expect(ContextFolderChoice.meetingsFolderRefusal(work, layout: layout) == .meetingsFolderOverlapsContext(.business))
        #expect(ContextFolderChoice.meetingsFolderRefusal(parent, layout: layout) == .meetingsFolderOverlapsContext(.business))
        #expect(ContextFolderChoice.meetingsFolderRefusal(inner, layout: layout) == .meetingsFolderOverlapsContext(.business))
        #expect(ContextFolderChoice.meetingsFolderRefusal(old, layout: layout) == .meetingsFolderOverlapsContext(.personal))
        #expect(ContextFolderChoice.meetingsFolderRefusal(other, layout: layout) == nil)
        #expect(ContextFolderChoice.meetingsFolderRefusal(other, layout: d.layout()) == nil)
        // An unreachable chosen folder is not compared.
        let gone = d.layout(business: chosen(businessID, nil))
        #expect(ContextFolderChoice.meetingsFolderRefusal(work, layout: gone) == nil)
    }

    // MARK: Messages

    @Test func refusalMessagesNameTheContexts() {
        let cases: [(ContextFolderRefusal, MeetingContext?, String)] = [
            (.notWritable, .business, "SoundMargin cannot write to this folder. Choose another folder."),
            (.notKept, .business, "SoundMargin could not keep access to this folder. Choose it again."),
            (.inTrash, .business, "This folder is in the Trash. Choose another folder."),
            (.meetingsFolder, .business, "This is the meetings folder. Choose a folder of its own for Business meetings."),
            (.meetingsFolder, .personal, "This is the meetings folder. Choose a folder of its own for Personal meetings."),
            (.otherContext(.personal), .business,
             "This folder is used for Personal meetings. Choose a different folder for Business meetings."),
            (.otherContext(.business), .personal,
             "This folder is used for Business meetings. Choose a different folder for Personal meetings."),
            (.isMeeting, .business, "This folder is a meeting, or is inside one. Choose the folder that holds your meetings."),
            (.insideMeetingsFolder, .business,
             "This folder is inside the meetings folder. Choose a folder outside it, or the meetings folder's own business folder."),
            (.insideMeetingsFolder, .personal,
             "This folder is inside the meetings folder. Choose a folder outside it, or the meetings folder's own personal folder."),
            (.insideContextFolder(.personal), .business,
             "This folder is inside the folder for Personal meetings. Choose a folder outside it."),
            (.insideContextFolder(.business), .business,
             "This folder is inside the folder for Business meetings. Choose a folder outside it."),
            (.holdsOtherFolders, .business,
             "This folder holds the meetings folder or another folder SoundMargin uses. Choose another folder."),
            (.meetingsFolderOverlapsContext(.business), nil,
             "This folder overlaps the folder for Business meetings. Choose another meetings folder."),
        ]
        for (refusal, context, text) in cases {
            #expect(refusal.message(for: context) == text)
            #expect(!text.contains("\u{2014}"))
        }
        // Without a context nothing is left blank.
        for refusal in [ContextFolderRefusal.meetingsFolder, .otherContext(.personal), .insideMeetingsFolder] {
            #expect(!refusal.message(for: nil).isEmpty)
            #expect(!refusal.message(for: nil).contains("\u{2014}"))
        }
    }
}
