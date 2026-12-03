import Testing
import EarshotCore

struct RecordPanelTests {
    private func panel(_ phase: RecordingPhaseName, start: Bool = false, pause: Bool = false,
                       resume: Bool = false, stop: Bool = false) -> RecordPanel {
        RecordPanel(phase: phase, canStart: start, canPause: pause, canResume: resume, canStop: stop)
    }

    @Test func idleShowsOnlyRecord() {
        let value = panel(.idle, start: true)
        #expect(value.items == [.init(.record, isEnabled: true)])
        #expect(!value.showsLevel)
    }

    @Test func finishingShowsDisabledRecord() {
        let value = panel(.idle)
        #expect(value.items == [.init(.record, isEnabled: false)])
        #expect(!value.showsLevel)
    }

    @Test func recordingShowsPauseAndStop() {
        let value = panel(.recording, pause: true, stop: true)
        #expect(value.items == [.init(.pause, isEnabled: true), .init(.stop, isEnabled: true)])
        #expect(value.showsLevel)
    }

    @Test func pausedAndInterruptedShowResumeAndStop() {
        for phase in [RecordingPhaseName.paused, .interrupted] {
            let value = panel(phase, resume: true, stop: true)
            #expect(value.items == [.init(.resume, isEnabled: true), .init(.stop, isEnabled: true)])
            #expect(value.showsLevel)
        }
    }

    @Test func everyStateFollowsTheRule() {
        for phase in RecordingPhaseName.allCases {
            for bits in 0..<16 {
                let start = bits & 1 != 0, pause = bits & 2 != 0
                let resume = bits & 4 != 0, stop = bits & 8 != 0
                let value = panel(phase, start: start, pause: pause, resume: resume, stop: stop)
                let controls = value.items.map(\.control)
                #expect(Set(controls).count == controls.count)
                #expect(value.showsLevel == (phase != .idle))
                if phase == .idle {
                    #expect(value.items == [.init(.record, isEnabled: start)])
                } else {
                    #expect(!controls.contains(.record))
                    #expect(value.items.last == .init(.stop, isEnabled: stop))
                    #expect(value.items.count == 2)
                    if phase == .recording {
                        #expect(value.items.first == .init(.pause, isEnabled: pause))
                    } else {
                        #expect(value.items.first == .init(.resume, isEnabled: resume))
                    }
                }
            }
        }
    }

    @Test func titlesAndImages() {
        #expect(RecordControl.allCases.map(\.title) == ["Record", "Pause", "Resume", "Stop"])
        #expect(RecordControl.allCases.map(\.systemImage)
                == ["record.circle", "pause.fill", "play.fill", "stop.fill"])
    }
}
