import Foundation
import Testing
@testable import SyncStore

/// The pure merge rules, independent of SwiftData and transports.
struct SyncMergeTests {
  private func stamper(_ deviceID: String, at seconds: TimeInterval) -> SyncStamper {
    SyncStamper(deviceID: deviceID, now: { Date(timeIntervalSince1970: seconds) })
  }

  @Test
  func newerStampWinsPerFieldAndMergeIsCommutativeAndIdempotent() throws {
    let base = FeedRecord.baseline(feedURL: "https://example.com/feed.xml")
      .writingSubscribed(true, using: stamper("A", at: 100))
    let renamed = base.writing(.init(customTitle: "A title"), using: stamper("A", at: 200))
    let reformatted = base.writing(.init(format: .json), using: stamper("B", at: 150))

    let ab = try SyncRecord.feed(renamed).merged(with: .feed(reformatted))
    let ba = try SyncRecord.feed(reformatted).merged(with: .feed(renamed))
    #expect(ab == ba)
    #expect(try ab.merged(with: ab) == ab)
    guard case .feed(let merged) = ab else { Issue.record("wrong kind"); return }
    #expect(merged.customTitle.value == "A title")
    #expect(merged.format.value == .json)
  }

  @Test
  func equalTimestampsTieBreakDeterministicallyByDeviceID() {
    let fromA = LWWRegister("A", stamp: SyncStamp(milliseconds: 5_000, deviceID: "A"))
    let fromB = LWWRegister("B", stamp: SyncStamp(milliseconds: 5_000, deviceID: "B"))
    #expect(fromA.merged(with: fromB).value == "B")
    #expect(fromB.merged(with: fromA).value == "B")
  }

  @Test
  func tombstoneBeatsOlderEditsButNewerSubscribeRevives() throws {
    let subscribed = FeedRecord.baseline(feedURL: "u").writingSubscribed(true, using: stamper("A", at: 100))
    let tombstone = subscribed.writingSubscribed(false, using: stamper("A", at: 300))
    let staleEdit = subscribed.writing(.init(customTitle: "stale"), using: stamper("B", at: 200))
    let merged = try SyncRecord.feed(tombstone).merged(with: .feed(staleEdit))
    guard case .feed(let feed) = merged else { Issue.record("wrong kind"); return }
    #expect(feed.isSubscribed.value == false)

    let resubscribed = feed.writingSubscribed(true, using: stamper("B", at: 400))
    #expect(resubscribed.merged(with: tombstone).isSubscribed.value)
  }

  @Test
  func stamperNeverIssuesAStampAtOrBeforeTheValueItReplaces() {
    let future = SyncStamp(milliseconds: 9_000_000, deviceID: "Z")
    let next = stamper("A", at: 1).stamp(replacing: future, observedAt: nil)
    #expect(next > future)
    #expect(next.milliseconds == 9_000_001)
    #expect(stamper("A", at: 1).stamp(replacing: .baseline, observedAt: nil).milliseconds == 1_000)
  }

  @Test
  func unchangedValueKeepsItsStamp() {
    let register = LWWRegister(true, stamp: SyncStamp(milliseconds: 10, deviceID: "A"))
    #expect(register.writing(true, using: stamper("B", at: 99)) == register)
  }

  /// AUR-66: an explicit write of an unchanged value (mark-unread on a never-read item) is an edit
  /// when the model observed it after the current stamp, and only then.
  @Test
  func unchangedValueObservedAfterItsStampIsAWrite() {
    let fromBaseline = LWWRegister<Bool>.baseline(false)
      .writing(false, observedAt: Date(timeIntervalSince1970: 50), using: stamper("A", at: 99))
    #expect(fromBaseline.value == false)
    #expect(fromBaseline.stamp == SyncStamp(milliseconds: 50_000, deviceID: "A"))

    let stamped = LWWRegister(false, stamp: SyncStamp(milliseconds: 50_000, deviceID: "B"))
    // Same millisecond (the time an applied record carries), sub-millisecond later, or older.
    for seconds: TimeInterval in [50, 50.0009, 10] {
      let observedAt = Date(timeIntervalSince1970: seconds)
      #expect(stamped.writing(false, observedAt: observedAt, using: stamper("A", at: 99)) == stamped)
    }
    let reasserted = stamped.writing(false, observedAt: Date(timeIntervalSince1970: 60), using: stamper("A", at: 99))
    #expect(reasserted.stamp == SyncStamp(milliseconds: 60_000, deviceID: "A"))
    #expect(LWWRegister<Bool>.baseline(false).writing(false, using: stamper("A", at: 99)) == .baseline(false))
  }

  @Test
  func mergingDifferentRecordsThrows() {
    let one = SyncRecord.feed(.baseline(feedURL: "one"))
    let two = SyncRecord.feed(.baseline(feedURL: "two"))
    let folder = SyncRecord.folder(.baseline(folderID: "one"))
    #expect(throws: SyncRecordError.self) { try one.merged(with: two) }
    #expect(throws: SyncRecordError.self) { try one.merged(with: folder) }
  }

  @Test
  func membershipIDsAreUnambiguous() {
    #expect(
      MembershipRecord.id(folderID: "a|b", feedURL: "c")
        != MembershipRecord.id(folderID: "a", feedURL: "b|c"))
  }

  @Test
  func wireCodingRoundTripsExactly() throws {
    let reference = ItemReference(
      feedURL: "https://example.com/feed.xml", title: "T", link: "https://example.com/t",
      published: Date(timeIntervalSince1970: 1_799_000_000.123), updatedAt: nil, summary: "S")
    let state = ItemStateRecord.baseline(itemID: "i")
      .writing(.init(isStarred: .init(true, changedAt: Date(timeIntervalSince1970: 7.5)), reference: reference),
        using: stamper("A", at: 8))
    let record = SyncRecord.itemState(state)
    #expect(try SyncRecordCoding.decode(SyncRecordCoding.encode(record)) == record)
  }
}
