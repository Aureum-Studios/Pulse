import Foundation
import PulseDeepLink
import Testing
import WidgetBridge

/// AUR-56: the app and the widget extension carry the same app group on iOS and macOS, the flag
/// that turns the snapshot on is set, and the app registers the deep-link scheme. These are the
/// checked-in files Xcode signs and builds with, read as files (they don't run on Linux otherwise).
struct WidgetConfigurationTests {
  private static let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // TodayWidgetContentTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()

  private static func file(_ path: String) -> URL { repoRoot.appending(path: path).resolvingSymlinksInPath() }

  private static func plist(_ path: String) throws -> [String: Any] {
    let data = try Data(contentsOf: file(path))
    return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
  }

  static let entitlementFiles = [
    "Apps/PulseSupport/Pulse.entitlements",
    "Apps/PulseWidgets/PulseWidgets-iOS.entitlements",
    "Apps/PulseWidgets/PulseWidgets-macOS.entitlements",
  ]

  @Test(arguments: entitlementFiles)
  func everyTargetListsExactlyThePulseAppGroup(_ path: String) throws {
    let groups = try Self.plist(path)["com.apple.security.application-groups"] as? [String]
    #expect(groups == [PulseAppGroup.identifier])
    #expect(PulseAppGroup.identifier == "group.studios.aureum.pulse")
  }

  @Test func theMacWidgetIsSandboxed() throws {
    #expect(try Self.plist("Apps/PulseWidgets/PulseWidgets-macOS.entitlements")["com.apple.security.app-sandbox"] as? Bool == true)
    #expect(try Self.plist("Apps/PulseWidgets/PulseWidgets-iOS.entitlements")["com.apple.security.app-sandbox"] == nil)
  }

  @Test func theWidgetIsAWidgetKitExtension() throws {
    let info = try Self.plist("Apps/PulseWidgets/Info.plist")
    let ext = try #require(info["NSExtension"] as? [String: Any])
    #expect(ext["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension")
  }

  @Test func theAppRegistersTheDeepLinkScheme() throws {
    let types = try #require(try Self.plist("Apps/PulseSupport/Info.plist")["CFBundleURLTypes"] as? [[String: Any]])
    let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
    #expect(schemes == [ArticleDeepLink.scheme])
  }

  /// The spec is what regenerates the project: the flag, the entitlements and the scheme live there.
  @Test func theSpecWiresTheFlagEntitlementsAndScheme() throws {
    let spec = try String(contentsOf: Self.file("project.yml"), encoding: .utf8)
    #expect(spec.contains(#"SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) PULSE_APP_GROUP""#))
    #expect(spec.contains("CODE_SIGN_ENTITLEMENTS: Apps/PulseSupport/Pulse.entitlements"))
    #expect(spec.contains("CODE_SIGN_ENTITLEMENTS[sdk=iphone*]: Apps/PulseWidgets/PulseWidgets-iOS.entitlements"))
    #expect(spec.contains("CODE_SIGN_ENTITLEMENTS[sdk=macosx*]: Apps/PulseWidgets/PulseWidgets-macOS.entitlements"))
    #expect(spec.contains("- \(ArticleDeepLink.scheme)\n"))
    #expect(spec.contains("PRODUCT_BUNDLE_IDENTIFIER: studios.aureum.pulse.widgets"))
  }
}
