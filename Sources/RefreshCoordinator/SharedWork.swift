import Foundation

/// One unit of async work that several callers can await. Ref-counted: the work is cancelled
/// only when *every* joined caller has cancelled (review B2), so an automatic owner going away
/// (BG task expiry, window closed) never cancels work a pull-to-refresh or Retry Now joined.
///
/// Joining is split in two phases (review R1): `join()` is synchronous and registers the caller
/// immediately, so the coordinator actor can pick and join a running work item with no
/// suspension in between; `value(_:)` then awaits it. A cancelled caller returns `nil` at once
/// instead of waiting for the work to drain.
///
/// The first caller to join is the starter, and it owes whatever duty comes with the result.
/// A caller that left never gets the result, even if the work finishes while it is leaving. If
/// the starter leaves before the work finishes, exactly one caller that gets the result inherits
/// that duty (AUR-75). Which one depends on scheduling (whichever asks `owesDuty` first).
final class SharedWork<Value: Sendable>: @unchecked Sendable {
  struct Ticket: Sendable { fileprivate let id: UUID }
  /// Reference token the operation can hold without retaining its own `SharedWork`.
  final class Identity: Sendable {}

  let identity: Identity
  private let lock = NSLock()
  private var task: Task<Void, Never>?
  private var result: Value?
  private var members: Set<UUID> = []
  private var continuations: [UUID: CheckedContinuation<Value?, Never>] = [:]
  private var cancelled = false
  private var starter: UUID?
  private var inheritor: UUID?
  /// Callers that left before the result; they get `nil` even if the result lands meanwhile.
  private var departed: Set<UUID> = []

  init(identity: Identity = Identity(), _ operation: @escaping @Sendable () async -> Value) {
    self.identity = identity
    let task = Task { [weak self] in
      let value = await operation()
      self?.finish(value)
    }
    lock.withLock { self.task = task }
  }

  var isFinished: Bool { lock.withLock { result != nil } }
  var isCancelled: Bool { lock.withLock { cancelled } }
  /// Test introspection: callers currently joined.
  var waiterCount: Int { lock.withLock { members.count } }

  /// Registers a caller. `nil` once the work has been cancelled (every caller left), so the
  /// caller must start new work instead.
  func join() -> Ticket? {
    lock.withLock {
      guard !cancelled else { return nil }
      let id = UUID()
      if starter == nil { starter = id }
      if result == nil { members.insert(id) }
      return Ticket(id: id)
    }
  }

  /// Awaits the shared value for a joined caller; `nil` if this caller was cancelled before the
  /// work finished, even when its cancel handler ran just before the result landed (AUR-75 B4).
  func value(_ ticket: Ticket) async -> Value? {
    await withTaskCancellationHandler {
      await withCheckedContinuation { (c: CheckedContinuation<Value?, Never>) in
        let immediate: Value?? = lock.withLock {
          if departed.contains(ticket.id) { return .some(nil) }  // left: cancel handler ran first
          if let result { return .some(result) }
          // Defensive: a ticket of this work that isn't departed is a member until the result
          // lands, so this only catches a ticket from another `SharedWork`.
          guard members.contains(ticket.id) else { return .some(nil) }
          continuations[ticket.id] = c
          return nil
        }
        if let immediate { c.resume(returning: immediate) }
      }
    } onCancel: {
      leave(ticket.id)
    }
  }

  /// Whether this caller owes the duty that comes with the result. Call it only after
  /// `value(ticket)` returned a value (a caller that left gets `nil`, so it owes nothing). `true`
  /// for the starter, or, if the starter left before the work finished, for exactly one other
  /// caller: the first to ask becomes the inheritor. Repeated calls give the same answer.
  func owesDuty(_ ticket: Ticket) -> Bool {
    lock.withLock {
      guard let starter, departed.contains(starter) else { return ticket.id == starter }
      if inheritor == nil { inheritor = ticket.id }
      return ticket.id == inheritor
    }
  }

  /// For a caller with nothing to coordinate: join + value.
  func value() async -> Value? {
    guard let ticket = join() else { return nil }
    return await value(ticket)
  }

  private func leave(_ id: UUID) {
    let (continuation, cancelTask): (CheckedContinuation<Value?, Never>?, Task<Void, Never>?) =
      lock.withLock {
        // Late or repeated cancels (already finished / already left) leave no trace.
        guard result == nil, members.remove(id) != nil else { return (nil, nil) }
        departed.insert(id)
        let c = continuations.removeValue(forKey: id)
        guard members.isEmpty else { return (c, nil) }
        cancelled = true
        return (c, task)
      }
    continuation?.resume(returning: nil)
    cancelTask?.cancel()
  }

  private func finish(_ value: Value) {
    let pending = lock.withLock {
      result = value
      members = []
      defer { continuations = [:] }
      return Array(continuations.values)
    }
    pending.forEach { $0.resume(returning: value) }
  }
}
