import Foundation
import Observation

/// First-run copy (AUR-42). Each string has a stable `onboarding.*` key looked up in
/// `Bundle.main`, so the **app's** string catalog owns the translations; the English value is
/// the fallback. (A package `Localizable.xcstrings` with `bundle: .module` isn't used because
/// SwiftPM on Linux doesn't compile `.xcstrings`, and Linux `String(localized:)` has no
/// `defaultValue:`; `NSLocalizedString` works on both platforms.)
public enum OnboardingCopy {
  public static var welcomeTitle: String {
    NSLocalizedString("onboarding.welcome.title", value: "Welcome to Pulse", comment: "First-run welcome title")
  }

  public static var welcomeBody: String {
    NSLocalizedString(
      "onboarding.welcome.body",
      value: "Pulse turns the sites and feeds you follow into a magazine for your feeds: a calm, readable front page that updates itself.",
      comment: "First-run welcome explanation"
    )
  }

  /// Sync uses the user's own iCloud; there is no Pulse or third-party account.
  public static var syncMessage: String {
    NSLocalizedString(
      "onboarding.sync.message",
      value: "Your subscriptions sync across your devices with iCloud. No account to create, no sign-in.",
      comment: "First-run note: sync is iCloud, no third-party account"
    )
  }

  public static var loadingTitle: String {
    NSLocalizedString("onboarding.loading.title", value: "Loading your first feeds…", comment: "Shown while first feeds load")
  }

  /// Determinate progress label: feeds tried so far of the total (matches the bar).
  public static func loadingProgress(attempted: Int, total: Int) -> String {
    String(
      format: NSLocalizedString(
        "onboarding.loading.progress",
        value: "%1$lld of %2$lld feeds",
        comment: "Progress: feeds tried so far of total"
      ),
      attempted, total
    )
  }

  /// Progress label with a failure count, as one format so locales can reorder it.
  public static func loadingProgress(attempted: Int, total: Int, failed: Int) -> String {
    String(
      format: NSLocalizedString(
        "onboarding.loading.progressWithFailures",
        value: "%1$lld of %2$lld feeds · %3$lld couldn’t be added",
        comment: "Progress: feeds tried of total, and how many failed so far"
      ),
      attempted, total, failed
    )
  }

  /// Announced when onboarding finishes (load done or skipped).
  public static var finishedAnnouncement: String {
    NSLocalizedString("onboarding.finished.announcement", value: "You’re all set", comment: "VoiceOver: onboarding finished")
  }

  /// VoiceOver announcement for entering `step`, or nil for none.
  /// The view posts this on every step change, so completion is announced from `.finished` /
  /// `.allFailed` even when the final loading tick is never rendered (it's written right before
  /// `complete()` with no suspension in between).
  public static func announcement(for step: OnboardingStep) -> String? {
    switch step {
    case .welcome: nil
    case .loading(let progress): progress.shouldAnnounce ? (progress.detail ?? loadingTitle) : nil
    case .allFailed: allFailedTitle
    case .finished: finishedAnnouncement
    }
  }

  public static var allFailedTitle: String {
    NSLocalizedString("onboarding.allFailed.title", value: "Couldn’t load any feeds", comment: "Every first feed failed")
  }

  public static var allFailedBody: String {
    NSLocalizedString(
      "onboarding.allFailed.body",
      value: "Check your connection or the address, then try again. You can also skip and add feeds later.",
      comment: "Explanation when every first feed failed"
    )
  }

  public static var retryTitle: String {
    NSLocalizedString("onboarding.retry", value: "Try again", comment: "Retry after all first feeds failed")
  }
}

/// How the first-run screen weighs each way in.
public enum OnboardingProminence: Sendable, Equatable {
  /// Full-size, equally weighted tiles.
  case primary
  /// Always visible, lighter style.
  case secondary
}

/// The ways to start. Order is display order.
public enum OnboardingChoice: String, CaseIterable, Sendable, Equatable {
  case starter
  case importOPML
  case pasteURL
  case skip

  /// Starter categories and OPML import are equally prominent; Paste URL and Skip stay visible.
  public var prominence: OnboardingProminence {
    switch self {
    case .starter, .importOPML: .primary
    case .pasteURL, .skip: .secondary
    }
  }

  public var title: String {
    switch self {
    case .starter: NSLocalizedString("onboarding.choice.starter", value: "Pick starter topics", comment: "Choice")
    case .importOPML: NSLocalizedString("onboarding.choice.opml", value: "Import OPML", comment: "Choice")
    case .pasteURL: NSLocalizedString("onboarding.choice.pasteURL", value: "Paste a URL", comment: "Choice")
    case .skip: NSLocalizedString("onboarding.choice.skip", value: "Skip for now", comment: "Choice")
    }
  }

  /// SF Symbol for the tile/button.
  public var symbol: String {
    switch self {
    case .starter: "square.grid.2x2"
    case .importOPML: "square.and.arrow.down"
    case .pasteURL: "link"
    case .skip: "arrow.right"
    }
  }
}

/// Progress of the first feed load. `total == nil` means indeterminate (one opaque task such as
/// an OPML import or a pasted URL).
public struct FirstFeedsProgress: Sendable, Equatable {
  /// Feeds (or tasks) tried so far, whether they succeeded or not.
  public let attempted: Int
  /// Of those, how many succeeded.
  public let succeeded: Int
  public let total: Int?

  public init(attempted: Int, succeeded: Int, total: Int?) {
    self.attempted = attempted
    self.succeeded = succeeded
    self.total = total
  }

  public var failed: Int { attempted - succeeded }

  /// Label / accessibility text for determinate progress; nil when indeterminate.
  public var detail: String? {
    guard let total else { return nil }
    return failed > 0
      ? OnboardingCopy.loadingProgress(attempted: attempted, total: total, failed: failed)
      : OnboardingCopy.loadingProgress(attempted: attempted, total: total)
  }

  /// Whether a loading tick is announced: start (0 % n == 0), every `announceEvery` feeds, and
  /// the last tick if it renders. Completion itself is announced from `.finished` / `.allFailed`
  /// (see `OnboardingCopy.announcement(for:)`). Indeterminate progress is announced once.
  public var shouldAnnounce: Bool {
    guard let total else { return true }
    return attempted == total || attempted % Self.announceEvery == 0
  }

  static let announceEvery = 5

  /// Share attempted, 0...1; nil when indeterminate. An empty load is 0, never "done".
  public var fraction: Double? {
    guard let total else { return nil }
    return total == 0 ? 0 : Double(attempted) / Double(total)
  }
}

public enum OnboardingStep: Sendable, Equatable {
  case welcome
  case loading(FirstFeedsProgress)
  /// Every attempt failed: explain and offer retry (back to welcome) or skip.
  case allFailed(FirstFeedsProgress)
  case finished
}

/// First-run state machine:
/// `welcome → loading → finished | allFailed`, `allFailed → welcome (retry) | finished (skip)`,
/// `welcome → finished (skip)`, `loading → finished (skip)`, and cancellation returns
/// `loading → welcome`. After a skip while loading, the request in flight finishes in the
/// background (a feed it adds stays) and its outcome, failure or cancellation, is ignored.
/// Loads start only from `welcome`, so a double tap or a second way in is ignored while one runs.
/// Subscribing/importing are injected (FeedFetching `subscribe`, `OPMLService.importOPML`).
@MainActor
@Observable
public final class OnboardingModel {
  public private(set) var step: OnboardingStep = .welcome
  /// Final progress of the last load: when it completed, or when Skip ended it early (nil after
  /// retry or cancel).
  public private(set) var lastProgress: FirstFeedsProgress?

  /// Failures in the current or last completed load.
  public var failedCount: Int {
    switch step {
    case .loading(let progress), .allFailed(let progress): progress.failed
    case .welcome: 0
    case .finished: lastProgress?.failed ?? 0
    }
  }

  public init() {}

  /// Allowed from `welcome`, `loading` and `allFailed`. Skipping a load finishes at once: the
  /// request in flight completes in the background (a feed it adds stays), nothing after it runs.
  public func skip() {
    switch step {
    case .welcome, .allFailed: step = .finished
    case .loading(let progress):
      lastProgress = progress
      step = .finished
    case .finished: break
    }
  }

  /// From `allFailed` back to `welcome` to choose again.
  public func retry() {
    guard case .allFailed = step else { return }
    lastProgress = nil
    step = .welcome
  }

  /// Subscribes each URL in order (e.g. `StarterCatalogSelection.feedsToSubscribe`) with
  /// determinate progress. Returns false (and does nothing) unless on `welcome` with ≥1 URL.
  @discardableResult
  public func loadFirstFeeds(
    _ urls: [URL],
    subscribe: (URL) async throws -> Void
  ) async -> Bool {
    guard step == .welcome, !urls.isEmpty else { return false }
    var progress = FirstFeedsProgress(attempted: 0, succeeded: 0, total: urls.count)
    step = .loading(progress)
    for url in urls {
      if Task.isCancelled { return cancelLoad() }
      do {
        try await subscribe(url)
        progress = FirstFeedsProgress(attempted: progress.attempted + 1, succeeded: progress.succeeded + 1, total: urls.count)
      } catch is CancellationError {
        return cancelLoad()
      } catch {
        progress = FirstFeedsProgress(attempted: progress.attempted + 1, succeeded: progress.succeeded, total: urls.count)
      }
      guard isLoading else { return true }  // skipped meanwhile
      if Task.isCancelled { return cancelLoad() }
      step = .loading(progress)
    }
    complete(progress)
    return true
  }

  /// Runs one opaque first-load task (OPML import, pasted URL) with indeterminate progress.
  /// Returns false (and does nothing) unless on `welcome`.
  @discardableResult
  public func runFirstLoad(_ work: () async throws -> Void) async -> Bool {
    guard step == .welcome else { return false }
    step = .loading(FirstFeedsProgress(attempted: 0, succeeded: 0, total: nil))
    let progress: FirstFeedsProgress
    do {
      try await work()
      progress = FirstFeedsProgress(attempted: 1, succeeded: 1, total: nil)
    } catch is CancellationError {
      return cancelLoad()
    } catch {
      progress = FirstFeedsProgress(attempted: 1, succeeded: 0, total: nil)
    }
    guard isLoading else { return true }  // skipped meanwhile
    if Task.isCancelled { return cancelLoad() }
    complete(progress)
    return true
  }

  private func complete(_ progress: FirstFeedsProgress) {
    lastProgress = progress
    step = progress.succeeded == 0 ? .allFailed(progress) : .finished
  }

  /// Cancellation (Task cancelled, picker/import cancelled) is "go back", not failure.
  /// `lastProgress` is already nil here: loads start only from `welcome`, and every way into
  /// `welcome` (init, retry, cancel) leaves it nil.
  /// If cancellation lands after the last subscribe succeeded, those feeds stay subscribed; a
  /// retry re-subscribes them, which is safe because subscribe de-duplicates by feed identity.
  private func cancelLoad() -> Bool {
    if isLoading { step = .welcome }  // a skip already finished the flow
    return true
  }

  private var isLoading: Bool {
    if case .loading = step { return true }
    return false
  }
}
