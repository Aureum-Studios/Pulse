import Foundation

/// Model for the local-only-mode notice (AUR-45): sync can't run because iCloud is off, signed
/// out, or restricted, while Pulse keeps working fully on this device. Rendered by
/// `LocalOnlyNoticeBanner` in `SyncAvailabilityUI` (AUR-69). It is informational and never blocks the app.
///
/// The text comes from ``SyncStatusSummary/Message`` so the notice and the Settings
/// "iCloud Sync" row share one source of copy. Only the persistent iCloud conditions in
/// ``messages`` produce a notice; transient ones (offline, temporarily unavailable, couldn't
/// determine) are left to the Settings row because sync resumes on its own.
public struct LocalOnlyModeNotice: Sendable, Equatable {
  /// The subset of status messages that put the app in local-only mode, including a session the
  /// host disabled sync for (AUR-69). `.localStoreUnavailable` isn't one: nothing produces it
  /// since AUR-72.
  public static let messages: Set<SyncStatusSummary.Message> = [
    .neverSignedIn, .signedOut, .restricted, .deviceIdentityUnavailable,
  ]

  public let message: SyncStatusSummary.Message

  /// Always `false`: local-only mode never blocks using the app.
  public var isBlocking: Bool { false }

  /// Development-language (English) copy, shared with the Settings row.
  public var text: String { message.defaultText }

  /// Title of the notice's Try Again button (``SyncAvailabilityController/retryDisabledSync()``),
  /// or `nil` when the user fixes the cause outside Pulse (iCloud settings). AUR-76.
  public var retryTitle: String? {
    message == .deviceIdentityUnavailable ? "Try Again" : nil
  }

  /// `nil` unless `message` is one of ``messages``.
  public init?(message: SyncStatusSummary.Message) {
    guard Self.messages.contains(message) else { return nil }
    self.message = message
  }

  /// `nil` unless the summary's message is one of ``messages``.
  public init?(summary: SyncStatusSummary) {
    self.init(message: summary.message)
  }
}
