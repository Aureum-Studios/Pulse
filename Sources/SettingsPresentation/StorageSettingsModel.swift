import Observation

/// Where cached article content lives (the app wires SyncStore's `ContentRetention`).
@MainActor
public protocol CachedContentStoring: AnyObject {
  /// Approximate reclaimable bytes.
  func cachedContentBytes() async throws -> Int
  /// Drops cached content; never touches subscriptions or item state.
  func clearCachedContent() async throws
}

/// Settings → Storage (story 130): the cache size, and "Clear Cached Content" behind a
/// confirmation. The size updates as soon as a clear finishes.
@MainActor
@Observable
public final class StorageSettingsModel {
  public enum Size: Equatable, Sendable {
    case unknown
    case bytes(Int)
    case unavailable
  }

  public private(set) var size: Size = .unknown
  public private(set) var isConfirmingClear = false
  public private(set) var isClearing = false
  public private(set) var failureMessage: String?

  @ObservationIgnored private let cache: any CachedContentStoring
  @ObservationIgnored private let didClear: @MainActor () -> Void

  public init(cache: any CachedContentStoring, didClear: @escaping @MainActor () -> Void = {}) {
    self.cache = cache
    self.didClear = didClear
  }

  public var sizeText: String {
    switch size {
    case .unknown: SettingsCopy.cacheSizeCalculating
    case .bytes(let bytes): SettingsCopy.byteCount(bytes)
    case .unavailable: SettingsCopy.cacheSizeUnavailable
    }
  }

  public func reload() async {
    do {
      size = .bytes(try await cache.cachedContentBytes())
    } catch {
      size = .unavailable
    }
  }

  public func requestClear() {
    failureMessage = nil
    isConfirmingClear = true
  }

  public func cancelClear() {
    isConfirmingClear = false
  }

  /// Called by the dialog's destructive button. SwiftUI dismisses the dialog (`cancelClear`)
  /// before that button's work runs, so this doesn't require `isConfirmingClear`.
  public func confirmClear() async {
    guard !isClearing else { return }
    isConfirmingClear = false
    isClearing = true
    defer { isClearing = false }
    do {
      try await cache.clearCachedContent()
      didClear()
    } catch {
      failureMessage = SettingsCopy.clearCacheFailed
      return
    }
    await reload()
  }

  public func dismissFailure() {
    failureMessage = nil
  }
}
