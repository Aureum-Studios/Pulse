import Foundation

/// The one place SyncStore decides when two folder names are "the same folder" (AUR-67).
///
/// Case- and spacing-insensitive: trims, collapses internal whitespace runs (including NBSP,
/// zero-width space and BOM) to one space, lowercases. `"  Tech   News "` and `"tech news"` are the
/// same folder. Shared by the sync-time folder merge (``FolderMergeStep``) and the OPML import
/// adapter (`SyncStoreOPMLLibrary`), and kept equivalent to `OPMLFolderName.key` in OPMLService
/// (which can't depend on SyncStore); a test pins the two together.
public enum FolderNameKey {
  public static func key(_ name: String) -> String {
    name.split(whereSeparator: { $0.isWhitespace || $0 == "\u{00A0}" || $0 == "\u{200B}" || $0 == "\u{FEFF}" })
      .joined(separator: " ")
      .lowercased()
  }
}
