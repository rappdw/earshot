import Foundation
import Testing
@testable import EarshotMac

@Suite struct MacBundleTests {
    @Test func categoryIsProductivity() {
        let category = Bundle.main.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        #expect(category == "public.app-category.productivity")
    }
}
