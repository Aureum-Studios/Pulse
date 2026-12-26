import SwiftUI
import WidgetKit

/// Pulse's widget extension (AUR-56), on iOS and macOS. Every Pulse widget is listed here; later
/// widgets (AUR-57, AUR-58, AUR-73) add themselves to this bundle.
@main
struct PulseWidgetsBundle: WidgetBundle {
  var body: some Widget {
    TodayWidget()
  }
}
