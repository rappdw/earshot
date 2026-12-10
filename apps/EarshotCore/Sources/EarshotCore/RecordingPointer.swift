import Foundation

/// The line that pairs hand-taken notes with a recording (the command-line tool
/// printed it when a recording stopped).
public enum RecordingPointer {
    public static let prefix = "**Recording**: "

    /// prefix + folder.standardizedFileURL.path + "/". No newline.
    public static func line(for folder: URL) -> String {
        prefix + folder.standardizedFileURL.path + "/"
    }
}
