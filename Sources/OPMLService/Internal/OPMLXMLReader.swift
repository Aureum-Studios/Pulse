import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// SAX reader that builds the outline tree and keeps whatever it got if the XML breaks.
final class OPMLXMLReader: NSObject, XMLParserDelegate {
  private final class Node {
    let attributes: [String: String]
    var children: [OPMLOutline] = []

    init(attributes: [String: String]) {
      self.attributes = attributes
    }
  }

  private var stack: [Node] = []
  private var roots: [OPMLOutline] = []
  private var sawOPMLElement = false
  private var version: String?
  private var inHead = false
  private var inHeadTitle = false
  private var headTitle = ""
  private var sawParseError = false

  static func read(_ data: Data) throws -> OPMLDocument {
    guard data.contains(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09) }) else {
      throw OPMLError.empty
    }
    guard let xml = OPMLInputSanitizer.sanitizedUTF8(from: data) else {
      throw OPMLError.notOPML
    }

    let reader = OPMLXMLReader()
    let parser = XMLParser(data: xml)
    parser.shouldProcessNamespaces = false
    parser.shouldResolveExternalEntities = false
    parser.delegate = reader
    // Stop at the first fatal error everywhere. Darwin's XMLParser does this itself;
    // swift-corelibs (libxml2 in recovery mode) would keep going and synthesize elements, so the
    // reader aborts on the first error and ignores any callback delivered after it.
    let completed = parser.parse()
    let malformed = !completed || reader.sawParseError
    reader.closeOpenOutlines()

    guard reader.sawOPMLElement || !reader.roots.isEmpty else {
      throw OPMLError.notOPML
    }

    let title = reader.headTitle.collapsingWhitespace
    return OPMLDocument(
      version: reader.version,
      title: title.isEmpty ? nil : title,
      outlines: reader.roots,
      recoveredFromMalformedXML: malformed
    )
  }

  private func closeOpenOutlines() {
    while !stack.isEmpty {
      popOutline()
    }
  }

  private func popOutline() {
    guard let node = stack.popLast() else { return }
    let outline = OPMLOutline(attributes: node.attributes, children: node.children)
    if let parent = stack.last {
      parent.children.append(outline)
    } else {
      roots.append(outline)
    }
  }

  private static func localName(_ elementName: String) -> String {
    let lowered = elementName.lowercased()
    if let colon = lowered.lastIndex(of: ":") {
      return String(lowered[lowered.index(after: colon)...])
    }
    return lowered
  }

  // MARK: XMLParserDelegate

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    guard !sawParseError else { return }
    switch Self.localName(elementName) {
    case "outline":
      stack.append(Node(attributes: attributeDict))
    case "opml":
      sawOPMLElement = true
      version = attributeDict.first(where: { $0.key.lowercased() == "version" })?.value
    case "head":
      inHead = true
    case "title" where inHead && stack.isEmpty:
      inHeadTitle = true
    default:
      break
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    guard !sawParseError else { return }
    switch Self.localName(elementName) {
    case "outline":
      popOutline()
    case "head":
      inHead = false
      inHeadTitle = false
    case "title":
      inHeadTitle = false
    default:
      break
    }
  }

  func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
    guard !sawParseError else { return }
    sawParseError = true
    parser.abortParsing()
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if inHeadTitle, !sawParseError {
      headTitle += string
    }
  }

  func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
    if inHeadTitle, !sawParseError {
      headTitle += String(decoding: CDATABlock, as: UTF8.self)
    }
  }
}

extension String {
  /// Trims and collapses runs of whitespace/newlines (incl. NBSP) to single spaces.
  var collapsingWhitespace: String {
    split(whereSeparator: { $0.isWhitespace || $0 == "\u{00A0}" || $0 == "\u{200B}" || $0 == "\u{FEFF}" })
      .joined(separator: " ")
  }
}
