// swift-tools-version: 6.0

import PackageDescription

// Gmail sign-in and REST plumbing, shared by Emailer and Emailer Mini.

let package = Package(
    name: "GmailKit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "GmailKit", targets: ["GmailKit"])],
    targets: [
        .target(name: "GmailKit", path: "Sources"),
        .testTarget(name: "GmailKitTests", dependencies: ["GmailKit"], path: "Tests"),
    ]
)
