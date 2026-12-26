import Foundation
import ReaderPresentation
import SwiftData
import SyncStore
import os

/// Loads the article a Today widget tap opened (AUR-56): the stored item, its HTML with a title
/// and author header, and the reader's text size. Opening an unread story marks it read through
/// `LibraryMutations`, so the widget bridge rewrites the snapshot and reloads the widget.
/// `WidgetArticleView` only presents what this returns.
@MainActor
struct WidgetArticleLoader {
  /// What the article sheet needs from the stored item.
  struct Article: Equatable {
    var title: String?
    var source: String?
    var html: String
    var link: URL?
    var textSize: Double
  }

  private static let log = Logger(subsystem: "studios.aureum.pulse", category: "widgets")

  let context: ModelContext
  let library: LibraryMutations

  /// The stored article, or nil when the item is gone. Marks it read when it was unread.
  func load(itemID: String) async -> Article? {
    var itemDescriptor = FetchDescriptor<Item>(predicate: #Predicate { $0.id == itemID })
    itemDescriptor.fetchLimit = 1
    guard let item = try? context.fetch(itemDescriptor).first else { return nil }

    var stateDescriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
    stateDescriptor.fetchLimit = 1
    let state = try? context.fetch(stateDescriptor).first
    let singletonID = SyncStore.Settings.singletonID
    var settingsDescriptor = FetchDescriptor<SyncStore.Settings>(
      predicate: #Predicate { $0.id == singletonID })
    settingsDescriptor.fetchLimit = 1
    let settings = try? context.fetch(settingsDescriptor).first

    let article = Article(
      title: item.title, source: item.feed?.title,
      html: Self.header(title: item.title, author: item.author) + (item.contentHTML ?? item.summary ?? ""),
      link: item.link.flatMap(URL.init(string:)),
      textSize: settings?.textSize ?? SyncStore.Settings.defaultTextSize)

    // Opening an unread story marks it read (the reader's rule). A failed save leaves the story
    // unread; log it rather than dropping the error.
    if ReadState.isUnread(item, state: state, settings: settings) {
      do {
        try await library.setRead(true, itemID: itemID)
      } catch {
        Self.log.error(
          "Couldn't mark the widget article read: \(String(describing: error), privacy: .public)")
      }
    }
    return article
  }

  /// Title and author above the body; escaped with the reader's own text escaping, then sanitized
  /// again by `ReaderWebView`.
  static func header(title: String?, author: String?) -> String {
    var html = ""
    if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
      html += "<h1>\(HTMLSanitizer.escapeText(title))</h1>"
    }
    if let author = author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
      html += "<p><em>\(HTMLSanitizer.escapeText(author))</em></p>"
    }
    return html
  }
}
