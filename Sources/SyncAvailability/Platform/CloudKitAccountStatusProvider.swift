#if canImport(CloudKit)
import CloudKit
import Foundation

/// `CloudAccountStatusProviding` backed by CloudKit. Apple platforms only.
public struct CloudKitAccountStatusProvider: CloudAccountStatusProviding {
  private let containerIdentifier: String?

  /// - Parameter containerIdentifier: e.g. "iCloud.studios.aureum.pulse"; `nil` uses the
  ///   default container from the app's entitlements.
  public init(containerIdentifier: String? = nil) {
    self.containerIdentifier = containerIdentifier
  }

  public func accountStatus() async -> CloudAccountStatus {
    let container = containerIdentifier.map { CKContainer(identifier: $0) } ?? CKContainer.default()
    let status: CKAccountStatus
    do {
      status = try await container.accountStatus()
    } catch {
      return .couldNotDetermine
    }
    switch status {
    case .available:
      let accountID = try? await container.userRecordID().recordName
      return .available(accountID: accountID)
    case .noAccount:
      return .noAccount
    case .restricted:
      return .restricted
    case .temporarilyUnavailable:
      return .temporarilyUnavailable
    case .couldNotDetermine:
      return .couldNotDetermine
    @unknown default:
      return .couldNotDetermine
    }
  }

  /// Fires on every `CKAccountChanged` notification (sign-in, sign-out, account switch).
  public static func accountChanges() -> AsyncStream<Void> {
    AsyncStream { continuation in
      let task = Task {
        for await _ in NotificationCenter.default.notifications(named: .CKAccountChanged) {
          continuation.yield()
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}

extension SyncFailureKind {
  /// Maps CloudKit failures; `nil` when `error` is not a `CKError`.
  init?(cloudKitError error: any Error) {
    guard let ckError = error as? CKError else { return nil }
    switch ckError.code {
    case .networkUnavailable, .networkFailure:
      self = .networkUnavailable
    case .notAuthenticated, .accountTemporarilyUnavailable:
      self = .accountUnavailable
    case .partialFailure:
      // Classify by the first per-item error (all items usually fail for the same reason).
      if let first = ckError.partialErrorsByItemID?.values.first {
        self = SyncFailureKind(cloudKitError: first) ?? .other(String(describing: ckError.code))
      } else {
        self = .other(String(describing: ckError.code))
      }
    default:
      self = .other(String(describing: ckError.code))
    }
  }
}
#endif
