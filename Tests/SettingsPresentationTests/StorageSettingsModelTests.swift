import Testing
@testable import SettingsPresentation

@MainActor
final class FakeCache: CachedContentStoring {
  var bytes: Int
  var clears = 0
  var failClear = false
  var failSize = false
  struct Failure: Error {}

  init(bytes: Int) { self.bytes = bytes }

  func cachedContentBytes() async throws -> Int {
    if failSize { throw Failure() }
    return bytes
  }

  func clearCachedContent() async throws {
    if failClear { throw Failure() }
    clears += 1
    bytes = 120  // starred / saved items keep theirs
  }
}

/// Settings → Storage (story 130): cache size, and Clear cached content behind a confirmation.
@MainActor
struct StorageSettingsModelTests {
  @Test func loadsTheCacheSize() async {
    let model = StorageSettingsModel(cache: FakeCache(bytes: 2_048_000))
    #expect(model.size == .unknown)
    await model.reload()
    #expect(model.size == .bytes(2_048_000))
  }

  @Test func clearingAsksFirstAndDoesNothingUntilConfirmed() async {
    let cache = FakeCache(bytes: 5_000)
    let model = StorageSettingsModel(cache: cache)
    await model.reload()
    model.requestClear()
    #expect(model.isConfirmingClear)
    #expect(cache.clears == 0)
    model.cancelClear()
    #expect(!model.isConfirmingClear)
    #expect(cache.clears == 0)
  }

  @Test func confirmedClearClearsThenShowsTheNewSizeLive() async {
    let cache = FakeCache(bytes: 5_000)
    let changes = Counter()
    let model = StorageSettingsModel(cache: cache, didClear: { changes.count += 1 })
    await model.reload()
    model.requestClear()
    await model.confirmClear()
    #expect(cache.clears == 1)
    #expect(model.size == .bytes(120))
    #expect(!model.isConfirmingClear)
    #expect(model.failureMessage == nil)
    #expect(changes.count == 1)
  }

  /// SwiftUI dismisses the dialog (binding false → `cancelClear`) before the confirm button's
  /// `Task` runs; the confirmed clear must still happen.
  @Test func theConfirmButtonStillClearsAfterTheDialogDismissed() async {
    let cache = FakeCache(bytes: 5_000)
    let model = StorageSettingsModel(cache: cache)
    await model.reload()
    model.requestClear()
    model.cancelClear()  // dialog dismissal
    await model.confirmClear()
    #expect(cache.clears == 1)
    #expect(model.size == .bytes(120))
  }

  @Test func aFailedClearSaysSoAndKeepsTheSize() async {
    let cache = FakeCache(bytes: 5_000)
    cache.failClear = true
    let model = StorageSettingsModel(cache: cache)
    await model.reload()
    model.requestClear()
    await model.confirmClear()
    #expect(model.size == .bytes(5_000))
    #expect(model.failureMessage == "Couldn’t clear cached content. Try again.")
  }

  @Test func anUnreadableSizeShowsAsUnavailable() async {
    let cache = FakeCache(bytes: 1)
    cache.failSize = true
    let model = StorageSettingsModel(cache: cache)
    await model.reload()
    #expect(model.size == .unavailable)
    #expect(model.sizeText == "Unavailable")
  }

  @Test func confirmationCopySaysSubscriptionsAndStateAreKept() {
    #expect(SettingsCopy.clearCacheConfirmTitle == "Clear Cached Content?")
    #expect(SettingsCopy.clearCacheConfirmMessage.contains("subscriptions"))
    #expect(SettingsCopy.clearCacheConfirmMessage.contains("starred"))
    #expect(SettingsCopy.clearCacheButton == "Clear Cached Content")
  }

  @Test func sizeTextIsZeroWhenEmptyAndEmptyWhileLoading() async {
    let model = StorageSettingsModel(cache: FakeCache(bytes: 0))
    #expect(model.sizeText == "Calculating…")
    await model.reload()
    #expect(model.sizeText == SettingsCopy.byteCount(0))
    #expect(!model.sizeText.isEmpty)
  }
}

@MainActor
final class Counter {
  var count = 0
}
