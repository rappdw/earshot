import Foundation
import Testing
import EarshotCore

struct MeetingContextTests {
    private let root = URL(fileURLWithPath: "/data/meetings", isDirectory: true)

    @Test func foldersAreUnderRoot() {
        let r = MeetingsRoot(url: root)
        #expect(r.folder(for: .business).path == "/data/meetings/business")
        #expect(r.folder(for: .personal).path == "/data/meetings/personal")
    }

    @Test func infersPersonalAndBusiness() {
        let r = MeetingsRoot(url: root)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/personal/2026-11-28_090000")) == .personal)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/business/2026-11-28_090000_x")) == .business)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/business/a/b/c")) == .business)
    }

    @Test func personalIsCheckedFirst() {
        let business = URL(fileURLWithPath: "/data/work", isDirectory: true)
        let personal = URL(fileURLWithPath: "/data/work/private", isDirectory: true)
        let m = URL(fileURLWithPath: "/data/work/private/m1")
        #expect(MeetingContext.infer(meetingFolder: m, personalRoot: personal, businessRoot: business) == .personal)
        #expect(MeetingContext.infer(meetingFolder: URL(fileURLWithPath: "/data/work/m2"),
                                     personalRoot: personal, businessRoot: business) == .business)
    }

    @Test func rootItselfMatches() {
        let r = MeetingsRoot(url: root)
        #expect(r.context(of: r.folder(for: .personal)) == .personal)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/business/")) == .business)
    }

    @Test func siblingPrefixDoesNotMatch() {
        let r = MeetingsRoot(url: root)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/personalstuff/x")) == nil)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/businessy")) == nil)
    }

    @Test func trailingSlashAndDotsAreNormalized() {
        let r = MeetingsRoot(url: root)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/./personal/../business/x/")) == .business)
        #expect(MeetingContext.infer(meetingFolder: URL(fileURLWithPath: "/a/b/c"),
                                     personalRoot: URL(fileURLWithPath: "/a/b/"), businessRoot: nil) == .personal)
    }

    @Test func outsideAnyRootIsNil() {
        let r = MeetingsRoot(url: root)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/2026-11-28_090000")) == nil)
        #expect(r.context(of: URL(fileURLWithPath: "/elsewhere/personal/x")) == nil)
        #expect(MeetingContext.infer(meetingFolder: root, personalRoot: nil, businessRoot: nil) == nil)
    }

    @Test func caseSensitive() {
        let r = MeetingsRoot(url: root)
        #expect(r.context(of: URL(fileURLWithPath: "/data/meetings/Personal/x")) == nil)
        #expect(r.context(of: URL(fileURLWithPath: "/Data/meetings/personal/x")) == nil)
    }

    @Test func createMeetingWithAndWithoutContext() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = MeetingsRoot(url: dir.appendingPathComponent("meetings"))
        let t = utc(1795852800)
        let personal = try r.createMeeting(context: .personal, startedAt: t, title: "Hi There", timeZone: zone(0))
        #expect(personal.url.deletingLastPathComponent().lastPathComponent == "personal")
        #expect(personal.name == "2026-11-28_080000_hi-there")
        let loose = try r.createMeeting(context: nil, startedAt: t, title: nil, timeZone: zone(0))
        #expect(loose.url.deletingLastPathComponent().lastPathComponent == "meetings")
        #expect(loose.name == "2026-11-28_080000")
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: personal.url.path, isDirectory: &isDirectory) && isDirectory.boolValue)
    }

    @Test func contextOfCreatedMeeting() throws {
        let dir = try RepoFiles.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = MeetingsRoot(url: dir)
        for context in MeetingContext.allCases {
            let m = try r.createMeeting(context: context, startedAt: utc(1795852800), title: "t", timeZone: zone(0))
            #expect(r.context(of: m.url) == context)
        }
        let loose = try r.createMeeting(context: nil, startedAt: utc(1795852800), title: "t", timeZone: zone(0))
        #expect(r.context(of: loose.url) == nil)
    }
}
