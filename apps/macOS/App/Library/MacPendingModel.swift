import EarshotCore
import Foundation
import Observation

/// The observable wiring around EarshotCore's pending list and actions. Thin:
/// every decision is in EarshotCore (`MacPendingList`, `MacPendingActions`).
@MainActor @Observable
final class MacPendingModel {
    /// A row as the view reads it. Foundation types only.
    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let dateText: String
        let lengthText: String
        let sizeText: String
        let modeText: String
        let contextName: String?
        let statusText: String
        let isFailure: Bool
        let isIgnored: Bool
        let canTranscribe: Bool
        let canIgnore: Bool
        let canStopIgnoring: Bool
        let canDelete: Bool
    }

    /// Whether ignored meetings are listed too.
    var showIgnored = false {
        didSet {
            if showIgnored != oldValue { rebuild() }
        }
    }

    private var list = MacPendingList(rows: [], hiddenIgnoredCount: 0)

    /// "N ignored recordings hidden." or "".
    var hiddenText: String { list.hiddenText }

    /// The pending meetings that are not ignored.
    var pendingCount: Int { list.pendingCount }

    /// The list's rows with the transcription status of each now.
    var rows: [Row] {
        list.rows.map { row in
            let status = transcription.row(id: row.id)?.status
            let actions = row.actions(transcription: status)
            return Row(
                id: row.id, title: row.title, dateText: Self.dateText(row.startedAt),
                lengthText: row.lengthText, sizeText: row.sizeText, modeText: row.modeText,
                contextName: row.context?.rawValue.capitalized,
                statusText: row.statusText(transcription: status), isFailure: status?.canRetry ?? false,
                isIgnored: row.isIgnored, canTranscribe: actions.transcribe, canIgnore: actions.ignore,
                canStopIgnoring: actions.stopIgnoring, canDelete: actions.delete)
        }
    }

    @ObservationIgnored private let library: MacLibraryModel
    @ObservationIgnored private let transcription: MacTranscriptionModel
    @ObservationIgnored private let support: URL
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private var lastScan: LibraryScan?
    @ObservationIgnored private let logger = AppLogger.app("pending")

    init(library: MacLibraryModel, transcription: MacTranscriptionModel, support: URL, timeZone: TimeZone) {
        self.library = library
        self.transcription = transcription
        self.support = support
        self.timeZone = timeZone
    }

    /// Takes every scan the library makes.
    func connect() {
        library.onScan = { [weak self] scan in self?.update(scan) }
    }

    func update(_ scan: LibraryScan) {
        lastScan = scan
        rebuild()
    }

    private func rebuild() {
        guard let scan = lastScan else {
            list = MacPendingList(rows: [], hiddenIgnoredCount: 0)
            return
        }
        list = MacPendingList.make(from: scan, now: Date(), includeIgnored: showIgnored)
    }

    private static func dateText(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? ""
    }

    // MARK: Actions

    private func makeActions() -> MacPendingActions? {
        guard let layout = library.currentLayout else { return nil }
        return MacPendingActions(
            layout: layout, staging: MacRecordingStaging(applicationSupport: support), timeZone: timeZone,
            clock: SystemClock(), transcriber: transcription.transcriber)
    }

    private func show(_ error: any Error) {
        library.message = ((error as? MacPendingError) ?? MacPendingError.notFound).message
    }

    /// Sends the meeting to earmark. A refusal is shown in the library's alert.
    func transcribe(key: String) async {
        guard let actions = makeActions() else {
            show(MacPendingError.notFound)
            return
        }
        do {
            try await actions.transcribe(key: key)
            transcription.noteWorkStarted()
        } catch {
            show(error)
        }
    }

    func ignore(key: String) async {
        guard let actions = makeActions() else {
            show(MacPendingError.notFound)
            return
        }
        do {
            try await actions.ignore(key: key)
        } catch {
            show(error)
        }
        transcription.runPass()
        library.refresh()
    }

    func stopIgnoring(key: String) async {
        guard let actions = makeActions() else {
            show(MacPendingError.notFound)
            return
        }
        do {
            try actions.stopIgnoring(key: key)
        } catch {
            show(error)
        }
        transcription.runPass()
        library.refresh()
    }
}
