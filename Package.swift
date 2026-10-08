// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pulse",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "FeedFetching",
            targets: ["FeedFetching"]
        ),
        .library(
            name: "SyncStore",
            targets: ["SyncStore"]
        ),
        .library(
            name: "OPMLService",
            targets: ["OPMLService"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/nmdias/FeedKit.git", from: "9.0.0"),
    ],
    targets: [
        .target(
            name: "FeedFetching",
            dependencies: [
                .product(name: "FeedKit", package: "FeedKit"),
            ],
            path: "Sources/FeedFetching"
        ),
        .target(
            name: "SyncStore",
            dependencies: [],
            path: "Sources/SyncStore"
        ),
        .target(
            name: "OPMLService",
            dependencies: [],
            path: "Sources/OPMLService"
        ),
        .testTarget(
            name: "FeedFetchingTests",
            dependencies: ["FeedFetching"],
            path: "Tests/FeedFetchingTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "SyncStoreTests",
            dependencies: ["SyncStore"],
            path: "Tests/SyncStoreTests"
        ),
        .testTarget(
            name: "OPMLServiceTests",
            dependencies: ["OPMLService"],
            path: "Tests/OPMLServiceTests"
        ),
        // Drift guard: OPMLService's feed identity must equal FeedFetching's FeedURLNormalizer.
        // Needs FeedFetching (FeedKit/CryptoKit), so it only builds on Apple platforms.
        .testTarget(
            name: "OPMLServiceParityTests",
            dependencies: ["OPMLService", "FeedFetching"],
            path: "Tests/OPMLServiceParityTests"
        ),
    ]
)
