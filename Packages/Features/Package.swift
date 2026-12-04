// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Features",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Features", targets: ["Features"]),
    ],
    dependencies: [
        .package(path: "../VFS"),
        .package(path: "../Operations"),
    ],
    targets: [
        .target(
            name: "Features",
            dependencies: [
                .product(name: "VFS", package: "VFS"),
                .product(name: "Operations", package: "Operations"),
            ]
        ),
        .testTarget(name: "FeaturesTests", dependencies: ["Features"]),
    ]
)
