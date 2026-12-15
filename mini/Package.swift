// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DartMini",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "DartMini", path: "Sources/DartMini"),
        .testTarget(name: "DartMiniTests", dependencies: ["DartMini"], path: "Tests"),
    ]
)
