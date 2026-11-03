#if canImport(SwiftUI)
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

private typealias ID = FeedManagementAccessibilityID
private typealias Copy = FeedManagementCopy

// MARK: - Export

extension OPMLExportFile: Transferable {
  /// `.opml` (an XML subtype); plain XML where the system doesn't know the extension.
  public static var opmlType: UTType { UTType(filenameExtension: "opml", conformingTo: .xml) ?? .xml }

  public static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: opmlType) { file in
      SentTransferredFile(try await file.write())
    }
    .suggestedFileName { $0.filename }
  }
}

/// `.opml` files, plus plain XML because many exports are saved as `.xml`.
private let opmlImportTypes: [UTType] = [UTType(filenameExtension: "opml", conformingTo: .xml), .xml].compactMap { $0 }

// MARK: - Entry points

/// The toolbar menu on Following and folder screens: Add Feed, New Folder, Import and Export OPML.
public struct FeedManagementMenu: View {
  let model: FeedManagementModel

  public init(model: FeedManagementModel) {
    self.model = model
  }

  public var body: some View {
    Menu {
      Button(Copy.addFeed, systemImage: "plus") { model.showAddFeed() }
        .accessibilityIdentifier(ID.menuAddFeed)
      Button(Copy.newFolder, systemImage: "folder.badge.plus") { model.showNewFolder() }
        .accessibilityIdentifier(ID.menuNewFolder)
      Divider()
      Button(Copy.importOPML, systemImage: "square.and.arrow.down") { model.startImport() }
        .accessibilityIdentifier(ID.menuImport)
      ShareLink(item: model.exportFile, preview: SharePreview(model.exportFile.filename)) {
        Label(Copy.exportOPML, systemImage: "square.and.arrow.up")
      }
      .accessibilityIdentifier(ID.menuExport)
    } label: {
      Label(Copy.menuTitle, systemImage: "plus")
    }
    .accessibilityIdentifier(ID.menu)
  }
}

/// Feeds & Folders: every folder (create, rename, delete) and feed (rename, folders), plus OPML
/// import/export. Pair with ``SwiftUICore/View/feedManagementPresentations(_:library:)``.
public struct FeedManagementView: View {
  let model: FeedManagementModel
  let library: ManagedLibrary

  public init(model: FeedManagementModel, library: ManagedLibrary) {
    self.model = model
    self.library = library
  }

  public var body: some View {
    List {
      Section {
        Button(Copy.addFeed, systemImage: "plus") { model.showAddFeed() }
          .accessibilityIdentifier(ID.manageAddFeed)
      }
      Section {
        Button(Copy.importOPML, systemImage: "square.and.arrow.down") { model.startImport() }
          .accessibilityIdentifier(ID.manageImport)
        ShareLink(item: model.exportFile, preview: SharePreview(model.exportFile.filename)) {
          Label(Copy.exportOPML, systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier(ID.manageExport)
      } header: {
        Text(Copy.opmlSection)
      } footer: {
        Text(Copy.opmlFooter)
      }
      Section(Copy.foldersSection) {
        ForEach(library.folders) { folder in
          FolderRow(folder: folder, feedCount: library.feeds(in: folder.id).count, model: model)
        }
        if library.folders.isEmpty {
          Text(Copy.noFolders).foregroundStyle(.secondary)
        }
        Button(Copy.newFolder, systemImage: "folder.badge.plus") { model.showNewFolder() }
          .accessibilityIdentifier(ID.manageNewFolder)
      }
      Section(Copy.feedsSection) {
        ForEach(library.feeds) { feed in
          Button {
            model.showEdit(feed)
          } label: {
            FeedRowLabel(feed: feed, folders: library.folders)
          }
          .foregroundStyle(.primary)
          .accessibilityIdentifier(ID.feedRow(feed.displayName))
        }
        if library.feeds.isEmpty {
          Text(Copy.noFeeds).foregroundStyle(.secondary)
        }
      }
    }
    .accessibilityIdentifier(ID.manageScreen)
    .navigationTitle(Copy.manageTitle)
  }
}

private struct FolderRow: View {
  let folder: ManagedFolder
  let feedCount: Int
  let model: FeedManagementModel

  var body: some View {
    // Read in `body` so the row redraws when its confirmation opens or closes.
    let isPendingDeletion = model.folderPendingDeletion?.id == folder.id
    HStack {
      Label(folder.name, systemImage: "folder")
      Spacer()
      Text(Copy.feedCount(feedCount)).foregroundStyle(.secondary)
      // Plain buttons, not a `Menu`: in a List row inside the Manage sheet the menu's tap opened
      // nothing under XCUITest (AUR-51 journey), and two direct targets are one tap fewer anyway.
      actionButton(Copy.renameFolder, systemImage: "pencil", id: ID.folderRename(folder.name)) {
        model.showRename(folder)
      }
      actionButton(Copy.deleteFolder, systemImage: "trash", id: ID.folderDelete(folder.name), role: .destructive) {
        model.requestDelete(folder)
      }
      // On the row's own delete button, not the whole sheet: iOS 26 anchors a confirmation dialog
      // to the view it's attached to, and one on the Manage sheet's NavigationStack never showed
      // (AUR-51 journey). The swipe action asks through the same button.
      .confirmationDialog(
        Copy.deleteFolderTitle(folder.name),
        isPresented: Binding(
          get: { isPendingDeletion },
          set: { if !$0, isPendingDeletion { model.folderPendingDeletion = nil } }),
        titleVisibility: .visible
      ) {
        Button(Copy.deleteFolderConfirm, role: .destructive) { model.confirmDelete() }
          .accessibilityIdentifier(ID.deleteConfirm)
        Button(Copy.cancel, role: .cancel) { model.folderPendingDeletion = nil }
      } message: {
        Text(Copy.deleteFolderMessage)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(ID.folderRow(folder.name))
    .swipeActions {
      Button(Copy.deleteFolder, role: .destructive) { model.requestDelete(folder) }
      Button(Copy.renameFolder) { model.showRename(folder) }
    }
  }

  private func actionButton(
    _ title: String, systemImage: String, id: String, role: ButtonRole? = nil, action: @escaping () -> Void
  ) -> some View {
    Button(role: role, action: action) {
      Image(systemName: systemImage)
        .frame(minWidth: 44, minHeight: 44)  // the minimum hit target
        .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)  // only the icon taps, not the whole row
    .accessibilityLabel(Text("\(title) \(folder.name)"))
    .accessibilityIdentifier(id)
  }
}

private struct FeedRowLabel: View {
  let feed: ManagedFeed
  let folders: [ManagedFolder]

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(feed.displayName)
      let names = folders.filter { feed.folderIDs.contains($0.id) }.map(\.name)
      if !names.isEmpty {
        Text(names.joined(separator: ", "))
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
  }
}

// MARK: - Presentations

extension View {
  /// The sheets, file importer and alerts behind ``FeedManagementMenu`` and
  /// ``FeedManagementView``. `library` lists the folders the Edit Feed sheet offers.
  public func feedManagementPresentations(_ model: FeedManagementModel, library: ManagedLibrary) -> some View {
    modifier(FeedManagementPresentations(model: model, library: library))
  }
}

private struct FeedManagementPresentations: ViewModifier {
  @Bindable var model: FeedManagementModel
  let library: ManagedLibrary

  func body(content: Content) -> some View {
    content
      .sheet(item: $model.sheet, onDismiss: { model.dismissSheet() }) { sheet in
        NavigationStack { sheetContent(sheet) }
          #if os(macOS)
          .frame(minWidth: 420, minHeight: 320)
          #endif
      }
      .fileImporter(isPresented: $model.isImportingOPML, allowedContentTypes: opmlImportTypes) { result in
        let file = result.flatMap { url in Result { try Self.read(url) } }
        Task { await model.importOPML(file) }
      }
      .alert(
        model.alertTitle ?? Copy.saveFailedTitle,
        isPresented: Binding(get: { model.alertMessage != nil }, set: { if !$0 { model.dismissAlert() } })
      ) {
        Button(Copy.ok) { model.dismissAlert() }
      } message: {
        Text(model.alertMessage ?? "")
      }
  }

  @ViewBuilder private func sheetContent(_ sheet: FeedManagementModel.Sheet) -> some View {
    switch sheet {
    case .addFeed:
      if let flow = model.addFlow {
        AddFeedView(flow: flow) { model.dismissSheet() }
      }
    case .newFolder:
      FolderNameView(title: Copy.newFolderTitle, initialName: "", model: model)
    case .renameFolder(let folder):
      FolderNameView(title: Copy.renameFolderTitle, initialName: folder.name, model: model)
    case .editFeed(let feed):
      EditFeedView(feed: feed, folders: library.folders, model: model)
    case .importSummary(let summary):
      ImportSummaryView(summary: summary) { model.dismissSheet() }
    }
  }

  private static func read(_ url: URL) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try Data(contentsOf: url)
  }
}

// MARK: - Add Feed

struct AddFeedView: View {
  @Bindable var flow: AddFeedFlow
  let onDone: () -> Void
  @FocusState private var fieldFocused: Bool

  var body: some View {
    Form {
      switch flow.step {
      case .entering:
        entering
      case .choosing(let choices):
        choosing(choices)
      case .added(let title):
        result(Copy.added(title), systemImage: "checkmark.circle.fill")
      case .alreadyFollowing(let title):
        result(Copy.alreadyFollowing(title), systemImage: "exclamationmark.circle.fill")
      }
    }
    .navigationTitle(Copy.addFeedTitle)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar { toolbar }
    .disabled(flow.isWorking)
    .onChange(of: flow.errorMessage) { _, message in
      guard let message else { return }
      AccessibilityNotification.Announcement(message).post()
    }
  }

  @ViewBuilder private var entering: some View {
    Section {
      TextField(Copy.addFeedPlaceholder, text: $flow.address)
        .textContentType(.URL)
        .autocorrectionDisabled()
        #if os(iOS)
        .keyboardType(.URL)
        .textInputAutocapitalization(.never)
        .submitLabel(.go)
        #endif
        .focused($fieldFocused)
        .onSubmit { Task { await flow.submit() } }
        .onChange(of: flow.address) { flow.addressDidChange() }
        .accessibilityIdentifier(ID.addField)
    } footer: {
      VStack(alignment: .leading, spacing: 6) {
        status
        Text(Copy.addFeedFooter)
      }
    }
    .onAppear { fieldFocused = true }
  }

  @ViewBuilder private var status: some View {
    if flow.isWorking {
      HStack(spacing: 6) {
        ProgressView()
        Text(Copy.addFeedWorking)
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier(ID.addWorking)
    } else if let message = flow.errorMessage {
      Text(message)
        .foregroundStyle(.red)
        .accessibilityIdentifier(ID.addError)
    }
  }

  @ViewBuilder private func choosing(_ choices: [FeedChoice]) -> some View {
    Section {
      ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
        Button {
          Task { await flow.choose(choice) }
        } label: {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(choice.title).foregroundStyle(.primary)
              Text(choice.url.absoluteString)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            Spacer()
            if choice.isFollowed {
              Text(Copy.followingBadge).font(.footnote).foregroundStyle(.secondary)
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(ID.choice(index))
      }
    } header: {
      // On the header, not the Section: a Section isn't an element, so its
      // identifier would land on every row and hide each choice's own.
      Text(Copy.chooseFeedTitle).accessibilityIdentifier(ID.chooser)
    } footer: {
      VStack(alignment: .leading, spacing: 6) {
        status
        Text(Copy.chooseFeedFooter)
      }
    }
  }

  @ViewBuilder private func result(_ text: String, systemImage: String) -> some View {
    Section {
      Label(text, systemImage: systemImage)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(ID.addResult)
      Button(Copy.addAnother) { flow.startOver() }
        .accessibilityIdentifier(ID.addAnother)
    }
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    switch flow.step {
    case .entering, .choosing:
      ToolbarItem(placement: .cancellationAction) {
        Button(Copy.cancel, action: onDone).accessibilityIdentifier(ID.addCancel)
      }
    case .added, .alreadyFollowing:
      ToolbarItem(placement: .confirmationAction) {
        Button(Copy.done, action: onDone).accessibilityIdentifier(ID.addDone)
      }
    }
    if flow.step == .entering {
      ToolbarItem(placement: .confirmationAction) {
        Button(Copy.addFeedConfirm) { Task { await flow.submit() } }
          .disabled(flow.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .accessibilityIdentifier(ID.addConfirm)
      }
    }
  }
}

// MARK: - Folder name

struct FolderNameView: View {
  let title: String
  let model: FeedManagementModel
  @State private var name: String
  @FocusState private var fieldFocused: Bool

  init(title: String, initialName: String, model: FeedManagementModel) {
    self.title = title
    self.model = model
    _name = State(initialValue: initialName)
  }

  var body: some View {
    Form {
      Section {
        TextField(Copy.folderNamePlaceholder, text: $name)
          .focused($fieldFocused)
          .onSubmit(save)
          .onChange(of: name) { model.folderNameDidChange() }
          .accessibilityIdentifier(ID.folderNameField)
      } footer: {
        if let error = model.folderNameError {
          Text(error).foregroundStyle(.red).accessibilityIdentifier(ID.folderNameError)
        }
      }
    }
    .navigationTitle(title)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(Copy.cancel) { model.dismissSheet() }.accessibilityIdentifier(ID.folderNameCancel)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(Copy.save, action: save)
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .accessibilityIdentifier(ID.folderNameSave)
      }
    }
    .onAppear { fieldFocused = true }
    .onChange(of: model.folderNameError) { _, message in
      guard let message else { return }
      AccessibilityNotification.Announcement(message).post()
    }
  }

  private func save() {
    model.saveFolderName(name)
  }
}

// MARK: - Edit Feed

struct EditFeedView: View {
  let feed: ManagedFeed
  let folders: [ManagedFolder]
  let model: FeedManagementModel
  @State private var name: String
  @State private var folderIDs: Set<String>

  init(feed: ManagedFeed, folders: [ManagedFolder], model: FeedManagementModel) {
    self.feed = feed
    self.folders = folders
    self.model = model
    _name = State(initialValue: feed.customTitle ?? "")
    _folderIDs = State(initialValue: feed.folderIDs)
  }

  var body: some View {
    Form {
      Section {
        TextField(Copy.feedNameLabel, text: $name, prompt: Text(feed.title ?? feed.id))
          .accessibilityIdentifier(ID.feedNameField)
      } header: {
        Text(Copy.feedNameLabel)
      } footer: {
        Text(Copy.feedNameFooter)
      }
      Section(Copy.feedFoldersSection) {
        ForEach(folders) { folder in
          Toggle(folder.name, isOn: membership(folder.id))
            .accessibilityIdentifier(ID.feedFolderToggle(folder.name))
        }
        if folders.isEmpty {
          Text(Copy.feedNoFolders).foregroundStyle(.secondary)
        }
      }
    }
    .navigationTitle(Copy.editFeedTitle)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(Copy.cancel) { model.dismissSheet() }.accessibilityIdentifier(ID.feedCancel)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(Copy.save) { model.saveFeed(feed, name: name, folderIDs: folderIDs) }
          .accessibilityIdentifier(ID.feedSave)
      }
    }
  }

  private func membership(_ id: String) -> Binding<Bool> {
    Binding(
      get: { folderIDs.contains(id) },
      set: { isMember in
        if isMember { folderIDs.insert(id) } else { folderIDs.remove(id) }
      })
  }
}

// MARK: - Import summary

struct ImportSummaryView: View {
  let summary: OPMLImportSummaryCopy
  let onDone: () -> Void

  var body: some View {
    List {
      Section {
        ForEach(summary.counts + summary.folders, id: \.self) { line in
          LabeledContent(line.label, value: line.value)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(line.key.map(ID.importCount) ?? "")
        }
        if let note = summary.note {
          Text(note).font(.footnote).foregroundStyle(.secondary)
        }
      }
      if !summary.skipped.isEmpty {
        Section(Copy.importSkippedSection) { entries(summary.skipped) }
      }
      if !summary.failed.isEmpty {
        Section(Copy.importFailedSection) { entries(summary.failed) }
      }
    }
    .accessibilityIdentifier(ID.importSummary)
    .navigationTitle(Copy.importSummaryTitle)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(Copy.done, action: onDone).accessibilityIdentifier(ID.importSummaryDone)
      }
    }
  }

  private func entries(_ lines: [OPMLImportSummaryCopy.Line]) -> some View {
    ForEach(lines, id: \.self) { line in
      VStack(alignment: .leading, spacing: 2) {
        Text(line.label)
        Text(line.value).font(.footnote).foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
    }
  }
}
#endif
