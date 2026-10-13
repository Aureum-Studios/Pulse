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

  public init(refetcher: any ReaderContentRefetching) {
    self.refetcher = refetcher
  }

  /// - Parameter cachedContent: The item's stored content, `nil` for a reference-only item.
  public func open(_ reference: ReaderItemReference, cachedContent: ReaderContent?) async {
    generation += 1
    current = reference
    if let cachedContent, !cachedContent.isEmpty {
      state = .content(cachedContent)
      return
    }
    await refetch(reference, generation: generation)
  }

  /// Re-fetch the current item again (e.g. after a failure).
  public func retry() async {
    guard let current else { return }
    generation += 1
    await refetch(current, generation: generation)
  }

  private func refetch(_ reference: ReaderItemReference, generation token: Int) async {
    guard reference.feedURL != nil else {
      state = .fallback(ReaderFallback(reason: .notInFeed, reference: reference))
      return
    }
    state = .loading(reference)
    let next: ReaderContentState?
    do {
      if let content = try await refetcher.refetchContent(for: reference), !content.isEmpty {
        next = .content(content)
      } else {
        next = .fallback(ReaderFallback(reason: .notInFeed, reference: reference))
      }
    } catch is CancellationError {
      next = nil
    } catch {
      next = .fallback(ReaderFallback(reason: .fetchFailed, reference: reference))
    }
    // Superseded by a newer open/retry, or the caller (e.g. SwiftUI `.task`) was cancelled:
    // leave the state alone rather than report a cancellation as a failed fetch.
    guard token == generation, !Task.isCancelled, let next else { return }
    state = next
  }
}
