// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UI",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UI", targets: ["UI"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
        .package(path: "../Operations"),
        .package(path: "../Features"),
        .package(path: "../Connections"),
        .package(path: "../Plugins"),
        .package(path: "../Mount"),
    ],
    targets: [
        // UI must never depend on Providers: panes only see the FileSystemProvider protocol.
        .target(
            name: "UI",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "Operations", package: "Operations"),
                .product(name: "Features", package: "Features"),
                .product(name: "Connections", package: "Connections"),
                .product(name: "Plugins", package: "Plugins"),
                .product(name: "Mount", package: "Mount"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "UITests",
            dependencies: [
                "UI",
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "VFSTestSupport", package: "VFS"),
                .product(name: "Operations", package: "Operations"),
                .product(name: "Connections", package: "Connections"),
                .product(name: "ConnectionsTestSupport", package: "Connections"),
                .product(name: "Features", package: "Features"),
                .product(name: "Plugins", package: "Plugins"),
                .product(name: "Mount", package: "Mount"),
            ]
        ),
    ]
)
