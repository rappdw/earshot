import Testing
import EarshotCore

struct TranscriptionStatusInFlightTests {
    @Test func onlyUploadingWaitingTranscribing() {
        let cases: [(TranscriptionStatus, Bool)] = [
            (.notNeeded, false), (.uploading(percent: nil), true), (.uploading(percent: 40), true),
            (.waiting, true), (.transcribing, true), (.done, false),
            (.waitingForEarmark(.unreachable), false), (.waitingForEarmark(.tokenRejected), false),
            (.failed(.lost), false), (.failed(.unexpected), false),
        ]
        for (status, expected) in cases { #expect(status.isInFlight == expected) }
    }
}
