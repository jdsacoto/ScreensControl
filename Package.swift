// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreensControl",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ScreensControl", targets: ["ScreensControl"])],
    targets: [
        .target(name: "ScreenCore"),
        .target(name: "ScreenHardware", dependencies: ["ScreenCore"], linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("CoreGraphics"), .linkedFramework("IOKit")
        ]),
        .executableTarget(name: "ScreensControl", dependencies: ["ScreenCore", "ScreenHardware"], linkerSettings: [
            .linkedFramework("SwiftUI"), .linkedFramework("Carbon")
        ]),
        .testTarget(name: "ScreenCoreTests", dependencies: ["ScreenCore"]),
        .testTarget(name: "ScreenHardwareTests", dependencies: ["ScreenHardware"]),
        .testTarget(name: "ScreensControlTests", dependencies: ["ScreensControl", "ScreenCore"])
    ],
    swiftLanguageVersions: [.v5]
)
