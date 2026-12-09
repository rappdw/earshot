import Foundation
import Testing
import EarshotCore

struct SummaryStatusTests {
    private static let earmarkFailure = SummaryFailure(reason: .notConfigured, detail: "no model <b>x</b>")
    private static let statuses: [SummaryStatus] = [
        .none, .sending, .queued, .summarizing,
        .waitingForEarmark(.unreachable), .waitingForEarmark(.tokenRejected),
        .failed(.earmark(earmarkFailure)), .failed(.earmark(SummaryFailure(reason: .other, detail: ""))),
        .failed(.transcriptUnreadable), .failed(.transcriptEmpty), .failed(.couldNotSave), .failed(.unexpected),
    ]

    @Test func rowTextsAreExact() {
        #expect(SummaryStatus.none.text == "")
        #expect(SummaryStatus.sending.text == "Sending for a summary")
        #expect(SummaryStatus.queued.text == "Summary waiting")
        #expect(SummaryStatus.summarizing.text == "Summarizing")
        #expect(SummaryStatus.waitingForEarmark(.unreachable).text
                == "Summary waiting for earmark. SoundMargin tries again when you open it.")
        #expect(SummaryStatus.waitingForEarmark(.tokenRejected).text
                == "Summary waiting for earmark. It did not accept the token.")
        #expect(SummaryStatus.failed(.transcriptEmpty).text
                == "Summary failed: The transcript has no text to summarize.")
        #expect(SummaryStatus.none.rowText(hasNotes: true) == "Summarized")
        #expect(SummaryStatus.none.rowText(hasNotes: false) == "")
        for status in Self.statuses.dropFirst() {
            #expect(status.rowText(hasNotes: true) == status.text)
            #expect(status.rowText(hasNotes: false) == status.text)
        }
    }

    @Test func workingAndFailureFlags() {
        #expect(Self.statuses.filter(\.isWorking) == [.sending, .queued, .summarizing])
        #expect(Self.statuses.filter(\.isFailure).count == 6)
        #expect(!SummaryStatus.waitingForEarmark(.unreachable).isFailure)
    }

    private struct Expected {
        let showsSummarize: Bool
        let isWorking: Bool
        let statusText: String?
        let failureLines: [String]
    }

    private static func expected(_ status: SummaryStatus) -> Expected {
        switch status {
        case .none:
            return Expected(showsSummarize: true, isWorking: false, statusText: nil, failureLines: [])
        case .sending:
            return Expected(showsSummarize: false, isWorking: true, statusText: "Sending for a summary", failureLines: [])
        case .queued:
            return Expected(showsSummarize: false, isWorking: true, statusText: "Summary waiting", failureLines: [])
        case .summarizing:
            return Expected(showsSummarize: false, isWorking: true, statusText: "Summarizing", failureLines: [])
        case .waitingForEarmark(.unreachable):
            return Expected(showsSummarize: true, isWorking: false,
                            statusText: "Summary waiting for earmark. SoundMargin tries again when you open it.",
                            failureLines: [])
        case .waitingForEarmark(.tokenRejected):
            return Expected(showsSummarize: true, isWorking: false,
                            statusText: "Summary waiting for earmark. It did not accept the token.", failureLines: [])
        case .failed(.earmark(let failure)) where failure.detail.isEmpty:
            return Expected(showsSummarize: true, isWorking: false, statusText: nil,
                            failureLines: ["The summary failed.",
                                           "Tap Summarize to try again. If it keeps failing, tell the person who runs earmark."])
        case .failed(.earmark):
            return Expected(showsSummarize: true, isWorking: false, statusText: nil,
                            failureLines: ["Summaries are not set up on earmark.", "earmark said: no model <b>x</b>",
                                           "Ask the person who runs earmark to set up a summary model."])
        case .failed(.transcriptUnreadable):
            return Expected(showsSummarize: true, isWorking: false, statusText: nil,
                            failureLines: ["The transcript could not be read.", "Tap Summarize to try again."])
        case .failed(.transcriptEmpty):
            return Expected(showsSummarize: true, isWorking: false, statusText: nil,
                            failureLines: ["The transcript has no text to summarize.",
                                           "There is nothing to summarize in this recording."])
        case .failed(.couldNotSave):
            return Expected(showsSummarize: true, isWorking: false, statusText: nil,
                            failureLines: ["SoundMargin could not save the summary.",
                                           "Free some space and tap Summarize again."])
        case .failed(.unexpected):
            return Expected(showsSummarize: true, isWorking: false, statusText: nil,
                            failureLines: ["Something went wrong.", "Tap Summarize to try again."])
        }
    }

    @Test(arguments: SummaryStatusTests.statuses, [true, false])
    func panelForEachStatus(status: SummaryStatus, hasNotes: Bool) {
        let panel = SummaryPanel(status: status, hasNotes: hasNotes)
        let want = Self.expected(status)
        #expect(panel.showsSummarize == want.showsSummarize)
        #expect(panel.isWorking == want.isWorking)
        #expect(panel.statusText == want.statusText)
        #expect(panel.failureLines == want.failureLines)
        #expect(panel.summarizeTitle == (hasNotes ? "Summarize again" : "Summarize"))
    }

    @Test func problemLinesQuoteEarmarkVerbatim() {
        let detail = "<b>x</b> [a](https://e.invalid)"
        let problem = SummaryProblem.earmark(SummaryFailure(reason: .doesNotFit, detail: detail))
        #expect(problem.detail == detail)
        #expect(problem.displayLines == [SummaryFailureReason.doesNotFit.message, "earmark said: " + detail,
                                         SummaryFailureReason.doesNotFit.hint])
        let empty = SummaryProblem.earmark(SummaryFailure(reason: .other, detail: ""))
        #expect(empty.detail == nil)
        #expect(empty.displayLines == [SummaryFailureReason.other.message, SummaryFailureReason.other.hint])
    }

    @Test func localProblemsHaveExactMessagesAndHints() {
        let local: [(SummaryProblem, String, String)] = [
            (.transcriptUnreadable, "The transcript could not be read.", "Tap Summarize to try again."),
            (.transcriptEmpty, "The transcript has no text to summarize.",
             "There is nothing to summarize in this recording."),
            (.couldNotSave, "SoundMargin could not save the summary.", "Free some space and tap Summarize again."),
            (.unexpected, "Something went wrong.", "Tap Summarize to try again."),
        ]
        for (problem, message, hint) in local {
            #expect(problem.message == message)
            #expect(problem.hint == hint)
            #expect(problem.detail == nil)
            #expect(problem.displayLines == [message, hint])
        }
    }
}
