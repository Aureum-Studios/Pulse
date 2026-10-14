#if canImport(SwiftUI)
import SwiftUI
import SyncAvailability

/// Non-blocking inline notice for local-only mode (AUR-69). Shows
/// `SyncAvailabilityController.localOnlyNotice` and hides itself when there is none. Never
/// modal: attach with ``SwiftUI/View/localOnlyNotice(_:)`` so content stays readable and editable.
public struct LocalOnlyNoticeBanner: View {
  private let controller: SyncAvailabilityController

  public init(controller: SyncAvailabilityController) {
    self.controller = controller
  }

  public var body: some View {
    if let notice = controller.localOnlyNotice {
      HStack(alignment: .center, spacing: 12) {
        Image(systemName: "icloud.slash")
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
        Text(notice.text)
          .font(.footnote)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
        Button("Dismiss notice", systemImage: "xmark", action: dismiss)
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .frame(minWidth: 44, minHeight: 44)
          .contentShape(.rect)
      }
      .padding(.leading, 12)
      .padding(.vertical, 4)
      .padding(.trailing, 4)
      .background(.regularMaterial, in: .rect(cornerRadius: 12))
      .padding(.horizontal)
      // Text and button stay separate VoiceOver elements; the action is also offered on the
      // container so the notice can be dismissed from anywhere in it.
      .accessibilityElement(children: .contain)
      .accessibilityAction(named: Text("Dismiss notice"), dismiss)
      .transition(.move(edge: .top).combined(with: .opacity))
    }
  }

  private func dismiss() {
    withAnimation { controller.dismissLocalOnlyNotice() }
  }
}

extension View {
  /// Pins ``LocalOnlyNoticeBanner`` above this view's content as a safe-area inset, so it never
  /// covers or blocks the content underneath.
  public func localOnlyNotice(_ controller: SyncAvailabilityController) -> some View {
    safeAreaInset(edge: .top, spacing: 0) {
      LocalOnlyNoticeBanner(controller: controller)
    }
  }
}
#endif
