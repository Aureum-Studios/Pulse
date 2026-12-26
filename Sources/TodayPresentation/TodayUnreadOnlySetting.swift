import Foundation
import Observation

/// Today's unread-only setting (AUR-48 PQ1): "Show only unread" in Settings → Today. Stored on this
/// device (`UserDefaults`), not synced: `SyncStore.Settings` has no field for it, and Today is its
/// only reader. On by default, the composer's own default (`TodaySettings.includeRead == false`).
///
/// One owner: ``shared`` (the Settings row writes it, Today reads it), so two windows never disagree.
@MainActor
@Observable
public final class TodayUnreadOnlySetting {
  public static let key = "today.unreadOnly"
  public static let defaultValue = true

  /// The app's one instance, over `UserDefaults.standard`.
  public static let shared = TodayUnreadOnlySetting(defaults: .standard)

  @ObservationIgnored private let defaults: UserDefaults

  /// Show only unread stories on Today. Written through to `defaults` as it changes.
  public var unreadOnly: Bool {
    didSet { defaults.set(unreadOnly, forKey: Self.key) }
  }

  public init(defaults: UserDefaults) {
    self.defaults = defaults
    unreadOnly = defaults.object(forKey: Self.key) as? Bool ?? Self.defaultValue
  }

  /// Back to the default, as if never changed: restores the default (observers see it) and forgets
  /// the stored choice. Debug UI tests launch with the reset-settings argument for this.
  public func reset() {
    unreadOnly = Self.defaultValue
    defaults.removeObject(forKey: Self.key)
  }
}
