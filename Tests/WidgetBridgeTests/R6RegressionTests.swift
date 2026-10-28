import Foundation
import Testing
import TodayComposer
@testable import WidgetBridge

// AUR-55 review r5 (FIX @ 9028078), B13: a cancelled caller of `update()` stops waiting at once,
// while the compose it scheduled (or joined) still runs to its write (AUR-38).

private let now = Date(timeIntervalSince1970: 1_791_817_200)

private func item(_ id: String) -> TodayItem {
  let date = now.addingTimeInterval(-60)
  return TodayItem(id: id, feedID: "f1", title: "T-\(id)", published: date, firstSeenAt: date)
}

/// How a caller's `update()` ended.
private enum Outcome: Equatable, Sendable {
  case wrote(String?)
  case cancelled
  case failed
}

private func outcome(_ bridge: TodayWidgetBridge) async -> Outcome {
  do {
    return .wrote(try await bridge.update().hero?.itemID)
  } catch is CancellationError {
    return .cancelled
  } catch {
    return .failed
  }
}

struct R6CancellationTests {
  /// B13: cancelled while the compose is held, the caller returns (throwing `CancellationError`)
  /// without waiting; the compose still writes and reloads once released.
  @Test(.timeLimit(.minutes(1))) func aCancelledCallerStopsWaitingWhileTheComposeCompletes() async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("a")])
    let store = InMemoryWidgetSnapshotStore()
    let reloader = SpyTimelineReloader()
    let bridge = TodayWidgetBridge(library: library, store: store, reloader: reloader, clock: FixedTodayClock(now))
    let returned = ReturnFlag()
    let caller = Task {
      let result = await outcome(bridge)
      returned.set(writesAtReturn: store.writeCount)
      return result
    }
    #expect(await eventually { await library.arrivedAtGate == 1 })
    caller.cancel()
    #expect(await eventually { returned.isSet }, "the cancelled caller kept waiting for the held compose")
    #expect(returned.writesAtReturn == 0)

    await library.release(1)
    #expect(await caller.value == .cancelled)
    await bridge.waitUntilIdle()
    #expect(store.writeCount == 1)
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }

  /// B13: a caller cancelled before it calls still schedules the compose (a cancelled refresh
  /// that wrote items still reaches widgets, AUR-38), and returns without waiting for it.
  @Test(.timeLimit(.minutes(1))) func anAlreadyCancelledCallerStillSchedulesTheCompose() async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("a")])
    let store = InMemoryWidgetSnapshotStore()
    let bridge = TodayWidgetBridge(library: library, store: store, reloader: SpyTimelineReloader(), clock: FixedTodayClock(now))
    let returned = ReturnFlag()
    let caller = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      let result = await outcome(bridge)
      returned.set(writesAtReturn: store.writeCount)
      return result
    }
    #expect(await eventually { returned.isSet }, "the cancelled caller waited for the compose")
    #expect(await eventually { await library.arrivedAtGate == 1 })
    await library.release(1)
    #expect(await caller.value == .cancelled)
    await bridge.waitUntilIdle()
    #expect(store.writeCount == 1)
    #expect(try store.read()?.hero?.itemID == "a")
  }

  /// B13: cancelling one caller doesn't cancel the compose for another caller that joined it.
  @Test(.timeLimit(.minutes(1))) func cancellingOneCallerLeavesTheOtherWaiting() async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("a")])
    let store = InMemoryWidgetSnapshotStore()
    let bridge = TodayWidgetBridge(library: library, store: store, reloader: SpyTimelineReloader(), clock: FixedTodayClock(now))
    let first = Task { await outcome(bridge) }
    #expect(await eventually { await library.arrivedAtGate == 1 })
    let second = Task { await outcome(bridge) }  // queues the next compose
    let thirdReturned = ReturnFlag()
    let third = Task {
      let result = await outcome(bridge)  // joins it
      thirdReturned.set(writesAtReturn: store.writeCount)
      return result
    }
    #expect(await eventually { await bridge.joinCount == 1 })
    third.cancel()
    #expect(await eventually { thirdReturned.isSet }, "the cancelled caller kept waiting")
    await library.release(1)
    #expect(await third.value == .cancelled)
    #expect(await first.value == .wrote("a"))
    #expect(await second.value == .wrote("a"))
    await bridge.waitUntilIdle()
    #expect(store.writeCount == 2)
  }
}
