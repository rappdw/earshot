import Foundation

/// Every user-facing string of the share extension (DESIGN 4.18). Strings that name the
/// app are built from appName, so a rename changes one constant.
public enum ShareText {
    public static let appName = AppName.display
    public static let title = "Send to earmark"
    public static let sending = "Sending the link to earmark…"
    public static let done = "Done"
    public static let sent = "Sent to earmark. Open \(appName) to see the transcript when it is ready."
    public static let savedUnreachable =
        "earmark could not be reached. \(appName) will send the link when you next open it."
    public static let savedTokenRejected =
        "earmark did not accept the token. Open \(appName) and enter it again; \(appName) will then send the link."
    public static let savedEarmarkTooOld =
        "This earmark cannot transcribe links yet. \(appName) has kept the link: update earmark, then open \(appName)."
    public static let savedOther =
        "\(appName) could not send the link now. It will try again when you next open \(appName)."
    public static let notSetUp = "Open \(appName) first, then share the link again."
    public static let couldNotSave = "\(appName) could not save the link. Try again in a moment."
    public static let noLink = "\(appName) takes a web link only."
    public static let notALink = "\(appName) sends only a whole web link that starts with https:// or http://."
    public static let tooLong =
        "This link is too long. earmark takes links of up to \(LinkAddress.maxCharacters) characters."
    public static let refusedWithoutText = "earmark refused this link."

    /// Every constant above except appName, for tests.
    public static let all: [String] = [
        title, sending, done, sent, savedUnreachable, savedTokenRejected, savedEarmarkTooOld, savedOther,
        notSetUp, couldNotSave, noLink, notALink, tooLong, refusedWithoutText,
    ]
}
