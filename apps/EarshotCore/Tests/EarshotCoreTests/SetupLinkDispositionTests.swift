import Foundation
import Testing
import EarshotCore

struct SetupLinkDispositionTests {
    private let good = URL(string: #"earshot://setup?url=https%3A%2F%2Fearmark.example.invalid"#)!
    private let bad = URL(string: #"earshot://setup?url=https%3A%2F%2Fearmark.example.invalid&token=abc"#)!

    @Test func fillsOnFirstRun() {
        #expect(SetupLink.disposition(for: good, route: .setup(.firstRun, notice: nil)) == .fill(TestEnv.endpoint))
    }

    @Test func fillsOnFirstRunWithANotice() {
        let route = AppRoute.setup(.firstRun, notice: .meetingsFolderMissing)
        #expect(SetupLink.disposition(for: good, route: route) == .fill(TestEnv.endpoint))
    }

    @Test func waitsWhileLoading() {
        #expect(SetupLink.disposition(for: good, route: .loading) == .wait)
    }

    @Test func refusesOnReady() {
        #expect(SetupLink.disposition(for: good, route: .ready) == .refuse(.alreadySetUp))
    }

    @Test func refusesOnReplaceToken() {
        let route = AppRoute.setup(.replaceToken, notice: .tokenRejected)
        #expect(SetupLink.disposition(for: good, route: route) == .refuse(.alreadySetUp))
    }

    @Test func refusesOnChangeServer() {
        let route = AppRoute.setup(.changeServer, notice: nil)
        #expect(SetupLink.disposition(for: good, route: route) == .refuse(.alreadySetUp))
    }

    @Test func refusesOnFolderChooser() {
        let route = AppRoute.chooseMeetingsFolder(notice: .meetingsFolderMissing)
        #expect(SetupLink.disposition(for: good, route: route) == .refuse(.alreadySetUp))
    }

    @Test func invalidLinkIsRefusedEvenOnFirstRun() {
        #expect(SetupLink.disposition(for: bad, route: .setup(.firstRun, notice: nil)) == .refuse(.extraFields))
    }

    @Test func invalidLinkIsRefusedWhileLoading() {
        #expect(SetupLink.disposition(for: bad, route: .loading) == .refuse(.extraFields))
    }
}
