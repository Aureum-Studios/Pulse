import Foundation
import Observation

// AUR-42 red stub: public API only, no behaviour yet.

public enum OnboardingCopy {
  public static var welcomeTitle: String { "" }
  public static var welcomeBody: String { "" }
  public static var syncMessage: String { "" }
  public static var loadingTitle: String { "" }
  public static func loadingProgress(succeeded: Int, attempted: Int, total: Int) -> String { "" }
  public static var allFailedTitle: String { "" }
  public static var allFailedBody: String { "" }
  public static var retryTitle: String { "" }
}

public enum OnboardingProminence: Sendable, Equatable { case primary, secondary }

public enum OnboardingChoice: String, CaseIterable, Sendable, Equatable {
  case starter, importOPML, pasteURL, skip
  public var prominence: OnboardingProminence { .secondary }
  public var title: String { "" }
  public var symbol: String { "" }
}

public struct FirstFeedsProgress: Sendable, Equatable {
  public let attempted: Int
  public let succeeded: Int
  public let total: Int?
  public init(attempted: Int, succeeded: Int, total: Int?) {
    self.attempted = attempted
    self.succeeded = succeeded
    self.total = total
  }
  public var failed: Int { 0 }
  public var fraction: Double? { nil }
}

public enum OnboardingStep: Sendable, Equatable {
  case welcome
  case loading(FirstFeedsProgress)
  case allFailed(FirstFeedsProgress)
  case finished
}

@MainActor
@Observable
public final class OnboardingModel {
  public private(set) var step: OnboardingStep = .welcome
  public private(set) var lastProgress: FirstFeedsProgress?
  public var failedCount: Int { 0 }
  public init() {}
  public func skip() {}
  public func retry() {}
  @discardableResult
  public func loadFirstFeeds(_ urls: [URL], subscribe: (URL) async throws -> Void) async -> Bool { false }
  @discardableResult
  public func runFirstLoad(_ work: () async throws -> Void) async -> Bool { false }
}
