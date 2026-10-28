import Onboarding
import Testing
@testable import FirstRunRefresh
@testable import FirstRunWiring

// AUR-74 / AUR-79: the app's wiring. First run ending, however it ends, starts the refresh.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FirstRunWiringTests {
  @MainActor
  private struct World {
    let refresh = RecordingRefresh()
    let firstRun: FirstRunRefresh
    let presentation: FirstRunPresentation

    init(completed: Bool = false) {
      let refresh = refresh
      firstRun = FirstRunRefresh(
        presence: FakePresence(hasFeeds: true), refreshLibrary: { await refresh.run() })
      presentation = FirstRunPresentation(
        store: FakeCompletionStore(completed: completed), refresh: firstRun)
    }
  }

  /// AUR-79: the gate skipped onboarding because the library already has feeds.
  @Test func gateSkipStartsTheRefresh() async throws {
    let w = World()
    await w.presentation.resolve { false }
    let pass = try #require(w.firstRun.pass)
    await pass.value
    #expect(w.refresh.calls == 1)
  }

  /// AUR-74: onboarding dismissed after "You're all set".
  @Test func dismissalStartsTheRefresh() async throws {
    let w = World()
    await w.presentation.resolve { true }
    #expect(w.firstRun.pass == nil)
    w.presentation.model.skip()
    w.presentation.didAnnounce(.finished)
    let pass = try #require(w.firstRun.pass)
    await pass.value
    #expect(w.refresh.calls == 1)
  }

  /// A device that finished first run before never refreshes for it.
  @Test func completedFirstRunStartsNothing() async {
    let w = World(completed: true)
    await w.presentation.resolve { false }
    w.presentation.didAnnounce(.finished)
    #expect(w.firstRun.pass == nil)
    #expect(w.refresh.calls == 0)
  }
}
