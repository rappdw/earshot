import Foundation
import Testing

@Suite struct CaptureInfoPlistTests {
    private func usage(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }

    @Test func microphoneUsageDescriptionIsSet() {
        let text = usage("NSMicrophoneUsageDescription")
        #expect(text?.isEmpty == false)
        #expect(text?.contains("\u{2014}") == false)
        #expect(text?.hasPrefix("SoundMargin ") == true)
    }

    @Test func audioCaptureUsageDescriptionIsSet() {
        let text = usage("NSAudioCaptureUsageDescription")
        #expect(text?.isEmpty == false)
        #expect(text?.contains("\u{2014}") == false)
        #expect(text?.hasPrefix("SoundMargin ") == true)
    }
}
