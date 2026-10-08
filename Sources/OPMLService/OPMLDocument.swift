import Foundation

/// Parsed (but not yet interpreted) OPML outline tree.
public struct OPMLDocument: Equatable, Sendable {
  /// `<opml version>` if present.
  public var version: String?
  /// `<head><title>` if present.
  public var title: String?
  /// Top-level outlines (normally the children of `<body>`).
  public var outlines: [OPMLOutline]
  /// `true` when the XML was broken and the tree was recovered up to the error.
  public var recoveredFromMalformedXML: Bool

  public init(
    version: String? = nil,
    title: String? = nil,
    outlines: [OPMLOutline] = [],
    recoveredFromMalformedXML: Bool = false
  ) {
    self.version = version
    self.title = title
    self.outlines = outlines
    self.recoveredFromMalformedXML = recoveredFromMalformedXML
  }

  /// Parses OPML 1.0/2.0 bytes, tolerating BOMs, leading junk, HTML entities, bare ampersands,
  /// undeclared encodings, attribute-name casing, and truncated/unclosed markup.
  /// - Throws: ``OPMLError`` when nothing OPML-like can be recovered.
  public static func parse(_ data: Data) throws -> OPMLDocument {
    try OPMLXMLReader.read(data)
  }
}

/// One `<outline>` element. Attribute names are lowercased (`xmlUrl` → `xmlurl`);
/// values are entity-decoded as delivered by the XML parser.
public struct OPMLOutline: Equatable, Sendable {
  public var attributes: [String: String]
  public var children: [OPMLOutline]

  public init(attributes: [String: String] = [:], children: [OPMLOutline] = []) {
    self.attributes = Dictionary(
      attributes.map { ($0.key.lowercased(), $0.value) },
      uniquingKeysWith: { first, _ in first }
    )
    self.children = children
  }

  public subscript(attribute name: String) -> String? {
    attributes[name.lowercased()]
  }

  public var text: String? { self[attribute: "text"] }
  public var title: String? { self[attribute: "title"] }
  public var type: String? { self[attribute: "type"] }
  public var xmlURL: String? { self[attribute: "xmlUrl"] }
  public var htmlURL: String? { self[attribute: "htmlUrl"] }
  public var url: String? { self[attribute: "url"] }
}
