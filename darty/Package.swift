// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Darty",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Darty", path: "Sources/Darty"),
        .testTarget(name: "DartyTests", dependencies: ["Darty"], path: "Tests"),
    ]
)
