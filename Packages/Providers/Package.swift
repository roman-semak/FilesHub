// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Providers",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Providers", targets: ["Providers"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../VFS"),
        .package(path: "../Connections"),
        // SFTP over SSH (ADR 0007). Pinned exactly: SSH code is security-sensitive, updates are reviewed.
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.1"),
        // Citadel's own swift-nio-ssh fork (maintained by Citadel's maintainer). Declared here only to pin
        // the exact version Citadel would otherwise float within 0.3.x. See ADR 0007.
        .package(url: "https://github.com/Wellz26/swift-nio-ssh.git", exact: "0.3.8"),
        // Already in the graph through Citadel; declared so we can import NIOCore and Logging directly.
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.17.0"),
        // S3 and S3-compatible services (ADR 0010). Only the SotoS3 product is used. Pinned exactly.
        .package(url: "https://github.com/soto-project/soto.git", exact: "7.17.0"),
    ],
    targets: [
        // System libcurl for FTP/FTPS (ADR 0008).
        .systemLibrary(name: "CCurl"),
        // System libarchive for archives as folders and Create Archive (ADR 0015).
        .systemLibrary(name: "CArchive"),
        .target(
            name: "Providers",
            dependencies: [
                "CCurl",
                "CArchive",
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "Connections", package: "Connections"),
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "SotoS3", package: "soto"),
            ],
            resources: [.process("Resources")],
            // SMB shares are mounted by the system (ADR 0012).
            linkerSettings: [.linkedFramework("NetFS")]
        ),
        .testTarget(
            name: "ProvidersTests",
            dependencies: [
                "Providers",
                .product(name: "Core", package: "Core"),
                .product(name: "VFS", package: "VFS"),
                .product(name: "VFSContract", package: "VFS"),
                .product(name: "Connections", package: "Connections"),
                .product(name: "ConnectionsTestSupport", package: "Connections"),
                .product(name: "SotoS3", package: "soto"),
            ]
        ),
    ]
)
