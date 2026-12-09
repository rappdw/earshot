import Foundation
import Testing
import EarshotCore

struct MacRecorderTextLayoutTests {
    @Test func contextFolderUnavailableMessage() {
        #expect(MacRecordingStartError.contextFolderUnavailable(.business).message
                == "The Business folder cannot be found. Reconnect its disk, or choose another folder for Business in SoundMargin's Settings. Nothing was recorded.")
        #expect(MacRecordingStartError.contextFolderUnavailable(.personal).message
                == "The Personal folder cannot be found. Reconnect its disk, or choose another folder for Personal in SoundMargin's Settings. Nothing was recorded.")
        #expect(MacRecordingStartError.contextFolderUnavailable(.business).description
                == MacRecordingStartError.contextFolderUnavailable(.business).message)
    }

    @Test func waitingForContextFolderMessage() {
        #expect(ContextFolderNotice.waitingForContextFolder
                == "A recording is kept in SoundMargin because its folder cannot be found. SoundMargin moves it there when the folder is back, or after you choose the folder again in Settings.")
    }

    @Test func waitingForContextFolderNoticeUsesTheSharedText() {
        #expect(MacRecordingNotice.waitingForContextFolder.message == ContextFolderNotice.waitingForContextFolder)
        #expect(MacRecordingNotice(rawValue: "waitingForContextFolder") == .waitingForContextFolder)
    }

    @Test func otherMessagesOfTheStepAreExact() {
        #expect(MacMeetingMoveError.destinationUnavailable.message
                == "The folder for that context cannot be found. Reconnect its disk, or choose the folder again in SoundMargin's Settings. Nothing was changed.")
        #expect(MacBundleImportFailure.folderUnavailable(.business).message
                == "The Business folder cannot be found. Reconnect its disk, or choose the folder again in Settings. Nothing was added to the library.")
        #expect(!MacBundleImportFailure.folderUnavailable(.business).offersCopy)
    }
}
