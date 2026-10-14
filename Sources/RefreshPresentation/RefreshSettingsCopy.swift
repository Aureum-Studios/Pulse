import Foundation
import RefreshCoordinator

/// Settings → Refresh copy (AUR-41, stories 95–97). Pure Foundation so it tests on Linux; the
/// SwiftUI section only lays these out. Strings go through `String(localized:)` on Apple
/// platforms; relative times use the system's locale-aware relative date formatting.
public enum RefreshSettingsCopy {
  public static var sectionTitle: String { localized("Refresh") }
  public static var intervalLabel: String { localized("Refresh in background") }
  public static var lastRefreshedLabel: String { localized("Last refreshed") }

  /// The interval is a request: iOS and macOS decide when (and whether) background work runs.
  /// `.launch` runs once per process, hence "when Pulse launches".
  public static var backgroundExplanation: String {
    localized(
      "Background refresh is best effort. Pulse asks the system to refresh at about this interval, but the system decides when it actually runs, based on battery, network and how often you use the app, and may skip it entirely. Feeds also refresh when Pulse launches, and you can pull to refresh at any time."
    )
  }

  public static func title(for interval: RefreshInterval) -> String {
    switch interval {
    case .every15Minutes: localized("About every 15 minutes")
    case .every30Minutes: localized("About every 30 minutes")
    case .hourly: localized("About every hour")
    case .every4Hours: localized("About every 4 hours")
    case .manualOnly: localized("Manually only")
    }
  }

  /// "Never", "Just now" (under a minute, or a stored time ahead of this device's clock), else
  /// a locale-formatted relative time such as "5 minutes ago".
  public static func lastRefreshed(_ date: Date?, now: Date, locale: Locale = .autoupdatingCurrent) -> String {
    guard let date else { return localized("Never") }
    guard now.timeIntervalSince(date) >= 60 else { return localized("Just now") }
    return relative(date, now: now, locale: locale)
  }

  private static func relative(_ date: Date, now: Date, locale: Locale) -> String {
    #if canImport(Darwin)
    if #available(iOS 18, macOS 15, *) {
      return anchored(date, now: now, locale: locale)
    }
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = locale
    formatter.unitsStyle = .full
    formatter.dateTimeStyle = .numeric
    return formatter.localizedString(for: date, relativeTo: now)
    #else
    return anchored(date, now: now, locale: locale)
    #endif
  }

  @available(iOS 18, macOS 15, *)
  private static func anchored(_ date: Date, now: Date, locale: Locale) -> String {
    // The anchor is the date shown; the formatted value is the reference "now".
    var style = Date.AnchoredRelativeFormatStyle(anchor: date, presentation: .numeric, unitsStyle: .wide)
    style.locale = locale
    return style.format(now)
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
