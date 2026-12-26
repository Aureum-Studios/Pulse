import Onboarding
import PulseDeepLink
import SwiftUI
import SyncStore

/// Window root: first-run onboarding until it's dismissed, then the app (AUR-70).
struct RootView: View {
  let firstRun: FirstRunComposition
  let refresh: RefreshEnvironment
  let library: LibraryMutations
  /// A widget deep link (AUR-56) waiting for the shell: one that arrives during first run opens
  /// once onboarding is dismissed, with no relaunch.
  @State private var pendingLink: ArticleDeepLink?
  let today: TodayEnvironment
  let reader: ReaderComposition

  var body: some View {
    let presentation = firstRun.presentation
    Group {
      switch presentation.phase {
      case .dismissed:
        ContentView(refresh: refresh, library: library, pendingLink: $pendingLink, today: today, reader: reader)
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
    .onOpenURL { url in
      if let link = ArticleDeepLink(url: url) { pendingLink = link }
    }
    // macOS: open the link in this window instead of a new one.
    .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
  }
}
