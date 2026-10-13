#if canImport(SwiftUI)
import SwiftUI

/// Non-blocking inline notice for local-only mode (AUR-69). Shows
/// ``SyncAvailabilityController/localOnlyNotice`` and hides itself when there is none. Never
/// modal: attach with ``SwiftUI/View/localOnlyNotice(_:)`` so content stays readable and editable.
public struct LocalOnlyNoticeBanner: View {
  private let controller: SyncAvailabilityController

  public init(controller: SyncAvailabilityController) {
    self.controller = controller
  }

  public var body: some View {
    if let notice = controller.localOnlyNotice {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Image(systemName: "icloud.slash")
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
        Text(notice.text)
          .font(.footnote)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
        Button("Dismiss", systemImage: "xmark") {
          withAnimation { controller.dismissLocalOnlyNotice() }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
      }
      .padding(12)
      .background(.regularMaterial, in: .rect(cornerRadius: 12))
      .padding(.horizontal)
      .accessibilityElement(children: .combine)
      .transition(.move(edge: .top).combined(with: .opacity))
    }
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
