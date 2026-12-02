// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LingoOS",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "LingoOS",
            path: "Sources/PageTranslator",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Vision"),
                .linkedFramework("Translation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
            ]
        )
    ]
)
