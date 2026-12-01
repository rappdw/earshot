import Foundation
import Testing
#if os(iOS)
@testable import EarshotiOS
#elseif os(macOS)
@testable import EarshotMac
#endif

struct PreferencesPlacementTests {
    @Test @MainActor func livePreferencesFollowPlatform() {
        let services = AppServices.live()
        #if os(iOS)
        #expect(services.preferencesAreUserDefaults == false)
        #else
        #expect(services.preferencesAreUserDefaults == true)
        #endif
    }
}
