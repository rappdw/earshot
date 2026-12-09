import EarshotCore
import SwiftUI

/// The extension's sheet: a title, one line, and a Done button once there is an answer.
/// earmark's own text is shown with Text(verbatim:) only, never as a link or Markdown.
struct ShareView: View {
    let model: ShareExtensionModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                switch model.phase {
                case .sending:
                    ProgressView()
                    Text(verbatim: ShareText.sending)
                case .finished(let message, let isProblem):
                    Text(verbatim: message)
                        .foregroundStyle(isProblem ? Color.red : Color.primary)
                        .multilineTextAlignment(.center)
                    Button {
                        model.close()
                    } label: {
                        Text(verbatim: ShareText.done)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .navigationTitle(ShareText.title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
