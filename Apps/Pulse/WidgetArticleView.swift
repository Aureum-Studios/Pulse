import PulseDeepLink
import ReaderPresentation
import SwiftData
import SwiftUI
import SyncStore

/// The article a Today widget tap opened (AUR-56), shown over the shell. Loading, header HTML and
/// marking it read live in `WidgetArticleLoader`. A minimal reader until AUR-50's reader screen
/// lands; then the deep link routes there instead (`ShellNavigation.openArticle`).
struct WidgetArticleView: View {
  let link: ArticleDeepLink
  let library: LibraryMutations
  let onDone: () -> Void

  @Environment(\.modelContext) private var context
  @State private var article: WidgetArticleLoader.Article?
  @State private var loaded = false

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
    .task(id: link) {
      article = await WidgetArticleLoader(context: context, library: library).load(itemID: link.itemID)
      loaded = true
    }
  }
}

enum WidgetArticleAccessibilityID {
  static let sheet = "widget.article"
  static let body = "widget.article.body"
  static let missing = "widget.article.missing"
  static let done = "widget.article.done"
}
