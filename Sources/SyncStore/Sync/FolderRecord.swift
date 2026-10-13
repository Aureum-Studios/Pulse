import Foundation

/// A folder/tag, keyed by `Folder.id`.
///
/// `isDeleted == true` is the **folder-delete tombstone**. Folder ids are never reused, so a
/// deletion is final: no later edit (rename, re-sort, membership) from a stale device revives it.
/// Deleting a folder never unsubscribes its feeds; only the memberships go away with it.
///
/// `mergedInto` (AUR-67) is set on a folder deleted because it was merged into a same-named
/// folder: a **forwarding tombstone**. Late edits aimed at it (a feed filed into it, a rename) by a
/// device that hadn't seen the merge yet are redirected to the surviving folder instead of lost.
/// Limits: a late re-sort (`sortOrder`) of a merged-away folder is not forwarded (the survivor keeps
/// its own order). A client built before AUR-67 decodes records without `mergedInto` and, if it
/// re-saves such a folder record, drops the field; the delete tombstone still holds, only late-edit
/// forwarding through that record is lost.
public struct FolderRecord: Codable, Sendable, Equatable {
  public let folderID: String
  public private(set) var isDeleted: LWWRegister<Bool>
  public private(set) var name: LWWRegister<String>
  public private(set) var sortOrder: LWWRegister<Int>
  public private(set) var mergedInto: LWWRegister<String?>

  private enum CodingKeys: String, CodingKey {
    case folderID, isDeleted, name, sortOrder, mergedInto
  }

  init(
    folderID: String, isDeleted: LWWRegister<Bool>, name: LWWRegister<String>, sortOrder: LWWRegister<Int>,
    mergedInto: LWWRegister<String?> = .baseline(nil)
  ) {
    self.folderID = folderID
    self.isDeleted = isDeleted
    self.name = name
    self.sortOrder = sortOrder
    self.mergedInto = mergedInto
  }

  /// Records written before AUR-67 have no `mergedInto`; they decode as never merged.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    folderID = try container.decode(String.self, forKey: .folderID)
    isDeleted = try container.decode(LWWRegister<Bool>.self, forKey: .isDeleted)
    name = try container.decode(LWWRegister<String>.self, forKey: .name)
    sortOrder = try container.decode(LWWRegister<Int>.self, forKey: .sortOrder)
    mergedInto = try container.decodeIfPresent(LWWRegister<String?>.self, forKey: .mergedInto) ?? .baseline(nil)
  }

  public struct Values: Equatable, Sendable {
    public var name: String
    public var sortOrder: Int

    public init(name: String, sortOrder: Int) {
      self.name = name
      self.sortOrder = sortOrder
    }
  }

  public static func baseline(folderID: String) -> FolderRecord {
    FolderRecord(
      folderID: folderID,
      isDeleted: .baseline(false),
      name: .baseline(""),
      sortOrder: .baseline(0)
    )
  }

  public var values: Values { Values(name: name.value, sortOrder: sortOrder.value) }

  func merged(with other: FolderRecord) -> FolderRecord {
    var result = self
    result.isDeleted = isDeleted.merged(with: other.isDeleted)
    result.name = name.merged(with: other.name)
    result.sortOrder = sortOrder.merged(with: other.sortOrder)
    result.mergedInto = mergedInto.merged(with: other.mergedInto)
    return result
  }

  /// Marks this folder as merged away into `survivorID` (the delete tombstone is written separately).
  func writingMergedInto(_ survivorID: String, using stamper: SyncStamper) -> FolderRecord {
    var result = self
    result.mergedInto = mergedInto.writing(survivorID, using: stamper)
    return result
  }

  /// Takes `other`'s name if its stamp is newer (per-field LWW). Used to resolve a late rename of a
  /// merged-away folder into its survivor without re-stamping it, so every device (including one
  /// that joins later) picks the same winner against the survivor's own renames.
  func adoptingName(from other: FolderRecord) -> FolderRecord {
    var result = self
    result.name = name.merged(with: other.name)
    return result
  }

  /// A rename written after the merge was recorded: made by a device that hadn't seen the merge.
  var hasRenameAfterMerge: Bool {
    mergedInto.value != nil && !name.stamp.isBaseline && name.stamp > mergedInto.stamp
  }

  func writing(_ local: Values, using stamper: SyncStamper) -> FolderRecord {
    var result = self
    result.name = name.writing(local.name, using: stamper)
    result.sortOrder = sortOrder.writing(local.sortOrder, using: stamper)
    return result
  }

  func writingDeleted(using stamper: SyncStamper) -> FolderRecord {
    var result = self
    result.isDeleted = isDeleted.writing(true, using: stamper)
    return result
  }
}

/// One feed-in-folder edge of the Folder ↔ Feed many-to-many relationship.
///
/// Memberships are their own records so that moving a feed between folders on one device and
/// renaming it on another are independent fields that both survive. `isMember == false` is the
/// removal tombstone. A membership only shows up locally while both its folder and its feed exist.
public struct MembershipRecord: Codable, Sendable, Equatable {
  public let folderID: String
  public let feedURL: String
  public private(set) var isMember: LWWRegister<Bool>

  /// Unambiguous composite id (length-prefixed, so no separator can collide with URL contents).
  public var id: String { Self.id(folderID: folderID, feedURL: feedURL) }

  public static func id(folderID: String, feedURL: String) -> String {
    "\(folderID.count):\(folderID)|\(feedURL)"
  }

  public static func baseline(folderID: String, feedURL: String) -> MembershipRecord {
    MembershipRecord(folderID: folderID, feedURL: feedURL, isMember: .baseline(false))
  }

  func merged(with other: MembershipRecord) -> MembershipRecord {
    var result = self
    result.isMember = isMember.merged(with: other.isMember)
    return result
  }

  func writingMember(_ member: Bool, using stamper: SyncStamper) -> MembershipRecord {
    var result = self
    result.isMember = isMember.writing(member, using: stamper)
    return result
  }
}
