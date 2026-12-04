// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Operations",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Operations", targets: ["Operations"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
    ],
    targets: [
        .target(
            name: "Operations",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
            ]
        ),
        .testTarget(
            name: "OperationsTests",
            dependencies: [
                "Operations",
                .product(name: "Core", package: "Core"),
                .product(name: "VFSTestSupport", package: "VFS"),
            ]
        ),
    ]
)
