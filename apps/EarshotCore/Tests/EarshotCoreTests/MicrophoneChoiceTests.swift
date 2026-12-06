import Foundation
import Testing
import EarshotCore

struct MicrophoneChoiceTests {
    private func dev(_ uid: String, _ name: String, inputs: Int = 1) -> AudioDeviceInfo {
        AudioDeviceInfo(objectID: 1, uid: uid, name: name, inputStreamCount: inputs)
    }

    private let builtIn = AudioDeviceInfo(objectID: 1, uid: "builtin", name: "Built-in Microphone", inputStreamCount: 1)
    private let usb = AudioDeviceInfo(objectID: 2, uid: "usb-1", name: "USB Camera", inputStreamCount: 1)

    @Test func absentKeyIsAutomatic() {
        #expect(MicrophoneChoice.load(from: MemoryPreferences()) == .automatic)
    }

    @Test func saveAndLoadRoundTrip() {
        let preferences = MemoryPreferences()
        let choice = MicrophoneChoice.device(uid: "usb-1", name: "USB Camera")
        choice.save(to: preferences)
        #expect(preferences.data(forKey: "earshot.microphone") == Data(#"{"name":"USB Camera","uid":"usb-1"}"#.utf8))
        #expect(MicrophoneChoice.load(from: preferences) == choice)
        #expect(StoredConfiguration.microphone(in: preferences) == choice)
    }

    @Test func savingSystemDefaultWritesMarker() {
        let preferences = MemoryPreferences()
        MicrophoneChoice.device(uid: "usb-1", name: "USB Camera").save(to: preferences)
        MicrophoneChoice.systemDefault.save(to: preferences)
        #expect(preferences.data(forKey: "earshot.microphone") == Data(#"{"choice":"system-default"}"#.utf8))
        #expect(MicrophoneChoice.load(from: preferences) == .systemDefault)
    }

    @Test func unparseableOrEmptyUIDIsSystemDefault() {
        let preferences = MemoryPreferences()
        for bytes in ["not json", "[]", #"{"name":"A"}"#, #"{"name":"A","uid":""}"#, ""] {
            preferences.set(Data(bytes.utf8), forKey: "earshot.microphone")
            #expect(MicrophoneChoice.load(from: preferences) == .systemDefault)
        }
        preferences.set("a string", forKey: "earshot.microphone")
        #expect(MicrophoneChoice.load(from: preferences) == .systemDefault)
    }

    @Test func systemDefaultResolvesToDefaultInput() throws {
        let found = try MicrophoneChoice.systemDefault.resolve(in: [builtIn, usb], defaultUID: "usb-1")
        #expect(found.uid == "usb-1")
    }

    @Test func systemDefaultWithoutInputIsNoMicrophone() {
        #expect(throws: MacRecordingStartError.noMicrophone) {
            try MicrophoneChoice.systemDefault.resolve(in: [], defaultUID: nil)
        }
        #expect(throws: MacRecordingStartError.noMicrophone) {
            try MicrophoneChoice.systemDefault.resolve(in: [builtIn], defaultUID: nil)
        }
        // A default that is an output-only device is not an input.
        #expect(throws: MacRecordingStartError.noMicrophone) {
            try MicrophoneChoice.systemDefault.resolve(in: [dev("out", "Speakers", inputs: 0)], defaultUID: "out")
        }
    }

    @Test func chosenDeviceResolves() throws {
        let found = try MicrophoneChoice.device(uid: "usb-1", name: "USB Camera")
            .resolve(in: [builtIn, usb], defaultUID: "builtin")
        #expect(found.uid == "usb-1")
        #expect(found.objectID == 2)
    }

    @Test func missingChosenDeviceRefusesByName() {
        #expect(throws: MacRecordingStartError.microphoneNotConnected(name: "USB Camera")) {
            try MicrophoneChoice.device(uid: "usb-1", name: "USB Camera").resolve(in: [builtIn], defaultUID: "builtin")
        }
    }

    @Test func ownAggregateIsNeverChosen() {
        let own = InputDeviceChoice.ownAggregateUIDPrefix + "7"
        let aggregate = dev(own, "earshot capture", inputs: 2)
        #expect(throws: MacRecordingStartError.noMicrophone) {
            try MicrophoneChoice.systemDefault.resolve(in: [aggregate], defaultUID: own)
        }
        #expect(throws: MacRecordingStartError.microphoneNotConnected(name: "x")) {
            try MicrophoneChoice.device(uid: own, name: "x").resolve(in: [aggregate], defaultUID: nil)
        }
        let entries = MicrophoneChoice.entries(devices: [aggregate, builtIn], choice: .systemDefault, defaultUID: "builtin")
        #expect(!entries.contains { $0.id == own })
    }

    @Test func entriesPutSystemDefaultFirst() {
        let entries = MicrophoneChoice.entries(devices: [usb, builtIn], choice: .systemDefault, defaultUID: "builtin")
        #expect(entries.map(\.label) == ["System default (Built-in Microphone)", "Built-in Microphone", "USB Camera"])
        #expect(entries.map(\.id) == ["", "builtin", "usb-1"])
        #expect(entries.first?.choice == .systemDefault)
        #expect(entries[2].choice == .device(uid: "usb-1", name: "USB Camera"))
        #expect(entries.allSatisfy { $0.isConnected })
        #expect(MicrophoneEntry.systemDefaultID == "")
    }

    @Test func entriesShowSystemDefaultWithoutInput() {
        let entries = MicrophoneChoice.entries(devices: [], choice: .systemDefault, defaultUID: nil)
        #expect(entries.map(\.label) == ["System default (none)"])
    }

    @Test func entriesShowMissingChoice() {
        let choice = MicrophoneChoice.device(uid: "usb-1", name: "USB Camera")
        let entries = MicrophoneChoice.entries(devices: [builtIn], choice: choice, defaultUID: "builtin")
        #expect(entries.map(\.label) == ["System default (Built-in Microphone)", "Built-in Microphone",
                                         "USB Camera (not connected)"])
        #expect(entries.last?.isConnected == false)
        #expect(entries.last?.choice == choice)
        #expect(entries.last?.id == "usb-1")
        // Plugged in, it is one ordinary row.
        let back = MicrophoneChoice.entries(devices: [builtIn, usb], choice: choice, defaultUID: "builtin")
        #expect(back.map(\.label) == ["System default (Built-in Microphone)", "Built-in Microphone", "USB Camera"])
    }

    @Test func summaryLines() {
        #expect(MicrophoneChoice.summary(devices: [usb], choice: .systemDefault, defaultUID: "usb-1")
                == "System default (USB Camera)")
        #expect(MicrophoneChoice.summary(devices: [usb], choice: .device(uid: "usb-1", name: "old name"),
                                         defaultUID: nil) == "USB Camera")
        #expect(MicrophoneChoice.summary(devices: [], choice: .device(uid: "usb-1", name: "USB Camera"),
                                         defaultUID: nil) == "USB Camera (not connected)")
        #expect(MicrophoneChoice.summary(devices: [], choice: .systemDefault, defaultUID: nil)
                == "System default (none)")
    }

    @Test func keyIsMacOnly() {
        #expect(PreferenceKey.microphone == "earshot.microphone")
        #expect(!PreferenceKey.all.contains(PreferenceKey.microphone))
    }
}
