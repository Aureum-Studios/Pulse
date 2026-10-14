import Foundation

/// Counting semaphore with cancellation-aware waits. One instance bounds *every* fetch the
/// coordinator starts (batches and Retry Now alike).
final class FetchSlots: @unchecked Sendable {
  private let lock = NSLock()
  private var available: Int
  private var waiters: [(UUID, CheckedContinuation<Bool, Never>)] = []
  /// Callers between "started acquiring" and "queued"; only these can be cancelled early,
  /// so a late cancel (slot already granted) leaves nothing behind.
  private var arriving: Set<UUID> = []
  private var cancelledWhileArriving: Set<UUID> = []

  init(_ count: Int) { available = max(1, count) }

  /// Test introspection: callers queued for a slot.
  var waitingCount: Int { lock.withLock { waiters.count } }

  /// `false` if cancelled before a slot was granted (no slot is held then).
  func acquire() async -> Bool {
    let id = UUID()
    lock.withLock { _ = arriving.insert(id) }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
        let immediate: Bool? = lock.withLock {
          arriving.remove(id)
          if cancelledWhileArriving.remove(id) != nil { return false }
          if available > 0 { available -= 1; return true }
          waiters.append((id, c))
          return nil
        }
        if let immediate { c.resume(returning: immediate) }
      }
    } onCancel: {
      let c: CheckedContinuation<Bool, Never>? = lock.withLock {
        if let i = waiters.firstIndex(where: { $0.0 == id }) { return waiters.remove(at: i).1 }
        if arriving.contains(id) { cancelledWhileArriving.insert(id) }
        return nil
      }
      c?.resume(returning: false)
    }
  }

  func release() {
    let next: CheckedContinuation<Bool, Never>? = lock.withLock {
      if waiters.isEmpty { available += 1; return nil }
      return waiters.removeFirst().1
    }
    next?.resume(returning: true)
  }
}
