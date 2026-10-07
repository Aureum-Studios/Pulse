import Foundation
import SwiftData

@Model
public final class Folder {
  public var name: String
  public var sortOrder: Int

  /// M2M with Feed. Deleting a folder nullifies membership only — feeds stay subscribed.
  @Relationship(deleteRule: .nullify)
  public var feeds: [Feed]

  public init(name: String, sortOrder: Int = 0) {
    self.name = name
    self.sortOrder = sortOrder
    self.feeds = []
  }
}
