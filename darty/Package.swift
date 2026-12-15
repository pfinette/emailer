// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Post",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Post", path: "Sources/Post"),
        .testTarget(name: "PostTests", dependencies: ["Post"], path: "Tests"),
    ]
)
