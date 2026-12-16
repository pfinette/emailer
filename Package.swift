// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Emailer",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "gmail")],
    targets: [
        .executableTarget(name: "Emailer", dependencies: [.product(name: "GmailKit", package: "gmail")], path: "Sources/Emailer"),
        .testTarget(name: "EmailerTests", dependencies: ["Emailer"], path: "Tests"),
    ]
)
