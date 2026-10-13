import Foundation
import Testing
@testable import SyncStore

/// AUR-68 — watermark fields in sync records: per-device entries, CRDT merge, plausibility-filtered
/// reads, and decoding records written before the fields existed.
struct WatermarkRecordSyncTests {
  private let early = Date(timeIntervalSince1970: 1_700_000_000)
  private let late = Date(timeIntervalSince1970: 1_700_000_600)
  private let far = Date(timeIntervalSince1970: 1_800_000_000)
  private let noCeiling = Date.distantFuture

  private func stamper(_ device: String, at seconds: TimeInterval = 1_750_000_000) -> SyncStamper {
    SyncStamper(deviceID: device, now: { Date(timeIntervalSince1970: seconds) })
  }

  private func register(_ device: String, _ value: Date?) -> MaxRegister {
    MaxRegister.empty.writing(value, using: stamper(device), ceiling: noCeiling)
  }

  @Test
  func merge_isUnionOfEntries_commutativeAssociativeIdempotent() {
    let a = register("A", early), b = register("B", late), c = register("C", far)
    #expect(a.merged(with: b) == b.merged(with: a))
    #expect(a.merged(with: b).merged(with: c) == a.merged(with: b.merged(with: c)))
    #expect(a.merged(with: a) == a)
    #expect(a.merged(with: b).entries.keys.sorted() == ["A", "B"])
    #expect(a.merged(with: b).unfilteredValue == late)
    #expect(a.merged(with: .empty) == a)
  }

  @Test
  func effectiveValue_ignoresEntriesAboveTheReadersCeiling() {
    let merged = register("A", early).merged(with: register("B", far))
    #expect(merged.effectiveValue(ceiling: late) == early)
    #expect(merged.effectiveValue(ceiling: far) == far)
    #expect(register("A", far).effectiveValue(ceiling: late) == nil)
  }

  @Test
  func localWrite_onlyTouchesOwnEntry_andNeverCopiesOthers() {
    let fromB = register("B", late)
    // A's local value equals what it applied from B: no write.
    #expect(fromB.writing(late, using: stamper("A"), ceiling: noCeiling) == fromB)
    // Lower local value: no write (forward-only).
    #expect(fromB.writing(early, using: stamper("A"), ceiling: noCeiling) == fromB)
    // A new, higher mark-all-read goes into A's own entry.
    let written = fromB.writing(far, using: stamper("A"), ceiling: noCeiling)
    #expect(written.entries["A"]?.value == far)
    #expect(written.entries["B"] == fromB.entries["B"])
  }

  @Test
  func localWrite_aboveCeilingIsNotWritten_andOwnFastEntryIsRewrittenByItsOwner() {
    #expect(MaxRegister.empty.writing(far, using: stamper("A"), ceiling: late) == .empty)
    let fast = register("A", far).merged(with: register("B", early))
    let healed = fast.writing(far, using: stamper("A", at: 1_750_000_100), ceiling: late)
    #expect(healed.entries["A"]?.value == nil, "owner rewrites its implausible entry")
    #expect(try! #require(healed.entries["A"]).stamp > fast.entries["A"]!.stamp, "as a newer write")
    #expect(healed.entries["B"] == fast.entries["B"])
    #expect(fast.merged(with: healed) == healed, "the rewrite wins everywhere")
  }

  @Test
  func feedAndSettingsRecords_mergeEntriesNotLWW() {
    let lhs = FeedRecord.baseline(feedURL: "u").writing(.init(markAllReadBefore: late), using: stamper("A", at: 1))
    let rhs = FeedRecord.baseline(feedURL: "u").writing(.init(markAllReadBefore: early), using: stamper("B", at: 9))
    #expect(lhs.merged(with: rhs).markAllReadBefore.unfilteredValue == late)
    #expect(rhs.merged(with: lhs).markAllReadBefore.unfilteredValue == late)
    let s1 = SettingsRecord.baseline().writing(.init(globalMarkAllReadBefore: early), using: stamper("A"))
    let s2 = SettingsRecord.baseline().writing(.init(globalMarkAllReadBefore: late), using: stamper("B"))
    #expect(s1.merged(with: s2).globalMarkAllReadBefore.unfilteredValue == late)
  }

  @Test
  func recordsWithWatermarksRoundTrip() throws {
    let feed = SyncRecord.feed(
      FeedRecord.baseline(feedURL: "u").writing(.init(markAllReadBefore: late), using: stamper("A")))
    let settings = SyncRecord.settings(
      SettingsRecord.baseline().writing(.init(globalMarkAllReadBefore: early), using: stamper("B")))
    #expect(try SyncRecordCoding.decode(SyncRecordCoding.encode(feed)) == feed)
    #expect(try SyncRecordCoding.decode(SyncRecordCoding.encode(settings)) == settings)
  }

  @Test
  func recordsWrittenBeforeWatermarksExistedStillDecode() throws {
    for record in [SyncRecord.feed(.baseline(feedURL: "u")), .settings(.baseline())] {
      var json = try #require(
        JSONSerialization.jsonObject(with: SyncRecordCoding.encode(record)) as? [String: Any])
      for (caseKey, payload) in json {
        guard var wrapper = payload as? [String: Any], var inner = wrapper["_0"] as? [String: Any] else { continue }
        #expect(inner.removeValue(forKey: "markAllReadBefore") != nil
          || inner.removeValue(forKey: "globalMarkAllReadBefore") != nil)
        wrapper["_0"] = inner
        json[caseKey] = wrapper
      }
      let legacy = try JSONSerialization.data(withJSONObject: json)
      #expect(try SyncRecordCoding.decode(legacy) == record)
    }
  }

  @Test
  func sameDeviceEntry_newerStampWins_inBothMergeOrders() {
    // Same owner, s1 < s2. The newer write wins even when its value is lower (an owner's reset).
    let older = MaxRegister(entries: ["A": LWWRegister(late, stamp: SyncStamp(milliseconds: 1, deviceID: "A"))])
    let newer = MaxRegister(entries: ["A": LWWRegister(early, stamp: SyncStamp(milliseconds: 2, deviceID: "A"))])
    #expect(older.merged(with: newer) == newer)
    #expect(newer.merged(with: older) == newer)
    let cleared = MaxRegister(entries: ["A": LWWRegister(nil, stamp: SyncStamp(milliseconds: 3, deviceID: "A"))])
    #expect(older.merged(with: cleared).unfilteredValue == nil)
    #expect(cleared.merged(with: older).unfilteredValue == nil)
  }

  @Test
  func recordValuesNeverExposeAnUnfilteredWatermark() {
    let record = FeedRecord.baseline(feedURL: "u").writing(.init(markAllReadBefore: far), using: stamper("A"))
    #expect(record.values.markAllReadBefore == nil)
    #expect(record.markAllReadBefore.effectiveValue(ceiling: late) == nil)
    #expect(record.markAllReadBefore.effectiveValue(ceiling: far) == far)
  }

  @Test(arguments: ["{}", #"{"value": 700000000}"#, #"{"unknown": 1}"#])
  func branchEraWatermarkPayloadsDecodeAsEmpty(json: String) throws {
    #expect(try JSONDecoder().decode(MaxRegister.self, from: Data(json.utf8)) == .empty)
  }

  @Test
  func recordsWithBranchEraOrMissingWatermarkDecode() throws {
    for record in [SyncRecord.feed(.baseline(feedURL: "u")), .settings(.baseline())] {
      for replacement in ["{}", #"{"value": 700000000}"#, nil] as [String?] {
        var json = try #require(
          JSONSerialization.jsonObject(with: SyncRecordCoding.encode(record)) as? [String: Any])
        for (caseKey, payload) in json {
          guard var wrapper = payload as? [String: Any], var inner = wrapper["_0"] as? [String: Any] else { continue }
          for key in ["markAllReadBefore", "globalMarkAllReadBefore"] where inner[key] != nil {
            inner[key] = try replacement.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) }
          }
          wrapper["_0"] = inner
          json[caseKey] = wrapper
        }
        #expect(try SyncRecordCoding.decode(JSONSerialization.data(withJSONObject: json)) == record)
      }
    }
  }
}
