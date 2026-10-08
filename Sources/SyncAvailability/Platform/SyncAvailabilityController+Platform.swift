#if canImport(CloudKit) && canImport(Network)
import Foundation

extension SyncAvailabilityController {
  /// Wires `CKAccountChanged` and `NWPathMonitor` into the controller. Run from a long-lived
  /// task (e.g. `.task { await controller.monitorPlatformSignals() }` on the root view).
  public func monitorPlatformSignals() async {
    await monitor(
      accountChanges: CloudKitAccountStatusProvider.accountChanges(),
      reachability: NetworkReachability.updates()
    )
  }
}
#endif
