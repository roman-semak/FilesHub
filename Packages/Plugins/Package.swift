// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Plugins",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Plugins", targets: ["Plugins"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
        .package(path: "../Operations"),
        // Keychain secrets of provider plugins (ADR 0019). Connections depends only on Core.
        .package(path: "../Connections"),
    ],
    targets: [
        // Plugins run JavaScript in the system's JavaScriptCore (ADR 0016); no third-party dependency.
        .target(
            name: "Plugins",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "Operations", package: "Operations"),
                .product(name: "Connections", package: "Connections"),
            ],
            resources: [.process("Resources")],
            linkerSettings: [.linkedFramework("JavaScriptCore")]
        ),
        .testTarget(
            name: "PluginsTests",
            dependencies: [
                "Plugins",
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "VFSTestSupport", package: "VFS"),
                .product(name: "VFSContract", package: "VFS"),
                .product(name: "Operations", package: "Operations"),
                .product(name: "Connections", package: "Connections"),
                .product(name: "ConnectionsTestSupport", package: "Connections"),
            ]
        ),
    ]
)
