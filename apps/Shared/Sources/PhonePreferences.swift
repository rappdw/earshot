#if os(iOS)
import EarshotCore
import Foundation

/// The iPhone's preference store. Built on first use from any thread: the
/// Settings folder is created and protected, the store is made, and the
/// migration out of UserDefaults.standard runs.
enum PhonePreferences {
    static let shared: FilePreferenceStore =
        make(applicationSupport: URL.applicationSupportDirectory, legacy: UserDefaults.standard)

    static func make(applicationSupport: URL, legacy: UserDefaults) -> FilePreferenceStore {
        let logger = AppLogger.app("preferences")
        let folder = PhonePreferencesLocation.folder(applicationSupport: applicationSupport)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try DeviceFileProtection.protectFolder(folder)
        } catch {
            logger.error("preferences folder could not be protected")
        }
        let store = FilePreferenceStore(
            fileURL: PhonePreferencesLocation.file(applicationSupport: applicationSupport), logger: logger)
        _ = PreferenceMigration.run(from: legacy, into: store, keys: PreferenceKey.all, logger: logger)
        return store
    }
}

#if DEBUG
extension PhonePreferences {
    /// make(...) for tests; returns the file's URL.
    static func makeForTesting(applicationSupport: URL, legacy: UserDefaults) -> URL {
        make(applicationSupport: applicationSupport, legacy: legacy).fileURL
    }

    /// A fresh store over `fileURL`: the server URL text and the settings data.
    static func storedForTesting(fileURL: URL) -> (server: String?, settings: Data?) {
        let store = FilePreferenceStore(fileURL: fileURL, logger: AppLogger.app("preferences"))
        return (store.string(forKey: PreferenceKey.serverURL), store.data(forKey: PreferenceKey.settings))
    }
}
#endif
#endif
