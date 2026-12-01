import SwiftUI

@main
struct EarshotMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate

    var body: some Scene {
        Window("earshot", id: "library") {
            RootView(model: delegate.app)
                .environment(delegate.transcription)
                .environment(delegate.library)
                .frame(minWidth: 820, minHeight: 520)
        }
        .commands {
            CommandMenu("Debug") {
                OpenCaptureSpikeButton()
            }
        }
        Window("Capture Spike", id: "capture-spike") {
            CaptureSpikeView()
        }
        MenuBarExtra {
            RecorderMenuView(recorder: delegate.recorder, app: delegate.app, transcription: delegate.transcription)
        } label: {
            RecorderMenuBarLabel(recorder: delegate.recorder)
        }
        .menuBarExtraStyle(.window)
        Settings {
            SettingsView(model: delegate.app.makeSettingsModel(), app: delegate.app)
                .frame(minWidth: 480, minHeight: 420)
        }
    }
}

/// A menu item that opens the Capture Spike window.
struct OpenCaptureSpikeButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Capture Spike\u{2026}") {
            openWindow(id: "capture-spike")
        }
        .keyboardShortcut("r", modifiers: [.option, .command])
    }
}
