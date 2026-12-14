// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Dart",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Dart", path: "Sources/Dart"),
        .testTarget(name: "DartTests", dependencies: ["Dart"], path: "Tests"),
    ]
)
