import Foundation

/// What a disabled session switches to once its problem is fixed (AUR-76): an engine stamping with
/// the now-persisted device ID and the real account source, replacing the inert placeholders.
public struct RecoveredSyncSession {
  public let engine: any SyncRoundRunning
  public let accountStatusProvider: any CloudAccountStatusProviding

  public init(engine: any SyncRoundRunning, accountStatusProvider: any CloudAccountStatusProviding) {
    self.engine = engine
    self.accountStatusProvider = accountStatusProvider
  }
}
