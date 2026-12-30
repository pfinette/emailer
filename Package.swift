// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Emailer",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "gmail"), .package(url: "https://github.com/pfinette/textkit", revision: "1a213ac6ef867e909d687bda4e51b26d91782227")],
    targets: [
        .executableTarget(name: "Emailer", dependencies: [.product(name: "GmailKit", package: "gmail"), .product(name: "TextKit", package: "textkit")], path: "Sources/Emailer"),
        .testTarget(name: "EmailerTests", dependencies: ["Emailer"], path: "Tests"),
    ]
)
