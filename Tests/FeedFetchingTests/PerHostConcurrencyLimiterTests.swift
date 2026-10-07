import Foundation
import Testing
@testable import FeedFetching

struct PerHostConcurrencyLimiterTests {
  @Test
  func sameHostSerializesWhenMaxIsOne() async {
    let limiter = PerHostConcurrencyLimiter(maxConcurrentPerHost: 1)
    let url = URL(string: "https://same.example/feed.xml")!

    let gate = AsyncGate()
    await gate.close()

    actor Counter {
      var overlapping = 0
      var maxOverlapping = 0
      func enter() {
        overlapping += 1
        maxOverlapping = max(maxOverlapping, overlapping)
      }
      func leave() {
        overlapping -= 1
      }
      func peak() -> Int { maxOverlapping }
    }
    let counter = Counter()

    async let first: Void = limiter.withPermit(for: url) {
      await counter.enter()
      await gate.waitUntilOpen()
      await counter.leave()
    }

    // Give the first task time to acquire the permit and block on the gate.
    try? await Task.sleep(for: .milliseconds(50))

    async let second: Void = limiter.withPermit(for: url) {
      await counter.enter()
      await counter.leave()
    }

    // Second should still be waiting for the permit while first holds the gate.
    try? await Task.sleep(for: .milliseconds(50))
    let peakWhileBlocked = await counter.peak()
    #expect(peakWhileBlocked == 1)

    await gate.open()
    _ = await (first, second)

    let peak = await counter.peak()
    #expect(peak == 1)
  }

  @Test
  func differentHostsCanOverlap() async {
    let limiter = PerHostConcurrencyLimiter(maxConcurrentPerHost: 1)
    let a = URL(string: "https://a.example/feed.xml")!
    let b = URL(string: "https://b.example/feed.xml")!

    let gate = AsyncGate()
    await gate.close()

    actor Counter {
      var overlapping = 0
      var maxOverlapping = 0
      func enter() {
        overlapping += 1
        maxOverlapping = max(maxOverlapping, overlapping)
      }
      func leave() {
        overlapping -= 1
      }
      func peak() -> Int { maxOverlapping }
    }
    let counter = Counter()

    async let first: Void = limiter.withPermit(for: a) {
      await counter.enter()
      await gate.waitUntilOpen()
      await counter.leave()
    }

    try? await Task.sleep(for: .milliseconds(50))

    async let second: Void = limiter.withPermit(for: b) {
      await counter.enter()
      await gate.waitUntilOpen()
      await counter.leave()
    }

    try? await Task.sleep(for: .milliseconds(50))
    let peakWhileBothHeld = await counter.peak()
    #expect(peakWhileBothHeld == 2)

    await gate.open()
    _ = await (first, second)
  }
}

/// Controllable async gate for concurrency tests.
actor AsyncGate {
  private var isOpen = true
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func close() {
    isOpen = false
  }

  func open() {
    isOpen = true
    let pending = waiters
    waiters.removeAll()
    for waiter in pending {
      waiter.resume()
    }
  }

  func waitUntilOpen() async {
    if isOpen { return }
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      waiters.append(cont)
    }
  }
}
