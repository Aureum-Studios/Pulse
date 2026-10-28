#if canImport(SwiftUI)
import AppShell
import SwiftUI

/// The Following grid (AUR-49): a tile per feed with its icon and unread count, in sections when
/// grouped by folder. The app maps the store to `sections` (`FollowingGrid`); this view only draws.
public struct FollowingGridView: View {
  private let sections: [FollowingSection]
  @Binding private var sort: FollowingSort
  private let showsSort: Bool
  private let unsubscribe: @MainActor ([String]) throws -> Void

  @State private var isSelecting = false
  @State private var selection: Set<String> = []
  @State private var confirmation: UnsubscribeConfirmation?
  @State private var failed = false

  /// `showsSort` is false on a folder's grid: one folder has nothing to group. `unsubscribe`
  /// runs only after the user confirms (stories 22, 57).
  public init(
    sections: [FollowingSection],
    sort: Binding<FollowingSort>,
    showsSort: Bool,
    unsubscribe: @escaping @MainActor ([String]) throws -> Void
  ) {
    self.sections = sections
    self._sort = sort
    self.showsSort = showsSort
    self.unsubscribe = unsubscribe
  }

  private var feeds: [FollowingFeed] { sections.flatMap(\.feeds) }

  private let columns = [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 12)]

  public var body: some View {
    ScrollView {
      if sections.isEmpty {
        ContentUnavailableView(
          FollowingCopy.noFeeds, systemImage: "square.stack", description: Text(FollowingCopy.noFeedsMessage))
          .padding(.top, 40)
      }
      LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
        ForEach(sections) { section in
          Section {
            ForEach(section.feeds) { feed in
              tile(feed)
            }
          } header: {
            if let title = section.title {
              Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(FollowingAccessibilityID.section(section.id))
            }
          }
        }
      }
      .padding()
    }
    .onChange(of: feeds.map(\.id)) { _, _ in
      selection = FollowingSelection.pruned(selection, to: feeds)
    }
    .unsubscribeConfirmation($confirmation) { value in
      do {
        try unsubscribe(value.feedIDs)
        selection.subtract(value.feedIDs)
        if selection.isEmpty { isSelecting = false }
      } catch {
        failed = true
      }
    }
    .alert(FollowingCopy.couldNotSave, isPresented: $failed) {
      Button(FollowingCopy.ok, role: .cancel) {}
    }
    .toolbar {
      ToolbarItem {
        Button(isSelecting ? FollowingCopy.done : FollowingCopy.select) {
          isSelecting.toggle()
          selection = []
        }
        .disabled(feeds.isEmpty && !isSelecting)
        .accessibilityIdentifier(FollowingAccessibilityID.select)
      }
      if isSelecting {
        ToolbarItem {
          Button(selection.isSuperset(of: feeds.map(\.id)) ? FollowingCopy.deselectAll : FollowingCopy.selectAll) {
            selection = FollowingSelection.toggledAll(selection, in: feeds)
          }
          .accessibilityIdentifier(FollowingAccessibilityID.selectAll)
        }
        ToolbarItem {
          Button(role: .destructive) {
            confirmation = UnsubscribeConfirmation(feeds: feeds.filter { selection.contains($0.id) })
          } label: {
            Label(FollowingCopy.unsubscribeEllipsis, systemImage: "minus.circle")
          }
          .disabled(selection.isEmpty)
          .accessibilityIdentifier(FollowingAccessibilityID.unsubscribeSelected)
        }
      }
      if showsSort && !isSelecting {
        ToolbarItem {
          Menu {
            Picker(FollowingCopy.sort, selection: $sort) {
              ForEach(FollowingSort.allCases, id: \.self) { option in
                Text(FollowingCopy.title(for: option))
                  .tag(option)
                  .accessibilityIdentifier(FollowingAccessibilityID.sortOption(option))
              }
            }
          } label: {
            Label(FollowingCopy.sort, systemImage: "arrow.up.arrow.down")
          }
          .accessibilityIdentifier(FollowingAccessibilityID.sort)
        }
      }
    }
  }
}

extension FollowingGridView {
  /// Opens the feed (story 51), or in select mode toggles it (story 57).
  @ViewBuilder private func tile(_ feed: FollowingFeed) -> some View {
    if isSelecting {
      let isSelected = selection.contains(feed.id)
      Button {
        if isSelected { selection.remove(feed.id) } else { selection.insert(feed.id) }
      } label: {
        FollowingTile(feed: feed, isSelected: isSelected)
      }
      .buttonStyle(.plain)
    } else {
      NavigationLink(value: ShellDestination.feed(id: feed.id)) {
        FollowingTile(feed: feed)
      }
      .buttonStyle(.plain)
      .contextMenu {
        Button(role: .destructive) {
          confirmation = UnsubscribeConfirmation(feeds: [feed])
        } label: {
          Label(FollowingCopy.unsubscribeEllipsis, systemImage: "minus.circle")
        }
      }
    }
  }
}

/// One feed: icon (or monogram), name, unread count.
struct FollowingTile: View {
  let feed: FollowingFeed
  /// `nil` outside select mode.
  var isSelected: Bool? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top) {
        FollowingIcon(feed: feed)
        Spacer(minLength: 4)
        if feed.problem != nil {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .help(FollowingCopy.notUpdating)
        }
        if let isSelected {
          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .font(.title3)
        } else if feed.unreadCount > 0 {
          Text(feed.unreadCount, format: .number)
            .font(.caption.bold().monospacedDigit())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(.tint))
            .foregroundStyle(.white)
        }
      }
      Text(feed.title)
        .font(.subheadline.weight(.medium))
        .lineLimit(2)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(12)
    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
    .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5)))
    .contentShape(RoundedRectangle(cornerRadius: 12))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(feed.title)
    .accessibilityValue(FollowingCopy.tileValue(unread: feed.unreadCount, problem: feed.problem))
    .accessibilityAddTraits(isSelected == true ? .isSelected : [])
    .accessibilityIdentifier(FollowingAccessibilityID.tile(feed.id))
  }
}

/// The feed's icon (story 18), or its first letter while loading, without one, or when it fails.
struct FollowingIcon: View {
  let feed: FollowingFeed
  var size: CGFloat = 36

  var body: some View {
    Group {
      if let url = feed.iconURL {
        AsyncImage(url: url) { phase in
          if let image = phase.image {
            image.resizable().scaledToFill()
          } else {
            monogram
          }
        }
      } else {
        monogram
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    .accessibilityHidden(true)
  }

  private var monogram: some View {
    ZStack {
      RoundedRectangle(cornerRadius: size * 0.22).fill(.tint.opacity(0.2))
      Text(feed.monogram).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.tint)
    }
  }
}
#endif
