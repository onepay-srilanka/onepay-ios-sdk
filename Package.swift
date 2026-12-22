// swift-tools-version: 5.9
import PackageDescription

let strict: [SwiftSetting] = [
    .enableExperimentalFeature("StrictConcurrency"),
]

let package = Package(
    name: "OnepayIPG",
    defaultLocalization: "en",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "OnepayIPG", targets: ["OnepayIPG"]),
    ],
    targets: [
        // Models, API client, encryption and the payment state machine.
        // No UIKit or SwiftUI, so it is unit-testable on its own.
        .target(
            name: "OnepayCore",
            path: "Sources/OnepayCore",
            swiftSettings: strict
        ),
        // Public entry points and the SwiftUI payment sheet.
        .target(
            name: "OnepayIPG",
            dependencies: ["OnepayCore"],
            path: "Sources/OnepayIPG",
            resources: [
                .process("Resources/Media.xcassets"),
                .copy("Resources/Fonts"),
                .copy("Resources/PrivacyInfo.xcprivacy"),
            ],
            swiftSettings: strict
        ),
        .testTarget(
            name: "OnepayCoreTests",
            dependencies: ["OnepayCore"],
            path: "Tests/OnepayCoreTests",
            swiftSettings: strict
        ),
        .testTarget(
            name: "OnepayIPGTests",
            dependencies: ["OnepayIPG"],
            path: "Tests/OnepayIPGTests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
