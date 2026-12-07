// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Features",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Features", targets: ["Features"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
        .package(path: "../Operations"),
    ],
    targets: [
        .target(
            name: "Features",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "Operations", package: "Operations"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "FeaturesTests",
            dependencies: [
                "Features",
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "VFSTestSupport", package: "VFS"),
                .product(name: "VFSContract", package: "VFS"),
                .product(name: "Operations", package: "Operations"),
            ]
        ),
    ]
)
