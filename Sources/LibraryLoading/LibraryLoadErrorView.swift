#if canImport(SwiftUI)
import SwiftUI

/// Full-window screen shown instead of the app when the library couldn't be opened (AUR-72):
/// says the data couldn't be loaded, asks the user to relaunch, and offers Retry when given one.
public struct LibraryLoadErrorView: View {
  private let retry: (@MainActor () -> Void)?

  public init(retry: (@MainActor () -> Void)? = nil) {
    self.retry = retry
  }

  public var body: some View {
    ContentUnavailableView {
      Label(LibraryLoadErrorCopy.title, systemImage: "exclamationmark.triangle")
    } description: {
      Text(LibraryLoadErrorCopy.message)
    } actions: {
      if let retry {
        Button(LibraryLoadErrorCopy.retry, action: retry)
          .buttonStyle(.borderedProminent)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
#endif
