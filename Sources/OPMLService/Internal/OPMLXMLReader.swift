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
    // Darwin aborts on the first fatal error and returns false; swift-corelibs (libxml2 in
    // recovery mode) keeps going and returns true, so also watch the error callback.
    let malformed = !parser.parse() || parser.parserError != nil || reader.sawParseError
    if malformed, !OPMLInputSanitizer.hasClosingRoot(xml) {
      // Truncated file: a childless outline still open at EOF is the one that got cut off
      // (Linux recovery reports it with half an attribute; Darwin never reports it). Drop it.
      reader.dropTruncatedTrailingOutline()
    }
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

  private func dropTruncatedTrailingOutline() {
    if let last = stack.last, last.children.isEmpty {
      stack.removeLast()
    }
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
    sawParseError = true
  }

  func parser(_ parser: XMLParser, validationErrorOccurred validationError: Error) {
    sawParseError = true
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if inHeadTitle {
      headTitle += string
    }
  }

  func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
    if inHeadTitle {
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
