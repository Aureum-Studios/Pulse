import AppShell
import ReaderPresentation
import SwiftUI

/// The reader (AUR-50, stories 65–77) over `ReaderSession`: the item's own HTML, and Share, Open
/// Original, Star, Save for Later, read / unread and text size. Opening marks the item read.
/// Swiping (iOS / iPadOS) or Next / Previous (macOS) moves through the list it was opened from.
struct ReaderScreen: View {
  let context: ReaderPagingContext<String>
  let reader: ReaderComposition
  let navigation: ShellNavigation
  @State private var session: ReaderSession?

  var body: some View {
    Group {
      if let session, session.context == context {
        ReaderContent(session: session, navigation: navigation)
      } else {
        ProgressView()
      }
    }
    .task(id: context) {
      let session = reader.session(for: context)
      self.session = session
      await session.open()
    }
    #if os(iOS)
      // The controls live in the bottom bar; with the tab bar still shown it sits on top of them,
      // so a tap on Save / Star / read reached the Saved tab and popped back to the Saved root.
      // On the screen itself (not its content), so it stays hidden through loading and swipes.
      .toolbar(.hidden, for: .tabBar)
    #endif
  }
}

private struct ReaderContent: View {
  @Bindable var session: ReaderSession
  let navigation: ShellNavigation
  #if os(iOS)
    @State private var safariPage: SafariPage?
  #endif

  var body: some View {
    Group {
      if let article = session.article {
        ReaderWebView(
          html: session.bodyHTML, baseURL: article.link, textSize: session.textSize,
          header: session.header, onSwipe: { go(session.context(after: $0)) }
        )
        .accessibilityIdentifier("reader.content")
        // The article's title, so VoiceOver and UI tests know which item is open before WebKit
        // has rendered (web content's own accessibility tree arrives late, or not at all, under load).
        .accessibilityValue(Text(verbatim: article.title ?? ""))
      } else if session.loadState == .missing {
        ContentUnavailableView("Article unavailable", systemImage: "doc.questionmark")
          .accessibilityIdentifier("reader.missing")
      } else if session.loadState == .loadFailed {
        ContentUnavailableView {
          Label("Couldn't load the article", systemImage: "exclamationmark.triangle")
        } actions: {
          Button("Try Again") { Task { await session.open() } }
            .accessibilityIdentifier("reader.tryAgain")
        }
        .accessibilityIdentifier("reader.loadFailed")
      } else {
        ProgressView()
      }
    }
    .toolbar { toolbar }
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      .sheet(item: $safariPage) { SafariView(url: $0.url).ignoresSafeArea() }
    #endif
    .alert("Couldn't save the change", isPresented: $session.actionFailed) {
      Button("OK", role: .cancel) {}
    }
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    #if os(iOS)
      ToolbarItemGroup(placement: .bottomBar) { controls }
    #else
      ToolbarItemGroup(placement: .navigation) { paging }
      ToolbarItemGroup(placement: .primaryAction) { controls }
    #endif
  }

  @ViewBuilder private var controls: some View {
    let controls = session.controls
    if controls.contains(.textSize) {
      Button { session.adjustTextSize(by: -1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
        .disabled(!session.canDecreaseTextSize)
        .accessibilityIdentifier("reader.textSmaller")
      Button { session.adjustTextSize(by: 1) } label: { Label("Larger Text", systemImage: "textformat.size.larger") }
        .disabled(!session.canIncreaseTextSize)
        .accessibilityIdentifier("reader.textLarger")
    }
    #if os(iOS)
      Spacer()
    #endif
    if controls.contains(.star) {
      let starred = session.article?.isStarred == true
      Button { session.toggleStar() } label: { Label(session.starTitle, systemImage: starred ? "star.fill" : "star") }
        .accessibilityIdentifier("reader.star")
        .accessibilityValue(Text(verbatim: starred ? "on" : "off"))
    }
    if controls.contains(.save) {
      let saved = session.article?.isSavedForLater == true
      Button { session.toggleSave() } label: {
        Label(session.saveTitle, systemImage: saved ? "bookmark.fill" : "bookmark")
      }
      .accessibilityIdentifier("reader.save")
      .accessibilityValue(Text(verbatim: saved ? "on" : "off"))
    }
    if controls.contains(.toggleRead) {
      let read = session.article?.isRead == true
      Button { Task { await session.toggleRead() } } label: {
        Label(session.toggleReadTitle, systemImage: read ? "circle" : "checkmark.circle")
      }
      .accessibilityIdentifier("reader.toggleRead")
      .accessibilityValue(Text(verbatim: read ? "read" : "unread"))
    }
    if let url = session.shareURL {
      ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
        .accessibilityIdentifier("reader.share")
    }
    if controls.contains(.openOriginal) {
      Button(action: openOriginal) { Label("Open Original", systemImage: "safari") }
        .accessibilityIdentifier("reader.openOriginal")
    }
  }

  #if os(macOS)
    @ViewBuilder private var paging: some View {
      Button { go(session.previous) } label: { Label("Previous Article", systemImage: "chevron.up") }
        .disabled(session.previous == nil)
        .keyboardShortcut("[", modifiers: .command)
        .accessibilityIdentifier("reader.previous")
      Button { go(session.next) } label: { Label("Next Article", systemImage: "chevron.down") }
        .disabled(session.next == nil)
        .keyboardShortcut("]", modifiers: .command)
        .accessibilityIdentifier("reader.next")
    }
  #endif

  private func go(_ context: ReaderPagingContext<String>?) {
    guard let context else { return }
    navigation.openReader(context)
  }

  private func openOriginal() {
    guard let destination = session.openOriginal(on: .current) else { return }
    #if os(iOS)
      if case .safariViewController(let url) = destination { safariPage = SafariPage(url: url) }
    #else
      if case .defaultBrowser = destination { OpenOriginal.openInDefaultBrowser(destination) }
    #endif
  }
}

#if os(iOS)
  /// Open Original's in-app browser sheet.
  private struct SafariPage: Identifiable {
    let url: URL
    var id: URL { url }
  }
#endif
