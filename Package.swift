// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Telex",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Telex", path: "Sources/Telex"),
        .testTarget(name: "TelexTests", dependencies: ["Telex"], path: "Tests"),
    ]
)
