import Foundation

/// The app group the app and its widget extensions share (AUR-55). Both targets need the
/// `com.apple.security.application-groups` entitlement listing it.
public enum PulseAppGroup {
  public static let identifier = "group.studios.aureum.pulse"
}

/// Where the Today widget snapshot lives. The app writes after each refresh; the widget reads.
/// Production: ``FileWidgetSnapshotStore`` in the app-group container. Tests:
/// ``InMemoryWidgetSnapshotStore``.
public protocol WidgetSnapshotStoring: Sendable {
  /// The stored snapshot, or nil when none has been written yet or it was written in another
  /// ``TodayWidgetSnapshot/currentVersion``.
  func read() throws -> TodayWidgetSnapshot?
  /// Replaces the stored snapshot.
  func write(_ snapshot: TodayWidgetSnapshot) throws
}

/// A snapshot kept in memory (tests, previews).
public final class InMemoryWidgetSnapshotStore: WidgetSnapshotStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var stored: TodayWidgetSnapshot?
  private var writes = 0

  public init(_ snapshot: TodayWidgetSnapshot? = nil) {
    stored = snapshot
  }

  /// How many times ``write(_:)`` succeeded (tests).
  var writeCount: Int { lock.withLock { writes } }

  public func read() throws -> TodayWidgetSnapshot? { lock.withLock { stored } }

  public func write(_ snapshot: TodayWidgetSnapshot) throws {
    lock.withLock {
      stored = snapshot
      writes += 1
    }
  }
}

/// The snapshot as one JSON file, replaced atomically so a widget never reads a half-written file.
public struct FileWidgetSnapshotStore: WidgetSnapshotStoring {
  public static let fileName = "today-widget-snapshot.json"

  public let fileURL: URL

  public init(fileURL: URL) {
    self.fileURL = fileURL
  }

  /// ``fileName`` inside `directory`.
  public init(directory: URL) {
    self.init(fileURL: directory.appendingPathComponent(Self.fileName, isDirectory: false))
  }

  #if canImport(Darwin)
  /// The store in the shared app-group container, or nil when this process can't reach the group
  /// (e.g. the entitlement is missing). Both the app and the widget extension use this.
  public static func appGroup(_ identifier: String = PulseAppGroup.identifier) -> FileWidgetSnapshotStore? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
      .map { FileWidgetSnapshotStore(directory: $0) }
  }
  #endif

  public func read() throws -> TodayWidgetSnapshot? {
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch where Self.isMissingFile(error) {
      return nil
    }
    let decoder = JSONDecoder()
    // A snapshot from another format version is skipped, not misread.
    guard try decoder.decode(VersionProbe.self, from: data).version == TodayWidgetSnapshot.currentVersion else {
      return nil
    }
    return try decoder.decode(TodayWidgetSnapshot.self, from: data)
  }

  public func write(_ snapshot: TodayWidgetSnapshot) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(snapshot)
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: fileURL, options: .atomic)
  }

  private struct VersionProbe: Decodable {
    var version: Int
  }

  private static func isMissingFile(_ error: any Error) -> Bool {
    let ns = error as NSError
    return ns.domain == NSCocoaErrorDomain
      && (ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError)
  }
}
