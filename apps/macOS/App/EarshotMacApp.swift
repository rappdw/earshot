import SwiftUI

@main
struct EarshotMacApp: App {
    var body: some Scene {
        Window("earshot", id: "library") {
            PlaceholderView()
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
