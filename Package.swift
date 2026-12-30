// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Emailer",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "gmail"), .package(url: "https://github.com/pfinette/textkit", revision: "f95a804f5579ebb82042d86abdf20fe0506b484a")],
    targets: [
        .executableTarget(name: "Emailer", dependencies: [.product(name: "GmailKit", package: "gmail"), .product(name: "TextKit", package: "textkit")], path: "Sources/Emailer"),
        .testTarget(name: "EmailerTests", dependencies: ["Emailer"], path: "Tests"),
    ]
)
