import Foundation

/// Persists this installation's sync device ID (AUR-69).
///
/// The ID is synced: it keys per-device entries in synced registers (`MaxRegister`) and breaks
/// stamp ties. It must therefore be stable. ``loadOrCreate()`` throws rather than hand out an ID
/// it couldn't persist; the host then disables sync for the session
/// (``SyncDisabledReason/deviceIdentityUnavailable``). The ID is a random UUID, not a hardware
/// identifier, and the file is excluded from backups so a restored device gets its own ID.
public struct DeviceIdentityStore: Sendable {
  public static let fileName = "device-id"

  public let directory: URL

  public init(directory: URL) {
    self.directory = directory
  }

  private var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

  /// The persisted ID (whitespace-trimmed), creating and persisting one if none exists.
  public func loadOrCreate() throws -> String {
    if let data = try? Data(contentsOf: fileURL),
      let stored = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !stored.isEmpty
    {
      return stored
    }
    let id = UUID().uuidString
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(id.utf8).write(to: fileURL, options: .atomic)
    excludeFromBackup()
    return id
  }

  private func excludeFromBackup() {
    #if canImport(Darwin)
      var url = fileURL
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? url.setResourceValues(values)
    #endif
  }
}
