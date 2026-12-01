import EarshotCore
import Foundation
import Observation

/// The setup screen. The decisions are in EarshotCore's SetupForm and
/// SetupService; this only moves them onto the screen.
@MainActor @Observable
final class SetupViewModel {
    private var form: SetupForm
    private let services: AppServices
    private let notice: SetupNotice?
    private let onSaved: @MainActor () async -> Void
    private let logger = AppLogger.app("setup")

    private(set) var isSaving = false
    /// True once a save went through.
    private(set) var didSave = false

    init(mode: SetupMode, services: AppServices, notice: SetupNotice?, hasStoredToken: Bool,
         linkedAddress: EarmarkEndpoint? = nil,
         onSaved: @escaping @MainActor () async -> Void) {
        self.services = services
        self.notice = notice
        self.onSaved = onSaved
        self.form = SetupForm(mode: mode, platform: services.platform,
                              storedAddress: StoredConfiguration.serverURLText(in: services.preferences),
                              hasStoredToken: hasStoredToken)
        if let linkedAddress { _ = form.fillAddressFromLink(linkedAddress) }
    }

    /// A setup link arrived while this screen is up. Only the address changes.
    func useLinkedAddress(_ endpoint: EarmarkEndpoint) {
        _ = form.fillAddressFromLink(endpoint)
    }

    /// Shown under the address while it is the one the link gave.
    var linkNoticeText: String? { form.linkNoticeText }

    var addressText: String {
        get { form.addressText }
        set { form.addressText = newValue }
    }

    var tokenText: String {
        get { form.tokenText }
        set { form.tokenText = newValue }
    }

    var isAddressEditable: Bool { form.isAddressEditable }
    var isTokenOptional: Bool { form.isTokenOptional }
    var needsMeetingsFolder: Bool { form.needsMeetingsFolder }
    var meetingsFolderPath: String? { form.meetingsFolderPath }

    var isChecking: Bool {
        if case .checking = form.status { return true }
        return false
    }

    var canCheck: Bool { form.canCheck && !isSaving }
    var canSave: Bool { form.canSave && !isSaving }
    var message: String? { form.message }
    var acceptedText: String? { form.acceptedText }
    var noticeText: String? { notice?.message }

    /// Checks the fields as they are now. A cancelled check goes back to editing.
    func check() async {
        guard canCheck, let request = form.beginCheck() else { return }
        logger.info("setup check started")
        let service = SetupService(transport: services.transport, tokenStore: services.tokenStore)
        do {
            let result = try await service.check(request)
            form.finishCheck(request, result: result)
            var accepted = false
            if case .success = result { accepted = true }
            logger.info("setup check finished: accepted \(accepted)")
        } catch {
            form.cancelCheck(request)
        }
    }

    /// Token to the Keychain first, then the bookmark and the server URL.
    /// A Keychain failure writes nothing else.
    func save() async -> Bool {
        guard !isSaving, let request = form.readyToSave else { return false }
        isSaving = true
        defer { isSaving = false }
        let service = SetupService(transport: services.transport, tokenStore: services.tokenStore)
        do {
            try await service.storeToken(for: request)
        } catch {
            let issue = (error as? SetupIssue) ?? .keychain(TokenStoreError(operation: .save, status: 0))
            if case .keychain(let failure) = issue {
                logger.error("token save failed: \(failure.status)")
            }
            form.saveFailed(issue)
            return false
        }
        SetupService.storePreferences(
            endpoint: request.endpoint,
            meetingsFolderBookmark: form.needsMeetingsFolder ? form.meetingsFolderBookmark : nil,
            in: services.preferences)
        form.didSave()
        didSave = true
        logger.info("setup saved")
        await onSaved()
        return true
    }

    #if os(macOS)
    func chooseMeetingsFolder() {
        guard let choice = services.meetingsFolder.choose() else { return }
        switch choice {
        case .chosen(_, let path, let bookmark): applyChosenFolder(path: path, bookmark: bookmark)
        case .failed(let issue): form.meetingsFolderFailed(issue)
        }
    }
    #endif

    func applyChosenFolder(path: String, bookmark: Data) {
        form.chooseMeetingsFolder(path: path, bookmark: bookmark)
    }
}
