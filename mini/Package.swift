// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DartMini",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../gmail")],
    targets: [
        .executableTarget(name: "DartMini", dependencies: [.product(name: "GmailKit", package: "gmail")], path: "Sources/DartMini"),
        .testTarget(name: "DartMiniTests", dependencies: ["DartMini"], path: "Tests"),
    ]
)
