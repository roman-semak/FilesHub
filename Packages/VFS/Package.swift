// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VFS",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VFS", targets: ["VFS"]),
        // Shared contract suite. Every provider's test target runs it (see CLAUDE.md → VFS).
        .library(name: "VFSContract", targets: ["VFSContract"]),
        // In-memory reference provider: validates the contract and serves as a fake in higher-layer tests.
        .library(name: "VFSTestSupport", targets: ["VFSTestSupport"]),
    ],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(
            name: "VFS",
            dependencies: [.product(name: "Core", package: "Core")],
            resources: [.process("Resources")]
        ),
        .target(name: "VFSContract", dependencies: ["VFS", .product(name: "Core", package: "Core")]),
        .target(name: "VFSTestSupport", dependencies: ["VFS", .product(name: "Core", package: "Core")]),
        .testTarget(
            name: "VFSTests",
            dependencies: ["VFS", "VFSContract", "VFSTestSupport", .product(name: "Core", package: "Core")]
        ),
    ]
)
