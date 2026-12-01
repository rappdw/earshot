import Foundation
import Testing
import EarshotCore

struct AppRoutingTests {
    private static let url = "https://earmark.example.invalid"
    private static let tokens: [StoredTokenState] = [
        .present, .absent, .unreadable(TokenStoreError(operation: .read, status: -34018))]
    private static let folders: [MeetingsFolderStatus] = [.notNeeded, .notChosen, .available, .unavailable]

    @Test func noServerShowsFirstRun() {
        for text in [nil, "", "http://earmark.example.invalid"] as [String?] {
            for token in Self.tokens {
                for folder in Self.folders {
                    #expect(AppRouting.launch(serverURLText: text, token: token, meetingsFolder: folder)
                        == .setup(.firstRun, notice: nil))
                }
            }
        }
    }

    @Test func missingTokenShowsTokenScreen() {
        for folder in Self.folders {
            #expect(AppRouting.launch(serverURLText: Self.url, token: .absent, meetingsFolder: folder)
                == .setup(.replaceToken, notice: .tokenMissing))
        }
    }

    @Test func unreadableTokenShowsKeychainNotice() {
        let error = TokenStoreError(operation: .read, status: -34018)
        let route = AppRouting.launch(serverURLText: Self.url, token: .unreadable(error), meetingsFolder: .available)
        #expect(route == .setup(.replaceToken, notice: .keychainUnavailable(error)))
        guard case .setup(_, let notice?) = route else { Issue.record("no notice"); return }
        #expect(notice.message.contains("(error -34018)"))
        #expect(notice.message.contains("TestFlight"))
    }

    @Test func folderRoutes() {
        #expect(AppRouting.launch(serverURLText: Self.url, token: .present, meetingsFolder: .notChosen)
            == .chooseMeetingsFolder(notice: .meetingsFolderMissing))
        #expect(AppRouting.launch(serverURLText: Self.url, token: .present, meetingsFolder: .unavailable)
            == .chooseMeetingsFolder(notice: .meetingsFolderUnavailable))
        #expect(AppRouting.launch(serverURLText: Self.url, token: .present, meetingsFolder: .available) == .ready)
        #expect(AppRouting.launch(serverURLText: Self.url, token: .present, meetingsFolder: .notNeeded) == .ready)
    }

    @Test func tokenRejectedRoutesToTokenScreen() {
        let target = AppRoute.setup(.replaceToken, notice: .tokenRejected)
        for route in [AppRoute.ready, .loading, .chooseMeetingsFolder(notice: .meetingsFolderMissing),
                      .chooseMeetingsFolder(notice: .meetingsFolderUnavailable)] {
            #expect(AppRouting.afterTokenRejected(route) == target)
        }
        for route in [AppRoute.setup(.firstRun, notice: nil), .setup(.changeServer, notice: nil),
                      .setup(.replaceToken, notice: .tokenMissing), target] {
            #expect(AppRouting.afterTokenRejected(route) == route)
        }
    }

    @Test func lostFolderSendsToChooser() {
        let target = AppRoute.chooseMeetingsFolder(notice: .meetingsFolderUnavailable)
        #expect(AppRouting.afterMeetingsFolderLost(.ready) == target)
        #expect(AppRouting.afterMeetingsFolderLost(.loading) == target)
        #expect(AppRouting.afterMeetingsFolderLost(.chooseMeetingsFolder(notice: .meetingsFolderMissing)) == target)
        #expect(AppRouting.afterMeetingsFolderLost(target) == target)
    }

    @Test func lostFolderKeepsSetupRoutes() {
        for route in [AppRoute.setup(.firstRun, notice: nil), .setup(.changeServer, notice: nil),
                      .setup(.replaceToken, notice: .tokenRejected)] {
            #expect(AppRouting.afterMeetingsFolderLost(route) == route)
        }
    }
}
