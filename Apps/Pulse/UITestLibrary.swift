#if DEBUG
import FeedFetching
import FeedHealth
import Foundation
import SwiftData
import RefreshCoordinator
import SyncStore

/// UI-test library (AUR-49, Debug only): `-PulseUITestLibrary following` opens an in-memory store
/// seeded with a known Following library, and refresh runs offline, so the Following journey sees
/// the same feeds, folders and unread counts on every run. The library store is in memory, and
/// sync runs in an isolated `SyncEnvironment` (`SyncComposition.environment()`): a fixed account
/// status and a scratch directory, so the real iCloud account, device ID and
/// `Application Support/Sync` are never touched. Other device-local settings (`UserDefaults`, such
/// as the Following sort) are the simulator's own.
enum UITestLibrary {
  static let argument = "-PulseUITestLibrary"

  /// The fixture named after the argument, if any.
  static var requested: String? {
    let arguments = ProcessInfo.processInfo.arguments
    guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
  }

  static var isActive: Bool { requested == "following" }

  /// Seeded store for the Following journey, or `nil` to open the real one.
  @MainActor static func makeContainer() throws -> ModelContainer? {
    guard isActive else { return nil }
    // Every run starts sorted by name.
    UserDefaults.standard.removeObject(forKey: FollowingScreen.sortKey)
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    try seedFollowing(container.mainContext)
    return container
  }

  /// Every request fails as if offline: the launch refresh never reaches the network.
  struct OfflineTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> HTTPTransportResponse {
      throw URLError(.notConnectedToInternet)
    }
  }

  /// `failing` has failed often enough to be flagged (story 20).
  static func seedHealth(_ store: some RefreshHealthStoring) {
    guard isActive else { return }
    let tracker = FeedHealthTracker()
    var health = FeedHealth()
    for _ in 0..<tracker.policy.bannerThreshold {
      tracker.recordFailure(&health, .httpStatus(503), at: Date())
    }
    store.setHealth(health, for: failing)
  }

  // Feed ids mirror `FollowingJourneyTests.Feed`.
  static let alpha = "https://alpha.example/feed"
  static let beta = "https://beta.example/feed"
  static let gamma = "https://gamma.example/feed"
  /// Failing past the health threshold in the fixture.
  static let failing = gamma

  /// News: Beta. Tech: Alpha, Beta. No folder: Gamma.
  /// Unread: Alpha 2 of 3, Beta 1, Gamma 0 of 2.
  @MainActor private static func seedFollowing(_ context: ModelContext) throws {
    let now = Date()
    let news = Folder(id: "news", name: "News", sortOrder: 0)
    let tech = Folder(id: "tech", name: "Tech", sortOrder: 1)
    let alpha = Feed(normalizedURL: alpha, title: "Alpha Daily", siteURL: "https://alpha.example/",
                     lastSuccessfulFetch: now.addingTimeInterval(-600))
    let beta = Feed(normalizedURL: beta, title: "Beta News", siteURL: "https://beta.example/",
                    lastSuccessfulFetch: now.addingTimeInterval(-3600))
    let gamma = Feed(normalizedURL: gamma, title: "Gamma Notes", siteURL: "https://gamma.example/")
    for model in [news, tech] { context.insert(model) }
    for feed in [alpha, beta, gamma] { context.insert(feed) }
    news.feeds.append(beta)
    tech.feeds.append(contentsOf: [alpha, beta])

    func item(_ feed: Feed, _ id: String, _ title: String, hoursAgo: Double, read: Bool = false) {
      let date = now.addingTimeInterval(-hoursAgo * 3600)
      context.insert(Item(id: "\(feed.normalizedURL)#\(id)", title: title, link: "https://example.com/\(id)",
                          published: date, firstSeenAt: date, feed: feed))
      if read { context.insert(ItemState(itemID: "\(feed.normalizedURL)#\(id)", isRead: true, readChangedAt: now)) }
    }
    item(alpha, "a1", "Alpha One", hoursAgo: 3, read: true)
    item(alpha, "a2", "Alpha Two", hoursAgo: 2)
    item(alpha, "a3", "Alpha Three", hoursAgo: 1)
    item(beta, "b1", "Beta One", hoursAgo: 5)
    item(gamma, "g1", "Gamma One", hoursAgo: 30, read: true)
    item(gamma, "g2", "Gamma Two", hoursAgo: 20, read: true)
    try context.save()
  }
}
#endif
