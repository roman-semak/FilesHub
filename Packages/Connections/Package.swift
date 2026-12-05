// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Connections",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Connections", targets: ["Connections"]),
        // In-memory secret store and scripted prompter for tests of higher layers.
        .library(name: "ConnectionsTestSupport", targets: ["ConnectionsTestSupport"]),
    ],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(
            name: "Connections",
            dependencies: [.product(name: "Core", package: "Core")],
            resources: [.process("Resources")]
        ),
        .target(name: "ConnectionsTestSupport", dependencies: ["Connections"]),
        .testTarget(
            name: "ConnectionsTests",
            dependencies: ["Connections", "ConnectionsTestSupport", .product(name: "Core", package: "Core")]
        ),
    ]
)
