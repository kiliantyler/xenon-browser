// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "XenonCore",
    platforms: [.iOS("18.3"), .macOS(.v14)],
    products: [
        .library(name: "XenonCore", targets: ["XenonCore"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/MaudeCode/feedback-intake.git",
            revision: "e2cbc5a5f487eddc5b6f1c3322fb38ea44d2e507"
        )
    ],
    targets: [
        .target(
            name: "XenonCore",
            dependencies: [
                .product(name: "FeedbackIntakeClient", package: "feedback-intake")
            ],
            path: "Core/Sources/XenonCore"
        ),
        .testTarget(
            name: "XenonCoreTests",
            dependencies: [
                "XenonCore",
                .product(name: "FeedbackIntakeClient", package: "feedback-intake")
            ],
            path: "Core/Tests/XenonCoreTests"
        )
    ]
)
