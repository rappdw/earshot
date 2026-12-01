enum PlatformExpectations {
    static let bundleIDSuffix = ".earshot.ios"
    static let minimumOSKey = "MinimumOSVersion"
    static let needsMeetingsFolder = false
    static let showsRetention = true
    static func iconName(_ info: [String: Any]) -> String? {
        let icons = info["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        return primary?["CFBundleIconName"] as? String
    }
}
