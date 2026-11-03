import PulseDeepLink
import ReaderPresentation
import SwiftData
import SwiftUI
import SyncStore

/// The article a Today widget tap opened (AUR-56), shown over the shell. Marks it read on open
/// through `LibraryMutations`, so the widget drops it right away. A minimal reader until AUR-50's
/// reader screen lands; then the deep link routes there instead (`ShellNavigation.openArticle`).
struct WidgetArticleView: View {
  let link: ArticleDeepLink
  let library: LibraryMutations
  let onDone: () -> Void

  @Environment(\.modelContext) private var context
  @State private var article: Article?
  @State private var loaded = false

  /// What the view needs from the stored item.
  struct Article: Equatable {
    var title: String?
    var source: String?
    var html: String
    var link: URL?
    var textSize: Double
  }

  var body: some View {
    NavigationStack {
      Group {
        if let article {
          ReaderWebView(html: article.html, baseURL: article.link, textSize: article.textSize)
            .accessibilityIdentifier(WidgetArticleAccessibilityID.body)
            .navigationTitle(article.source ?? "")
        } else if loaded {
          ContentUnavailableView {
            Label(
              String(localized: "This story is no longer available"),
              systemImage: "doc.text.magnifyingglass")
          } description: {
            Text("It may have been removed from its feed. Today shows what’s new.")
          }
          .accessibilityIdentifier(WidgetArticleAccessibilityID.missing)
        } else {
          ProgressView()
        }
      }
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(String(localized: "Done"), action: onDone)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier(WidgetArticleAccessibilityID.done)
        }
      }
    }
    .accessibilityIdentifier(WidgetArticleAccessibilityID.sheet)
    #if os(macOS)
    .frame(minWidth: 520, idealWidth: 680, minHeight: 480, idealHeight: 720)
    #endif
    .task(id: link) { await load() }
  }

  private func load() async {
    let itemID = link.itemID
    var itemDescriptor = FetchDescriptor<Item>(predicate: #Predicate { $0.id == itemID })
    itemDescriptor.fetchLimit = 1
    guard let item = try? context.fetch(itemDescriptor).first else {
      article = nil
      loaded = true
      return
    }
    var stateDescriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
    stateDescriptor.fetchLimit = 1
    let state = try? context.fetch(stateDescriptor).first
    let singletonID = SyncStore.Settings.singletonID
    var settingsDescriptor = FetchDescriptor<SyncStore.Settings>(predicate: #Predicate { $0.id == singletonID })
    settingsDescriptor.fetchLimit = 1
    let settings = try? context.fetch(settingsDescriptor).first

    article = Article(
      title: item.title, source: item.feed?.title,
      html: Self.header(title: item.title, author: item.author) + (item.contentHTML ?? item.summary ?? ""),
      link: item.link.flatMap(URL.init(string:)), textSize: settings?.textSize ?? SyncStore.Settings.defaultTextSize)
    loaded = true
    // Opening an unread story marks it read (the reader's rule); the save notifies the widget
    // bridge, which rewrites the snapshot and reloads the widget.
    if ReadState.isUnread(item, state: state, settings: settings) {
      try? await library.setRead(true, itemID: itemID)
    }
  }

  /// Title and author above the body; escaped, then sanitized again by `ReaderWebView`.
  private static func header(title: String?, author: String?) -> String {
    func escape(_ s: String) -> String {
      s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
    }
    var html = ""
    if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { html += "<h1>\(escape(title))</h1>" }
    if let author = author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty { html += "<p><em>\(escape(author))</em></p>" }
    return html
  }
}

enum WidgetArticleAccessibilityID {
  static let sheet = "widget.article"
  static let body = "widget.article.body"
  static let missing = "widget.article.missing"
  static let done = "widget.article.done"
}
