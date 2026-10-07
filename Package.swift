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
    ]
)
