import SyncAvailability

/// Settings → iCloud: one non-blocking status line (spec: "When iCloud is unavailable… shows a
/// non-blocking status in Settings"). Text comes from ``SyncStatusSummary/Message``, the one
/// source of sync copy.
public struct ICloudStatusRow: Equatable, Sendable {
  public let message: SyncStatusSummary.Message
  public let severity: SyncStatusSummary.Severity
  public let pendingChangeCount: Int

  public init(message: SyncStatusSummary.Message, severity: SyncStatusSummary.Severity, pendingChangeCount: Int) {
    self.message = message
    self.severity = severity
    self.pendingChangeCount = pendingChangeCount
  }

  public init(_ summary: SyncStatusSummary) {
    self.init(message: summary.message, severity: summary.severity, pendingChangeCount: summary.pendingChangeCount)
  }

  public var text: String { message.defaultText }

  public var systemImage: String {
    if message == .checking || message == .syncing { return "arrow.triangle.2.circlepath.icloud" }
    return switch severity {
    case .normal: "checkmark.icloud"
    case .info: "icloud.slash"
    case .warning: "exclamationmark.icloud"
    }
  }

  public var pendingText: String? {
    pendingChangeCount > 0 ? SettingsCopy.pendingChanges(pendingChangeCount) : nil
  }
}
