import Foundation
import Testing
import EarshotCore

extension MacTranscriberHarness {
    /// Writes the transcript.json and transcript.md an older (pre-mix) call
    /// has, and returns their bytes.
    @discardableResult
    func oldCallTranscript(_ folder: MeetingFolder) throws -> (json: Data, md: Data) {
        let answer = try JSONDecoder().decode(EarmarkTranscript.self, from: ContractExamples.data("call-transcript-json"))
        let document = folder.makeCallTranscript(answer, userName: "Alex", requestedLanguage: "en",
                                                 generatedAt: "2026-11-30T09:30:00+01:00")
        try folder.writeTranscript(document)
        return (try Data(contentsOf: folder.fileURL("transcript.json")),
                try Data(contentsOf: folder.fileURL("transcript.md")))
    }

    /// An older Mac call: both channels, the old transcript, and (optionally) notes.
    @discardableResult
    func oldCall(context: String? = "business", title: String? = "Weekly sync",
                 notes: String? = nil, profile: String = MacRecorder.profile) throws -> MeetingFolder {
        let folder = try callMeeting(context: context, title: title, profile: profile)
        try oldCallTranscript(folder)
        if let notes { try Data(notes.utf8).write(to: folder.fileURL("notes.md")) }
        return folder
    }

    /// Keeps the transcript and writes the request file, as the actions do.
    func requestTranscribeAgain(_ folder: MeetingFolder) throws {
        try folder.keepTranscript()
        try folder.markTranscribeAgain()
    }

    /// The names that start with "earlier-transcript", sorted.
    func keptNames(_ folder: MeetingFolder) -> [String] {
        listing(folder).filter { $0.hasPrefix(MeetingFolder.keptTranscriptBaseName) }
    }

    /// The meetings folder scanned.
    func scan() throws -> LibraryScan {
        try MeetingLibrary(roots: [MeetingsRoot(url: root)], timeZone: MacTranscriberHarness.utc).scan()
    }

    /// The entry of `folder` in a scan.
    func entry(_ folder: MeetingFolder) throws -> LibraryEntry {
        let key = id(folder)
        return try #require(scan().entries.first { MacMeetingsLocation.key(for: $0) == key })
    }

    func bytes(_ folder: MeetingFolder, _ name: String) -> Data? {
        try? Data(contentsOf: folder.fileURL(name))
    }

    func actions(transcriber: MacTranscriber, summarizer: PhoneSummarizer? = nil) -> MacTranscribeAgainActions {
        MacTranscribeAgainActions(
            root: root, staging: macStaging, timeZone: MacTranscriberHarness.utc, clock: clock,
            transcriber: transcriber, summarizer: summarizer ?? macSummarizer(log: MacSummaryLog(), transport: transport))
    }
}

/// Holds the first request until a test releases it; every later request goes to `rest`.
final class HoldFirstTransport: HTTPTransport, @unchecked Sendable {
    let gate = GatedTransport()
    private let rest: FakeTransport
    private let lock = NSLock()
    private var first = true

    init(rest: FakeTransport) { self.rest = rest }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let isFirst = lock.withLock { () -> Bool in
            let value = first
            first = false
            return value
        }
        return isFirst ? try await gate.send(request) : try await rest.send(request)
    }
}

extension MacTranscriberHarness {
    /// An earmark that serves any number of calls one after another.
    func answerEveryCall() {
        let happy = CallScript.Happy()
        transport.setHandler { try happy.handle($0) }
    }

    /// The transcript.json of `folder` is from the mix.
    func isFromMix(_ folder: MeetingFolder) -> Bool {
        ((try? folder.readTranscript()) ?? nil)?.isFromMix == true
    }
}
