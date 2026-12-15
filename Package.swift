// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Dart",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "gmail")],
    targets: [
        .executableTarget(name: "Dart", dependencies: [.product(name: "GmailKit", package: "gmail")], path: "Sources/Dart"),
        .testTarget(name: "DartTests", dependencies: ["Dart"], path: "Tests"),
    ]
)
