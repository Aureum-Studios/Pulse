import Foundation

/// Renders a library snapshot as an OPML 2.0 document.
enum OPMLWriter {
  private final class FolderNode {
    let name: String
    var subfolders: [FolderNode] = []
    var feeds: [OPMLFeed] = []

    init(name: String) {
      self.name = name
    }

    func child(named name: String) -> FolderNode {
      if let existing = subfolders.first(where: { $0.name == name }) {
        return existing
      }
      let node = FolderNode(name: name)
      subfolders.append(node)
      return node
    }
  }

  static func render(_ snapshot: OPMLLibrarySnapshot, title: String, dateCreated: Date) -> String {
    let root = FolderNode(name: "")
    func node(for path: OPMLFolderPath) -> FolderNode {
      path.components.reduce(root) { $0.child(named: $1) }
    }

    for path in snapshot.folders where !path.isRoot {
      _ = node(for: path)
    }
    var unfiled: [OPMLFeed] = []
    for entry in snapshot.feeds {
      let folders = entry.folders.filter { !$0.isRoot }
      if folders.isEmpty {
        unfiled.append(entry.feed)
      }
      var seen = Set<OPMLFolderPath>()
      for path in folders where seen.insert(path).inserted {
        node(for: path).feeds.append(entry.feed)
      }
    }

    var lines: [String] = [
      #"<?xml version="1.0" encoding="UTF-8"?>"#,
      #"<opml version="2.0">"#,
      "  <head>",
      "    <title>\(escape(title))</title>",
      "    <dateCreated>\(rfc822(dateCreated))</dateCreated>",
      "    <docs>http://opml.org/spec2.opml</docs>",
      "  </head>",
      "  <body>",
    ]
    for folder in root.subfolders {
      appendFolder(folder, depth: 2, to: &lines)
    }
    for feed in unfiled {
      lines.append(feedLine(feed, depth: 2))
    }
    lines.append("  </body>")
    lines.append("</opml>")
    return lines.joined(separator: "\n") + "\n"
  }

  private static func appendFolder(_ folder: FolderNode, depth: Int, to lines: inout [String]) {
    let indent = String(repeating: "  ", count: depth)
    let name = escape(folder.name)
    if folder.subfolders.isEmpty, folder.feeds.isEmpty {
      lines.append(#"\#(indent)<outline text="\#(name)" title="\#(name)"/>"#)
      return
    }
    lines.append(#"\#(indent)<outline text="\#(name)" title="\#(name)">"#)
    for subfolder in folder.subfolders {
      appendFolder(subfolder, depth: depth + 1, to: &lines)
    }
    for feed in folder.feeds {
      lines.append(feedLine(feed, depth: depth + 1))
    }
    lines.append("\(indent)</outline>")
  }

  /// `text` = what the user sees (custom title wins); `title` = the feed's own title, per the
  /// OPML 2.0 spec. Import reads a differing `text` back as the custom title. A renamed feed with
  /// no feed title gets `title=""`, which import reads as "text is a custom title".
  private static func feedLine(_ feed: OPMLFeed, depth: Int) -> String {
    let indent = String(repeating: "  ", count: depth)
    let titleAttribute = feed.title ?? (feed.customTitle != nil ? "" : feed.displayName)
    var attributes = [
      ("type", "rss"),
      ("text", feed.displayName),
      ("title", titleAttribute),
      ("xmlUrl", feed.normalizedURL),
    ]
    if let siteURL = feed.siteURL, !siteURL.isEmpty {
      attributes.append(("htmlUrl", siteURL))
    }
    let rendered = attributes.map { #"\#($0.0)="\#(escape($0.1))""# }.joined(separator: " ")
    return "\(indent)<outline \(rendered)/>"
  }

  static func escape(_ value: String) -> String {
    var output = ""
    output.reserveCapacity(value.utf8.count)
    for scalar in value.unicodeScalars {
      switch scalar {
      case "&": output += "&amp;"
      case "<": output += "&lt;"
      case ">": output += "&gt;"
      case "\"": output += "&quot;"
      case "\n": output += "&#10;"
      case "\r": output += "&#13;"
      case "\t": output += "&#9;"
      default:
        if HTMLEntities.isValidXMLScalar(scalar.value) {
          output.unicodeScalars.append(scalar)
        }
      }
    }
    return output
  }

  static func rfc822(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    return formatter.string(from: date)
  }
}
