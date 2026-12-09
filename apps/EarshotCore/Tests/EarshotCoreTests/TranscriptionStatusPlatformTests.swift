import Foundation
import Testing
import EarshotCore

struct TranscriptionStatusPlatformTests {
    private static let version = EarmarkAPIVersion(major: 1, minor: 1)

    private static let problems: [TranscriptionProblem] = [
        .jobFailed(detail: "bad audio"), .jobFailed(detail: ""),
        .refused(status: 422, detail: "too long"), .refused(status: nil, detail: ""),
        .lost, .unreadableAudio, .unknownLanguage, .couldNotStage,
        .earmarkError(status: 500, detail: "oops"), .earmarkError(status: nil, detail: ""),
        .couldNotSave, .unexpected,
        .callsUnsupported(serverVersion: version), .callsUnsupported(serverVersion: nil),
    ]

    private static var statuses: [TranscriptionStatus] {
        [.notNeeded, .uploading(percent: nil), .uploading(percent: 40), .waiting, .transcribing, .done,
         .waitingForEarmark(.unreachable), .waitingForEarmark(.tokenRejected)]
            + problems.map { .failed($0) }
    }

    @Test func macTexts() {
        #expect(TranscriptionStatus.notNeeded.text(for: .mac) == "")
        #expect(TranscriptionStatus.uploading(percent: nil).text(for: .mac) == "Uploading")
        #expect(TranscriptionStatus.uploading(percent: 40).text(for: .mac) == "Uploading 40%")
        #expect(TranscriptionStatus.waiting.text(for: .mac) == "Waiting")
        #expect(TranscriptionStatus.transcribing.text(for: .mac) == "Transcribing")
        #expect(TranscriptionStatus.done.text(for: .mac) == "Done")
        #expect(TranscriptionStatus.waitingForEarmark(.unreachable).text(for: .mac)
                == "Waiting for earmark. SoundMargin tries again every few minutes.")
        #expect(TranscriptionStatus.waitingForEarmark(.tokenRejected).text(for: .mac)
                == "Waiting for earmark. It did not accept the token.")
        let failed: [(TranscriptionProblem, String)] = [
            (.jobFailed(detail: "bad audio"), "earmark could not transcribe it (bad audio)."),
            (.jobFailed(detail: ""), "earmark could not transcribe it."),
            (.refused(status: 422, detail: "too long"), "earmark refused the recording (HTTP 422): too long"),
            (.refused(status: nil, detail: ""), "earmark refused the recording"),
            (.lost, "earmark lost the job several times."),
            (.unreadableAudio, "The recording's audio could not be read."),
            (.unknownLanguage, "The language in Settings is not one earmark knows."),
            (.couldNotStage, "SoundMargin could not prepare the upload. Free some space and click Retry."),
            (.earmarkError(status: 500, detail: "oops"), "earmark answered with an error (HTTP 500): oops"),
            (.earmarkError(status: nil, detail: ""), "earmark answered with an error"),
            (.couldNotSave, "SoundMargin could not save the transcript."),
            (.unexpected, "Something went wrong. Click Retry."),
            (.callsUnsupported(serverVersion: Self.version),
             "earmark at this address speaks API version 1.1. Two-channel calls need version 1.2 or later. "
                + "Update earmark, then try again."),
            (.callsUnsupported(serverVersion: nil),
             "earmark at this address did not say which API version it speaks. "
                + "Two-channel calls need version 1.2 or later. Update earmark, then try again."),
        ]
        #expect(failed.count == Self.problems.count)
        for (problem, text) in failed {
            #expect(TranscriptionStatus.failed(problem).text(for: .mac) == "Failed: " + text)
            #expect(problem.message(for: .mac) == text)
        }
    }

    @Test func iPhoneTextsUnchanged() {
        for status in Self.statuses {
            #expect(status.text(for: .iPhone) == status.text)
        }
        for problem in Self.problems {
            #expect(problem.message(for: .iPhone) == problem.message)
        }
        #expect(TranscriptionStatus.waitingForEarmark(.unreachable).text(for: .iPhone)
                == "Waiting for earmark. SoundMargin tries again when you open it.")
        #expect(TranscriptionProblem.unexpected.message(for: .iPhone) == "Something went wrong. Tap Retry.")
    }

    @Test func callsUnsupportedMessages() {
        #expect(TranscriptionProblem.callsUnsupported(serverVersion: Self.version).message
                == CallsUnsupportedError(serverVersion: Self.version).description)
        #expect(TranscriptionProblem.callsUnsupported(serverVersion: nil).message
                == CallsUnsupportedError(serverVersion: nil).description)
        #expect(TranscriptionProblem.callsUnsupported(serverVersion: nil).message.contains("did not say"))
        #expect(TranscriptionProblem.callsUnsupported(serverVersion: Self.version).message.contains("1.1"))
    }
}
