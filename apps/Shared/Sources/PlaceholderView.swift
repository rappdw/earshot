import SwiftUI

struct PlaceholderView: View {
    var body: some View {
        VStack(spacing: 8) {
            Text(AppInfo.displayName)
                .font(.largeTitle)
            Text("Version \(AppInfo.version())")
            Text("Not set up yet.")
            Text("Contexts: " + AppInfo.contextNames.joined(separator: ", "))
        }
        .padding()
    }
}
