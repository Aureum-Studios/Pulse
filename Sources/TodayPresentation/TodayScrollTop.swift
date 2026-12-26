#if canImport(SwiftUI)
import SwiftUI

/// Whether Today's scroll view sits at its top (AUR-48), read from the scroll position itself:
/// `TodayScrollSession` holds new stories back while the reader is scrolled away, so this must
/// not depend on views appearing or disappearing (a lazy stack keeps an off-screen row alive).
enum TodayScrollTop {
  /// How far (pt) the content may sit past its resting top and still count as the top. Absorbs
  /// rounding and the tail of a rubber-band bounce, so a reader resting at the top never gets the pill.
  static let tolerance: Double = 8

  /// Coordinate space of the scroll view (fallback before iOS 18 / macOS 15).
  static let space = "today"
}

extension View {
  /// On the `ScrollView`: keeps `model.isAtTop` in step with the scroll position.
  /// iOS 18 / macOS 15 read the scroll geometry; earlier versions read where `scrollTopMarker()`
  /// (the first view in the content) sits in the scroll view.
  func trackingScrollTop(of model: TodayScreenModel) -> some View {
    modifier(TrackingScrollTop(model: model))
  }

  /// On the first view in the scroll content: reports its offset for the pre-iOS 18 fallback.
  func scrollTopMarker() -> some View {
    background {
      GeometryReader { geometry in
        Color.clear.preference(
          key: TodayScrollTopOffsetKey.self, value: geometry.frame(in: .named(TodayScrollTop.space)).minY)
      }
    }
  }
}

private struct TrackingScrollTop: ViewModifier {
  let model: TodayScreenModel

  func body(content: Content) -> some View {
    if #available(iOS 18, macOS 15, *) {
      content.onScrollGeometryChange(for: Bool.self) { geometry in
        // At rest the offset is minus the top inset; pulling down makes it smaller still.
        geometry.contentOffset.y + geometry.contentInsets.top <= TodayScrollTop.tolerance
      } action: { _, isAtTop in
        model.isAtTop = isAtTop
      }
    } else {
      content
        .coordinateSpace(.named(TodayScrollTop.space))
        .onPreferenceChange(TodayScrollTopOffsetKey.self) { [model] minY in
          // The marker's top: at or below the scroll view's top (pulled down) at the top, negative scrolled.
          let isAtTop = minY >= -TodayScrollTop.tolerance
          MainActor.assumeIsolated {
            if model.isAtTop != isAtTop { model.isAtTop = isAtTop }
          }
        }
    }
  }
}

private struct TodayScrollTopOffsetKey: PreferenceKey {
  static let defaultValue: Double = 0
  static func reduce(value: inout Double, nextValue: () -> Double) { value = nextValue() }
}
#endif
