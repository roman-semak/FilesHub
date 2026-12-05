// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Operations",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Operations", targets: ["Operations"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
        // Tests only: run the engine against the real disk in temp folders.
        .package(path: "../Providers"),
    ],
    targets: [
        .target(
            name: "Operations",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "OperationsTests",
            dependencies: [
                "Operations",
                .product(name: "Core", package: "Core"),
                .product(name: "VFSTestSupport", package: "VFS"),
                .product(name: "Providers", package: "Providers"),
            ]
        ),
    ]
)
