import CoreAudio
import EarshotCore
import Observation
import SwiftUI

/// The Settings microphone choice. Choosing a row saves it at once; the list
/// follows devices being added and removed while Settings is open.
@MainActor @Observable
final class MicrophoneSettingsModel {
    private(set) var entries: [MicrophoneEntry] = []
    private(set) var choice: MicrophoneChoice

    private let preferences: any PreferenceStore
    @ObservationIgnored private var observer: AudioDeviceObserver?

    init(preferences: any PreferenceStore) {
        self.preferences = preferences
        self.choice = MicrophoneChoice.load(from: preferences)
        reload()
    }

    /// The row of the stored choice: automaticID, "" for the system default, else a device UID.
    var selectionID: String {
        get {
            switch choice {
            case .automatic: return MicrophoneEntry.automaticID
            case .systemDefault: return MicrophoneEntry.systemDefaultID
            case .device(let uid, _): return uid
            }
        }
        set {
            guard let entry = entries.first(where: { $0.id == newValue }) else { return }
            entry.choice.save(to: preferences)
            reload()
        }
    }

    /// Reads the devices and starts listening for changes.
    func appear() {
        reload()
        if observer == nil {
            observer = AudioDeviceObserver { [weak self] in self?.reload() }
        }
    }

    func disappear() {
        observer?.invalidate()
        observer = nil
    }

    private func reload() {
        choice = MicrophoneChoice.load(from: preferences)
        let devices = CoreAudioHAL.allDevices()
        let defaultUID = CoreAudioHAL.defaultInputDevice().flatMap { try? CoreAudioHAL.deviceUID($0) }
        entries = MicrophoneChoice.settingsEntries(devices: devices, choice: choice, defaultUID: defaultUID)
    }
}

struct MicrophoneSettingsSection: View {
    @State private var model: MicrophoneSettingsModel

    init(preferences: any PreferenceStore) {
        _model = State(initialValue: MicrophoneSettingsModel(preferences: preferences))
    }

    var body: some View {
        let bindable = Bindable(model)
        Group {
            Picker("Microphone", selection: bindable.selectionID) {
                ForEach(model.entries) { entry in
                    Text(entry.label).tag(entry.id)
                }
            }
            Text("Automatic records the microphone the call app is using when you press Record in Call mode, or the Mac's input if no app is using one. In person, Automatic and System default record the Mac's input. System default follows the Mac's input each time you press Record.")
                .font(.footnote)
        }
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
    }
}
