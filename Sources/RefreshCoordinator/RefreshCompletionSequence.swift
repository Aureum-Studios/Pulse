/// Runs several `RefreshCompletionHandling`s in order with the same report, e.g. the
/// post-refresh step and then the last-refresh recorder. The coordinator's guard decides whether
/// the sequence runs at all; each handler applies its own rules after that.
public struct RefreshCompletionSequence: RefreshCompletionHandling {
  private let handlers: [any RefreshCompletionHandling]
  public init(_ handlers: [any RefreshCompletionHandling]) { self.handlers = handlers }
  public func refreshDidFinish(_ report: RefreshReport) async {
    for handler in handlers { await handler.refreshDidFinish(report) }
  }
}
