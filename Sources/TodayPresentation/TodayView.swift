#if canImport(SwiftUI)
import SwiftUI
import TodayComposer

/// The Today screen (AUR-48): hero, then each section's cards in an adaptive grid (one column on
/// iPhone and narrow windows, more as the window widens), the new-stories pill, pull-to-refresh
/// (iOS/iPadOS) or Refresh / ⌘R (macOS), the failed-refresh banner, and the loading, empty and
/// failed states. Every state sits in the scroll view, so pulling down works from any of them.
public struct TodayView: View {
  private let model: TodayScreenModel
  private let onAddFeeds: () -> Void
  @State private var width: Double = 0

  private static let topID = "today.top"

  /// The loading, empty and failed states fill the viewport minus this much (pt): tall enough that
  /// a pull can start anywhere on screen, short enough that with the bottom padding the content
  /// never outgrows the viewport and scrolls on its own.
  private static let centeredStateHeightAllowance: Double = 40

  public init(model: TodayScreenModel, onAddFeeds: @escaping () -> Void) {
    self.model = model
    self.onAddFeeds = onAddFeeds
  }

  public var body: some View {
    GeometryReader { geometry in
      ScrollViewReader { proxy in
        ScrollView {
          // Where the pill scrolls to; also the marker the pre-iOS 18 scroll-top fallback reads.
          Color.clear.frame(height: 1).id(Self.topID).scrollTopMarker()
          screen(minHeight: max(geometry.size.height - Self.centeredStateHeightAllowance, 0))
            .padding(.horizontal)
            .padding(.bottom)
        }
        // Whether the reader is at the top (the session holds new stories otherwise).
        .trackingScrollTop(of: model)
        .accessibilityIdentifier(TodayAccessibilityID.screen)
        .refreshable { await model.pullToRefresh() }
        .overlay(alignment: .top) {
          if let newStories = model.newStories {
            Button {
              model.showNewStories()
              withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
            } label: {
              Label(TodayCopy.newStories(newStories.count), systemImage: "arrow.up")
                .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier(TodayAccessibilityID.newStories)
          }
        }
        .animation(.default, value: model.newStories)
        // The failed-refresh banner sits above the scroll view, so it stays put while scrolling.
        .safeAreaInset(edge: .top, spacing: 0) {
          if let problem = model.refreshProblem {
            TodayRefreshBanner(problem: problem) {
              Task { await model.retryRefresh() }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
          }
        }
        .animation(.default, value: model.refreshProblem)
      }
      .onAppear { width = geometry.size.width }
      .onChange(of: geometry.size.width) { _, newWidth in width = newWidth }
    }
    #if os(macOS)
    .toolbar {
      ToolbarItem {
        Button {
          Task { await model.pullToRefresh() }
        } label: {
          Label(TodayCopy.refresh, systemImage: "arrow.clockwise")
        }
        .keyboardShortcut("r", modifiers: .command)
        .accessibilityIdentifier(TodayAccessibilityID.refresh)
      }
    }
    #endif
  }

  @ViewBuilder private func screen(minHeight: Double) -> some View {
    switch model.content {
    case .loading:
      centered(minHeight: minHeight) {
        VStack(spacing: 12) {
          ProgressView()
          Text(TodayCopy.loadingTitle).font(.headline)
          hint(model.loadingHint)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(TodayAccessibilityID.loading)
      }
    case .empty(let empty):
      centered(minHeight: minHeight) {
        ContentUnavailableView {
          Label(empty.title, systemImage: empty.kind == .allCaughtUp ? "checkmark.circle" : "newspaper")
        } description: {
          Text(empty.message)
        } actions: {
          if empty.actions.contains(.addFeeds) {
            Button(TodayCopy.addFeeds, action: onAddFeeds)
              .buttonStyle(.borderedProminent)
              .accessibilityIdentifier(TodayAccessibilityID.addFeeds)
          }
          hint(empty.refreshHint)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(TodayAccessibilityID.empty(empty.kind))
      }
    case .failed:
      centered(minHeight: minHeight) {
        ContentUnavailableView {
          Label(TodayCopy.failedTitle, systemImage: "exclamationmark.triangle")
        } description: {
          Text(TodayCopy.failedMessage)
        } actions: {
          Button(TodayCopy.tryAgain) { Task { await model.reload() } }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(TodayAccessibilityID.tryAgain)
          hint(TodayCopy.refreshHint)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(TodayAccessibilityID.failed)
      }
    case .layout(let layout):
      TodayLayoutView(layout: layout, columns: TodayGridMetrics.columns(forWidth: width))
    }
  }

  private func centered(minHeight: Double, @ViewBuilder _ content: () -> some View) -> some View {
    content().frame(maxWidth: .infinity, minHeight: minHeight)
  }

  private func hint(_ text: String) -> some View {
    Text(text)
      .font(.footnote)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
      .accessibilityIdentifier(TodayAccessibilityID.refreshHint)
  }
}

/// Hero and sections of one composed layout.
struct TodayLayoutView: View {
  let layout: TodayLayout
  let columns: Int

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 24) {
      if let hero = layout.hero {
        TodayCardView(card: hero, isHero: true)
          .accessibilityIdentifier(TodayAccessibilityID.hero)
      }
      ForEach(layout.sections) { section in
        VStack(alignment: .leading, spacing: 12) {
          Text(TodayCopy.sectionTitle(section.kind))
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
          LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: max(columns, 1)),
            alignment: .leading, spacing: 16
          ) {
            ForEach(section.cards) { card in
              TodayCardView(card: card, isHero: false)
                .accessibilityIdentifier(TodayAccessibilityID.card(card.itemID))
            }
          }
          if section.hiddenCount > 0 {
            Text(TodayCopy.moreInSection(section.hiddenCount))
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(TodayAccessibilityID.section(section.id))
      }
    }
  }
}

/// One story. Read cards (and cards held after they left the layout) are dimmed.
struct TodayCardView: View {
  let card: TodayCard
  let isHero: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if isHero, let url = card.imageURL.flatMap(URL.init(string:)) {
        AsyncImage(url: url) { image in
          image.resizable().scaledToFill()
        } placeholder: {
          Rectangle().fill(.quaternary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
      }
      Text(card.title ?? TodayCopy.untitled)
        .font(isHero ? .title2.weight(.bold) : .headline)
        .lineLimit(isHero ? 4 : 3)
      if let summary = card.summary, !summary.isEmpty {
        Text(summary)
          .font(isHero ? .body : .subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(isHero ? 3 : 2)
      }
      HStack(spacing: 6) {
        if card.isUnread {
          Circle().fill(.tint).frame(width: 6, height: 6).accessibilityHidden(true)
        }
        if let feed = card.feedTitle { Text(feed).lineLimit(1) }
        Text(card.date, format: .relative(presentation: .named))
      }
      .font(.caption)
      .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(isHero ? 16 : 12)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    .opacity(card.isUnread ? 1 : 0.6)
    .accessibilityElement(children: .combine)
    .accessibilityValue(TodayCopy.readState(isUnread: card.isUnread))
  }
}
#endif
