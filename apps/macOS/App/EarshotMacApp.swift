import SwiftUI

@main
struct EarshotMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate

    var body: some Scene {
        Window(AppInfo.displayName, id: "library") {
            RootView(model: delegate.app)
                .environment(delegate.transcription)
                .environment(delegate.library)
                .environment(delegate.pending)
                .environment(delegate.importer)
                .environment(delegate.playback)
                .frame(minWidth: 820, minHeight: 520)
                // A .earshotmeeting opened from Finder, the Dock or AirDrop: the window opens and takes it.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { url in
                    // earshot://setup goes to the app model; a meeting bundle goes to the importer.
                    if !delegate.app.takeSetupLink(url) { delegate.importer.receive([url]) }
                }
        }
        .handlesExternalEvents(matching: ["*"])
        #if DEBUG
        .commands {
            CommandMenu("Debug") {
                OpenCaptureSpikeButton()
            }
        }
        #endif
        #if DEBUG
        Window("Capture Spike", id: CaptureSpikeScene.windowID) {
            CaptureSpikeView()
        }
        #endif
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
