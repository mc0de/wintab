// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "WinTab",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "WinTab",
            path: "Sources/WinTab",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
