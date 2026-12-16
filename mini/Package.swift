// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "EmailerMini",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../gmail")],
    targets: [
        .executableTarget(name: "EmailerMini", dependencies: [.product(name: "GmailKit", package: "gmail")], path: "Sources/EmailerMini"),
        .testTarget(name: "EmailerMiniTests", dependencies: ["EmailerMini"], path: "Tests"),
    ]
)
