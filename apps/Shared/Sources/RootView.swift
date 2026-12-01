import EarshotCore
import SwiftUI

/// Switches on the app's route. Both apps show this.
struct RootView: View {
    let model: AppModel

    var body: some View {
        content
            .task { await model.launch() }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .loading:
            ProgressView()
        case .setup:
            SetupHost(app: model)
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
        .sheet(isPresented: $showingSettings) {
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
        TranscriptionListView()
        #endif
    }
}
