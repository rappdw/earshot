import SwiftUI

@main
struct EarshotiOSApp: App {
    @State private var model = AppModel(services: .live())

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
