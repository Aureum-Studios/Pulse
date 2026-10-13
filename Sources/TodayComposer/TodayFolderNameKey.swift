import Foundation

/// Folder-name normalisation for Today's folder ordering. A copy of SyncStore's `FolderNameKey`
/// (TodayComposer can't depend on SyncStore, which needs SwiftData); `TodayComposerParityTests`
/// pins the two together on Apple platforms.
///
/// Trims, collapses whitespace runs (including NBSP, zero-width space and BOM) to one space,
/// lowercases.
enum TodayFolderNameKey {
  static func key(_ name: String) -> String {
    name.split(whereSeparator: { $0.isWhitespace || $0 == "\u{00A0}" || $0 == "\u{200B}" || $0 == "\u{FEFF}" })
      .joined(separator: " ")
      .lowercased()
  }
}
