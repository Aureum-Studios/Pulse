import Onboarding
import SwiftUI

/// Window root: first-run onboarding until it's dismissed, then the app (AUR-70).
struct RootView: View {
  let firstRun: FirstRunComposition
  let refresh: RefreshEnvironment

  var body: some View {
    let presentation = firstRun.presentation
    Group {
      switch presentation.phase {
      case .dismissed:
        ContentView(refresh: refresh)
      case .deciding:
        // First launch only, while the gate confirms a sync round; never shown again once decided.
        Color.clear
      case .onboarding:
        OnboardingView(
          model: presentation.model,
          onChoose: { _ in },
          onAnnounced: { presentation.didAnnounce($0) }
        )
      }
    }
    .task { await firstRun.resolve() }
  }
}
