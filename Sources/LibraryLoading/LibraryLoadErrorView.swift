#if canImport(SwiftUI)
import SwiftUI

/// Full-window screen shown instead of the app when the library couldn't be opened (AUR-72):
/// says the data couldn't be loaded, asks the user to relaunch, and offers Try Again.
public struct LibraryLoadErrorView: View {
  private let retry: @MainActor () -> Void

  public init(retry: @escaping @MainActor () -> Void) {
    self.retry = retry
  }

  public var body: some View {
    ContentUnavailableView {
      Label(LibraryLoadErrorCopy.title, systemImage: "exclamationmark.triangle")
    } description: {
      Text(LibraryLoadErrorCopy.message)
    } actions: {
      Button(LibraryLoadErrorCopy.retry, action: retry)
        .buttonStyle(.borderedProminent)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// The one place that turns ``LibraryLoader/state`` into UI (AUR-72): `content` for a loaded
/// session, ``LibraryLoadErrorView`` otherwise. Use it for every scene (main windows and macOS
/// Settings), so a Try Again in any window switches all of them, because each reads the shared
/// loader's state in its own view body.
public struct LibraryGate<Session, Content: View>: View {
  private let loader: LibraryLoader<Session>
  private let content: (Session) -> Content

  public init(_ loader: LibraryLoader<Session>, @ViewBuilder content: @escaping (Session) -> Content) {
    self.loader = loader
    self.content = content
  }

  public var body: some View {
    switch loader.state {
    case .loaded(let session):
      content(session)
    case .failed:
      LibraryLoadErrorView(retry: loader.retry)
    }
  }
}
#endif
