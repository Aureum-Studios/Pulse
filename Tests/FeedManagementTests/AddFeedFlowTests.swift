import FeedManagement
import Foundation
import Testing

/// AUR-51 stories 12–16: add by address, discovery chooser, clear errors, duplicate warning.
@MainActor
struct AddFeedFlowTests {
  let library = FakeFeedLibrary()
  let feedURL = URL(string: "https://example.com/feed.xml")!
  let siteURL = URL(string: "https://example.com")!

  @Test func aFeedAddressIsSubscribed() async {
    library.addResults[feedURL] = .success(.added(title: "Example"))
    let flow = AddFeedFlow(library: library)
    flow.address = "  https://example.com/feed.xml "
    await flow.submit()
    #expect(library.calls == [.addFeed(feedURL)])
    #expect(flow.step == .added(title: "Example"))
    #expect(flow.errorMessage == nil)
    #expect(!flow.isWorking)
  }

  @Test func aBareHostIsCompletedLikeOnboarding() async {
    library.addResults[siteURL] = .success(.added(title: "Example"))
    let flow = AddFeedFlow(library: library)
    flow.address = "example.com"
    await flow.submit()
    #expect(library.calls == [.addFeed(siteURL)])
  }

  @Test(arguments: ["", "not a url", "ftp://example.com/feed", "https://user:pw@example.com/feed"])
  func aRejectedAddressIsNeverRequested(address: String) async {
    let flow = AddFeedFlow(library: library)
    flow.address = address
    await flow.submit()
    #expect(library.calls.isEmpty)
    #expect(flow.step == .entering)
    #expect(flow.errorMessage?.isEmpty == false)
  }

  @Test func editingTheAddressClearsTheError() async {
    let flow = AddFeedFlow(library: library)
    await flow.submit()
    #expect(flow.errorMessage != nil)
    flow.addressDidChange()
    #expect(flow.errorMessage == nil)
  }

  @Test func failuresStayOnTheFieldWithTheirMessage() async {
    library.addResults[feedURL] = .failure(.notAFeed)
    let flow = AddFeedFlow(library: library)
    flow.address = feedURL.absoluteString
    await flow.submit()
    #expect(flow.step == .entering)
    #expect(flow.errorMessage == FeedManagementCopy.message(for: .notAFeed))
    #expect(flow.address == feedURL.absoluteString, "kept so it can be fixed")
  }

  @Test func aPageWithSeveralFeedsOpensTheChooserAndThePickIsSubscribed() async {
    let atom = URL(string: "https://example.com/atom.xml")!
    let choices = [
      FeedChoice(url: feedURL, title: "RSS", isFollowed: false),
      FeedChoice(url: atom, title: "Atom", isFollowed: false),
    ]
    library.addResults[siteURL] = .success(.choose(choices))
    library.addResults[atom] = .success(.added(title: "Example (Atom)"))
    let flow = AddFeedFlow(library: library)
    flow.address = siteURL.absoluteString
    await flow.submit()
    #expect(flow.step == .choosing(choices))

    await flow.choose(choices[1])
    #expect(library.calls == [.addFeed(siteURL), .addFeed(atom)])
    #expect(flow.step == .added(title: "Example (Atom)"))
  }

  @Test func aFailedPickStaysInTheChooser() async {
    let choices = [FeedChoice(url: feedURL, title: "RSS", isFollowed: false)]
    library.addResults[siteURL] = .success(.choose(choices))
    library.addResults[feedURL] = .failure(.unreadable)
    let flow = AddFeedFlow(library: library)
    flow.address = siteURL.absoluteString
    await flow.submit()
    await flow.choose(choices[0])
    #expect(flow.step == .choosing(choices))
    #expect(flow.errorMessage == FeedManagementCopy.message(for: .unreadable))
  }

  @Test func anEmptyChooserIsNotAFeed() async {
    library.addResults[siteURL] = .success(.choose([]))
    let flow = AddFeedFlow(library: library)
    flow.address = siteURL.absoluteString
    await flow.submit()
    #expect(flow.step == .entering)
    #expect(flow.errorMessage == FeedManagementCopy.message(for: .notAFeed))
  }

  @Test func aFeedAlreadyFollowedShowsTheWarning() async {
    library.addResults[feedURL] = .success(.alreadyFollowing(title: "Example"))
    let flow = AddFeedFlow(library: library)
    flow.address = feedURL.absoluteString
    await flow.submit()
    #expect(flow.step == .alreadyFollowing(title: "Example"))
    #expect(FeedManagementCopy.alreadyFollowing("Example").contains("Example"))
  }

  @Test func choosingAFollowedCandidateWarnsWithoutARequest() async {
    let followed = FeedChoice(url: feedURL, title: "RSS", isFollowed: true)
    library.addResults[siteURL] = .success(.choose([followed]))
    let flow = AddFeedFlow(library: library)
    flow.address = siteURL.absoluteString
    await flow.submit()
    await flow.choose(followed)
    #expect(library.calls == [.addFeed(siteURL)])
    #expect(flow.step == .alreadyFollowing(title: "RSS"))
  }

  @Test func addAnotherStartsOver() async {
    library.addResults[feedURL] = .success(.added(title: "Example"))
    let flow = AddFeedFlow(library: library)
    flow.address = feedURL.absoluteString
    await flow.submit()
    flow.startOver()
    #expect(flow.step == .entering)
    #expect(flow.address.isEmpty)
  }
}
