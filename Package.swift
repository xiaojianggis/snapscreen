// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SnapScreen",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SnapScreen",
            path: "Sources/SnapScreen",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        )
    ]
)
