import Foundation

public enum StarterCatalogError: Error, Equatable, Sendable {
  case resourceMissing(String)
  case unsupportedSchemaVersion(Int)
  case malformed(String)
  case empty
}
