import EarshotCore
import Foundation
import Observation

/// Prepares and removes the files of a share. EarshotCore decides what is
/// offered, refused and written (MeetingShare); this class finds the folder,
/// holds the meeting against audio retention, and runs the work off the main actor.
@MainActor @Observable
final class ShareModel {
    enum Kind: Equatable, Sendable {
        case bundle
        case text
    }

    struct Choices: Equatable, Sendable {
        /// The MeetingShareError message.
        let refusal: String?
        let canSendBundle: Bool
        let hasAudio: Bool
        let audioRemoved: Bool
        let canShareText: Bool
    }

    enum PrepareResult: Equatable, Sendable {
        case ready([URL])
        case refused(String)
    }

    private(set) var isPreparing = false

    private let root: URL
    private let outgoing: URL
    private let retention: PhoneAudioRetention
    private let logger = AppLogger.app("share")
    @ObservationIgnored private var current: SharePackage?

    init(root: URL, outgoing: URL, retention: PhoneAudioRetention) {
        self.root = root
        self.outgoing = outgoing
        self.retention = retention
    }

    static func live(retention: PhoneAudioRetention) -> ShareModel {
        ShareModel(root: PhoneMeetingsLocation.root(applicationSupport: URL.applicationSupportDirectory),
                   outgoing: PhoneMeetingsLocation.outgoing(temporaryDirectory: URL.temporaryDirectory),
                   retention: retention)
    }

    func choices(folderName: String) async -> Choices {
        let root = self.root
        return await Task.detached {
            guard let folder = PhoneMeetingsLocation.folder(named: folderName, in: root) else {
                return Choices(refusal: MeetingShareError.notFound.message, canSendBundle: false,
                               hasAudio: false, audioRemoved: false, canShareText: false)
            }
            let found = MeetingShare.choices(for: folder)
            return Choices(refusal: found.refusal?.message, canSendBundle: found.canSendBundle,
                           hasAudio: found.hasAudio, audioRemoved: found.audioRemoved,
                           canShareText: found.canShareText)
        }.value
    }

    func prepare(folderName: String, kind: Kind, includeAudio: Bool) async -> PrepareResult {
        guard let folder = PhoneMeetingsLocation.folder(named: folderName, in: root) else {
            return .refused(MeetingShareError.notFound.message)
        }
        let format: ShareFormat = kind == .bundle ? .bundle : .text
        let outgoing = self.outgoing
        isPreparing = true
        defer { isPreparing = false }
        do {
            let package = try await retention.whileHolding(folderName) {
                try await Task.detached {
                    try MeetingShare.prepare(folder, format: format, includeAudio: includeAudio,
                                             outgoing: outgoing, protect: { try DeviceFileProtection.protectFolder($0) })
                }.value
            }
            await finished()
            current = package
            logger.info("share prepared \(format)")
            return .ready(package.files)
        } catch {
            let refusal = (error as? MeetingShareError) ?? .couldNotPrepare
            logger.error("share refused \(refusal)")
            return .refused(refusal.message)
        }
    }

    /// Removes the current package (off the main actor); idempotent.
    func finished() async {
        guard let package = current else { return }
        current = nil
        await Task.detached { MeetingShare.remove(package) }.value
    }

    /// MeetingShare.sweep(outgoing:), off the main actor. Does nothing while a share is in progress.
    func sweepLeftovers() async {
        guard current == nil, !isPreparing else { return }
        let outgoing = self.outgoing
        await Task.detached { MeetingShare.sweep(outgoing: outgoing) }.value
    }
}
