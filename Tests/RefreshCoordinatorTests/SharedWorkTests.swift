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
    #expect(work.owesDuty(second) && !work.owesDuty(third))  // asked again: same single owner
  }

  // B4: a starter whose task was already cancelled as it entered `value(_:)` ran `leave` first;
  // if the work then finished before its body took the lock, it still saw the result. This
  // reaches that end state deterministically with a later `value(starter)`: still one owner.
  @Test func aStarterThatLeftMakesNoSecondOwnerEvenIfItStillSeesTheResult() async throws {
    let gate = Gate()
    let work = SharedWork<Int> {
      await gate.wait()
      return 1
    }
    let starterTicket = try #require(work.join())
    let starter = Task { await work.value(starterTicket) }
    #expect(await eventually { work.waiterCount == 1 })
    let survivor = try #require(work.join())
    starter.cancel()
    #expect(await starter.value == nil)
    await gate.open()
    #expect(await work.value(survivor) == 1)
    let starterSaw = await work.value(starterTicket) != nil  // the race's end state at 1a24f25
    let owners = [starterSaw && work.owesDuty(starterTicket), work.owesDuty(survivor)]
    #expect(owners.filter { $0 }.count == 1)
  }

  // AUR-75 B6: `departed` is what keeps a caller that left from ever seeing the result (README:86,
  // SharedWork :13, :60-61). The end state of the B4 race, for a starter and for a joiner.
  @Test func aCallerThatLeftNeverGetsTheResultLater() async throws {
    let gate = Gate()
    let work = SharedWork<Int> {
      await gate.wait()
      return 1
    }
    let starterTicket = try #require(work.join())
    let joinerTicket = try #require(work.join())
    let survivor = try #require(work.join())
    let starter = Task { await work.value(starterTicket) }
    let joiner = Task { await work.value(joinerTicket) }
    starter.cancel()
    joiner.cancel()
    #expect(await starter.value == nil)
    #expect(await joiner.value == nil)
    await gate.open()
    #expect(await work.value(survivor) == 1)
    #expect(await work.value(starterTicket) == nil)
    #expect(await work.value(joinerTicket) == nil)
    #expect(work.owesDuty(survivor))
  }

  // AUR-75 B6: a cancel that lands after the result is a no-op, so that caller still gets the value
  // and keeps its duty (otherwise nobody would own the step).
  @Test func aCallerCancelledAfterTheResultStillGetsItAndKeepsTheDuty() async throws {
    let work = SharedWork<Int> { 1 }
    let ticket = try #require(work.join())
    #expect(await eventually { work.isFinished })
    let late = Task { () -> (Int?, Bool) in
      withUnsafeCurrentTask { $0?.cancel() }
      let v = await work.value(ticket)
      return (v, v != nil && work.owesDuty(ticket))
    }
    let (v, owes) = await late.value
    #expect(v == 1)
    #expect(owes)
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
