import Foundation

#if canImport(SwiftUI)
  import SwiftUI
#endif

/// Settings → Today copy (AUR-48 PQ1). Pure Foundation so it tests on Linux; on Apple platforms each
/// string resolves from the app's String Catalog (`Apps/Pulse/Localizable.xcstrings`).
public enum TodaySettingsCopy {
  public static var sectionTitle: String { localized("settings.today.section", "Today") }
  public static var unreadOnlyLabel: String { localized("settings.today.unreadOnly", "Show only unread") }
  public static var unreadOnlyFooter: String {
    localized("settings.today.unreadOnly.footer", "Turn off to also see stories you’ve already read on Today.")
  }

  /// `key → English`, for the catalog check.
  static let all: [(key: String, english: String)] = [
    ("settings.today.section", "Today"),
    ("settings.today.unreadOnly", "Show only unread"),
    ("settings.today.unreadOnly.footer", "Turn off to also see stories you’ve already read on Today."),
  ]

  private static func localized(_ key: String, _ english: String) -> String {
    #if canImport(Darwin)
      Bundle.main.localizedString(forKey: key, value: english, table: nil)
    #else
      english
    #endif
  }
}

public enum TodaySettingsAccessibilityID {
  public static let unreadOnly = "settings.today.unreadOnly"
}

#if canImport(SwiftUI)
  /// Settings → Today: "Show only unread" (on by default). The binding is Today's stored setting
  /// (`TodayUnreadOnlySetting` in the app); Today recomposes as it changes. The toggle reads its label
  /// and On/Off to VoiceOver; the footer says what turning it off does.
  public struct TodaySettingsSection: View {
    @Binding private var unreadOnly: Bool

    public init(unreadOnly: Binding<Bool>) {
      _unreadOnly = unreadOnly
    }

    public var body: some View {
      Section {
        Toggle(TodaySettingsCopy.unreadOnlyLabel, isOn: $unreadOnly)
          .accessibilityIdentifier(TodaySettingsAccessibilityID.unreadOnly)
      } header: {
        Text(TodaySettingsCopy.sectionTitle)
      } footer: {
        Text(TodaySettingsCopy.unreadOnlyFooter)
      }
    }
  }
#endif
