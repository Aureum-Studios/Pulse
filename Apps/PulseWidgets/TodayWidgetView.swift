import SwiftUI
import TodayWidgetContent
import WidgetKit

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Renders a ``TodayWidgetEntry``. Small: the hero only, the whole widget opens it (`widgetURL`;
/// a small widget has one tap target). Medium and large: the hero and rows, each a `Link` to its
/// article.
struct TodayWidgetView: View {
  let entry: TodayWidgetEntry

  var body: some View {
    Group {
      switch entry.content {
      case .empty(let message):
        EmptyTodayView(message: message)
      case .articles(let hero, let rows):
        switch entry.family {
        case .small: SmallTodayView(hero: hero)
        case .medium: MediumTodayView(hero: hero, rows: rows)
        case .large: LargeTodayView(hero: hero, rows: rows)
        }
      }
    }
    .widgetURL(entry.widgetURL)
    .containerBackground(.background, for: .widget)
  }
}

private struct EmptyTodayView: View {
  let message: String

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label(TodayWidgetCopy.displayName, systemImage: "newspaper")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      Spacer(minLength: 0)
      Text(message)
        .font(.subheadline)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

private struct SmallTodayView: View {
  let hero: TodayWidgetRow

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if hero.thumbnailURL != nil {
        Thumbnail(url: hero.thumbnailURL)
          .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 64)
          .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
      Spacer(minLength: 0)
      Text(hero.title)
        .font(.subheadline.weight(.semibold))
        .lineLimit(hero.thumbnailURL == nil ? 5 : 3)
      Meta(row: hero)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

private struct MediumTodayView: View {
  let hero: TodayWidgetRow
  let rows: [TodayWidgetRow]

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Link(destination: hero.url) {
        VStack(alignment: .leading, spacing: 4) {
          if hero.thumbnailURL != nil {
            Thumbnail(url: hero.thumbnailURL)
              .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 72)
              .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
          }
          Text(hero.title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(hero.thumbnailURL == nil ? 5 : 3)
          Spacer(minLength: 0)
          Meta(row: hero)
        }
        .accessibilityElement(children: .combine)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

      if !rows.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(rows) { row in
            RowLink(row: row, showsThumbnail: false)
          }
          Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
  }
}

private struct LargeTodayView: View {
  let hero: TodayWidgetRow
  let rows: [TodayWidgetRow]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Link(destination: hero.url) {
        VStack(alignment: .leading, spacing: 4) {
          if hero.thumbnailURL != nil {
            Thumbnail(url: hero.thumbnailURL)
              .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 110)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          }
          Text(hero.title)
            .font(.headline)
            .lineLimit(2)
          Meta(row: hero)
        }
        .accessibilityElement(children: .combine)
      }
      if !rows.isEmpty { Divider() }
      ForEach(rows) { row in
        RowLink(row: row, showsThumbnail: true)
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct RowLink: View {
  let row: TodayWidgetRow
  let showsThumbnail: Bool

  var body: some View {
    Link(destination: row.url) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 1) {
          Text(row.title)
            .font(.caption.weight(.semibold))
            .lineLimit(2)
          Meta(row: row)
        }
        Spacer(minLength: 0)
        if showsThumbnail, row.thumbnailURL != nil {
          Thumbnail(url: row.thumbnailURL)
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
      }
      .accessibilityElement(children: .combine)
    }
  }
}

private struct Meta: View {
  let row: TodayWidgetRow

  var body: some View {
    let age = row.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    Text([row.source, age].compactMap { $0 }.joined(separator: " · "))
      .font(.caption2)
      .foregroundStyle(.secondary)
      .lineLimit(1)
  }
}

/// A thumbnail from a local app-group file (never a network URL; `TodayWidgetRow` only keeps file
/// URLs). Missing or undecodable: a quiet placeholder tint.
private struct Thumbnail: View {
  let url: URL?

  var body: some View {
    if let image = url.flatMap(Self.image) {
      image.resizable().scaledToFill()
    } else {
      Rectangle().fill(.quaternary)
    }
  }

  static func image(_ url: URL) -> Image? {
    guard url.isFileURL else { return nil }
    #if canImport(UIKit)
    return UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
    #elseif canImport(AppKit)
    return NSImage(contentsOf: url).map(Image.init(nsImage:))
    #else
    return nil
    #endif
  }
}
