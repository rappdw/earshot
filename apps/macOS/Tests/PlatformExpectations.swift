enum PlatformExpectations {
    static let bundleIDSuffix = ".earshot.mac"
    static let minimumOSKey = "LSMinimumSystemVersion"
    static let needsMeetingsFolder = true
    static let showsRetention = false
    static func iconName(_ info: [String: Any]) -> String? {
        info["CFBundleIconName"] as? String
    }
}
