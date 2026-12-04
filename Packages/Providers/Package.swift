// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Providers",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Providers", targets: ["Providers"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
    ],
    targets: [
        .target(
            name: "Providers",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
            ]
        ),
        .testTarget(
            name: "ProvidersTests",
            dependencies: [
                "Providers",
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "VFSContract", package: "VFS"),
            ]
        ),
    ]
)
