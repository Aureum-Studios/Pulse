import Foundation

/// Parsed (but not yet interpreted) OPML outline tree.
struct OPMLDocument: Equatable, Sendable {
  /// `<opml version>` if present.
  var version: String?
  /// `<head><title>` if present.
  var title: String?
  /// Top-level outlines (normally the children of `<body>`).
  var outlines: [OPMLOutline]
  /// `true` when a fatal XML error stopped parsing; the tree holds what came before it.
  var recoveredFromMalformedXML: Bool

  init(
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
  /// undeclared encodings, and attribute-name casing. Stops at the first fatal XML error on every
  /// platform and keeps only the outlines completed (or still open) before it.
  /// - Throws: ``OPMLError`` when nothing OPML-like can be recovered.
  static func parse(_ data: Data) throws -> OPMLDocument {
    try OPMLXMLReader.read(data)
  }
}

/// One `<outline>` element. Attribute names are lowercased (`xmlUrl` → `xmlurl`);
/// values are entity-decoded as delivered by the XML parser.
struct OPMLOutline: Equatable, Sendable {
  var attributes: [String: String]
  var children: [OPMLOutline]

  init(attributes: [String: String] = [:], children: [OPMLOutline] = []) {
    self.attributes = Dictionary(
      attributes.map { ($0.key.lowercased(), $0.value) },
      uniquingKeysWith: { first, _ in first }
    )
    self.children = children
  }

  subscript(attribute name: String) -> String? {
    attributes[name.lowercased()]
  }

  var text: String? { self[attribute: "text"] }
  var title: String? { self[attribute: "title"] }
  var type: String? { self[attribute: "type"] }
  var xmlURL: String? { self[attribute: "xmlUrl"] }
  var htmlURL: String? { self[attribute: "htmlUrl"] }
  var url: String? { self[attribute: "url"] }
}
