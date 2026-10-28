import Onboarding
import SwiftUI

/// Window root: first-run onboarding until it's dismissed, then the app (AUR-70).
struct RootView: View {
  let firstRun: FirstRunComposition
  let refresh: RefreshEnvironment
  let feedManagement: FeedManagementComposition

  var body: some View {
    let presentation = firstRun.presentation
    Group {
      switch presentation.phase {
      case .dismissed:
        ContentView(refresh: refresh, feedManagement: feedManagement)
      case .deciding:
        // First launch only, while the gate confirms a sync round (capped, see
        // FirstRunPresentation.decisionTimeout). The decision itself is started by
        // FirstRunComposition, once per launch.
        ProgressView()
          .accessibilityLabel(Text(verbatim: OnboardingCopy.decidingLabel))
          .accessibilityIdentifier(OnboardingAccessibilityID.deciding)
      case .onboarding:
        OnboardingHost(router: firstRun.router, onAnnounced: { presentation.didAnnounce($0) })
      }
    }
  }
}
