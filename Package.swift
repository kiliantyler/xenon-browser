// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "XenonCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "XenonCore", targets: ["XenonCore"])
    ],
    targets: [
        .target(
            name: "XenonCore",
            path: "Core/Sources/XenonCore"
        ),
        .testTarget(
            name: "XenonCoreTests",
            dependencies: ["XenonCore"],
            path: "Core/Tests/XenonCoreTests"
        )
    ]
)
