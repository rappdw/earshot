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

extension MacBundleImportModel {
    /// Imports `bundle` to the destination ("business", "personal" or "root") over
    /// the layout `contextFolders` holds for `meetingsRoot`. Returns the new key, or
    /// the failure's message.
    static func importForTesting(bundle: URL, meetingsRoot: URL, contextFolders: ContextFolderAccess,
                                 destination: String) -> String {
        contextFolders.resolve()
        let layout = contextFolders.layout(meetingsFolder: meetingsRoot)
        let target = RecordingDestination(stagingFolderName: destination) ?? .meetingsFolder
        let importer = makeImporter(layout: layout, timeZone: .current)
        switch importer.importBundle(bundle, to: target, onCollision: .refuse) {
        case .success(let done): return done.key
        case .failure(let failure): return failure.message
        }
    }
}
#endif
