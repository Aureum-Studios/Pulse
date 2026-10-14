#if canImport(SwiftUI)
import SwiftUI

/// First-run screen (AUR-42): welcome, equal starter/OPML tiles, always-visible Paste URL / Skip,
/// progress while first feeds load, all-failed explanation with retry, iCloud sync note.
/// Bound to the `@Observable` `OnboardingModel`; choices are routed to the host via `onChoose`
/// (Skip and Try again are handled on the model directly).
public struct OnboardingView: View {
  private let model: OnboardingModel
  private let onChoose: (OnboardingChoice) -> Void

  public init(model: OnboardingModel, onChoose: @escaping (OnboardingChoice) -> Void) {
    self.model = model
    self.onChoose = onChoose
  }

  public var body: some View {
    VStack(spacing: 24) {
      Text(verbatim: OnboardingCopy.welcomeTitle)
        .font(.largeTitle.bold())
        .accessibilityAddTraits(.isHeader)
      Text(verbatim: OnboardingCopy.welcomeBody)
        .multilineTextAlignment(.center)

      switch model.step {
      case .welcome:
        choices
      case .finished:
        // The host dismisses onboarding on `.finished`; nothing to choose any more.
        EmptyView()
      case .loading(let progress):
        ProgressSection(progress: progress)
      case .allFailed:
        allFailed
      }

      Label {
        Text(verbatim: OnboardingCopy.syncMessage)
      } icon: {
        Image(systemName: "icloud")
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
    }
    .padding()
    // One announcement per step transition (progress ticks, all-failed, finished).
    .onChange(of: model.step, initial: true) { _, step in
      if let text = OnboardingCopy.announcement(for: step) {
        AccessibilityNotification.Announcement(text).post()
      }
    }
  }

  private var choices: some View {
    VStack(spacing: 16) {
      // Side by side when they fit; stacked (still equal) at large Dynamic Type sizes.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 16) { primaryTiles }
        VStack(spacing: 16) { primaryTiles }
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 24) { secondaryButtons }
        VStack(spacing: 8) { secondaryButtons }
      }
    }
  }

  @ViewBuilder private var primaryTiles: some View {
    ForEach(OnboardingChoice.allCases.filter { $0.prominence == .primary }, id: \.self) { choice in
      Button { onChoose(choice) } label: {
        Label {
          Text(verbatim: choice.title)
        } icon: {
          Image(systemName: choice.symbol)
        }
        .frame(maxWidth: .infinity, minHeight: 88)
      }
      .buttonStyle(.borderedProminent)
    }
  }

  @ViewBuilder private var secondaryButtons: some View {
    ForEach(OnboardingChoice.allCases.filter { $0.prominence == .secondary }, id: \.self) { choice in
      Button {
        choice == .skip ? model.skip() : onChoose(choice)
      } label: {
        Text(verbatim: choice.title)
          .frame(minWidth: 44, minHeight: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
    }
  }

  private var allFailed: some View {
    VStack(spacing: 12) {
      Text(verbatim: OnboardingCopy.allFailedTitle).font(.headline)
      Text(verbatim: OnboardingCopy.allFailedBody).multilineTextAlignment(.center)
      Button { model.retry() } label: {
        Text(verbatim: OnboardingCopy.retryTitle).frame(minWidth: 44, minHeight: 44)
      }
      .buttonStyle(.borderedProminent)
      Button { model.skip() } label: {
        Text(verbatim: OnboardingChoice.skip.title).frame(minWidth: 44, minHeight: 44)
      }
      .buttonStyle(.borderless)
    }
  }
}

/// Progress bar (or spinner when indeterminate). Announcements are posted by `OnboardingView`.
private struct ProgressSection: View {
  let progress: FirstFeedsProgress

  private var detail: String? { progress.detail }

  var body: some View {
    Group {
      if let fraction = progress.fraction {
        ProgressView(value: fraction) {
          Text(verbatim: OnboardingCopy.loadingTitle)
        } currentValueLabel: {
          Text(verbatim: detail ?? "")
        }
      } else {
        ProgressView { Text(verbatim: OnboardingCopy.loadingTitle) }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(Text(verbatim: detail ?? OnboardingCopy.loadingTitle))
  }
}
#endif
