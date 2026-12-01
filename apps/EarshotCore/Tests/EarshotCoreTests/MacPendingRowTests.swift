import Foundation
import Testing
import EarshotCore

struct MacPendingRowTests {
    private static let now = Date(timeIntervalSince1970: 1_795_900_000)
    private static let utc = TimeZone(identifier: "UTC")!

    private static func record(title: String? = "Vendor call", mode: String? = "call",
                               durationSec: Double? = 60) -> Data {
        LibraryFixtures.record(title: title, mode: mode, startedAt: "2026-11-20T14:00:00Z",
                               endedAt: "2026-11-20T15:00:00Z", durationSec: durationSec)
    }

    private static func channel(_ bytes: Int) -> Data { Data(repeating: 0x2A, count: bytes) }

    private func scan(_ dir: URL) throws -> LibraryScan {
        try MeetingLibrary(roots: [MeetingsRoot(url: dir)], timeZone: Self.utc).scan()
    }

    private func make(_ dir: URL, includeIgnored: Bool = false) throws -> MacPendingList {
        MacPendingList.make(from: try scan(dir), now: Self.now, includeIgnored: includeIgnored)
    }

    private func row(_ id: String = "x", isIgnored: Bool = false) -> MacPendingRow {
        MacPendingRow(id: id, title: "T", context: nil, startedAt: nil, lengthText: "1:00", sizeText: "1 MB",
                      modeText: "Call", isIgnored: isIgnored)
    }

    // MARK: Which rows

    @Test func listsMeetingsWithAudioAndNoTranscript() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir.appendingPathComponent("business"),
                                        record: Self.record(), files: ["far_remote.wav": Self.channel(2000)])
            try LibraryFixtures.meeting("2026-11-21_140000_b", in: dir,
                                        record: Self.record(title: "Second"), files: ["near_me.flac": Self.channel(2000)])
            let list = try make(dir)
            #expect(Set(list.rows.map(\.id)) == ["business/2026-11-20_140000_a", "2026-11-21_140000_b"])
            #expect(list.rows.first { $0.id == "business/2026-11-20_140000_a" }?.context == .business)
            #expect(list.rows.first { $0.id == "2026-11-21_140000_b" }?.context == nil)
            #expect(list.hiddenIgnoredCount == 0)
        }
    }

    @Test func leavesOutTranscribedAndSilentAndStillRecording() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_done", in: dir, record: Self.record(),
                                        files: ["far_remote.wav": Self.channel(2000), "transcript.json": Data("{}".utf8)])
            try LibraryFixtures.meeting("2026-11-20_150000_silent", in: dir, record: Self.record(),
                                        files: ["far_remote.wav": Self.channel(100)])
            try LibraryFixtures.meeting("2026-11-20_160000_live", in: dir,
                                        record: LibraryFixtures.record(title: "Live", startedAt: "2026-11-20T16:00:00Z",
                                                                       endedAt: nil, durationSec: nil),
                                        files: ["far_remote.wav": Self.channel(2000)],
                                        modifiedAt: ["far_remote.wav": Self.now.addingTimeInterval(-10)])
            try LibraryFixtures.meeting("2026-11-20_170000_pending", in: dir, record: Self.record(),
                                        files: ["far_remote.wav": Self.channel(2000)])
            let list = try make(dir)
            #expect(list.rows.map(\.id) == ["2026-11-20_170000_pending"])
        }
    }

    @Test func keepsScanOrder() throws {
        try LibraryFixtures.withDirectory { dir in
            for day in ["20", "22", "21"] {
                try LibraryFixtures.meeting("2026-11-\(day)_100000_m", in: dir,
                                            record: LibraryFixtures.record(title: day, startedAt: "2026-11-\(day)T10:00:00Z",
                                                                           endedAt: "2026-11-\(day)T11:00:00Z", durationSec: 60),
                                            files: ["far_remote.wav": Self.channel(2000)])
            }
            let scanned = try scan(dir)
            let list = MacPendingList.make(from: scanned, now: Self.now, includeIgnored: false)
            #expect(list.rows.map(\.id) == scanned.entries.map { MacMeetingsLocation.key(for: $0) })
            #expect(list.rows.map(\.title) == ["22", "21", "20"])
        }
    }

    @Test func pendingCountExcludesIgnored() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir, record: Self.record(),
                                        files: ["far_remote.wav": Self.channel(2000)])
            let ignored = try LibraryFixtures.meeting("2026-11-21_140000_b", in: dir, record: Self.record(),
                                                      files: ["far_remote.wav": Self.channel(2000)])
            try MeetingFolder(url: ignored).markIgnored()
            let shown = try make(dir, includeIgnored: true)
            #expect(shown.rows.count == 2)
            #expect(shown.pendingCount == 1)
            #expect(shown.rows.filter(\.isIgnored).map(\.id) == ["2026-11-21_140000_b"])
            let hidden = try make(dir)
            #expect(hidden.rows.count == 1)
            #expect(hidden.pendingCount == 1)
            #expect(hidden.hiddenIgnoredCount == 1)
        }
    }

    // MARK: Row text

    @Test func lengthFromDuration() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir, record: Self.record(durationSec: 3725),
                                        files: ["far_remote.wav": Self.channel(2000)])
            #expect(try make(dir).rows.first?.lengthText == "1:02:05")
        }
    }

    @Test func lengthFromHeaderWhenRecordHasNone() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir, record: Self.record(durationSec: nil),
                                        files: ["far_remote.wav": LibraryFixtures.wav(byteRate: 1000, dataBytes: 90_000)])
            #expect(try make(dir).rows.first?.lengthText == "1:30")
        }
    }

    @Test func lengthUnknownWithoutDuration() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir, record: Self.record(durationSec: nil),
                                        files: ["far_remote.wav": Self.channel(2000)])
            #expect(try make(dir).rows.first?.lengthText == "Length unknown")
        }
    }

    @Test func sizeIsChannelAudioInMegabytes() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir, record: Self.record(),
                                        files: ["far_remote.wav": Self.channel(2_000_000),
                                                "near_me.wav": Self.channel(1_000_000),
                                                "monitor_stereo.flac": Self.channel(5_000_000)])
            #expect(try make(dir).rows.first?.sizeText == "3 MB")
        }
    }

    @Test func sizeRoundsHalfToEven() {
        #expect(MacPendingRow.sizeText(bytes: 2_500_000) == "2 MB")
        #expect(MacPendingRow.sizeText(bytes: 3_500_000) == "4 MB")
        #expect(MacPendingRow.sizeText(bytes: 1_499_999) == "1 MB")
        #expect(MacPendingRow.sizeText(bytes: 1024) == "0 MB")
        #expect(MacPendingRow.sizeText(bytes: 1_234_000_000) == "1234 MB")
    }

    @Test func titleFallsBackToFolderName() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir, record: Self.record(title: nil),
                                        files: ["far_remote.wav": Self.channel(2000)])
            try LibraryFixtures.meeting("2026-11-21_140000_b", in: dir, record: Self.record(title: "  Quarterly  "),
                                        files: ["far_remote.wav": Self.channel(2000)])
            let titles = Dictionary(uniqueKeysWithValues: try make(dir).rows.map { ($0.id, $0.title) })
            #expect(titles["2026-11-20_140000_a"] == "2026-11-20_140000_a")
            #expect(titles["2026-11-21_140000_b"] == "Quarterly")
        }
    }

    @Test func modeTextForCallAndInPerson() throws {
        try LibraryFixtures.withDirectory { dir in
            try LibraryFixtures.meeting("2026-11-20_140000_a", in: dir, record: Self.record(mode: "call"),
                                        files: ["far_remote.wav": Self.channel(2000)])
            try LibraryFixtures.meeting("2026-11-21_140000_b", in: dir, record: Self.record(mode: "in-person"),
                                        files: ["far_remote.wav": Self.channel(2000)])
            try LibraryFixtures.meeting("2026-11-22_140000_c", in: dir, record: nil,
                                        files: ["far_remote.wav": Self.channel(2000)],
                                        modifiedAt: ["far_remote.wav": Self.now.addingTimeInterval(-86_400)])
            let modes = Dictionary(uniqueKeysWithValues: try make(dir).rows.map { ($0.id, $0.modeText) })
            #expect(modes["2026-11-20_140000_a"] == "Call")
            #expect(modes["2026-11-21_140000_b"] == "In person")
            #expect(modes["2026-11-22_140000_c"] == "Call")
        }
    }

    // MARK: Actions

    @Test func idleRowOffersTranscribeIgnoreDelete() {
        let expected = MacPendingRowActions(transcribe: true, ignore: true, stopIgnoring: false, delete: true)
        #expect(row().actions(transcription: nil) == expected)
        #expect(row().actions(transcription: .notNeeded) == expected)
        #expect(row().actions(transcription: .done) == expected)
    }

    @Test func failedRowOffersTranscribeIgnoreDelete() {
        let expected = MacPendingRowActions(transcribe: true, ignore: true, stopIgnoring: false, delete: true)
        #expect(row().actions(transcription: .failed(.unreadableAudio)) == expected)
    }

    @Test func waitingForEarmarkRowOffersTranscribeIgnoreDelete() {
        let expected = MacPendingRowActions(transcribe: true, ignore: true, stopIgnoring: false, delete: true)
        #expect(row().actions(transcription: .waitingForEarmark(.unreachable)) == expected)
        #expect(row().actions(transcription: .waitingForEarmark(.tokenRejected)) == expected)
    }

    @Test func busyRowOffersNothing() {
        let none = MacPendingRowActions(transcribe: false, ignore: false, stopIgnoring: false, delete: false)
        #expect(row().actions(transcription: .uploading(percent: nil)) == none)
        #expect(row().actions(transcription: .uploading(percent: 40)) == none)
        #expect(row().actions(transcription: .waiting) == none)
        #expect(row().actions(transcription: .transcribing) == none)
    }

    @Test func ignoredRowOffersStopIgnoringAndDelete() {
        let expected = MacPendingRowActions(transcribe: false, ignore: false, stopIgnoring: true, delete: true)
        #expect(row(isIgnored: true).actions(transcription: nil) == expected)
        #expect(row(isIgnored: true).actions(transcription: .transcribing) == expected)
    }

    // MARK: Status and notes

    @Test func statusText() {
        #expect(row().statusText(transcription: nil) == "")
        #expect(row().statusText(transcription: .notNeeded) == "")
        #expect(row().statusText(transcription: .transcribing) == "Transcribing")
        #expect(row().statusText(transcription: .waitingForEarmark(.unreachable))
                == TranscriptionStatus.waitingForEarmark(.unreachable).text(for: .mac))
        #expect(row().statusText(transcription: .failed(.unreadableAudio)) == "Failed: " + TranscriptionProblem.unreadableAudio.message)
        #expect(row(isIgnored: true).statusText(transcription: nil) == "Ignored")
        #expect(row(isIgnored: true).statusText(transcription: .transcribing) == "Ignored")
    }

    @Test func hiddenTextSingularAndPlural() {
        #expect(MacPendingList(rows: [], hiddenIgnoredCount: 1).hiddenText == "1 ignored recording hidden.")
        #expect(MacPendingList(rows: [], hiddenIgnoredCount: 2).hiddenText == "2 ignored recordings hidden.")
        #expect(MacPendingList(rows: [], hiddenIgnoredCount: 12).hiddenText == "12 ignored recordings hidden.")
    }

    @Test func hiddenTextEmptyWhenNone() {
        #expect(MacPendingList(rows: [], hiddenIgnoredCount: 0).hiddenText == "")
        #expect(MacPendingList.emptyText == "Nothing pending. Every recording with audio has a transcript.")
    }
}
