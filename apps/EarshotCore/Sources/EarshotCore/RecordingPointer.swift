import Foundation

/// The line `earshot rec` prints for pairing hand-taken notes with a recording.
public enum RecordingPointer {
    public static let prefix = "**Recording**: "

    /// prefix + folder.standardizedFileURL.path + "/". No newline.
    public static func line(for folder: URL) -> String {
        prefix + folder.standardizedFileURL.path + "/"
    }
}
