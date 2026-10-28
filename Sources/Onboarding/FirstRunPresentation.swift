import Foundation
import Observation

/// Remembers that first-run onboarding is done on this device (AUR-70), so a relaunch never asks
/// `OnboardingGate` again. Device-local on purpose: another device's first run doesn't count here,
/// but the gate skips onboarding there once sync confirms the library has feeds (AUR-43).
@MainActor
public protocol FirstRunCompletionStoring: AnyObject {
  var isCompleted: Bool { get }
  func markCompleted()
}

/// `UserDefaults`-backed completion flag.
@MainActor
public final class UserDefaultsFirstRunCompletionStore: FirstRunCompletionStoring {
  public static let key = "onboarding.firstRunCompleted"
  private let defaults: UserDefaults

  public init(defaults: UserDefaults) {
    self.defaults = defaults
  }

  public var isCompleted: Bool { defaults.bool(forKey: Self.key) }

  public func markCompleted() {
    defaults.set(true, forKey: Self.key)
  }

  #if DEBUG
    /// Debug builds only (UI tests, QA): run first-run onboarding again.
    public func reset() {
      defaults.removeObject(forKey: Self.key)
    }
  #endif
}

/// How first run ended on this launch (AUR-74, AUR-79).
public enum FirstRunEnding: Sendable, Equatable {
  /// Onboarding was shown and dismissed after "You’re all set".
  case onboardingDismissed
  /// The gate skipped onboarding: after a confirmed sync round the library already has feeds
  /// (synced, or local-only when the cloud is empty).
  case skippedForExistingLibrary
}

extension FirstRunEnding {
  /// Runs the action for this ending. Exhaustive on purpose: a new ending has to pick its rule.
  /// The app maps `.onboardingDismissed` to the dismissal rule (refresh if feeds were added or
  /// the library isn't empty) and `.skippedForExistingLibrary` to the skip rule (always refresh).
  @MainActor
  public func route(
    onboardingDismissed: @MainActor () async -> Void,
    skippedForExistingLibrary: @MainActor () async -> Void
  ) async {
    switch self {
    case .onboardingDismissed: await onboardingDismissed()
    case .skippedForExistingLibrary: await skippedForExistingLibrary()
    }
  }
}

/// Whether the host shows first-run onboarding (AUR-70).
///
/// `deciding → onboarding | dismissed`, `onboarding → dismissed`.
/// - A device that finished (or skipped) onboarding before starts `dismissed`; the gate isn't asked.
/// - Otherwise the host calls ``resolve(timeout:shouldShowOnboarding:)`` once per launch with
///   `OnboardingGate`; a skip decision (the library already has feeds) also counts as done. The
///   wait is capped at ``decisionTimeout``; past it onboarding shows, the same as any gate failure.
/// - Dismissal waits for the view: ``didAnnounce(_:)`` is called by `OnboardingView` right after
///   it posted a step's VoiceOver announcement. Only the `.finished` one ("You’re all set")
///   dismisses, so the host never removes the view in the same transaction that sets `.finished`.
/// - First run ends once: `onFinished` is called with `.onboardingDismissed` on that dismissal
///   (load done or the flow's Skip; AUR-74), or with `.skippedForExistingLibrary` when the gate's
///   answer skipped onboarding because the library already has feeds (AUR-79; not a timeout, not
///   a device that finished first run before). The app runs its one first-run refresh from it.
@MainActor
@Observable
public final class FirstRunPresentation {
  public enum Phase: Sendable, Equatable {
    case deciding
    case onboarding
    case dismissed
  }

  /// How long launch waits for the gate (one confirmed iCloud sync round) before showing
  /// onboarding anyway. Open question for Osniel: 10 s is a placeholder, not a product decision.
  public static let decisionTimeout: Duration = .seconds(10)

  public private(set) var phase: Phase
  /// The flow shown while `phase == .onboarding`.
  public let model: OnboardingModel

  @ObservationIgnored private let store: any FirstRunCompletionStoring
  @ObservationIgnored private let onFinished: @MainActor (FirstRunEnding) -> Void
  @ObservationIgnored private var isResolving = false

  public init(
    store: any FirstRunCompletionStoring,
    model: OnboardingModel = OnboardingModel(),
    onFinished: @escaping @MainActor (FirstRunEnding) -> Void = { _ in }
  ) {
    self.store = store
    self.model = model
    self.onFinished = onFinished
    self.phase = store.isCompleted ? .dismissed : .deciding
  }

  /// Asks the gate once (`true` = show onboarding) and returns as soon as the phase is decided:
  /// on the gate's answer, or after `timeout` with onboarding shown. A late answer is ignored.
  /// The gate keeps running past the timeout and is never cancelled: its sync round is shared,
  /// and cancelling the owner fails the round for every joiner. Ignored unless deciding and not
  /// already resolving.
  public func resolve(
    timeout: Duration = FirstRunPresentation.decisionTimeout,
    shouldShowOnboarding: @escaping @MainActor () async -> Bool
  ) async {
    guard phase == .deciding, !isResolving else { return }
    isResolving = true
    let (answers, answer) = AsyncStream<Bool>.makeStream()
    Task {
      answer.yield(await shouldShowOnboarding())
      answer.finish()
    }
    let timer = Task {
      try? await Task.sleep(for: timeout)
      if !Task.isCancelled { answer.yield(true) }
    }
    var show = true
    for await first in answers {
      show = first
      break
    }
    timer.cancel()
    decide(showOnboarding: show)
  }

  private func decide(showOnboarding show: Bool) {
    // Defence in depth: `resolve` already runs once per launch, while deciding.
    guard phase == .deciding else { return }
    if show {
      phase = .onboarding
    } else {
      store.markCompleted()
      phase = .dismissed
      onFinished(.skippedForExistingLibrary)
    }
  }

  /// Called by the view after posting the announcement for `step`.
  public func didAnnounce(_ step: OnboardingStep) {
    guard phase == .onboarding, step == .finished, model.step == .finished else { return }
    store.markCompleted()
    phase = .dismissed
    onFinished(.onboardingDismissed)
  }
}
