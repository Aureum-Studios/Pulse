import Foundation

/// Turns local edits into stamped record versions.
///
/// Compares the local snapshot with the last merged state (the shadows; a missing shadow counts as
/// the record's baseline) and re-stamps only fields whose value changed or that the model
/// records as explicitly re-written since their stamp. Pure: no I/O.
///
/// Rules:
/// - New entities start from baseline, so only values that differ from the defaults, or that the
///   model records as explicitly changed (`ItemState`'s `…ChangedAt`), get a real stamp. That is why
///   a device subscribing to an already-synced feed can't wipe another device's custom title, why an
///   untouched `ItemState` produces no record at all, and why an explicit mark-unread on an item
///   with no prior state still syncs its `readChangedAt` (AUR-66).
/// - A feed present in the shadow but gone locally is an unsubscribe (tombstone); likewise a
///   vanished folder is a folder delete.
/// - A membership that vanished because its feed or folder vanished is implied by that tombstone and
///   is not re-stamped; only a membership removed while both ends still exist is written as removed.
/// - A missing `ItemState` row or Settings row is "no local opinion", never a reset.
struct SyncChangeCapture {
  let stamper: SyncStamper

  /// Records whose captured version differs from their shadow — new versions to store and push.
  /// `watermarkCeiling` (`MaxRegister.ceiling(now:)`): a local watermark above it is never written,
  /// and this device's own implausible entry is rewritten (see ``MaxRegister``).
  func changedRecords(local: LocalLibrarySnapshot, shadows: SyncShadowSet, watermarkCeiling: Date) -> [SyncRecord] {
    var changes: [SyncRecord] = []

    if let localSettings = local.settings {
      let current = shadows.settings ?? .baseline()
      let next = current.writing(localSettings, using: stamper, watermarkCeiling: watermarkCeiling)
      if next != current { changes.append(.settings(next)) }
    }

    for (feedURL, values) in local.feeds {
      let current = shadows.feeds[feedURL] ?? .baseline(feedURL: feedURL)
      let next = current.writingSubscribed(true, using: stamper)
        .writing(values, using: stamper, watermarkCeiling: watermarkCeiling)
      if next != current { changes.append(.feed(next)) }
    }
    for (feedURL, shadow) in shadows.feeds where shadow.isSubscribed.value && local.feeds[feedURL] == nil {
      changes.append(.feed(shadow.writingSubscribed(false, using: stamper)))
    }

    for (folderID, values) in local.folders {
      let current = shadows.folders[folderID] ?? .baseline(folderID: folderID)
      let next = current.writing(values, using: stamper)
      if next != current { changes.append(.folder(next)) }
    }
    for (folderID, shadow) in shadows.folders where !shadow.isDeleted.value && local.folders[folderID] == nil {
      changes.append(.folder(shadow.writingDeleted(using: stamper)))
    }

    for pair in local.memberships {
      let current =
        shadows.memberships[pair.id] ?? .baseline(folderID: pair.folderID, feedURL: pair.feedURL)
      let next = current.writingMember(true, using: stamper)
      if next != current { changes.append(.membership(next)) }
    }
    for shadow in shadows.memberships.values where shadow.isMember.value {
      let pair = LocalLibrarySnapshot.MembershipPair(folderID: shadow.folderID, feedURL: shadow.feedURL)
      let bothEndsExist = local.feeds[shadow.feedURL] != nil && local.folders[shadow.folderID] != nil
      if bothEndsExist && !local.memberships.contains(pair) {
        changes.append(.membership(shadow.writingMember(false, using: stamper)))
      }
    }

    for (itemID, values) in local.itemStates {
      let current = shadows.itemStates[itemID] ?? .baseline(itemID: itemID)
      let next = current.writing(values, using: stamper)
      if next != current { changes.append(.itemState(next)) }
    }

    return changes
  }
}
