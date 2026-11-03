import SwiftUI
import TodayWidgetContent
import WidgetBridge
import WidgetKit

/// The Today widget (AUR-56): Today's hero and the next few cards, small, medium and large. It
/// only reads the snapshot the app writes to the app group (`today-widget-snapshot.json`) and
/// thumbnails already saved there; it never fetches anything. The app reloads it after each
/// refresh and each read / hide (`TodayWidgetKind.today`).
struct TodayWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: TodayWidgetKind.today, provider: TodayTimelineProvider()) { entry in
      TodayWidgetView(entry: entry.content)
    }
    .configurationDisplayName(TodayWidgetCopy.displayName)
    .description(TodayWidgetCopy.description)
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

struct TodayTimelineEntry: TimelineEntry {
  var content: TodayWidgetEntry
  var date: Date { content.date }
}

struct TodayTimelineProvider: TimelineProvider {
  func placeholder(in context: Context) -> TodayTimelineEntry {
    TodayTimelineEntry(content: .sample(family: TodayWidgetFamily(context.family)))
  }

  /// The gallery shows the real Today when there is one, the sample otherwise.
  func getSnapshot(in context: Context, completion: @escaping (TodayTimelineEntry) -> Void) {
    let family = TodayWidgetFamily(context.family)
    let real = Self.entry(family: family)
    if context.isPreview, case .empty = real.content {
      completion(TodayTimelineEntry(content: .sample(family: family)))
    } else {
      completion(TodayTimelineEntry(content: real))
    }
  }

  /// One entry from the stored snapshot. The app asks WidgetKit to reload whenever it writes one;
  /// the hourly reload only keeps the "x hr ago" labels current (it reads the same local file).
  func getTimeline(in context: Context, completion: @escaping (Timeline<TodayTimelineEntry>) -> Void) {
    let entry = TodayTimelineEntry(content: Self.entry(family: TodayWidgetFamily(context.family)))
    completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(60 * 60))))
  }

  /// The app-group snapshot as an entry. No container or an unreadable file reads as "no snapshot
  /// yet". Thumbnails resolve to files in the group's `Thumbnails` folder that exist.
  static func entry(family: TodayWidgetFamily, now: Date = Date()) -> TodayWidgetEntry {
    let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: PulseAppGroup.identifier)
    let snapshot = container.flatMap { try? FileWidgetSnapshotStore(directory: $0).read() }
    return TodayWidgetEntry(snapshot: snapshot, family: family, now: now) { name in
      guard let container, let url = FileThumbnailStore.fileURL(named: name, inContainer: container),
        FileManager.default.fileExists(atPath: url.path)
      else { return nil }
      return url
    }
  }
}

extension TodayWidgetFamily {
  init(_ family: WidgetFamily) {
    switch family {
    case .systemSmall: self = .small
    case .systemMedium: self = .medium
    default: self = .large
    }
  }
}
