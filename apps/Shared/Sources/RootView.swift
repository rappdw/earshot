import EarshotCore
import SwiftUI

/// Switches on the app's route. Both apps show this.
struct RootView: View {
    let model: AppModel

    var body: some View {
        content
            .task { await model.launch() }
            .alert("Setup link", isPresented: linkAlertShown) {
                Button("OK") { model.dismissLinkMessage() }
            } message: {
                Text(verbatim: model.linkMessage ?? "")
            }
    }

    private var linkAlertShown: Binding<Bool> {
        Binding(get: { model.linkMessage != nil }, set: { if !$0 { model.dismissLinkMessage() } })
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .loading:
            ProgressView()
        case .setup:
            #if os(iOS)
            VStack(spacing: 0) {
                RecordingBanner()
                SetupHost(app: model)
            }
            #else
            SetupHost(app: model)
            #endif
        case .chooseMeetingsFolder:
            #if os(macOS)
            MeetingsFolderView(model: model)
            #else
            ProgressView()
            #endif
        case .ready:
            ReadyView(app: model)
        }
    }
}

/// Holds the setup screen's model and builds a new one whenever the route
/// changes, so a new route never shows an old form.
private struct SetupHost: View {
    let app: AppModel
    @State private var setup: SetupViewModel

    init(app: AppModel) {
        self.app = app
        _setup = State(initialValue: app.makeSetupModel())
    }

    var body: some View {
        SetupView(model: setup)
            .onChange(of: app.route) {
                setup = app.makeSetupModel()
            }
            .onChange(of: app.linkedAddress) { _, linked in
                if let linked { setup.useLinkedAddress(linked.endpoint) }
            }
    }
}

/// The main screen. On the iPhone it carries the Settings button; the Mac has
/// the Settings scene.
private struct ReadyView: View {
    let app: AppModel
    @State private var showingSettings = false

    var body: some View {
        #if os(iOS)
        NavigationStack {
            PhoneHomeView()
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showingSettings = true
                        } label: {
                            Label("Settings", systemImage: "gear")
                        }
                    }
                }
        }
        .sheet(isPresented: $showingSettings, onDismiss: { app.settingsSheetClosed() }) {
            NavigationStack {
                SettingsView(model: app.makeSettingsModel(), app: app)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingSettings = false }
                        }
                    }
            }
        }
        #else
        MacLibraryView()
        #endif
    }
}
