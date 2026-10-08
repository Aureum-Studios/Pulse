import Foundation
import SwiftData

@Model
public final class Folder {
  /// Stable cross-device identity (UUID by default). Sync keys folders and memberships by
  /// this id, so renaming a folder never changes its identity.
  @Attribute(.unique) public var id: String
  public var name: String
  public var sortOrder: Int

  /// M2M with Feed. Deleting a folder nullifies membership only — feeds stay subscribed.
  @Relationship(deleteRule: .nullify)
  public var feeds: [Feed]

  public init(id: String = UUID().uuidString, name: String, sortOrder: Int = 0) {
    self.id = id
    self.name = name
    self.sortOrder = sortOrder
    self.feeds = []
  }
}
