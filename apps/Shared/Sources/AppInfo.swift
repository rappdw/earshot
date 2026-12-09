import Foundation
import EarshotCore

enum AppInfo {
    static let displayName = AppName.display

    /// "<CFBundleShortVersionString> (<CFBundleVersion>)", e.g. "0.1.0 (1)";
    /// a missing key reads as "?".
    static func version(bundle: Bundle = .main) -> String {
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// MeetingContext.allCases raw values: ["business", "personal"].
    static var contextNames: [String] {
        MeetingContext.allCases.map(\.rawValue)
    }
}
