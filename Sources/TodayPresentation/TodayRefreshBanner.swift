#if canImport(SwiftUI)
import SwiftUI

/// The failed-refresh banner (AUR-48 PQ2): above Today's scroll view after a pull where some or every
/// feed failed, until the next successful pull. Try Again pulls again (never a relaunch). VoiceOver
/// reads it as one message plus its button, and hears the message when it appears.
struct TodayRefreshBanner: View {
  let problem: TodayRefreshProblem
  let tryAgain: () -> Void

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      // Icon and text side by side, not a `Label`: a Label hands its identifier to the icon too,
      // so the icon (read "Warning") would answer for the message.
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
        .accessibilityHidden(true)
      Text(problem.message)
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(TodayAccessibilityID.refreshFailedMessage)
      Button(problem.actionTitle, action: tryAgain)
        .buttonStyle(.bordered)
        .accessibilityIdentifier(TodayAccessibilityID.refreshFailedTryAgain)
    }
    .padding(12)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .padding(.horizontal)
    .padding(.vertical, 6)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(TodayAccessibilityID.refreshFailed)
    .onAppear { announce() }
    .onChange(of: problem) { _, _ in announce() }
  }

  private func announce() {
    AccessibilityNotification.Announcement(problem.message).post()
  }
}
#endif
