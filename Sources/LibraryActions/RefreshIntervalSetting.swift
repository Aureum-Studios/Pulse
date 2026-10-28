import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore

/// Settings → Refresh over the synced Settings row (`refreshIntervalSeconds`), so the choice
/// follows the user to their other devices. The schedulers (BG task, macOS background activity,
/// window timer) read a per-device UserDefaults mirror under `key`, which this keeps current.
@MainActor
public final class RefreshIntervalSetting {
  private let context: ModelContext
  private let defaults: UserDefaults
  private let key: String

  public init(context: ModelContext, defaults: UserDefaults, key: String) {
    self.context = context
    self.defaults = defaults
    self.key = key
  }

  /// The synced interval. Until a Settings row exists, this device's own choice (made before
  /// the interval synced), else hourly.
  public var interval: RefreshInterval {
    if let seconds = syncedSeconds { return RefreshInterval(storedSeconds: seconds) }
    return mirrored ?? RefreshInterval(storedSeconds: Settings.defaultRefreshIntervalSeconds)
  }

  private var syncedSeconds: Int? {
    (try? SyncStoreSchema.existingSettings(in: context))??.refreshIntervalSeconds
  }

  private var mirrored: RefreshInterval? {
    defaults.string(forKey: key).flatMap(RefreshInterval.init(rawValue:))
  }

  /// The user picked `interval` on this device: save it for sync, then update the mirror.
  public func choose(_ interval: RefreshInterval) throws {
    do {
      try SyncStoreSchema.settings(in: context).refreshIntervalSeconds = interval.storedSeconds
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    defaults.set(interval.rawValue, forKey: key)
  }

  /// Copies the synced interval (possibly changed on another device) to the device mirror.
  /// Returns the new interval when the mirror changed, so the caller reschedules; nil otherwise
  /// (including when nothing is synced yet, which keeps this device's own choice).
  @discardableResult
  public func mirrorSyncedInterval() -> RefreshInterval? {
    guard let seconds = syncedSeconds else { return nil }
    let synced = RefreshInterval(storedSeconds: seconds)
    guard mirrored != synced else { return nil }
    defaults.set(synced.rawValue, forKey: key)
    return synced
  }
}
