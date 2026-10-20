import Foundation
import Testing
@testable import RefreshCoordinator

/// R1: joining is two-phase (`join()` then `value(_:)`), so a caller registered on the actor
/// counts before it awaits.
struct SharedWorkTests {
  @Test func joinedButNotYetAwaitingCallerKeepsTheWorkAlive() async throws {
    let gate = Gate()
    let work = SharedWork<Int> {
      await gate.wait()
      return 42
    }
    let owner = Task { await work.value() }
    #expect(await eventually { work.waiterCount == 1 })
    let ticket = try #require(work.join())  // registered synchronously, no await yet
    owner.cancel()
    #expect(await owner.value == nil)
    #expect(!work.isCancelled)
    await gate.open()
    #expect(await work.value(ticket) == 42)
  }

  @Test func joinRefusesOnceEveryCallerLeft() async {
    let gate = Gate()
    let work = SharedWork<Int> {
      await gate.wait()
      return 0
    }
    let leaver = Task { await work.value() }
    #expect(await eventually { work.waiterCount == 1 })
    leaver.cancel()
    #expect(await leaver.value == nil)
    #expect(work.isCancelled)
    #expect(work.join() == nil)
    await gate.open()
  }
}

/// AUR-75: the starter owes the result's duty; if it leaves first, exactly one caller that still
/// gets the result inherits it.
struct SharedWorkDutyTests {
  @Test func starterThatStaysOwesTheDutyAndJoinersDont() async throws {
    let gate = Gate()
    let work = SharedWork<Int> {
      await gate.wait()
      return 1
    }
    let starter = try #require(work.join())
    let joiner = try #require(work.join())
    await gate.open()
    #expect(await work.value(joiner) == 1)
    #expect(!work.owesDuty(joiner))
    #expect(await work.value(starter) == 1)
    #expect(work.owesDuty(starter))
    #expect(!work.owesDuty(joiner))
  }

  @Test func whenTheStarterLeavesExactlyOneWaiterInheritsTheDuty() async throws {
    let gate = Gate()
    let work = SharedWork<Int> {
      await gate.wait()
      return 1
    }
    let starter = Task { await work.value() }
    #expect(await eventually { work.waiterCount == 1 })
    let second = try #require(work.join())
    let third = try #require(work.join())
    starter.cancel()
    #expect(await starter.value == nil)
    await gate.open()
    #expect(await work.value(second) == 1)
    #expect(await work.value(third) == 1)
    #expect(work.owesDuty(second))
    #expect(!work.owesDuty(third))
    #expect(!work.owesDuty(second))  // asked once more: still one owner in total
  }

  @Test func aJoinerLeavingHandsNothingOn() async throws {
    let gate = Gate()
    let work = SharedWork<Int> {
      await gate.wait()
      return 1
    }
    let starter = try #require(work.join())
    let leaver = Task { await work.value() }
    #expect(await eventually { work.waiterCount == 2 })
    let survivor = try #require(work.join())
    leaver.cancel()
    #expect(await leaver.value == nil)
    await gate.open()
    #expect(await work.value(survivor) == 1)
    #expect(!work.owesDuty(survivor))
    #expect(await work.value(starter) == 1)
    #expect(work.owesDuty(starter))
  }
}
