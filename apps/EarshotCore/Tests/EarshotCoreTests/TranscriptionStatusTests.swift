import Foundation
import Testing
import EarshotCore

struct TranscriptionStatusTests {
    @Test func textsAreExact() {
        #expect(TranscriptionStatus.notNeeded.text == "")
        #expect(TranscriptionStatus.uploading(percent: nil).text == "Uploading")
        #expect(TranscriptionStatus.uploading(percent: 42).text == "Uploading 42%")
        #expect(TranscriptionStatus.waiting.text == "Waiting")
        #expect(TranscriptionStatus.transcribing.text == "Transcribing")
        #expect(TranscriptionStatus.done.text == "Done")
        #expect(TranscriptionStatus.waitingForEarmark(.unreachable).text
            == "Waiting for earmark. SoundMargin tries again when you open it.")
        #expect(TranscriptionStatus.waitingForEarmark(.tokenRejected).text
            == "Waiting for earmark. It did not accept the token.")
        let messages: [(TranscriptionProblem, String)] = [
            (.jobFailed(detail: "bad audio"), "earmark could not transcribe it (bad audio)."),
            (.jobFailed(detail: ""), "earmark could not transcribe it."),
            (.refused(status: 413, detail: "too big"), "earmark refused the recording (HTTP 413): too big"),
            (.lost, "earmark lost the job several times."),
            (.unreadableAudio, "The recording's audio could not be read."),
            (.unknownLanguage, "The language in Settings is not one earmark knows."),
            (.couldNotStage, "SoundMargin could not prepare the upload. Free some space and tap Retry."),
            (.earmarkError(status: 500, detail: "oops"), "earmark answered with an error (HTTP 500): oops"),
            (.couldNotSave, "SoundMargin could not save the transcript."),
            (.unexpected, "Something went wrong. Tap Retry."),
        ]
        for (problem, message) in messages {
            #expect(problem.message == message)
            #expect(TranscriptionStatus.failed(problem).text == "Failed: " + message)
        }
    }

    @Test func problemTextsQuoteEarmarkVerbatim() {
        let detail = "<b>x</b> [a](https://e.invalid)"
        #expect(TranscriptionProblem.jobFailed(detail: detail).message.contains(detail))
        #expect(TranscriptionProblem.refused(status: 422, detail: detail).message.hasSuffix(": " + detail))
        #expect(TranscriptionProblem.earmarkError(status: 500, detail: detail).message.hasSuffix(": " + detail))
        #expect(TranscriptionProblem.refused(status: 422, detail: "").message == "earmark refused the recording (HTTP 422)")
        #expect(TranscriptionProblem.refused(status: nil, detail: "no").message == "earmark refused the recording: no")
        #expect(TranscriptionProblem.refused(status: nil, detail: "").message == "earmark refused the recording")
        #expect(TranscriptionProblem.earmarkError(status: nil, detail: "").message == "earmark answered with an error")
    }

    @Test func failureMapsToProblem() {
        #expect(TranscriptionProblem(JobFailure(reason: .failed, detail: "d")) == .jobFailed(detail: "d"))
        #expect(TranscriptionProblem(JobFailure(reason: .refused, detail: "d", status: 415))
            == .refused(status: 415, detail: "d"))
        #expect(TranscriptionProblem(JobFailure(reason: .lost, detail: JobFailure.lostDetail)) == .lost)
        #expect(TranscriptionProblem(JobFailure(reason: .skipped, detail: "x")) == .unexpected)
    }

    @Test func onlyFailedCanRetry() {
        let all: [TranscriptionStatus] = [
            .notNeeded, .uploading(percent: 1), .waiting, .transcribing, .done,
            .waitingForEarmark(.unreachable), .waitingForEarmark(.tokenRejected), .failed(.unexpected),
        ]
        for status in all {
            if case .failed = status { #expect(status.canRetry) } else { #expect(!status.canRetry) }
            #expect(status.isDone == (status == .done))
        }
    }

    @Test func uploadPercent() {
        #expect(UploadPercent.of(sent: 0, expected: 0) == nil)
        #expect(UploadPercent.of(sent: 5, expected: -1) == nil)
        #expect(UploadPercent.of(sent: 1, expected: 3) == 33)
        #expect(UploadPercent.of(sent: 3, expected: 3) == 100)
        #expect(UploadPercent.of(sent: 9, expected: 3) == 100)
        #expect(UploadPercent.of(sent: -4, expected: 3) == 0)
        #expect(UploadPercent.of(sent: 29, expected: 100) == 29)
    }
}
