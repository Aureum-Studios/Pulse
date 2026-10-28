import Foundation

/// The one write path for per-item user state that lists use (AUR-52).
///
/// `setRead(_:itemID:at:)` and `setHidden(_:itemID:at:)` match `LibraryMutations` (AUR-55)
/// exactly, so once it also gains `setStarred` / `setSavedForLater` it conforms with an empty
/// extension and replaces the interim conformer (`ItemStateEdits` in the `LibraryActions` target). Each call
/// persists one item's edit (or throws and leaves the library unchanged); `date` is the action time
/// that the flag's sync stamp records.
@MainActor
public protocol ItemStateMutating: AnyObject {
  func setRead(_ read: Bool, itemID: String, at date: Date) async throws
  func setStarred(_ starred: Bool, itemID: String, at date: Date) async throws
  func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) async throws
  func setHidden(_ hidden: Bool, itemID: String, at date: Date) async throws
}
