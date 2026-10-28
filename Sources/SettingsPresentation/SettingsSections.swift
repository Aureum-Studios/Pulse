#if canImport(SwiftUI)
import SwiftUI

/// Settings → Reading: text size and the unread badge (AUR-52). Values come from and go to the
/// synced Settings row through the closures; each change applies at once (no restart).
public struct ReadingSettingsSection: View {
  private let textSize: Double
  private let setTextSize: (Double) -> Void
  @Binding private var showUnreadBadge: Bool

  public init(textSize: Double, setTextSize: @escaping (Double) -> Void, showUnreadBadge: Binding<Bool>) {
    self.textSize = textSize
    self.setTextSize = setTextSize
    self._showUnreadBadge = showUnreadBadge
  }

  public var body: some View {
    Section {
      Stepper {
        LabeledContent(SettingsCopy.textSizeLabel, value: TextSizeSetting.percentText(textSize))
      } onIncrement: {
        setTextSize(TextSizeSetting.larger(than: textSize))
      } onDecrement: {
        setTextSize(TextSizeSetting.smaller(than: textSize))
      }
      .accessibilityIdentifier("settings.textSize")
      .accessibilityValue(TextSizeSetting.percentText(textSize))

      Text(SettingsCopy.textSizeSample)
        .font(.system(size: 17 * TextSizeSetting.normalizedForDisplay(textSize)))
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("settings.textSize.sample")

      if !TextSizeSetting.isDefault(textSize) {
        Button(SettingsCopy.textSizeReset) { setTextSize(TextSizeSetting.defaultValue) }
          .accessibilityIdentifier("settings.textSize.reset")
      }

      Toggle(SettingsCopy.badgeLabel, isOn: $showUnreadBadge)
        .accessibilityIdentifier("settings.unreadBadge")
    } header: {
      Text(SettingsCopy.readingSection)
    } footer: {
      Text(SettingsCopy.badgeFooter)
    }
  }
}

/// Settings → Storage: cache size and Clear Cached Content, confirmed first (story 130).
public struct StorageSettingsSection: View {
  @Bindable private var model: StorageSettingsModel

  public init(model: StorageSettingsModel) {
    self.model = model
  }

  public var body: some View {
    Section(SettingsCopy.storageSection) {
      LabeledContent(SettingsCopy.cacheSizeLabel, value: model.sizeText)
        .accessibilityIdentifier("settings.cacheSize")
        .accessibilityValue(model.sizeText)
      Button(SettingsCopy.clearCacheButton, role: .destructive) { model.requestClear() }
        .disabled(model.isClearing || model.size == .bytes(0))
        .accessibilityIdentifier("settings.clearCache")
        .confirmationDialog(
          SettingsCopy.clearCacheConfirmTitle,
          isPresented: Binding(get: { model.isConfirmingClear }, set: { if !$0 { model.cancelClear() } }),
          titleVisibility: .visible
        ) {
          Button(SettingsCopy.clearCacheButton, role: .destructive) {
            Task { await model.confirmClear() }
          }
          .accessibilityIdentifier("settings.clearCache.confirm")
        } message: {
          Text(SettingsCopy.clearCacheConfirmMessage)
        }
      if let failure = model.failureMessage {
        Text(failure)
          .font(.footnote)
          .foregroundStyle(.red)
      }
    }
    .task { await model.reload() }
  }
}

/// Settings → iCloud: the sync status line, never blocking.
public struct ICloudStatusSection: View {
  private let row: ICloudStatusRow

  public init(row: ICloudStatusRow) {
    self.row = row
  }

  public var body: some View {
    Section(SettingsCopy.iCloudSection) {
      Label {
        VStack(alignment: .leading, spacing: 2) {
          Text(row.text)
            .fixedSize(horizontal: false, vertical: true)
          if let pending = row.pendingText {
            Text(pending)
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
        }
      } icon: {
        Image(systemName: row.systemImage)
          .foregroundStyle(row.severity == .warning ? .orange : .secondary)
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("settings.iCloudStatus")
    }
  }
}
#endif
