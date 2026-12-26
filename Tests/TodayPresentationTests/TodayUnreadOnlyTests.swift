import Foundation
import Testing
import TodayComposer
@testable import TodayPresentation

/// Today's unread-only setting (AUR-48 PQ1): on by default (the composer's own default, so nothing
/// changes for anyone who never opens Settings), stored on this device, and Today recomposes with
/// `TodaySettings.includeRead` = !unreadOnly as soon as it changes.
@MainActor
struct TodayUnreadOnlyTests {
  /// One unread story and one read one.
  private static var mixed: TodayInputs {
    TodayInputs(library: TodayLibrarySnapshot(
      feeds: [Fixture.feed],
      items: [
        Fixture.item("unread", minutesAgo: 5),
        Fixture.item("read", minutesAgo: 10, unread: false),
      ]))
  }

  private func makeModel(_ inputs: TodayInputs, unreadOnly: Bool) -> TodayScreenModel {
    TodayScreenModel(
      library: FakeTodayLibrary(inputs), clock: TestClock(Fixture.now), calendar: Fixture.utc,
      libraryAdditionsRefresh: TodayRefreshActivity(), unreadOnly: unreadOnly, refresh: { .succeeded })
  }

  private func shownIDs(_ model: TodayScreenModel) -> [String] {
    guard case .layout(let layout) = model.content else { return [] }
    return layout.orderedItemIDs
  }

  /// A fresh, empty defaults domain per test.
  private func freshDefaults() -> UserDefaults {
    let name = "TodayUnreadOnlyTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
  }

  // MARK: Model

  @Test func onShowsOnlyUnreadStories() async {
    let model = makeModel(Self.mixed, unreadOnly: true)
    await model.reload()
    #expect(shownIDs(model) == ["unread"])
  }

  @Test func offShowsReadStoriesToo() async {
    let model = makeModel(Self.mixed, unreadOnly: false)
    await model.reload()
    #expect(Set(shownIDs(model)) == ["unread", "read"])
  }

  @Test func offComposesWithIncludeRead() async {
    let model = makeModel(Self.mixed, unreadOnly: false)
    await model.reload()
    var settings = Self.mixed.settings
    settings.includeRead = true
    #expect(model.content == .layout(
      TodayComposer.compose(Self.mixed.library, settings: settings, now: Fixture.now, calendar: Fixture.utc)))
  }

  @Test func whenEverythingIsReadOffShowsThemInsteadOfAllCaughtUp() async {
    let on = makeModel(Fixture.allRead, unreadOnly: true)
    await on.reload()
    #expect(on.content == .empty(TodayEmptyContent(.allCaughtUp)))

    let off = makeModel(Fixture.allRead, unreadOnly: false)
    await off.reload()
    #expect(shownIDs(off) == ["r"])
  }

  @Test func turningItOffShowsReadStoriesRightAwayEvenScrolledDown() async {
    let model = makeModel(Self.mixed, unreadOnly: true)
    await model.reload()
    model.isAtTop = false

    await model.setUnreadOnly(false)

    #expect(model.unreadOnly == false)
    #expect(Set(shownIDs(model)) == ["unread", "read"])
    #expect(model.newStories == nil)
  }

  @Test func turningItBackOnHidesReadStoriesAgain() async {
    let model = makeModel(Self.mixed, unreadOnly: false)
    await model.reload()

    await model.setUnreadOnly(true)

    #expect(shownIDs(model) == ["unread"])
  }

  @Test func settingTheSameValueDoesNotReadAgain() async {
    let library = FakeTodayLibrary(Self.mixed)
    let model = TodayScreenModel(
      library: library, clock: TestClock(Fixture.now), calendar: Fixture.utc,
      libraryAdditionsRefresh: TodayRefreshActivity(), unreadOnly: true, refresh: { .succeeded })
    await model.reload()
    let reads = library.reads

    await model.setUnreadOnly(true)

    #expect(library.reads == reads)
  }

  // MARK: Stored setting

  @Test func defaultsToUnreadOnlyLikeTheComposer() {
    #expect(TodayUnreadOnlySetting.defaultValue == true)
    #expect(TodaySettings().includeRead == !TodayUnreadOnlySetting.defaultValue)
    #expect(TodayUnreadOnlySetting(defaults: freshDefaults()).unreadOnly == true)
  }

  @Test func resetGoesBackToTheDefaultAndForgetsTheStoredChoice() {
    let defaults = freshDefaults()
    let setting = TodayUnreadOnlySetting(defaults: defaults)
    setting.unreadOnly = false

    setting.reset()

    #expect(setting.unreadOnly == TodayUnreadOnlySetting.defaultValue)
    #expect(defaults.object(forKey: TodayUnreadOnlySetting.key) == nil)
    #expect(TodayUnreadOnlySetting(defaults: defaults).unreadOnly == TodayUnreadOnlySetting.defaultValue)
  }

  /// After the toggle restarted the session, later arrivals follow the scroll again: scrolled down,
  /// a new story waits behind the pill instead of restarting the session under the reader.
  @Test func afterAToggleWhileScrolledDownANewStoryStillWaitsBehindThePill() async {
    let library = FakeTodayLibrary(Self.mixed)
    let model = TodayScreenModel(
      library: library, clock: TestClock(Fixture.now), calendar: Fixture.utc,
      libraryAdditionsRefresh: TodayRefreshActivity(), unreadOnly: true, refresh: { .succeeded })
    await model.reload()
    model.isAtTop = false
    await model.setUnreadOnly(false)
    let shown = Set(shownIDs(model))
    #expect(shown == ["unread", "read"])

    var inputs = Self.mixed
    inputs.library.items.append(Fixture.item("new", minutesAgo: 1, seenMinutesAgo: -0.5))
    library.inputs = inputs
    await model.reload()

    #expect(model.newStories?.itemIDs == ["new"])
    #expect(Set(shownIDs(model)) == shown)
  }

  @Test func remembersTheChoiceOnThisDevice() {
    let defaults = freshDefaults()
    let setting = TodayUnreadOnlySetting(defaults: defaults)

    setting.unreadOnly = false

    #expect(defaults.object(forKey: TodayUnreadOnlySetting.key) as? Bool == false)
    #expect(TodayUnreadOnlySetting(defaults: defaults).unreadOnly == false)
  }
}
