import Foundation
import Testing
@testable import EarshotMac

@Suite struct MacBundleTests {
    @Test func categoryIsProductivity() {
        let category = Bundle.main.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        #expect(category == "public.app-category.productivity")
    }

    /// The Mac bundle is named for the app (step 24x); its module and identifiers keep their names.
    @Test func productIsNamedSoundMargin() {
        #expect(Bundle.main.bundleURL.lastPathComponent == "SoundMargin.app")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String == "SoundMargin")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String == "SoundMargin")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "SoundMargin")
        #expect(Bundle.main.bundleIdentifier?.hasSuffix(".earshot.mac") == true)
    }
}
