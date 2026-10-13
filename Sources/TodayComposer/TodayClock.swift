import Foundation

/// Injected time source for ``TodayComposer``. The composer never reads the system clock itself.
public protocol TodayClock: Sendable {
  var now: Date { get }
}

/// Wall-clock time. Use in the app.
public struct SystemTodayClock: TodayClock {
  public init() {}
  public var now: Date { Date() }
}

/// A clock frozen at one instant. Use in tests and previews.
public struct FixedTodayClock: TodayClock {
  public var now: Date
  public init(_ now: Date) { self.now = now }
}
