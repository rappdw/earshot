import EarshotCore
import Foundation
import Observation

/// The queue and stages of importing `.earshotmeeting` files. Thin: EarshotCore's
/// `MacBundleImporter` decides everything (the checks, the collision, the
/// folder names); this holds the file in hand and what the sheet shows.
@MainActor @Observable
final class MacBundleImportModel {
    /// What the sheet shows about the file. Foundation types only.
    struct Preview: Equatable {
        let fileName: String
        let title: String
        let dateText: String
        let hasTranscript: Bool
        let hasAudio: Bool
    }

    enum Stage: Equatable {
        case choosing(Preview)
        case working
        case collision(message: String)
        case failed(message: String)
    }

    private(set) var stage: Stage?
    /// True while a meeting is being written into the meetings folder; a move waits for it.
    var isWorking: Bool { stage == .working }
    /// "business", "personal" or "root" (RecordingDestination.stagingFolderName), preset per file.
    var destination = "root"

    @ObservationIgnored private let library: MacLibraryModel
    @ObservationIgnored private let transcription: MacTranscriptionModel
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private let logger = AppLogger.app("import")
    /// Files waiting, oldest first.
    @ObservationIgnored private var queue: [URL] = []
    /// The file being previewed, asked about or imported.
    @ObservationIgnored private var current: URL?

    init(library: MacLibraryModel, transcription: MacTranscriptionModel, app: AppModel) {
        self.library = library
        self.transcription = transcription
        self.app = app
        self.timeZone = .current
    }

    // MARK: Receiving

    /// Keeps the bundle files among `urls`, queues them and starts when idle.
    func receive(_ urls: [URL]) {
        queue.append(contentsOf: urls.filter { MacBundleImporter.isBundleFile($0) })
        advance()
    }

    /// Begins the queue once the library window is up.
    func start() {
        advance()
    }

    // MARK: Stages

    /// Previews the next file when none is in hand, the app is ready and the
    /// meetings folder resolves. Otherwise the queue waits for `start()`.
    private func advance() {
        guard current == nil, stage == nil, let url = queue.first else { return }
        guard app.screen == .ready, let layout = library.currentLayout else { return }
        queue.removeFirst()
        current = url
        let zone = timeZone
        let settings = StoredConfiguration.settings(in: app.services.preferences)
        Task { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            let result = await Task.detached { () -> Result<MacBundlePreview, MacBundleImportFailure> in
                MacBundleImportModel.makeImporter(layout: layout, timeZone: zone).preview(url)
            }.value
            if scoped { url.stopAccessingSecurityScopedResource() }
            self?.previewed(result, settings: settings)
        }
    }

    /// The importer for the current layout; the preview, the import and the test seam all use it.
    nonisolated static func makeImporter(layout: MeetingsLayout, timeZone: TimeZone) -> MacBundleImporter {
        MacBundleImporter(layout: layout, timeZone: timeZone)
    }

    /// "business", "personal" or "root": the bundle's context, else the settings' default.
    static func preset(for preview: MacBundlePreview, settings: EarshotSettings) -> String {
        MacBundleImporter.defaultDestination(settings, bundleContext: preview.context).stagingFolderName
    }

    private func previewed(_ result: Result<MacBundlePreview, MacBundleImportFailure>, settings: EarshotSettings) {
        switch result {
        case .failure(let failure):
            logger.info("a bundle was refused")
            stage = .failed(message: failure.message)
        case .success(let preview):
            destination = Self.preset(for: preview, settings: settings)
            let date = preview.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? ""
            stage = .choosing(Preview(fileName: preview.fileName, title: preview.title, dateText: date,
                                      hasTranscript: preview.hasTranscript, hasAudio: preview.hasAudio))
        }
    }

    /// Imports the file; a name that is taken is explained.
    func confirm() {
        runImport(.refuse)
    }

    /// Imports the file under the next free name.
    func importAsCopy() {
        runImport(.keepBoth)
    }

    private func runImport(_ onCollision: MeetingBundleCollision) {
        guard let url = current, let layout = library.currentLayout else { return }
        switch stage {
        case .choosing?, .collision?: break
        default: return
        }
        stage = .working
        let zone = timeZone
        let target = RecordingDestination(stagingFolderName: destination) ?? .meetingsFolder
        Task { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            let result = await Task.detached { () -> Result<MacBundleImported, MacBundleImportFailure> in
                MacBundleImportModel.makeImporter(layout: layout, timeZone: zone).importBundle(url, to: target, onCollision: onCollision)
            }.value
            if scoped { url.stopAccessingSecurityScopedResource() }
            await self?.imported(result)
        }
    }

    private func imported(_ result: Result<MacBundleImported, MacBundleImportFailure>) async {
        switch result {
        case .success(let done):
            logger.info("a bundle was imported")
            stage = nil
            current = nil
            await library.reveal(key: done.key)
            transcription.runPass()
            advance()
        case .failure(let failure):
            logger.info("a bundle was refused")
            stage = failure.offersCopy ? .collision(message: failure.message) : .failed(message: failure.message)
        }
    }

    /// Drops the file in hand and moves to the next. Does nothing while an import runs.
    func dismiss() {
        if stage == .working { return }
        stage = nil
        current = nil
        advance()
    }
}
