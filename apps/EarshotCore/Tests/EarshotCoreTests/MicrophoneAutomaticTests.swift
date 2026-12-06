import Foundation
import Testing
import EarshotCore

struct MicrophoneAutomaticTests {
    private let builtIn = AudioDeviceInfo(objectID: 1, uid: "builtin", name: "Built-in Microphone", inputStreamCount: 1)
    private let usb = AudioDeviceInfo(objectID: 2, uid: "usb-1", name: "USB Camera", inputStreamCount: 1)

    @Test func savingAutomaticRemovesKey() {
        let preferences = MemoryPreferences()
        MicrophoneChoice.device(uid: "usb-1", name: "USB Camera").save(to: preferences)
        MicrophoneChoice.automatic.save(to: preferences)
        #expect(preferences.data(forKey: "earshot.microphone") == nil)
        #expect(MicrophoneChoice.load(from: preferences) == .automatic)
    }

    @Test func systemDefaultMarkerRoundTrips() {
        let preferences = MemoryPreferences()
        MicrophoneChoice.systemDefault.save(to: preferences)
        #expect(MicrophoneChoice.load(from: preferences) == .systemDefault)
    }

    @Test func storedConfigurationAbsentIsAutomatic() {
        #expect(StoredConfiguration.microphone(in: MemoryPreferences()) == .automatic)
    }

    @Test func settingsRowsPutAutomaticFirst() {
        let rows = MicrophoneChoice.settingsEntries(devices: [usb, builtIn], choice: .automatic, defaultUID: "builtin")
        #expect(rows.map(\.label) == ["Automatic (the call's microphone)", "System default (Built-in Microphone)",
                                      "Built-in Microphone", "USB Camera"])
        #expect(rows.map(\.id) == ["earshot-automatic", "", "builtin", "usb-1"])
        #expect(rows.first?.choice == .automatic)
    }

    @Test func settingsRowsKeepMissingDevice() {
        let choice = MicrophoneChoice.device(uid: "usb-1", name: "USB Camera")
        let rows = MicrophoneChoice.settingsEntries(devices: [builtIn], choice: choice, defaultUID: "builtin")
        #expect(rows.last?.label == "USB Camera (not connected)")
    }

    @Test func settingsRowsSelectAutomatic() {
        let clash = AudioDeviceInfo(objectID: 3, uid: "earshot-automatic", name: "Odd", inputStreamCount: 1)
        let rows = MicrophoneChoice.settingsEntries(devices: [clash, builtIn], choice: .automatic, defaultUID: "builtin")
        #expect(rows.filter { $0.id == "earshot-automatic" }.count == 1)
        #expect(rows.first?.choice == .automatic)
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test func summaryFollowsMode() {
        #expect(MicrophoneChoice.summary(devices: [usb], choice: .automatic, defaultUID: "usb-1", mode: .call)
                == "Automatic (the call's microphone)")
        #expect(MicrophoneChoice.summary(devices: [usb], choice: .automatic, defaultUID: "usb-1", mode: .inPerson)
                == "System default (USB Camera)")
        #expect(MicrophoneChoice.summary(devices: [], choice: .automatic, defaultUID: nil, mode: .inPerson)
                == "System default (none)")
        for mode in [CaptureMode.call, .inPerson] {
            #expect(MicrophoneChoice.summary(devices: [usb], choice: .systemDefault, defaultUID: "usb-1", mode: mode)
                    == "System default (USB Camera)")
            #expect(MicrophoneChoice.summary(devices: [usb], choice: .device(uid: "usb-1", name: "x"),
                                             defaultUID: nil, mode: mode) == "USB Camera")
        }
    }
}
