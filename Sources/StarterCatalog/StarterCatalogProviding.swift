import Foundation

/// Swappable source for the starter catalog. Onboarding depends only on this protocol so the
/// bundled pack can later be replaced (or fronted) by a remote JSON provider.
public protocol StarterCatalogProviding: Sendable {
  func loadCatalog() async throws -> StarterCatalog
}

public enum StarterCatalogError: Error, Equatable, Sendable {
  case resourceMissing(String)
  case unsupportedSchemaVersion(Int)
  case malformed(String)
  case empty
}

/// Loads the static pack shipped in the package bundle (`Resources/starter-catalog.json`).
public struct BundledStarterCatalogProvider: StarterCatalogProviding {
  public static let defaultResourceName = "starter-catalog"

  private let bundle: Bundle
  private let resourceName: String

  public init(bundle: Bundle? = nil, resourceName: String = Self.defaultResourceName) {
    self.bundle = bundle ?? .module
    self.resourceName = resourceName
  }

  public func loadCatalog() async throws -> StarterCatalog {
    guard let url = bundle.url(forResource: resourceName, withExtension: "json") else {
      throw StarterCatalogError.resourceMissing("\(resourceName).json")
    }
    return try StarterCatalogDecoder.decode(Data(contentsOf: url))
  }
}

/// In-memory provider for tests and previews.
public struct StaticStarterCatalogProvider: StarterCatalogProviding {
  public let catalog: StarterCatalog
  public init(_ catalog: StarterCatalog) { self.catalog = catalog }
  public func loadCatalog() async throws -> StarterCatalog { catalog }
}
