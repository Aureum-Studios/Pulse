import Foundation
import Testing
import TodayComposer
@testable import TodayPresentation

/// The failed-refresh banner (AUR-48 PQ2): a pull where some or every feed failed says so on Today
/// and offers Try Again; the next successful pull clears it; a cancelled pull never shows it.
@MainActor
struct TodayRefreshProblemTests {
  /// A pull whose outcomes are scripted, one per pull; counts the pulls.
  private final class ScriptedRefresh {
    var outcomes: [TodayRefreshOutcome]
    var pulls = 0
    init(_ outcomes: [TodayRefreshOutcome]) { self.outcomes = outcomes }
    func run() -> TodayRefreshOutcome {
      pulls += 1
      return outcomes.isEmpty ? .succeeded : outcomes.removeFirst()
    }
  }

  /// A refresh whose pulls wait until the test releases them, in any order.
  @MainActor
  private final class GatedRefresh {
    private var waiting: [CheckedContinuation<TodayRefreshOutcome, Never>] = []
    var waitingCount: Int { waiting.count }
    func run() async -> TodayRefreshOutcome {
      await withCheckedContinuation { waiting.append($0) }
    }
    func release(_ index: Int, with outcome: TodayRefreshOutcome) {
      waiting.remove(at: index).resume(returning: outcome)
    }
  }

  private func makeModel(_ script: ScriptedRefresh, library: FakeTodayLibrary = FakeTodayLibrary(Fixture.stories))
    -> TodayScreenModel
  {
    TodayScreenModel(
      library: library, clock: TestClock(Fixture.now), calendar: Fixture.utc,
      libraryAdditionsRefresh: TodayRefreshActivity(), refresh: { script.run() })
  }

  // MARK: Report → outcome

  @Test func reportsMapToOutcomes() {
    #expect(TodayRefreshOutcome(succeeded: 3, failed: 0, wasCancelled: false) == .succeeded)
    #expect(TodayRefreshOutcome(succeeded: 0, failed: 0, wasCancelled: false) == .succeeded)
    #expect(TodayRefreshOutcome(succeeded: 2, failed: 1, wasCancelled: false) == .failed(failed: 1, attempted: 3))
    #expect(TodayRefreshOutcome(succeeded: 0, failed: 2, wasCancelled: false) == .failed(failed: 2, attempted: 2))
    #expect(TodayRefreshOutcome(succeeded: 0, failed: 2, wasCancelled: true) == .cancelled)
    #expect(TodayRefreshOutcome(succeeded: 1, failed: 0, wasCancelled: true) == .cancelled)
  }

  // MARK: Banner

  @Test func noBannerBeforeAnyPull() async {
    let model = makeModel(ScriptedRefresh([]))
    await model.reload()
    #expect(model.refreshProblem == nil)
  }

  @Test func aPullWhereEveryFeedFailedShowsTheBanner() async {
    let model = makeModel(ScriptedRefresh([.failed(failed: 2, attempted: 2)]))
    await model.reload()

    await model.pullToRefresh()

    let problem = try? #require(model.refreshProblem)
    #expect(problem?.message == "Couldn’t refresh your feeds. Check your connection and try again.")
    #expect(problem?.actionTitle == "Try Again")
    // What was on screen stays.
    #expect(model.content == .layout(TodayComposer.compose(
      Fixture.stories.library, settings: Fixture.stories.settings, now: Fixture.now, calendar: Fixture.utc)))
  }

  @Test func aPullWhereSomeFeedsFailedShowsTheBannerWithTheCount() async {
    let model = makeModel(ScriptedRefresh([.failed(failed: 1, attempted: 3)]))
    await model.reload()

    await model.pullToRefresh()

    #expect(model.refreshProblem?.message == "1 feeds couldn’t refresh. Try again in a moment.")
    #expect(model.refreshProblem == TodayRefreshProblem(failed: 1, attempted: 3))
  }

  @Test func theNextSuccessfulPullClearsTheBanner() async {
    let model = makeModel(ScriptedRefresh([.failed(failed: 2, attempted: 2), .succeeded]))
    await model.reload()
    await model.pullToRefresh()
    #expect(model.refreshProblem != nil)

    await model.pullToRefresh()

    #expect(model.refreshProblem == nil)
  }

  @Test func tryAgainPullsAgainAndClearsTheBannerWhenItWorks() async {
    let script = ScriptedRefresh([.failed(failed: 1, attempted: 2), .succeeded])
    let model = makeModel(script)
    await model.reload()
    await model.pullToRefresh()

    await model.retryRefresh()

    #expect(script.pulls == 2)
    #expect(model.refreshProblem == nil)
  }

  @Test func tryAgainThatFailsAgainKeepsTheBannerWithTheNewCount() async {
    let script = ScriptedRefresh([.failed(failed: 1, attempted: 2), .failed(failed: 2, attempted: 2)])
    let model = makeModel(script)
    await model.reload()
    await model.pullToRefresh()

    await model.retryRefresh()

    #expect(model.refreshProblem == TodayRefreshProblem(failed: 2, attempted: 2))
  }

  @Test func aCancelledPullShowsNoBanner() async {
    let model = makeModel(ScriptedRefresh([.cancelled]))
    await model.reload()

    await model.pullToRefresh()

    #expect(model.refreshProblem == nil)
  }

  @Test func aCancelledPullLeavesAnEarlierBannerAsItIs() async {
    let model = makeModel(ScriptedRefresh([.failed(failed: 1, attempted: 1), .cancelled]))
    await model.reload()
    await model.pullToRefresh()

    await model.pullToRefresh()

    #expect(model.refreshProblem == TodayRefreshProblem(failed: 1, attempted: 1))
  }

  /// Overlapping pulls that finish out of order: the one that started last decides the banner,
  /// even when an earlier one finishes after it.
  @Test func aLaterPullThatFinishesFirstDecidesTheBanner() async {
    let gate = GatedRefresh()
    let model = TodayScreenModel(
      library: FakeTodayLibrary(Fixture.stories), clock: TestClock(Fixture.now), calendar: Fixture.utc,
      libraryAdditionsRefresh: TodayRefreshActivity(), refresh: { await gate.run() })
    await model.reload()

    let older = Task { await model.pullToRefresh() }
    await waitUntil { gate.waitingCount == 1 }
    let newer = Task { await model.pullToRefresh() }
    await waitUntil { gate.waitingCount == 2 }

    gate.release(1, with: .succeeded)
    await newer.value
    gate.release(0, with: .failed(failed: 2, attempted: 2))
    await older.value

    #expect(model.refreshProblem == nil)
  }

  @Test func anEarlierPullThatFinishesFirstDoesNotDecideTheBanner() async {
    let gate = GatedRefresh()
    let model = TodayScreenModel(
      library: FakeTodayLibrary(Fixture.stories), clock: TestClock(Fixture.now), calendar: Fixture.utc,
      libraryAdditionsRefresh: TodayRefreshActivity(), refresh: { await gate.run() })
    await model.reload()

    let older = Task { await model.pullToRefresh() }
    await waitUntil { gate.waitingCount == 1 }
    let newer = Task { await model.pullToRefresh() }
    await waitUntil { gate.waitingCount == 2 }

    gate.release(0, with: .succeeded)
    await older.value
    #expect(model.refreshProblem == nil)
    gate.release(0, with: .failed(failed: 1, attempted: 2))
    await newer.value

    #expect(model.refreshProblem == TodayRefreshProblem(failed: 1, attempted: 2))
  }

  @Test func theBannerShowsOverEmptyStatesToo() async {
    let model = makeModel(ScriptedRefresh([.failed(failed: 1, attempted: 1)]), library: FakeTodayLibrary(Fixture.noItems))
    await model.reload()

    await model.pullToRefresh()

    #expect(model.content == .empty(TodayEmptyContent(.noItems)))
    #expect(model.refreshProblem != nil)
  }
}
