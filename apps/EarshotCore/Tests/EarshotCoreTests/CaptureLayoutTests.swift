import Testing
import EarshotCore

struct CaptureLayoutTests {
    @Test func callTracksAreNearMicAndFarSystem() {
        let tracks = CaptureLayout.tracks(for: .call)
        #expect(tracks == [CaptureTrack(channel: .near, source: .microphone),
                           CaptureTrack(channel: .far, source: .systemAudio)])
    }

    @Test func inPersonIsFarMicOnly() {
        #expect(CaptureLayout.tracks(for: .inPerson) == [CaptureTrack(channel: .far, source: .microphone)])
    }

    @Test func sampleRateIs16k() {
        #expect(CaptureLayout.sampleRate == 16_000)
        #expect(CaptureLayout.fileExtension == "flac")
    }

    @Test func fileNamesUseMeetingChannelBaseNames() {
        #expect(CaptureLayout.tracks(for: .call).map(\.fileName) == ["near_me.flac", "far_remote.flac"])
        #expect(CaptureLayout.tracks(for: .inPerson).map(\.fileName) == ["far_remote.flac"])
    }

    @Test func modeMapsToMeetingMode() {
        #expect(CaptureMode.call.meetingMode == .call)
        #expect(CaptureMode.inPerson.meetingMode == .inPerson)
    }

    @Test func rawValuesAreStable() {
        #expect(CaptureMode.allCases.map(\.rawValue) == ["call", "in-person"])
        #expect(CaptureClocking.allCases.map(\.rawValue) == ["combined", "separate"])
        #expect(CaptureSource.microphone.rawValue == "microphone")
        #expect(CaptureSource.systemAudio.rawValue == "systemAudio")
    }
}
