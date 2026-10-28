import Foundation
import Observation
import Onboarding

/// The Add Feed sheet (stories 12–16): enter an address → validate (`PastedFeedURL`, nothing is
/// requested for a rejected address) → subscribe. A page advertising several feeds opens the
/// chooser; a feed already in the library shows the duplicate warning instead of adding it; a
/// failure stays on the current step with a message, so the user can fix the address or pick
/// another feed.
@MainActor
@Observable
public final class AddFeedFlow {
  public enum Step: Equatable, Sendable {
    case entering
    case choosing([FeedChoice])
    /// Subscribed (`title` is the feed's name).
    case added(title: String)
    /// Duplicate warning (story 16); nothing was added.
    case alreadyFollowing(title: String)
  }

  /// The address field.
  public var address = ""
  public private(set) var step: Step = .entering
  /// A request is running; the sheet shows progress and ignores further submits.
  public private(set) var isWorking = false
  /// Why the last attempt didn't work, shown on the current step (and announced).
  public private(set) var errorMessage: String?

  @ObservationIgnored private let library: any FeedLibraryManaging

  public init(library: any FeedLibraryManaging) {
    self.library = library
  }

  /// Validates and subscribes to `address`.
  public func submit() async {
    guard !isWorking else { return }
    switch PastedFeedURL.parse(address) {
    case .failure(let rejection):
      errorMessage = rejection.message
    case .success(let url):
      await run(url)
    }
  }

  /// Subscribes to one discovered feed. A feed already in the library shows the warning.
  public func choose(_ choice: FeedChoice) async {
    guard !isWorking else { return }
    if choice.isFollowed {
      errorMessage = nil
      step = .alreadyFollowing(title: choice.title)
      return
    }
    await run(choice.url)
  }

  /// Back to an empty address field (Add Another).
  public func startOver() {
    guard !isWorking else { return }
    address = ""
    errorMessage = nil
    step = .entering
  }

  /// Editing the address clears a stale error.
  public func addressDidChange() {
    if step == .entering { errorMessage = nil }
  }

  private func run(_ url: URL) async {
    isWorking = true
    errorMessage = nil
    defer { isWorking = false }
    do {
      switch try await library.addFeed(at: url) {
      case .added(let title): step = .added(title: title)
      case .alreadyFollowing(let title): step = .alreadyFollowing(title: title)
      case .choose(let choices) where choices.isEmpty: errorMessage = FeedManagementCopy.message(for: .notAFeed)
      case .choose(let choices): step = .choosing(choices)
      }
    } catch let failure as AddFeedFailure {
      errorMessage = FeedManagementCopy.message(for: failure)
    } catch {
      errorMessage = FeedManagementCopy.message(for: .unreachable)
    }
  }
}
