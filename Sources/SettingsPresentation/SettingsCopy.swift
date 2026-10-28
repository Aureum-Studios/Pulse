import Foundation

/// Settings copy beyond Refresh (AUR-52, story 126): text size, unread badge, storage, iCloud.
/// Pure Foundation so it tests on Linux; strings go through `String(localized:)` on Apple
/// platforms. Nothing here asks the user to restart: every setting applies as it changes.
public enum SettingsCopy {
  public static var readingSection: String { localized("Reading") }
  public static var textSizeLabel: String { localized("Text Size") }
  public static var textSizeSmaller: String { localized("Smaller Text") }
  public static var textSizeLarger: String { localized("Larger Text") }
  public static var textSizeReset: String { localized("Reset Text Size") }
  public static var textSizeSample: String {
    localized("Articles open at this size. You can also change it while reading.")
  }

  public static var badgeLabel: String { localized("Unread Count on App Icon") }
  public static var badgeFooter: String {
    localized("Shows how many articles are unread. Pulse may ask for permission the first time.")
  }

  public static var storageSection: String { localized("Storage") }
  public static var cacheSizeLabel: String { localized("Cached Content") }
  public static var clearCacheButton: String { localized("Clear Cached Content") }
  public static var clearCacheConfirmTitle: String { localized("Clear Cached Content?") }
  public static var clearCacheConfirmMessage: String {
    localized(
      "Downloaded article text and images are removed and load again when you open an article. Your subscriptions, read, starred and saved state are kept, and starred and saved articles keep their content."
    )
  }
  public static var clearCacheFailed: String { localized("Couldn’t clear cached content. Try again.") }
  public static var cacheSizeCalculating: String { localized("Calculating…") }
  public static var cacheSizeUnavailable: String { localized("Unavailable") }

  public static var iCloudSection: String { localized("iCloud") }
  public static var iCloudStatusLabel: String { localized("Status") }

  public static func pendingChanges(_ count: Int) -> String {
    count == 1 ? localized("1 change waiting to sync") : localized("\(count) changes waiting to sync")
  }

  /// File-size style ("1.2 MB"), locale-aware on Apple platforms.
  public static func byteCount(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }

  #if canImport(Darwin)
  private static func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key)
  }
  #else
  // swift-corelibs Foundation has no String(localized:); the key is the English source text.
  private static func localized(_ key: String) -> String { key }
  #endif
}
