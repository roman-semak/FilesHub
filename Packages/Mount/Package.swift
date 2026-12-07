// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Mount",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Mount", targets: ["Mount"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
    ],
    targets: [
        // "Mount in Finder" (ADR 0017): a WebDAV server on 127.0.0.1 that serves any provider, mounted
        // by the system's WebDAV client through NetFS. Network.framework and NetFS only, no dependency.
        .target(
            name: "Mount",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
            ],
            resources: [.process("Resources")],
            linkerSettings: [.linkedFramework("Network"), .linkedFramework("NetFS")]
        ),
        .testTarget(
            name: "MountTests",
            dependencies: [
                "Mount",
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "VFSTestSupport", package: "VFS"),
            ]
        ),
    ]
)
