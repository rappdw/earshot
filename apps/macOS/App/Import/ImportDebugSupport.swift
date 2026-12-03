#if DEBUG
import EarshotCore
import Foundation

extension MacBundleImportModel {
    /// MeetingBundle.export of the folder at `meetingFolder`, without audio, to `destination`.
    static func writeBundleForTesting(meetingFolder: URL, to destination: URL) throws {
        try MeetingBundle.export(MeetingFolder(url: meetingFolder), includeAudio: false, to: destination)
    }

    /// The import sheet's preset for `bundle`: preview it with a MacBundleImporter
    /// on `meetingsRoot`, then preset(for:settings:) with a default context of
    /// `defaultContext` ("business", "personal" or nil). Nil when the preview fails.
    static func presetForTesting(bundle: URL, meetingsRoot: URL, defaultContext: String?) -> String? {
        let importer = MacBundleImporter(root: meetingsRoot, timeZone: .current)
        guard case .success(let preview) = importer.preview(bundle) else { return nil }
        let settings = EarshotSettings(defaultContext: defaultContext.flatMap { MeetingContext(rawValue: $0) })
        return preset(for: preview, settings: settings)
    }
}
#endif
