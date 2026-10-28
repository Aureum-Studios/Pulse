import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import Testing
@testable import LibraryActions

// Apple platforms only (SwiftData). AUR-52 Settings → Refresh: the interval is a synced setting;
// the device's schedulers read a UserDefaults mirror of it.
@MainActor
struct RefreshIntervalSettingTests {
  let key = "refreshInterval"

  func freshDefaults() throws -> UserDefaults {
    let suite = "RefreshIntervalSettingTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    return defaults
  }

  @Test func withNoSettingsRowTheIntervalIsHourly() throws {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let setting = RefreshIntervalSetting(context: container.mainContext, defaults: try freshDefaults(), key: key)
    #expect(setting.interval == .hourly)
  }

  @Test func untilSomethingSyncsThisDevicesEarlierChoiceIsKept() throws {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let defaults = try freshDefaults()
    defaults.set(RefreshInterval.every30Minutes.rawValue, forKey: key)
    let setting = RefreshIntervalSetting(context: container.mainContext, defaults: defaults, key: key)

    #expect(setting.interval == .every30Minutes)
    #expect(setting.mirrorSyncedInterval() == nil)
    #expect(defaults.string(forKey: key) == RefreshInterval.every30Minutes.rawValue)
  }

  @Test func choosingAnIntervalSavesTheSyncedSettingAndTheDeviceMirror() throws {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let defaults = try freshDefaults()
    let setting = RefreshIntervalSetting(context: container.mainContext, defaults: defaults, key: key)

    try setting.choose(.every4Hours)

    let saved = try SyncStoreSchema.existingSettings(in: ModelContext(container))
    #expect(saved?.refreshIntervalSeconds == 4 * 3600)
    #expect(defaults.string(forKey: key) == RefreshInterval.every4Hours.rawValue)
    #expect(setting.interval == .every4Hours)
  }

  @Test func aSyncedChangeFromAnotherDeviceIsMirroredOnce() throws {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let defaults = try freshDefaults()
    defaults.set(RefreshInterval.hourly.rawValue, forKey: key)
    let settings = try SyncStoreSchema.settings(in: container.mainContext)
    settings.refreshIntervalSeconds = 15 * 60
    try container.mainContext.save()
    let setting = RefreshIntervalSetting(context: container.mainContext, defaults: defaults, key: key)

    #expect(setting.mirrorSyncedInterval() == .every15Minutes)
    #expect(defaults.string(forKey: key) == RefreshInterval.every15Minutes.rawValue)
    #expect(setting.mirrorSyncedInterval() == nil, "already mirrored: nothing to reschedule")
  }
}
