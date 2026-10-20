#if canImport(SwiftUI)
import StarterCatalog
import SwiftUI
import UniformTypeIdentifiers

/// `OnboardingView` plus its routes (AUR-70): starter picker and Paste URL sheets, and the OPML
/// file importer. All decisions live in `OnboardingRouter`; this only presents them.
public struct OnboardingHost: View {
  @Bindable private var router: OnboardingRouter
  private let onAnnounced: (OnboardingStep) -> Void

  /// - Parameter onAnnounced: see `OnboardingView`; pass `FirstRunPresentation.didAnnounce`.
  public init(router: OnboardingRouter, onAnnounced: @escaping (OnboardingStep) -> Void) {
    self.router = router
    self.onAnnounced = onAnnounced
  }

  public var body: some View {
    OnboardingView(model: router.model, onChoose: { router.choose($0) }, onAnnounced: onAnnounced)
      .sheet(item: $router.sheet) { sheet in
        NavigationStack {
          switch sheet {
          case .starterPicker: StarterPickerView(router: router)
          case .pasteURL: PasteURLView(router: router)
          }
        }
      }
      .fileImporter(isPresented: $router.isImportingOPML, allowedContentTypes: Self.opmlTypes) { result in
        let file = result.flatMap { url in Result { try Self.read(url) } }
        Task { await router.importOPML(file) }
      }
  }

  /// `.opml` files, plus plain XML because many exports are saved as `.xml`.
  static var opmlTypes: [UTType] {
    [UTType(filenameExtension: "opml", conformingTo: .xml), .xml].compactMap { $0 }
  }

  private static func read(_ url: URL) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try Data(contentsOf: url)
  }
}

/// Starter categories over `StarterCatalogSelection`: tap a category to select it (its feeds are
/// listed, each can be unticked), then Add feeds.
private struct StarterPickerView: View {
  let router: OnboardingRouter
  @Environment(\.locale) private var locale

  var body: some View {
    content
      .navigationTitle(Text(verbatim: OnboardingCopy.starterTitle))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button { router.dismissSheet() } label: { Text(verbatim: OnboardingCopy.cancelTitle) }
            .accessibilityIdentifier(OnboardingAccessibilityID.sheetCancel)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button { Task { await router.confirmStarter() } } label: {
            Text(verbatim: OnboardingCopy.starterConfirmTitle)
          }
          .disabled(!router.canConfirmStarter)
          .accessibilityIdentifier(OnboardingAccessibilityID.starterConfirm)
        }
      }
      .task { await router.loadStarterCatalog() }
  }

  @ViewBuilder private var content: some View {
    if let selection = router.starterSelection {
      List {
        ForEach(selection.catalog.categories) { category in
          Section {
            categoryRow(category, isSelected: selection.isSelected(category.id))
            if selection.isSelected(category.id) {
              ForEach(selection.preview(category.id)) { feed in
                feedRow(feed)
              }
            }
          }
        }
      }
    } else if router.starterCatalogFailed {
      VStack(spacing: 12) {
        Text(verbatim: OnboardingCopy.starterLoadFailed)
        Button { Task { await router.loadStarterCatalog() } } label: {
          Text(verbatim: OnboardingCopy.retryTitle).frame(minWidth: 44, minHeight: 44)
        }
      }
      .padding()
    } else {
      ProgressView()
    }
  }

  private func categoryRow(_ category: StarterCategory, isSelected: Bool) -> some View {
    Button { router.toggleCategory(category.id) } label: {
      Label {
        Text(verbatim: category.displayName(locale: locale)).foregroundStyle(.primary)
      } icon: {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier(OnboardingAccessibilityID.starterCategory(category.id))
  }

  private func feedRow(_ feed: StarterFeed) -> some View {
    Toggle(
      isOn: Binding(
        get: { router.starterSelection?.isIncluded(feed) ?? false },
        set: { router.setFeed(feed, included: $0) }
      )
    ) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: feed.title)
        if let summary = feed.summary?.resolved(for: locale) {
          Text(verbatim: summary).font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }
}

/// Paste URL entry. Validation (`PastedFeedURL`) happens in the router before any request; a
/// rejection stays here with its message (also announced for VoiceOver).
private struct PasteURLView: View {
  let router: OnboardingRouter
  @State private var text = ""

  var body: some View {
    Form {
      Section {
        TextField(text: $text, prompt: Text(verbatim: OnboardingCopy.pasteURLPlaceholder)) {
          Text(verbatim: OnboardingCopy.pasteURLPlaceholder)
        }
        .autocorrectionDisabled()
        #if os(iOS)
          .keyboardType(.URL)
          .textContentType(.URL)
          .textInputAutocapitalization(.never)
        #endif
        .onSubmit(submit)
        .onChange(of: text) { router.pastedTextDidChange() }
        .accessibilityIdentifier(OnboardingAccessibilityID.pasteField)
      } footer: {
        if let rejection = router.pasteRejection {
          Text(verbatim: rejection.message)
            .foregroundStyle(.red)
            .accessibilityIdentifier(OnboardingAccessibilityID.pasteError)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(Text(verbatim: OnboardingChoice.pasteURL.title))
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button { router.dismissSheet() } label: { Text(verbatim: OnboardingCopy.cancelTitle) }
          .accessibilityIdentifier(OnboardingAccessibilityID.sheetCancel)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(action: submit) { Text(verbatim: OnboardingCopy.pasteURLAddTitle) }
          .accessibilityIdentifier(OnboardingAccessibilityID.pasteAdd)
      }
    }
    .onChange(of: router.pasteRejection) { _, rejection in
      if let rejection { AccessibilityNotification.Announcement(rejection.message).post() }
    }
  }

  private func submit() {
    Task { await router.submitPastedURL(text) }
  }
}
#endif
