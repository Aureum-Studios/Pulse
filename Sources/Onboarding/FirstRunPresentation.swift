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

  /// Debug / UI tests only: run first-run onboarding again.
  public func reset() {
    defaults.removeObject(forKey: Self.key)
  }
}

/// Whether the host shows first-run onboarding (AUR-70).
///
/// `deciding → onboarding | dismissed`, `onboarding → dismissed`.
/// - A device that finished (or skipped) onboarding before starts `dismissed`; the gate isn't asked.
/// - Otherwise the host calls ``resolve(shouldShowOnboarding:)`` once with `OnboardingGate`; a skip
///   decision (the library already has feeds) also counts as done.
/// - Dismissal waits for the view: ``didAnnounce(_:)`` is called by `OnboardingView` right after
///   it posted a step's VoiceOver announcement. Only the `.finished` one ("You’re all set")
///   dismisses, so the host never removes the view in the same transaction that sets `.finished`.
@MainActor
@Observable
public final class FirstRunPresentation {
  public enum Phase: Sendable, Equatable {
    case deciding
    case onboarding
    case dismissed
  }

  public private(set) var phase: Phase
  /// The flow shown while `phase == .onboarding`.
  public let model: OnboardingModel

  @ObservationIgnored private let store: any FirstRunCompletionStoring
  @ObservationIgnored private var isResolving = false

  public init(store: any FirstRunCompletionStoring, model: OnboardingModel = OnboardingModel()) {
    self.store = store
    self.model = model
    self.phase = store.isCompleted ? .dismissed : .deciding
  }

  /// Asks the gate once (`true` = show onboarding). Ignored unless deciding.
  public func resolve(shouldShowOnboarding: () async -> Bool) async {
    guard phase == .deciding, !isResolving else { return }
    isResolving = true
    let show = await shouldShowOnboarding()
    guard phase == .deciding else { return }
    if show {
      phase = .onboarding
    } else {
      store.markCompleted()
      phase = .dismissed
    }
  }

  /// Called by the view after posting the announcement for `step`.
  public func didAnnounce(_ step: OnboardingStep) {
    guard phase == .onboarding, step == .finished, model.step == .finished else { return }
    store.markCompleted()
    phase = .dismissed
  }
}
