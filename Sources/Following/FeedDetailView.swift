#if canImport(SwiftUI)
import SwiftUI

/// What the feed screen can do; the app wires these to `FollowingActions` and the refresh
/// coordinator. A throw shows "Couldn't Save the Change" and leaves the screen as it was.
public struct FeedDetailActions {
  public var markAllRead: @MainActor () async throws -> Void
  public var retry: @MainActor () async -> Void
  public var refresh: @MainActor () async -> Void
  public var rename: @MainActor (String) throws -> Void
  public var unsubscribe: @MainActor () throws -> Void

  public init(
    markAllRead: @escaping @MainActor () async throws -> Void,
    retry: @escaping @MainActor () async -> Void,
    refresh: @escaping @MainActor () async -> Void,
    rename: @escaping @MainActor (String) throws -> Void,
    unsubscribe: @escaping @MainActor () throws -> Void
  ) {
    self.markAllRead = markAllRead
    self.retry = retry
    self.refresh = refresh
    self.rename = rename
    self.unsubscribe = unsubscribe
  }
}

/// One feed (AUR-49 stories 51–57): its items newest first with an All / Unread switch, Mark All
/// Read, its last successful update and any health problem with Retry Now, and Rename… /
/// Unsubscribe… (confirmed) under More. Items open in the reader once AUR-50 lands.
public struct FeedDetailView: View {
  private let feed: FollowingFeed
  private let items: [FollowingItem]
  @Binding private var filter: FeedDetailFilter
  private let actions: FeedDetailActions

  @State private var confirmation: UnsubscribeConfirmation?
  @State private var isRenaming = false
  @State private var newName = ""
  @State private var failed = false

  public init(feed: FollowingFeed, items: [FollowingItem], filter: Binding<FeedDetailFilter>, actions: FeedDetailActions) {
    self.feed = feed
    self.items = items
    self._filter = filter
    self.actions = actions
  }

  public var body: some View {
    let rows = FeedDetail.rows(items, filter: filter)
    List {
      Section {
        status
      }
      Section {
        ForEach(rows) { item in
          FeedItemRow(item: item)
        }
      }
    }
    .overlay {
      if rows.isEmpty { empty }
    }
    .safeAreaInset(edge: .top) {
      Picker(FollowingCopy.title(for: filter), selection: $filter) {
        ForEach(FeedDetailFilter.allCases, id: \.self) { option in
          Text(FollowingCopy.title(for: option)).tag(option)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .accessibilityIdentifier(FollowingAccessibilityID.filter)
      .padding(.horizontal)
      .padding(.vertical, 6)
      .background(.bar)
    }
    .refreshable { await actions.refresh() }
    .toolbar {
      ToolbarItem {
        Button {
          Task { await performAsync { try await actions.markAllRead() } }
        } label: {
          Label(FollowingCopy.markAllRead, systemImage: "checkmark.circle")
        }
        .disabled(!FeedDetail.canMarkAllRead(items))
        .accessibilityIdentifier(FollowingAccessibilityID.markAllRead)
      }
      ToolbarItem {
        Menu {
          Button {
            newName = feed.title
            isRenaming = true
          } label: {
            Label(FollowingCopy.rename, systemImage: "pencil")
          }
          .accessibilityIdentifier(FollowingAccessibilityID.rename)
          Button(role: .destructive) {
            confirmation = UnsubscribeConfirmation(feeds: [feed])
          } label: {
            Label(FollowingCopy.unsubscribeEllipsis, systemImage: "minus.circle")
          }
          .accessibilityIdentifier(FollowingAccessibilityID.unsubscribe)
        } label: {
          Label(FollowingCopy.more, systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier(FollowingAccessibilityID.more)
      }
    }
    .unsubscribeConfirmation($confirmation) { _ in
      perform { try actions.unsubscribe() }
    }
    .alert(FollowingCopy.renameTitle, isPresented: $isRenaming) {
      TextField(FollowingCopy.name, text: $newName)
        .accessibilityIdentifier(FollowingAccessibilityID.renameField)
      Button(FollowingCopy.save) { perform { try actions.rename(newName) } }
      Button(FollowingCopy.cancel, role: .cancel) {}
    } message: {
      Text(FollowingCopy.renameMessage)
    }
    .alert(FollowingCopy.couldNotSave, isPresented: $failed) {
      Button(FollowingCopy.ok, role: .cancel) {}
    }
  }

  /// Story 22: when it last updated; story 57: why it isn't updating, with Retry Now.
  @ViewBuilder private var status: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      Text(FollowingCopy.lastUpdated(feed.lastSuccessfulUpdate, now: context.date))
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier(FollowingAccessibilityID.lastUpdated)
    }
    if let problem = feed.problem {
      VStack(alignment: .leading, spacing: 8) {
        Label(FollowingCopy.problemMessage(problem), systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(FollowingCopy.problemMessage(problem))
          .accessibilityIdentifier(FollowingAccessibilityID.problem)
        Button(FollowingCopy.retryNow) {
          Task { await actions.retry() }
        }
        .accessibilityIdentifier(FollowingAccessibilityID.retry)
      }
    }
  }

  private var empty: some View {
    Group {
      switch filter {
      case .all:
        ContentUnavailableView(
          FollowingCopy.noItems, systemImage: "tray", description: Text(FollowingCopy.noItemsMessage))
      case .unread:
        ContentUnavailableView(
          FollowingCopy.noUnreadItems, systemImage: "checkmark.circle",
          description: Text(FollowingCopy.noUnreadItemsMessage))
      }
    }
    .padding(.top, 80)
    .allowsHitTesting(false)
  }

  private func perform(_ change: () throws -> Void) {
    do { try change() } catch { failed = true }
  }

  private func performAsync(_ change: () async throws -> Void) async {
    do { try await change() } catch { failed = true }
  }
}

/// A title, its date, and a dot while unread.
struct FeedItemRow: View {
  let item: FollowingItem

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Circle()
        .fill(item.isUnread ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
        .frame(width: 8, height: 8)
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
          .font(.body.weight(item.isUnread ? .semibold : .regular))
          .lineLimit(3)
        Text(item.date, format: .dateTime.month().day().hour().minute())
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(item.isUnread ? FollowingCopy.unreadState : "")
    .accessibilityIdentifier(FollowingAccessibilityID.item(item.id))
  }
}

extension View {
  /// The unsubscribe question (stories 22, 57): nothing is removed until the destructive button.
  func unsubscribeConfirmation(
    _ confirmation: Binding<UnsubscribeConfirmation?>,
    onConfirm: @escaping (UnsubscribeConfirmation) -> Void
  ) -> some View {
    confirmationDialog(
      confirmation.wrappedValue?.title ?? "",
      isPresented: Binding(
        get: { confirmation.wrappedValue != nil },
        set: { if !$0 { confirmation.wrappedValue = nil } }),
      titleVisibility: .visible,
      presenting: confirmation.wrappedValue
    ) { value in
      Button(value.confirmLabel, role: .destructive) { onConfirm(value) }
        .accessibilityIdentifier(FollowingAccessibilityID.confirmUnsubscribe)
      Button(FollowingCopy.cancel, role: .cancel) {}
    } message: { value in
      Text(value.message)
    }
  }
}
#endif
