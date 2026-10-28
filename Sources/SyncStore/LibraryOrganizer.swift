import Foundation
import SwiftData

/// Organizing the library (AUR-51): rename a feed locally, create / rename / delete folders, and
/// set which folders a feed is in. One place for the rules, shared by Feed management and the
/// Following screens (AUR-49). Nonisolated; call on the context's own actor.
///
/// - Folder names are trimmed and must be non-empty. Two folders can't share a name under
///   ``FolderNameKey`` (case and spacing don't count); renaming a folder to another spelling of its
///   own name is allowed.
/// - New folders go last: `sortOrder` = existing max + 1 (the OPML import rule).
/// - Deleting a folder removes only the folder: `Folder.feeds` is `.nullify`, so its feeds stay
///   subscribed (and in their other folders).
/// - A custom feed name that is empty or equal to the feed's own title clears `customTitle`.
/// - Every write saves immediately and rolls back on a failed save. Sync picks the change up from
///   its snapshot diff; callers notify it (`localChangesDidOccur`).
public enum LibraryOrganizer {
  public enum EditError: Error, Equatable, Sendable {
    case emptyFolderName
    /// Another folder already has this name (`existingName` is its spelling).
    case folderNameTaken(existingName: String)
    case folderNotFound(id: String)
    case feedNotFound(normalizedURL: String)
  }

  // MARK: - Feeds

  /// Sets (or clears) the feed's local display name. Returns whether anything changed.
  @discardableResult
  public static func renameFeed(normalizedURL: String, to name: String?, in context: ModelContext) throws -> Bool {
    let feed = try existingFeed(normalizedURL, in: context)
    let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let custom: String? = trimmed.isEmpty || trimmed == feed.title ? nil : trimmed
    guard feed.customTitle != custom else { return false }
    feed.customTitle = custom
    try save(context)
    return true
  }

  /// Makes the feed a member of exactly `folderIDs` (a feed can be in several folders). Returns
  /// whether anything changed.
  @discardableResult
  public static func setFolders(
    _ folderIDs: Set<String>, forFeed normalizedURL: String, in context: ModelContext
  ) throws -> Bool {
    let feed = try existingFeed(normalizedURL, in: context)
    let folders = try context.fetch(FetchDescriptor<Folder>())
    if let missing = folderIDs.first(where: { id in !folders.contains { $0.id == id } }) {
      throw EditError.folderNotFound(id: missing)
    }
    var changed = false
    for folder in folders {
      let isMember = folder.feeds.contains { $0.normalizedURL == normalizedURL }
      let wanted = folderIDs.contains(folder.id)
      if wanted, !isMember {
        folder.feeds.append(feed)
        changed = true
      } else if !wanted, isMember {
        folder.feeds.removeAll { $0.normalizedURL == normalizedURL }
        changed = true
      }
    }
    if changed { try save(context) }
    return changed
  }

  // MARK: - Folders

  /// Creates an empty folder at the end of the list.
  @discardableResult
  public static func createFolder(named name: String, in context: ModelContext) throws -> Folder {
    let folders = try context.fetch(FetchDescriptor<Folder>())
    let trimmed = try validatedName(name, among: folders, excluding: nil)
    let folder = Folder(name: trimmed, sortOrder: nextSortOrder(after: folders))
    context.insert(folder)
    try save(context)
    return folder
  }

  /// Renames a folder; its id (sync identity) and memberships don't change.
  public static func renameFolder(id: String, to name: String, in context: ModelContext) throws {
    let folders = try context.fetch(FetchDescriptor<Folder>())
    guard let folder = folders.first(where: { $0.id == id }) else { throw EditError.folderNotFound(id: id) }
    let trimmed = try validatedName(name, among: folders, excluding: id)
    guard folder.name != trimmed else { return }
    folder.name = trimmed
    try save(context)
  }

  /// Deletes a folder. Its feeds stay subscribed.
  public static func deleteFolder(id: String, in context: ModelContext) throws {
    var descriptor = FetchDescriptor<Folder>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    guard let folder = try context.fetch(descriptor).first else { throw EditError.folderNotFound(id: id) }
    context.delete(folder)
    try save(context)
  }

  /// `sortOrder` for a folder added after `folders`.
  public static func nextSortOrder(after folders: [Folder]) -> Int {
    (folders.map(\.sortOrder).max() ?? -1) + 1
  }

  // MARK: - Helpers

  private static func validatedName(_ name: String, among folders: [Folder], excluding id: String?) throws -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw EditError.emptyFolderName }
    let key = FolderNameKey.key(trimmed)
    if let clash = folders.first(where: { $0.id != id && FolderNameKey.key($0.name) == key }) {
      throw EditError.folderNameTaken(existingName: clash.name)
    }
    return trimmed
  }

  private static func existingFeed(_ normalizedURL: String, in context: ModelContext) throws -> Feed {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == normalizedURL })
    descriptor.fetchLimit = 1
    guard let feed = try context.fetch(descriptor).first else {
      throw EditError.feedNotFound(normalizedURL: normalizedURL)
    }
    return feed
  }

  private static func save(_ context: ModelContext) throws {
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }
}
