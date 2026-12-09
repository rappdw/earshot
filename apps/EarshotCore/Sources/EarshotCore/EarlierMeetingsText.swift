import Foundation

/// Every user-facing string of step 24s: moving a context's earlier meetings
/// into its current folder (DESIGN 4.5 and 4.15). Folder names, display paths
/// and titles are user text and are passed in, never changed.
public enum EarlierMeetingsText {
    private static func meetings(_ count: Int) -> String {
        count == 1 ? "1 meeting" : "\(count) meetings"
    }

    /// "1 meeting in earlier folders" / "12 meetings in earlier folders"
    public static func countLine(_ count: Int) -> String {
        "\(meetings(count)) in earlier folders"
    }

    /// "Move Meetings Here\u{2026}"
    public static let buttonTitle = "Move Meetings Here\u{2026}"

    /// "Move 12 existing Business meetings to Work?" / "Move 1 existing Business meeting to Work?"
    public static func promptTitle(count: Int, context: MeetingContext, destinationName: String) -> String {
        let noun = count == 1 ? "meeting" : "meetings"
        return "Move \(count) existing \(context.title) \(noun) to \(destinationName)?"
    }

    /// "They are in folders Business used before. Each meeting folder is moved into Work.
    /// Meetings not moved stay in the library where they are."
    public static func promptMessage(context: MeetingContext, destinationName: String) -> String {
        "They are in folders \(context.title) used before. Each meeting folder is moved into "
            + "\(destinationName). Meetings not moved stay in the library where they are."
    }

    public static let moveButton = "Move"
    public static let notNowButton = "Not Now"
    public static let okButton = "OK"

    /// "Moving 12 of 340 meetings\u{2026}"
    public static func progress(done: Int, total: Int) -> String {
        "Moving \(done) of \(total) meetings\u{2026}"
    }

    /// "There are no meetings in earlier Business folders to move."
    public static func nothingToMove(_ context: MeetingContext) -> String {
        "There are no meetings in earlier \(context.title) folders to move."
    }

    /// "Earlier Business folder ~/Old is on another disk, so SoundMargin cannot move its meetings.
    /// Move them in Finder."
    public static func otherVolumeLine(context: MeetingContext, displayPath: String) -> String {
        "Earlier \(context.title) folder \(displayPath) is on another disk, so \(AppName.display) cannot move "
            + "its meetings. Move them in Finder."
    }

    public static let stoppedForImport = "\(AppName.display) started importing a meeting, so the rest were not moved. "
        + "Choose Move Meetings Here\u{2026} again when the import is finished."

    public static let stoppedCancelled = "The rest were not moved."

    public static let couldNotRead = "\(AppName.display) could not read the earlier folders. Nothing was changed."
}
