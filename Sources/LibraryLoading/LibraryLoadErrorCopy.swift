import Foundation

/// Error-screen copy (AUR-72). `NSLocalizedString` against `Bundle.main` (as `OnboardingCopy`), so
/// the app's string catalog owns translations and it still builds on Linux.
public enum LibraryLoadErrorCopy {
  public static var title: String {
    NSLocalizedString(
      "libraryLoad.error.title", value: "Couldn’t Load Your Data",
      comment: "Error screen title: the on-device library couldn't be opened")
  }

  public static var message: String {
    NSLocalizedString(
      "libraryLoad.error.message",
      value: "Pulse couldn’t open your library. Please quit and relaunch Pulse. Your saved data hasn’t been changed.",
      comment: "Error screen body: asks the user to relaunch the app")
  }

  public static var retry: String {
    NSLocalizedString("libraryLoad.error.retry", value: "Try Again", comment: "Error screen button: retry opening the library")
  }
}
