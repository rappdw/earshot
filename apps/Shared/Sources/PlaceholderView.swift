import SwiftUI

struct PlaceholderView: View {
    var body: some View {
        VStack(spacing: 8) {
            Text(AppInfo.displayName)
                .font(.largeTitle)
            Text("Version \(AppInfo.version())")
            Text("\(AppInfo.displayName) is set up.")
            Text("Contexts: " + AppInfo.contextNames.joined(separator: ", "))
        }
        .padding()
    }
}
