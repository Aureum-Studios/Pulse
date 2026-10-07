import Foundation
import Testing

/// Loads on-disk fixtures from `Tests/FeedFetchingTests/Fixtures/` via SPM `Bundle.module`.
enum FixtureData {
  static func data(named name: String) throws -> Data {
    let url = try url(named: name)
    return try Data(contentsOf: url)
  }

  static func url(named name: String) throws -> URL {
    let base = (name as NSString).deletingPathExtension
    let ext = (name as NSString).pathExtension
    // Package.swift uses `.copy("Fixtures")`, so files live under a Fixtures subdirectory.
    let url =
      Bundle.module.url(forResource: base, withExtension: ext.isEmpty ? nil : ext, subdirectory: "Fixtures")
      ?? Bundle.module.url(forResource: base, withExtension: ext.isEmpty ? nil : ext)
    guard let url else {
      Issue.record("Missing fixture \(name) in Bundle.module")
      throw FixtureLoadError.missing(name)
    }
    return url
  }

  enum FixtureLoadError: Error {
    case missing(String)
  }
}
