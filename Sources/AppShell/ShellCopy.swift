import Foundation

/// Shell labels (AUR-47). `String(localized:)` on Apple platforms; the key is the English text.
public enum ShellCopy {
  public static var today: String { localized("Today") }
  public static var following: String { localized("Following") }
  public static var allFollowing: String { localized("All Following") }
  public static var folder: String { localized("Folder") }
  public static var saved: String { localized("Saved") }
  public static var starred: String { localized("Starred") }
  public static var readLater: String { localized("Read Later") }
  public static var settings: String { localized("Settings") }
  public static var appTitle: String { "Pulse" }
  public static var article: String { localized("Article") }
  public static var noArticleSelected: String { localized("No Article Selected") }

  #if canImport(Darwin)
  private static func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key)
  }
  #else
  // swift-corelibs Foundation has no String(localized:); the key is the English source text.
  private static func localized(_ key: String) -> String { key }
  #endif
}
