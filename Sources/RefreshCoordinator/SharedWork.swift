import Foundation

/// One unit of async work that several callers can await. Ref-counted: the work is cancelled
/// only when *every* waiter has cancelled (review B2), so an automatic owner going away (BG task
/// expiry, window closed) never cancels work a pull-to-refresh or Retry Now joined. A cancelled
/// waiter returns `nil` immediately instead of waiting for the work to drain.
final class SharedWork<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var task: Task<Void, Never>?
  private var result: Value?
  private var waiters: [UUID: CheckedContinuation<Value?, Never>] = [:]
  private var leftEarly: Set<UUID> = []
  private var cancelled = false

  init(_ operation: @escaping @Sendable () async -> Value) {
    let task = Task { [weak self] in
      let value = await operation()
      self?.finish(value)
    }
    lock.withLock { self.task = task }
  }

  /// True once every waiter left and the work was cancelled; don't join it any more.
  var isCancelled: Bool { lock.withLock { cancelled } }
  var isFinished: Bool { lock.withLock { result != nil } }

  /// Awaits the shared value; `nil` if this caller was cancelled first.
  func value() async -> Value? {
    let id = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (c: CheckedContinuation<Value?, Never>) in
        let (resumeWith, cancelTask): (Value??, Task<Void, Never>?) = lock.withLock {
          if let result { return (.some(result), nil) }
          if leftEarly.remove(id) != nil {
            // Cancelled before registering: leave now, and cancel if nobody else waits.
            guard waiters.isEmpty else { return (.some(nil), nil) }
            cancelled = true
            return (.some(nil), task)
          }
          waiters[id] = c
          return (nil, nil)
        }
        cancelTask?.cancel()
        if let resumeWith { c.resume(returning: resumeWith) }
      }
    } onCancel: {
      leave(id)
    }
  }

  private func leave(_ id: UUID) {
    let (continuation, cancelTask): (CheckedContinuation<Value?, Never>?, Task<Void, Never>?) =
      lock.withLock {
        guard result == nil else { return (nil, nil) }
        guard let c = waiters.removeValue(forKey: id) else {
          leftEarly.insert(id)  // onCancel ran before the waiter registered
          return (nil, nil)
        }
        if waiters.isEmpty {
          cancelled = true
          return (c, task)
        }
        return (c, nil)
      }
    continuation?.resume(returning: nil)
    cancelTask?.cancel()
  }

  private func finish(_ value: Value) {
    let pending = lock.withLock {
      result = value
      defer { waiters = [:] }
      return Array(waiters.values)
    }
    pending.forEach { $0.resume(returning: value) }
  }
}

/// Counting semaphore with cancellation-aware waits. One instance bounds *every* fetch the
/// coordinator starts (batches and Retry Now alike).
final class FetchSlots: @unchecked Sendable {
  private let lock = NSLock()
  private var available: Int
  private var waiters: [(UUID, CheckedContinuation<Bool, Never>)] = []
  private var leftEarly: Set<UUID> = []

  init(_ count: Int) { available = max(1, count) }

  /// `false` if cancelled before a slot was granted (no slot is held then).
  func acquire() async -> Bool {
    let id = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
        let immediate: Bool? = lock.withLock {
          if leftEarly.remove(id) != nil { return false }
          if available > 0 { available -= 1; return true }
          waiters.append((id, c))
          return nil
        }
        if let immediate { c.resume(returning: immediate) }
      }
    } onCancel: {
      let c: CheckedContinuation<Bool, Never>? = lock.withLock {
        if let i = waiters.firstIndex(where: { $0.0 == id }) { return waiters.remove(at: i).1 }
        leftEarly.insert(id)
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
