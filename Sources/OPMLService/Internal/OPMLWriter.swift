import Foundation

/// Renders a library snapshot as an OPML 2.0 document.
enum OPMLWriter {
  /// Flat output: one top-level outline per folder (store order) holding its feeds (store order),
  /// then unfiled feeds. A feed in several folders is repeated in each.
  static func render(_ snapshot: OPMLLibrarySnapshot, title: String, dateCreated: Date) -> String {
    var folderOrder: [String] = []
    var feedsByFolderKey: [String: [OPMLFeed]] = [:]
    func register(_ name: String) -> String {
      let key = OPMLFolderName.key(name)
      if feedsByFolderKey[key] == nil {
        feedsByFolderKey[key] = []
        folderOrder.append(name)
      }
      return key
    }

    for name in snapshot.folders {
      _ = register(name)
    }
    var unfiled: [OPMLFeed] = []
    for entry in snapshot.feeds {
      var seen = Set<String>()
      for name in entry.folders {
        let key = register(name)
        if seen.insert(key).inserted {
          feedsByFolderKey[key, default: []].append(entry.feed)
        }
      }
      if seen.isEmpty {
        unfiled.append(entry.feed)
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
    for name in folderOrder {
      let feeds = feedsByFolderKey[OPMLFolderName.key(name)] ?? []
      let escaped = escape(name)
      if feeds.isEmpty {
        lines.append(#"    <outline text="\#(escaped)" title="\#(escaped)"/>"#)
        continue
      }
      lines.append(#"    <outline text="\#(escaped)" title="\#(escaped)">"#)
      for feed in feeds {
        lines.append(feedLine(feed, depth: 3))
      }
      lines.append("    </outline>")
    }
    for feed in unfiled {
      lines.append(feedLine(feed, depth: 2))
    }
    lines.append("  </body>")
    lines.append("</opml>")
    return lines.joined(separator: "\n") + "\n"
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
