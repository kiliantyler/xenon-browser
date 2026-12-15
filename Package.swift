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
            revision: "5b037049dbd11a8ea808c5cb6574e0147f6d41f0"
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
