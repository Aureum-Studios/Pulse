import Foundation
import SyncStore
import Testing
@testable import FeedRefreshPipeline

// AUR-38: badge permission is requested lazily, the first time a count would be shown, and
// never again after that. The system center is injected, so these never touch UserNotifications.

actor FakeBadgeCenter: BadgeNotificationCenter {
  var status: BadgeAuthorization
  var grant: Bool
  var requestError: (any Error)?
  var setError: (any Error)?
  private(set) var requests = 0
  private(set) var setCounts: [Int] = []

  init(_ status: BadgeAuthorization, grant: Bool = true, requestError: (any Error)? = nil, setError: (any Error)? = nil) {
    self.status = status
    self.grant = grant
    self.requestError = requestError
    self.setError = setError
  }

  func badgeAuthorization() async -> BadgeAuthorization { status }

  func requestBadgeAuthorization() async throws -> Bool {
    requests += 1
    if let requestError { throw requestError }
    // Like the system: once asked, the answer sticks.
    status = grant ? .authorized : .denied
    return grant
  }

  func setBadgeCount(_ count: Int) async throws {
    if let setError { throw setError }
    setCounts.append(count)
  }
}

private struct CenterFailed: Error {}

struct BadgeAuthorizationTests {
  @Test func firstCountRequestsPermissionOnceThenSets() async {
    let center = FakeBadgeCenter(.notDetermined)
    let badge = AuthorizingUnreadBadge(center: center)
    await badge.apply(.count(3))
    await badge.apply(.count(4))
    #expect(await center.requests == 1)
    #expect(await center.setCounts == [3, 4])
  }

  @Test func deniedNeverPromptsOrSets() async {
    let center = FakeBadgeCenter(.denied)
    let badge = AuthorizingUnreadBadge(center: center)
    await badge.apply(.count(3))
    await badge.apply(.off)
    #expect(await center.requests == 0)
    #expect(await center.setCounts.isEmpty)
  }

  @Test func declinedPromptIsNotRepeated() async {
    let center = FakeBadgeCenter(.notDetermined, grant: false)
    let badge = AuthorizingUnreadBadge(center: center)
    await badge.apply(.count(3))
    await badge.apply(.count(5))
    #expect(await center.requests == 1)
    #expect(await center.setCounts.isEmpty)
  }

  @Test func failedRequestIsNotRetriedAndSetsNothing() async {
    let center = FakeBadgeCenter(.notDetermined, requestError: CenterFailed())
    let badge = AuthorizingUnreadBadge(center: center)
    await badge.apply(.count(3))
    await badge.apply(.count(3))
    #expect(await center.requests == 1)
    #expect(await center.setCounts.isEmpty)
  }

  @Test func offNeverPromptsAndClearsOnlyWhenAuthorized() async {
    let undecided = FakeBadgeCenter(.notDetermined)
    await AuthorizingUnreadBadge(center: undecided).apply(.off)
    #expect(await undecided.requests == 0)
    #expect(await undecided.setCounts.isEmpty)

    let authorized = FakeBadgeCenter(.authorized)
    await AuthorizingUnreadBadge(center: authorized).apply(.off)
    #expect(await authorized.setCounts == [0])
  }

  @Test func authorizedSetsWithoutPrompting() async {
    let center = FakeBadgeCenter(.authorized)
    await AuthorizingUnreadBadge(center: center).apply(.count(7))
    #expect(await center.requests == 0)
    #expect(await center.setCounts == [7])
  }

  @Test func setFailureIsSwallowedAfterLogging() async {
    let center = FakeBadgeCenter(.authorized, setError: CenterFailed())
    await AuthorizingUnreadBadge(center: center).apply(.count(1))
    #expect(await center.setCounts.isEmpty)
  }
}
