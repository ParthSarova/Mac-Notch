// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacNotch",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacNotch", targets: ["MacNotch"])
    ],
    targets: [
        .executableTarget(
            name: "MacNotch",
            path: "MacNotch",
            exclude: [
                "Resources/Info.plist"
            ],
            resources: [
                .process("Resources/Assets.xcassets"),
                .process("Resources/Localizable.strings"),
                .copy("Resources/Fonts")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Combine"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("EventKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("GroupActivities"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security")
            ]
        ),
        .testTarget(
            name: "MacNotchTests",
            dependencies: ["MacNotch"],
            path: "MacNotchTests"
        )
    ]
)
