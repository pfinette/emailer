// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Emailer",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "gmail"), .package(url: "https://github.com/pfinette/textkit", revision: "a937b94b2c613c774bcf1f16079888bea6dfeda2")],
    targets: [
        .executableTarget(name: "Emailer", dependencies: [.product(name: "GmailKit", package: "gmail"), .product(name: "TextKit", package: "textkit")], path: "Sources/Emailer"),
        .testTarget(name: "EmailerTests", dependencies: ["Emailer"], path: "Tests"),
    ]
)
