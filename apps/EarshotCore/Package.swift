// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EarshotCore",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "EarshotCore", targets: ["EarshotCore"])],
    targets: [
        .target(name: "EarshotCore"),
        .testTarget(name: "EarshotCoreTests", dependencies: ["EarshotCore"]),
    ],
    swiftLanguageModes: [.v6]
)
