import Foundation
import EarshotCore

/// LibraryEntry values built in memory, with no files.
enum RetentionFixtures {
    static let day: TimeInterval = 86_400
    static let now = LibraryFixtures.now

    static func audioFile(_ entryName: String, _ file: String, modifiedAt: Date? = nil) -> LibraryAudioFile {
        let url = URL(fileURLWithPath: "/nonexistent/\(entryName)/\(file)")
        let parts = file.split(separator: ".").map(String.init)
        return LibraryAudioFile(url: url, baseName: parts[0], fileExtension: parts[1], bytes: 5000,
                                modifiedAt: modifiedAt)
    }

    static func entry(name: String, startedAt: Date?, hasTranscript: Bool = true, hasJob: Bool = false,
                      isIgnored: Bool = false, audio: [LibraryAudioFile]? = nil) -> LibraryEntry {
        let files = audio ?? [audioFile(name, "far_remote.flac"), audioFile(name, "near_me.flac"),
                              audioFile(name, "monitor_stereo.wav")]
        return LibraryEntry(folder: MeetingFolder(url: URL(fileURLWithPath: "/nonexistent/\(name)")),
                            context: nil, title: nil, startedAt: startedAt, mode: nil, durationSeconds: nil,
                            hasRecord: false, hasEnded: false, recordProblem: nil,
                            hasTranscript: hasTranscript, hasNotes: false, audioFiles: files,
                            isIgnored: isIgnored, hasTranscriptionJob: hasJob, hasSummaryJob: false)
    }
}
