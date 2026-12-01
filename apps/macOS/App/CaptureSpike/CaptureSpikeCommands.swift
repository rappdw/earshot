#if DEBUG
import SwiftUI

/// Debug builds only: the id of the Capture Spike window.
enum CaptureSpikeScene {
    static let windowID = "capture-spike"
}

/// A menu item that opens the Capture Spike window.
struct OpenCaptureSpikeButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Capture Spike\u{2026}") {
            openWindow(id: CaptureSpikeScene.windowID)
        }
        .keyboardShortcut("r", modifiers: [.option, .command])
    }
}
#endif
