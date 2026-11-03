import Foundation

/// The one write path for per-item user state that lists use (AUR-52).
///
/// The app's conformer is `ItemStateEdits` (`LibraryActions` target): `setRead(_:itemID:at:)` and
/// `setHidden(_:itemID:at:)` forward to AUR-55's `LibraryMutations` (same signatures), star and
/// save-for-later are edited there until `LibraryMutations` covers them. Each call persists one
/// item's edit (or throws and leaves the library unchanged); `date` is the action time that the
/// flag's sync stamp records.
@MainActor
public protocol ItemStateMutating: AnyObject {
  func setRead(_ read: Bool, itemID: String, at date: Date) async throws
  func setStarred(_ starred: Bool, itemID: String, at date: Date) async throws
  func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) async throws
  func setHidden(_ hidden: Bool, itemID: String, at date: Date) async throws
}
