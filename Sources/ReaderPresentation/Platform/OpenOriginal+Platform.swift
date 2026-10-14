#if canImport(SwiftUI) && (os(iOS) || os(macOS))
import SwiftUI

extension ReaderPlatform {
  @MainActor public static var current: ReaderPlatform {
    #if os(macOS)
    .macOS
    #else
    UIDevice.current.userInterfaceIdiom == .pad ? .iPadOS : .iOS
    #endif
  }
}
#endif

#if canImport(SafariServices) && os(iOS)
import SafariServices
import SwiftUI

/// Presents Open Original's `SFSafariViewController` (use in `.sheet(item:)` / `.fullScreenCover`).
public struct SafariView: UIViewControllerRepresentable {
  public let url: URL
  public init(url: URL) { self.url = url }

  public func makeUIViewController(context: Context) -> SFSafariViewController {
    SFSafariViewController(url: url)
  }

  public func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif

#if canImport(AppKit) && os(macOS)
import AppKit

extension OpenOriginal {
  /// macOS: hand the item link to the default browser.
  @MainActor @discardableResult
  public static func openInDefaultBrowser(_ destination: OpenOriginalDestination) -> Bool {
    guard case .defaultBrowser(let url) = destination else { return false }
    return NSWorkspace.shared.open(url)
  }
}
#endif
