#if DEBUG
import EarshotCore
import Foundation
import SwiftUI

/// Device check U9 only (Apple DTS: an app that calls exit is relaunched for
/// its background session; a swipe-away is not). Never in a Release build.
@MainActor
final class DebugExitSwitch {
    /// Value "on" when armed.
    static let key = "earshot.debug.exit-after-next-upload"
    static let delay: Duration = .seconds(2)
    static let shared = DebugExitSwitch(
        preferences: PhonePreferences.shared,
        wait: { duration in await DebugExitSwitch.pause(duration) },
        quit: { exit(0) })

    /// A named @MainActor method, so the closure above never awaits a
    /// nonisolated async function directly (Swift 6 rejects that in a static
    /// initializer).
    static func pause(_ duration: Duration) async {
        _ = try? await Task.sleep(for: duration)
    }

    private let preferences: any PreferenceStore
    private let wait: @MainActor (Duration) async -> Void
    private let quit: @MainActor () -> Void

    init(preferences: any PreferenceStore,
         wait: @escaping @MainActor (Duration) async -> Void,
         quit: @escaping @MainActor () -> Void) {
        self.preferences = preferences
        self.wait = wait
        self.quit = quit
    }

    var isArmed: Bool {
        get { preferences.string(forKey: Self.key) == "on" }
        set {
            if newValue {
                preferences.set("on", forKey: Self.key)
            } else {
                preferences.removeObject(forKey: Self.key)
            }
        }
    }

    /// Armed: disarm (written first), begin a BackgroundTaskBox, log, wait
    /// `delay`, quit(). The box is ended after quit returns (tests only).
    /// Not armed: returns at once.
    func uploadStarted() async {
        guard isArmed else { return }
        isArmed = false
        let box = BackgroundTaskBox()
        box.begin(name: "earshot debug exit")
        AppLogger.app("debug").info("debug exit: quitting after an upload started")
        await wait(Self.delay)
        quit()
        box.end()
    }

    /// Tests pass a UserDefaults suite (it is a PreferenceStore).
    static func forTesting(defaults: UserDefaults,
                           wait: @escaping @MainActor (Duration) async -> Void,
                           quit: @escaping @MainActor () -> Void) -> DebugExitSwitch {
        DebugExitSwitch(preferences: defaults, wait: wait, quit: quit)
    }
}

/// The Settings section. Shown only in Debug builds.
struct DebugExitSection: View {
    @State private var armed = DebugExitSwitch.shared.isArmed

    var body: some View {
        Section("Testing (Debug build)") {
            Toggle("Quit 2 seconds after the next upload starts", isOn: $armed)
                .onChange(of: armed) { _, value in DebugExitSwitch.shared.isArmed = value }
            Text("For device check U9. Open \(AppInfo.displayName) from the Home screen, not from Xcode.")
                .font(.footnote)
        }
    }
}
#endif
