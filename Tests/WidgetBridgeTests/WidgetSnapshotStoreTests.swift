import Foundation
import Testing
@testable import WidgetBridge

// AUR-55: the app-group file store the widget reads. Codable round trip, atomic replace, a missing
// file or another format version reads as "no snapshot", and the stored JSON stays compact.

private let now = Date(timeIntervalSince1970: 1_791_817_200.25)

private let sample = TodayWidgetSnapshot(
  generatedAt: now,
  hero: TodayWidgetCard(
    itemID: "https://a.example/feed#1", feedID: "https://a.example/feed", title: "Héro “quoted”",
    source: "Feed A", imageURL: "https://img.example/1.jpg", date: now.addingTimeInterval(-90.5)),
  cards: [
    TodayWidgetCard(itemID: "2", feedID: "https://a.example/feed", title: nil, date: now.addingTimeInterval(-120))
  ])

private func tempDirectory() -> URL {
  FileManager.default.temporaryDirectory
    .appendingPathComponent("WidgetSnapshotStoreTests-\(UUID().uuidString)", isDirectory: true)
}

struct WidgetSnapshotStoreTests {
  @Test func fileStoreRoundTripsTheSnapshot() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileWidgetSnapshotStore(directory: dir)  // directory created on first write
    #expect(try store.read() == nil)
    try store.write(sample)
    #expect(try store.read() == sample)
    #expect(store.fileURL.lastPathComponent == FileWidgetSnapshotStore.fileName)
  }

  @Test func writeReplacesThePreviousSnapshot() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileWidgetSnapshotStore(directory: dir)
    try store.write(sample)
    let empty = TodayWidgetSnapshot(generatedAt: now, hero: nil, cards: [], emptyState: .allCaughtUp)
    try store.write(empty)
    #expect(try store.read() == empty)
  }

  @Test func anotherFormatVersionReadsAsNoSnapshot() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileWidgetSnapshotStore(directory: dir)
    var future = sample
    future.version = TodayWidgetSnapshot.currentVersion + 1
    try store.write(future)
    #expect(try store.read() == nil)
  }

  @Test func corruptFileThrows() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let store = FileWidgetSnapshotStore(directory: dir)
    try Data("not json".utf8).write(to: store.fileURL)
    #expect(throws: (any Error).self) { try store.read() }
  }

  /// Compact: only what a widget draws plus deep-link ids; no summaries, HTML or sections.
  @Test func storedJSONCarriesOnlyTheCompactFields() throws {
    let json = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(sample)) as? [String: Any])
    #expect(Set(json.keys) == ["version", "generatedAt", "hero", "cards"])
    let hero = try #require(json["hero"] as? [String: Any])
    #expect(Set(hero.keys) == ["itemID", "feedID", "title", "source", "imageURL", "date"])
  }

  @Test func emptyStateRawValuesArePinned() {
    #expect(TodayWidgetEmptyState.allCases.map(\.rawValue) == ["noFeeds", "noItems", "allCaughtUp"])
  }

  @Test func inMemoryStoreCountsWrites() throws {
    let store = InMemoryWidgetSnapshotStore()
    try store.write(sample)
    #expect(store.writeCount == 1)
    #expect(try store.read() == sample)
  }
}
