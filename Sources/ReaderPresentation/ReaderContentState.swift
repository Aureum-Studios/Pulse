import Foundation

/// User-facing reader copy for the re-fetch path (single source).
public enum ReaderFallbackCopy {
  public static let loading = "Loading the full article…"
  public static let notInFeed =
    "This article is no longer in its feed, so Pulse can only show the saved summary. Use Open Original to read it on the web."
  public static let notInFeedNoLink =
    "This article is no longer in its feed, so Pulse can only show the saved summary."
  public static let fetchFailed =
    "Pulse couldn't load the full article right now. Try again, or use Open Original to read it on the web."
  public static let fetchFailedNoLink =
    "Pulse couldn't load the full article right now. Try again later."
}

public struct ReaderFallback: Sendable, Equatable {
  public enum Reason: Sendable, Equatable {
    /// The feed was fetched but no longer carries this item (or the item has no feed).
    case notInFeed
    /// The re-fetch failed (offline, HTTP error, parse error). Retrying may help.
    case fetchFailed
  }

  public var reason: Reason
  /// Shown alongside the message: title + bounded summary.
  public var reference: ReaderItemReference
  /// The item link Open Original opens; `nil` when the item has no usable web link.
  public var openOriginalURL: URL?

  public init(reason: Reason, reference: ReaderItemReference) {
    self.reason = reason
    self.reference = reference
    self.openOriginalURL = OpenOriginal.webURL(reference.link)
  }

  public var message: String {
    switch (reason, openOriginalURL != nil) {
    case (.notInFeed, true): ReaderFallbackCopy.notInFeed
    case (.notInFeed, false): ReaderFallbackCopy.notInFeedNoLink
    case (.fetchFailed, true): ReaderFallbackCopy.fetchFailed
    case (.fetchFailed, false): ReaderFallbackCopy.fetchFailedNoLink
    }
  }

  public var canRetry: Bool { reason == .fetchFailed }
}

public enum ReaderContentState: Sendable, Equatable {
  case idle
  case content(ReaderContent)
  /// Re-fetching a reference-only item; show the reference with a loading indicator.
  case loading(ReaderItemReference)
  case fallback(ReaderFallback)

  public var fallback: ReaderFallback? {
    if case .fallback(let fallback) = self { fallback } else { nil }
  }

  public var loadingMessage: String? {
    if case .loading = self { ReaderFallbackCopy.loading } else { nil }
  }
}
