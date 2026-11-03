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
        .library(
            name: "FeedHealth",
            targets: ["FeedHealth"]
        ),
        .library(
            name: "SyncAvailability",
            targets: ["SyncAvailability"]
        ),
        // SwiftUI presentation for SyncAvailability (AUR-69). Apple platforms only.
        .library(
            name: "SyncAvailabilityUI",
            targets: ["SyncAvailabilityUI"]
        ),
        .library(
            name: "StarterCatalog",
            targets: ["StarterCatalog"]
        ),
        .library(
            name: "RefreshCoordinator",
            targets: ["RefreshCoordinator"]
        ),
        .library(
            name: "RefreshPresentation",
            targets: ["RefreshPresentation"]
        ),
        // Apple platforms only (SwiftData, FeedKit).
        .library(
            name: "FeedRefreshPipeline",
            targets: ["FeedRefreshPipeline"]
        ),
        .library(
            name: "TodayComposer",
            targets: ["TodayComposer"]
        ),
        .library(
            name: "WidgetBridge",
            targets: ["WidgetBridge"]
        ),
        // Apple platforms only (SwiftData).
        .library(
            name: "SyncStoreToday",
            targets: ["SyncStoreToday"]
        ),
        .library(
            name: "ReaderPresentation",
            targets: ["ReaderPresentation"]
        ),
        .library(
            name: "Onboarding",
            targets: ["Onboarding"]
        ),
        .library(
            name: "LibraryLoading",
            targets: ["LibraryLoading"]
        ),
        .library(
            name: "AppShell",
            targets: ["AppShell"]
        ),
        // Bulk multi-select, row swipes, unread filter (AUR-52). Pure model + SwiftUI behind `#if`.
        .library(
            name: "ItemActions",
            targets: ["ItemActions"]
        ),
        // Settings beyond Refresh (AUR-52): text size, unread badge, storage, iCloud status.
        .library(
            name: "SettingsPresentation",
            targets: ["SettingsPresentation"]
        ),
        // Apple platforms only (SwiftData): article lists and settings over SyncStore (AUR-52).
        .library(
            name: "LibraryActions",
            targets: ["LibraryActions"]
        ),
        // Apple platforms only (SwiftData).
        .library(
            name: "SyncStoreOPML",
            targets: ["SyncStoreOPML"]
        ),
        // Apple platforms only (SwiftData, FeedKit).
        .library(
            name: "OnboardingLibrary",
            targets: ["OnboardingLibrary"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/nmdias/FeedKit.git", from: "9.0.0"),
    ],
    targets: [
        .target(
            name: "FeedFetching",
            dependencies: [
                "FeedHealth",
                "WebLink",
                .product(name: "FeedKit", package: "FeedKit"),
            ],
            path: "Sources/FeedFetching"
        ),
        .target(
            name: "SyncStore",
            dependencies: ["SyncAvailability"],
            path: "Sources/SyncStore"
        ),
        .target(
            name: "OPMLService",
            dependencies: [],
            path: "Sources/OPMLService"
        ),
        // Pure-Swift offline / iCloud-availability layer (AUR-26). No SwiftData/CloudKit
        // imports outside `#if canImport`, so it builds and tests on Linux too.
        .target(
            name: "SyncAvailability",
            dependencies: [],
            path: "Sources/SyncAvailability"
        ),
        // SwiftUI views over SyncAvailability (AUR-69). Kept out of the domain target so
        // SyncAvailability stays UI-free; sources are `#if canImport(SwiftUI)`.
        .target(
            name: "SyncAvailabilityUI",
            dependencies: ["SyncAvailability"],
            path: "Sources/SyncAvailabilityUI"
        ),
        // Pure-Swift per-feed failure history / backoff / banner threshold (AUR-40).
        // No Apple-only imports, so it builds and tests on Linux too.
        .target(
            name: "FeedHealth",
            dependencies: [],
            path: "Sources/FeedHealth"
        ),
        // Refresh triggers + bounded, failure-isolated batch refresh (AUR-37). Depends only on
        // FeedHealth; the fetch itself and the per-host limiter are injected, so it builds and
        // tests on Linux. BGTaskScheduler / NSBackgroundActivityScheduler glue is `#if`-gated.
        .target(
            name: "RefreshCoordinator",
            dependencies: ["FeedHealth"],
            path: "Sources/RefreshCoordinator"
        ),
        // Settings → Refresh copy + relative "last refreshed" formatting (AUR-41). Pure Foundation
        // (no SwiftUI), so it builds and tests on Linux.
        .target(
            name: "RefreshPresentation",
            dependencies: ["RefreshCoordinator"],
            path: "Sources/RefreshPresentation"
        ),
        // Production wiring of RefreshCoordinator (AUR-37): FeedFetching + SyncStore conformer,
        // PerHostConcurrencyLimiter as the permit. Apple platforms only (SwiftData, FeedKit).
        .target(
            name: "FeedRefreshPipeline",
            dependencies: [
                "RefreshCoordinator", "FeedFetching", "FeedHealth", "SyncStore", "SyncStoreFeedFetching",
                "SyncStoreToday", "TodayComposer", "WidgetBridge",
            ],
            path: "Sources/FeedRefreshPipeline"
        ),
        // The one FeedFetching → SyncStore mapping (AUR-70): feed format and subscribe metadata.
        // Shared by refresh and first-run subscribe. Apple platforms only (SwiftData, FeedKit).
        .target(
            name: "SyncStoreFeedFetching",
            dependencies: ["FeedFetching", "SyncStore"],
            path: "Sources/SyncStoreFeedFetching"
        ),
        .testTarget(
            name: "SyncStoreFeedFetchingTests",
            dependencies: ["SyncStoreFeedFetching", "FeedFetching", "SyncStore"],
            path: "Tests/SyncStoreFeedFetchingTests"
        ),
        // Onboarding starter pack (AUR-44): static bundled JSON behind a swappable
        // `StarterCatalogProviding` seam. Pure Foundation, builds and tests on Linux.
        .target(
            name: "StarterCatalog",
            dependencies: [],
            path: "Sources/StarterCatalog",
            resources: [.process("Resources")]
        ),
        // Shared "is this a web link" rule (http/https + non-empty host). Leaf module, pure
        // Foundation, builds and tests on Linux.
        .target(
            name: "WebLink",
            dependencies: [],
            path: "Sources/WebLink"
        ),
        // Pure-Swift Today layout composer (AUR-28): snapshot + settings + injected clock → layout.
        // No I/O, no SwiftData/SwiftUI, so it builds and tests on Linux.
        .target(
            name: "TodayComposer",
            dependencies: ["WebLink"],
            path: "Sources/TodayComposer"
        ),
        // Today widget snapshot (AUR-55): after a refresh, compose Today with TodayComposer, write a
        // compact Codable snapshot to app-group storage and ask WidgetKit to reload. Storage and
        // WidgetCenter sit behind protocols (`#if canImport` glue), so it builds and tests on Linux.
        .target(
            name: "WidgetBridge",
            dependencies: ["TodayComposer", "WebLink"],
            path: "Sources/WidgetBridge"
        ),
        .testTarget(
            name: "WidgetBridgeTests",
            dependencies: ["WidgetBridge", "TodayComposer"],
            path: "Tests/WidgetBridgeTests"
        ),
        // Today's inputs read from SyncStore (AUR-55): SwiftData rows → TodayComposer values, for
        // the widget bridge (and the Today screen). Apple platforms only (SwiftData).
        .target(
            name: "SyncStoreToday",
            dependencies: ["SyncStore", "TodayComposer"],
            path: "Sources/SyncStoreToday"
        ),
        .testTarget(
            name: "SyncStoreTodayTests",
            dependencies: ["SyncStoreToday", "SyncStore", "TodayComposer"],
            path: "Tests/SyncStoreTodayTests"
        ),
        // OPMLLibraryStore conformer over SyncStore's SwiftData models.
        // Apple platforms only: SwiftData doesn't exist on Linux.
        .target(
            name: "SyncStoreOPML",
            dependencies: ["SyncStore", "OPMLService"],
            path: "Sources/SyncStoreOPML"
        ),
        // Reader presentation: HTML sanitizing + shared reader stylesheet (AUR-36), reader document
        // building from a stored item with header metadata (AUR-33), reference-only re-fetch /
        // fallback and Open Original (AUR-35). Pure Swift; the WebKit view and the
        // SafariServices/AppKit glue are behind `#if canImport`, so its tests run on Linux too.
        .target(
            name: "ReaderPresentation",
            dependencies: ["WebLink"],
            path: "Sources/ReaderPresentation"
        ),
        // First-run flow (AUR-42): welcome/sync copy, choice prominence, first-load progress.
        // AUR-70: first-run presentation, choice routing, paste-URL validation (WebLink's rule).
        // Pure Swift model; the SwiftUI views are behind `#if canImport(SwiftUI)`, so it tests on Linux.
        .target(
            name: "Onboarding",
            dependencies: ["StarterCatalog", "WebLink"],
            path: "Sources/Onboarding"
        ),
        // Production first-run actions (AUR-70): pasted/starter feed subscribe through FeedFetching
        // into SyncStore, OPML import through SyncStoreOPML. AUR-74: an injected refresh when first
        // run finishes with new feeds. Apple platforms only (SwiftData, FeedKit).
        .target(
            name: "OnboardingLibrary",
            dependencies: ["FeedFetching", "SyncStore", "SyncStoreFeedFetching", "OPMLService", "SyncStoreOPML"],
            path: "Sources/OnboardingLibrary"
        ),
        .testTarget(
            name: "OnboardingLibraryTests",
            dependencies: [
                "OnboardingLibrary", "FeedFetching", "SyncStore", "OPMLService", "RefreshCoordinator",
                "FeedRefreshPipeline",
            ],
            path: "Tests/OnboardingLibraryTests"
        ),
        // Launch-time library load (AUR-72): loaded / failed state with Retry and the "couldn't load
        // your data" copy. No in-memory fallback. Pure Swift model; the SwiftUI view is behind
        // `#if canImport(SwiftUI)`, so it tests on Linux.
        .target(
            name: "LibraryLoading",
            dependencies: [],
            path: "Sources/LibraryLoading"
        ),
        // App shell (AUR-47): one destination model for the iPhone tab bar and the iPad/Mac sidebar,
        // and the layout choice (platform + width class). Pure Swift model; the SwiftUI shell is
        // behind `#if canImport(SwiftUI)`, so it tests on Linux.
        .target(
            name: "AppShell",
            dependencies: [],
            path: "Sources/AppShell"
        ),
        // List actions (AUR-52): multi-select + bulk star/save/hide with confirmation for hide, row
        // swipes for read/star/save, the unread filter. Edits go through the `ItemStateMutating` seam
        // (read/hide reach AUR-55's LibraryMutations through `LibraryActions.ItemStateEdits`). Pure Swift model; the SwiftUI list is behind
        // `#if canImport(SwiftUI)`, so it tests on Linux.
        .target(
            name: "ItemActions",
            dependencies: [],
            path: "Sources/ItemActions"
        ),
        .testTarget(
            name: "ItemActionsTests",
            dependencies: ["ItemActions"],
            path: "Tests/ItemActionsTests"
        ),
        // Settings sections (AUR-52): text size on the reader's grid, cache size + clear with
        // confirmation, iCloud status line. Pure; SwiftUI behind `#if`, so it tests on Linux.
        .target(
            name: "SettingsPresentation",
            dependencies: ["ReaderPresentation", "SyncAvailability"],
            path: "Sources/SettingsPresentation"
        ),
        .testTarget(
            name: "SettingsPresentationTests",
            dependencies: ["SettingsPresentation", "ReaderPresentation", "SyncAvailability"],
            path: "Tests/SettingsPresentationTests"
        ),
        // Apple platforms only (SwiftData). Lists and settings over the store (AUR-52): the interim
        // `ItemStateMutating` conformer (read/hide via LibraryMutations), article rows per scope, cache + text size writers.
        .target(
            name: "LibraryActions",
            dependencies: ["SyncStore", "ItemActions", "SettingsPresentation", "RefreshCoordinator"],
            path: "Sources/LibraryActions"
        ),
        .testTarget(
            name: "LibraryActionsTests",
            dependencies: ["LibraryActions", "ItemActions", "SyncStore", "RefreshCoordinator"],
            path: "Tests/LibraryActionsTests"
        ),
        .testTarget(
            name: "AppShellTests",
            dependencies: ["AppShell"],
            path: "Tests/AppShellTests"
        ),
        .testTarget(
            name: "LibraryLoadingTests",
            dependencies: ["LibraryLoading"],
            path: "Tests/LibraryLoadingTests"
        ),
        .testTarget(
            name: "OnboardingTests",
            dependencies: ["Onboarding", "StarterCatalog"],
            path: "Tests/OnboardingTests"
        ),
        // Primary ReaderPresentation suite (AUR-39, ReaderPresentationSuiteTests): sanitize keeps
        // structure, Open Original, paging + filters, text size/appearance/RTL in the document, and
        // reference-only re-fetch → Open Original messaging. Pure Swift, so it runs on Linux too.
        .testTarget(
            name: "ReaderPresentationTests",
            dependencies: ["ReaderPresentation", "TodayComposer"],
            path: "Tests/ReaderPresentationTests"
        ),
        .testTarget(
            name: "FeedFetchingTests",
            dependencies: ["FeedFetching", "FeedHealth"],
            path: "Tests/FeedFetchingTests",
            resources: [.copy("Fixtures")]
        ),
        // Primary SyncStore suite (AUR-27): multi-device sync over FakeSyncTransport, retention,
        // OPML fixture files through SyncStoreOPML, sync-unavailable paths. Apple platforms only.
        .testTarget(
            name: "SyncStoreTests",
            dependencies: ["SyncStore", "SyncAvailability", "OPMLService", "SyncStoreOPML"],
            path: "Tests/SyncStoreTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "OPMLServiceTests",
            dependencies: ["OPMLService"],
            path: "Tests/OPMLServiceTests"
        ),
        .testTarget(
            name: "FeedHealthTests",
            dependencies: ["FeedHealth"],
            path: "Tests/FeedHealthTests"
        ),
        .testTarget(
            name: "RefreshCoordinatorTests",
            dependencies: ["RefreshCoordinator", "FeedHealth"],
            path: "Tests/RefreshCoordinatorTests"
        ),
        .testTarget(
            name: "RefreshPresentationTests",
            dependencies: ["RefreshPresentation", "RefreshCoordinator"],
            path: "Tests/RefreshPresentationTests"
        ),
        // Apple platforms only (SwiftData, FeedKit): the production refresh path end to end.
        .testTarget(
            name: "FeedRefreshPipelineTests",
            dependencies: [
                "FeedRefreshPipeline", "RefreshCoordinator", "FeedFetching", "FeedHealth", "SyncStore",
                "TodayComposer", "WidgetBridge",
            ],
            path: "Tests/FeedRefreshPipelineTests"
        ),
        .testTarget(
            name: "SyncAvailabilityTests",
            dependencies: ["SyncAvailability"],
            path: "Tests/SyncAvailabilityTests"
        ),
        .testTarget(
            name: "StarterCatalogTests",
            dependencies: ["StarterCatalog"],
            path: "Tests/StarterCatalogTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "WebLinkTests",
            dependencies: ["WebLink"],
            path: "Tests/WebLinkTests"
        ),
        .testTarget(
            name: "TodayComposerTests",
            dependencies: ["TodayComposer"],
            path: "Tests/TodayComposerTests"
        ),
        // Drift guards: TodayComposer's mirrored types (TodaySectioning, folder-name key, effective
        // date) must match SyncStore's. Needs SwiftData, so it only builds on Apple platforms.
        .testTarget(
            name: "TodayComposerParityTests",
            dependencies: ["TodayComposer", "SyncStore"],
            path: "Tests/TodayComposerParityTests"
        ),
        // Drift guard: OPMLService's and StarterCatalog's feed identity must equal FeedFetching's FeedURLNormalizer.
        // Needs FeedFetching (FeedKit/CryptoKit), so it only builds on Apple platforms.
        .testTarget(
            name: "OPMLServiceParityTests",
            dependencies: ["OPMLService", "StarterCatalog", "FeedFetching"],
            path: "Tests/OPMLServiceParityTests"
        ),
        // Apple platforms only (SwiftData).
        .testTarget(
            name: "SyncStoreOPMLTests",
            dependencies: ["SyncStoreOPML", "SyncStore", "OPMLService"],
            path: "Tests/SyncStoreOPMLTests"
        ),
    ]
)
