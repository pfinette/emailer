// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Emailer",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "gmail"), .package(url: "https://github.com/pfinette/textkit", revision: "200d5dafad8b50a09871061a4092a19a279fd9bc")],
    targets: [
        .executableTarget(name: "Emailer", dependencies: [.product(name: "GmailKit", package: "gmail"), .product(name: "TextKit", package: "textkit")], path: "Sources/Emailer"),
        .testTarget(name: "EmailerTests", dependencies: ["Emailer"], path: "Tests"),
    ]
)
