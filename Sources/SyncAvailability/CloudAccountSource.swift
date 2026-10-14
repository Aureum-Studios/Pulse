import Foundation

/// Where the app gets the iCloud account status from (AUR-69).
///
/// `CKContainer` traps at runtime when the app lacks the iCloud/CloudKit entitlement, so the
/// composition root must only use ``CloudKitAccountStatusProvider`` when the build declares that
/// entitlement. Without it the app runs local-only: the status is fixed at `.couldNotDetermine`,
/// so no sync round ever runs and the user isn't told to sign in to an iCloud the build can't use.
public enum CloudAccountSource: Sendable, Equatable {
  /// Ask CloudKit (requires the entitlement).
  case cloudKit
  /// Report this status without touching CloudKit.
  case fixed(CloudAccountStatus)

  /// Launch argument that forces a status, e.g. `-PulseForceCloudAccountStatus noAccount` to show
  /// the local-only notice in the simulator. Values: `noAccount`, `restricted`,
  /// `temporarilyUnavailable`, `couldNotDetermine`; anything else is ignored. Apps should honour
  /// it only in debug builds.
  public static let forceStatusArgument = "-PulseForceCloudAccountStatus"

  public static func resolve(cloudKitEntitled: Bool, arguments: [String]) -> CloudAccountSource {
    if let forced = forcedStatus(in: arguments) { return .fixed(forced) }
    return cloudKitEntitled ? .cloudKit : .fixed(.couldNotDetermine)
  }

  private static func forcedStatus(in arguments: [String]) -> CloudAccountStatus? {
    guard let index = arguments.firstIndex(of: forceStatusArgument), index + 1 < arguments.count else {
      return nil
    }
    switch arguments[index + 1] {
    case "noAccount": return .noAccount
    case "restricted": return .restricted
    case "temporarilyUnavailable": return .temporarilyUnavailable
    case "couldNotDetermine": return .couldNotDetermine
    default: return nil
    }
  }
}

/// Reports one fixed status. Used when CloudKit is unavailable to the build or a status is forced.
public struct FixedCloudAccountStatusProvider: CloudAccountStatusProviding {
  public let status: CloudAccountStatus

  public init(_ status: CloudAccountStatus) {
    self.status = status
  }

  public func accountStatus() async -> CloudAccountStatus {
    status
  }
}
