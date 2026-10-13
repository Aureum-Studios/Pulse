import Foundation
import SwiftData

@Model
public final class Feed {
  /// Stable identity = normalized feed URL string.
  @Attribute(.unique) public var normalizedURL: String
  public var title: String?
  public var customTitle: String?
  public var siteURL: String?
  public var iconURL: String?
  public var formatRaw: String
  public var etag: String?
  public var lastModified: String?
  public var lastSuccessfulFetch: Date?
  public var healthRaw: String
  /// Per-feed mark-all-read watermark ("read before T"). This is a compact watermark, never
  /// per-item ``ItemState`` rows. It covers every item in this feed whose coverage date is
  /// `<= T`; the coverage date is clamped to the item's local `firstSeenAt`, so everything
  /// present when T was taken is covered. Rules are in ``ReadState``.
  ///
  /// **Grow-only.** After init, the only writer is ``advanceMarkAllRead(to:)``, which takes
  /// `max(existing, new)`. That protects only writes made through this API. Sync (AUR-22/27)
  /// **must** merge a remote value by calling ``advanceMarkAllRead(to:)`` (a max-register),
  /// **not** with per-field last-writer-wins. An LWW merge could move T backward and silently
  /// un-read items.
  public private(set) var markAllReadBefore: Date?

  @Relationship(inverse: \Folder.feeds)
  public var folders: [Folder]

  @Relationship(deleteRule: .cascade, inverse: \Item.feed)
  public var items: [Item]

  public var format: StoredFeedFormat {
    get { StoredFeedFormat(rawValue: formatRaw) ?? .rss }
    set { formatRaw = newValue.rawValue }
  }

  public var health: FeedHealthState {
    get { FeedHealthState(rawValue: healthRaw) ?? .healthy }
    set { healthRaw = newValue.rawValue }
  }

  /// - Parameter markAllReadBefore: Initial watermark, used only for hydration and tests. After
  ///   init, change it only through ``advanceMarkAllRead(to:)``.
  public init(
    normalizedURL: String,
    title: String? = nil,
    customTitle: String? = nil,
    siteURL: String? = nil,
    iconURL: String? = nil,
    format: StoredFeedFormat = .rss,
    etag: String? = nil,
    lastModified: String? = nil,
    lastSuccessfulFetch: Date? = nil,
    health: FeedHealthState = .healthy,
    markAllReadBefore: Date? = nil
  ) {
    self.normalizedURL = normalizedURL
    self.title = title
    self.customTitle = customTitle
    self.siteURL = siteURL
    self.iconURL = iconURL
    self.formatRaw = format.rawValue
    self.etag = etag
    self.lastModified = lastModified
    self.lastSuccessfulFetch = lastSuccessfulFetch
    self.healthRaw = health.rawValue
    self.markAllReadBefore = markAllReadBefore
    self.folders = []
    self.items = []
  }

  /// Mark all items in this feed read, or merge a synced watermark. The stored watermark becomes
  /// `max(existing, date)`, or `date` if none is stored yet. Returns the stored watermark.
  ///
  /// - Parameter date: The **action time**. For a user action, pass `.now`. When merging a synced
  ///   value, pass the remote watermark. This is not an item-date cutoff: it is also the time that
  ///   an explicit mark-unread's `readChangedAt` is compared against. Because the watermark is
  ///   forward-only, a future `date` (for example from a skewed clock) is permanent.
  @discardableResult
  public func advanceMarkAllRead(to date: Date) -> Date {
    let next = ReadState.advanced(markAllReadBefore, to: date)
    markAllReadBefore = next
    return next
  }

  /// **The one exception to forward-only** (AUR-68 B2): a watermark above `ceiling`
  /// (`MaxRegister.ceiling(now:)`) can't come from a correct clock, so it is replaced by `fallback`
  /// (the record's effective value for this device, at most `ceiling`). Heals a device whose clock was fast once it
  /// is corrected. Returns whether it reset.
  @discardableResult
  func resetImplausibleMarkAllRead(ceiling: Date, to fallback: Date?) -> Bool {
    guard let current = markAllReadBefore, current > ceiling else { return false }
    markAllReadBefore = fallback.map(ReadState.quantized)
    return true
  }
}
