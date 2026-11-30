import Foundation

public struct PendingMeeting: Sendable, Equatable {
    public let entry: LibraryEntry
    /// usableChannelAudio of the entry.
    public let audio: [LibraryAudioFile]
    public let audioBytes: Int64
    public let durationSeconds: Double?
    public let mode: MeetingMode
    public let isIgnored: Bool
}

public struct PendingList: Sendable, Equatable {
    /// In the scan's order.
    public let meetings: [PendingMeeting]
    /// Ignored meetings left out (0 when includeIgnored).
    public let hiddenIgnoredCount: Int
}

public enum LibraryPending {
    public static let minimumAudioBytes: Int64 = 1024
    public static let inProgressSeconds: TimeInterval = 600

    public static func select(from entries: [LibraryEntry], now: Date,
                              includeIgnored: Bool = false,
                              recording: Set<String> = []) -> PendingList {
        var meetings: [PendingMeeting] = []
        var hidden = 0
        for entry in entries {
            let audio = entry.usableChannelAudio
            guard !entry.hasTranscript, !audio.isEmpty else { continue }
            if isStillRecording(entry, now: now, recording: recording) { continue }
            if entry.isIgnored && !includeIgnored {
                hidden += 1
                continue
            }
            meetings.append(PendingMeeting(entry: entry, audio: audio,
                                           audioBytes: audio.reduce(0) { $0 + $1.bytes },
                                           durationSeconds: entry.durationSeconds,
                                           mode: entry.mode ?? .call,
                                           isIgnored: entry.isIgnored))
        }
        return PendingList(meetings: meetings, hiddenIgnoredCount: hidden)
    }

    /// True when the entry is in `recording` (by LibraryEntry.id), or has no
    /// readable finished record and its newest usable channel audio was
    /// modified less than inProgressSeconds before `now`.
    public static func isStillRecording(_ entry: LibraryEntry, now: Date,
                                        recording: Set<String>) -> Bool {
        if recording.contains(entry.id) { return true }
        let unfinished = !entry.hasRecord || (entry.recordProblem == nil && !entry.hasEnded)
        guard unfinished else { return false }
        guard let newest = entry.usableChannelAudio.compactMap(\.modifiedAt).max() else { return false }
        return now.timeIntervalSince(newest) < inProgressSeconds
    }
}
