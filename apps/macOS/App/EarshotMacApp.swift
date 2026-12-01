import SwiftUI

@main
struct EarshotMacApp: App {
    @State private var model = AppModel(services: .live())

    var body: some Scene {
        Window("earshot", id: "library") {
            RootView(model: model)
                .frame(minWidth: 480, minHeight: 320)
        }
        .commands {
            CommandMenu("Debug") {
                OpenCaptureSpikeButton()
            }
        }
        Window("Capture Spike", id: "capture-spike") {
            CaptureSpikeView()
        }
        Settings {
            SettingsView(model: model.makeSettingsModel(), app: model)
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
