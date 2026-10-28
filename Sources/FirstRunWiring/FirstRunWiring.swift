import FirstRunRefresh
import Onboarding

extension FirstRunPresentation {
  /// The app's first-run presentation (AUR-74, AUR-79): first run ending, however it ends
  /// (dismissal, or the gate skipping onboarding), starts `refresh`. In a package target, not the
  /// app, so `FirstRunWiringTests` cover the wiring on Linux.
  public convenience init(store: any FirstRunCompletionStoring, refresh: FirstRunRefresh) {
    self.init(store: store, onFinished: { refresh.firstRunDidEnd() })
  }
}
