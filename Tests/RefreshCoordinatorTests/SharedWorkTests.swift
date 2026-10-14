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
