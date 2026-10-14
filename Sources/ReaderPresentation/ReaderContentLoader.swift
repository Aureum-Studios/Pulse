import Foundation
import Observation

/// Drives the reader body: cached content shows at once; a reference-only item is re-fetched with a
/// loading state and falls back to the reference + Open Original when the content can't be had.
@MainActor
@Observable
public final class ReaderContentLoader {
  public private(set) var state: ReaderContentState = .idle

  private let refetcher: any ReaderContentRefetching
  private var current: ReaderItemReference?
  /// Bumped on every open so a slow re-fetch for a previous item can't overwrite the current one.
  private var generation = 0
  /// The current item's last non-loading state: what a cancelled re-fetch goes back to.
  private var settled: ReaderContentState = .idle

  public init(refetcher: any ReaderContentRefetching) {
    self.refetcher = refetcher
  }

  /// - Parameter cachedContent: The item's stored content, `nil` for a reference-only item.
  public func open(_ reference: ReaderItemReference, cachedContent: ReaderContent?) async {
    generation += 1
    current = reference
    if let cachedContent, Self.isReadable(cachedContent, for: reference) {
      settle(.content(cachedContent))
      return
    }
    // A new item has shown nothing yet: a cancelled re-fetch goes back to `.idle`.
    settled = .idle
    await refetch(reference, generation: generation)
  }

  /// Re-fetch the current item again (e.g. after a failure).
  public func retry() async {
    guard let current else { return }
    generation += 1
    // A cancelled retry brings back the last settled state (e.g. the fallback with Retry), never
    // `.loading`: a retry issued while the first load is in flight would otherwise restore it.
    await refetch(current, generation: generation)
  }

  private func refetch(
    _ reference: ReaderItemReference, generation token: Int
  ) async {
    guard reference.feedURL != nil else {
      settle(.fallback(ReaderFallback(reason: .notInFeed, reference: reference)))
      return
    }
    state = .loading(reference)
    let next: ReaderContentState
    do {
      if let content = try await refetcher.refetchContent(for: reference), Self.isReadable(content, for: reference) {
        next = .content(content)
      } else {
        next = .fallback(ReaderFallback(reason: .notInFeed, reference: reference))
      }
    } catch {
      // Includes a bare `CancellationError` from the refetcher while the caller is still running.
      next = .fallback(ReaderFallback(reason: .fetchFailed, reference: reference))
    }
    // Superseded by a newer open/retry: that one owns the state.
    guard token == generation else { return }
    // The caller (e.g. SwiftUI `.task`) was cancelled: not a failure, and never left on `.loading`.
    if Task.isCancelled {
      state = settled
      return
    }
    settle(next)
  }

  private func settle(_ newState: ReaderContentState) {
    state = newState
    settled = newState
  }

  /// Text or a surviving image once sanitized against the item link (the reader's base URL).
  static func isReadable(_ content: ReaderContent, for reference: ReaderItemReference) -> Bool {
    HTMLSanitizer.hasReadableContent(content.html, baseURL: reference.link)
  }
}
