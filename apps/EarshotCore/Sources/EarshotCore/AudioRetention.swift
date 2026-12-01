import Foundation

/// Which audio files are due for deletion. Pure: reads no file, deletes nothing.
public enum AudioRetention {
    public static let secondsPerDay: TimeInterval = 86_400

    /// The date a meeting's age is counted from: entry.startedAt, else the
    /// newest modifiedAt of entry.audioFiles, else nil.
    public static func referenceDate(of entry: LibraryEntry) -> Date? {
        if let start = entry.startedAt { return start }
        return entry.audioFiles.compactMap(\.modifiedAt).max()
    }

    /// The audio files due for deletion, in entry order and, within an entry,
    /// in entry.audioFiles order. An entry's files are all due when days > 0,
    /// it has a transcript, it has no transcription job state, and its
    /// reference date is at least days * 86,400 seconds before now.
    public static func expiredAudio(in entries: [LibraryEntry], now: Date, days: Int) -> [LibraryAudioFile] {
        guard days > 0 else { return [] }
        let limit = Double(days) * secondsPerDay
        var due: [LibraryAudioFile] = []
        for entry in entries {
            guard entry.hasTranscript, !entry.hasTranscriptionJob,
                  let reference = referenceDate(of: entry),
                  now.timeIntervalSince(reference) >= limit
            else { continue }
            due.append(contentsOf: entry.audioFiles)
        }
        return due
    }
}
