import Foundation

/// Imports OPML into, and exports OPML from, an ``OPMLLibraryStore`` (SyncStore in the app).
///
/// Import is idempotent: feeds are keyed by normalized URL and never overwritten, folders are
/// matched case-insensitively against existing ones, and memberships are only added.
public struct OPMLService: Sendable {
  public static let fileExtension = "opml"
  public static let mimeType = "text/x-opml"
  public static let defaultExportTitle = "Pulse Subscriptions"

  private let store: any OPMLLibraryStore

  public init(store: any OPMLLibraryStore) {
    self.store = store
  }

  // MARK: - Import

  /// Parses and imports OPML 1.0/2.0 bytes.
  /// - Parameter baseURL: Where the file came from, if known; used to resolve relative `xmlUrl`s
  ///   that have no absolute `htmlUrl` on the same outline.
  /// - Throws: ``OPMLError`` if the data isn't OPML at all; errors from
  ///   `librarySnapshot()`. Per-feed problems are reported in the summary instead.
  public func importOPML(_ data: Data, baseURL: URL? = nil) async throws -> OPMLImportSummary {
    let document = try OPMLDocument.parse(data)
    return try await importDocument(document, baseURL: baseURL)
  }

  /// Imports an already-parsed document (see ``OPMLDocument/parse(_:)``).
  public func importDocument(_ document: OPMLDocument, baseURL: URL? = nil) async throws -> OPMLImportSummary {
    let snapshot = try await store.librarySnapshot()
    var importer = Importer(store: store, snapshot: snapshot, baseURL: baseURL)
    importer.summary.recoveredFromMalformedXML = document.recoveredFromMalformedXML
    await importer.walk(document.outlines, folderNames: [])
    return importer.summary
  }

  // MARK: - Export

  /// All subscriptions, folders (including empty ones), and custom titles as OPML 2.0 UTF-8 data,
  /// ready for a share sheet or file exporter.
  public func exportOPML(title: String = defaultExportTitle, now: Date = Date()) async throws -> Data {
    Data(try await exportOPMLString(title: title, now: now).utf8)
  }

  public func exportOPMLString(title: String = defaultExportTitle, now: Date = Date()) async throws -> String {
    let snapshot = try await store.librarySnapshot()
    return Self.render(snapshot, title: title, now: now)
  }

  /// Pure renderer behind ``exportOPMLString(title:now:)``.
  public static func render(
    _ snapshot: OPMLLibrarySnapshot,
    title: String = defaultExportTitle,
    now: Date = Date()
  ) -> String {
    OPMLWriter.render(snapshot, title: title, dateCreated: now)
  }

  /// e.g. `Pulse Subscriptions 2026-10-08.opml`.
  public static func suggestedExportFilename(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day], from: now)
    let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    return "\(defaultExportTitle) \(date).\(fileExtension)"
  }
}

// MARK: - Import walk

private struct Importer {
  let store: any OPMLLibraryStore
  let baseURL: URL?
  var summary = OPMLImportSummary()

  private var existingFeeds: Set<String>
  private var seenInFile: Set<String> = []
  /// Case/whitespace-insensitive folder key → the path as stored.
  private var folders: [[String]: OPMLFolderPath] = [:]

  init(store: any OPMLLibraryStore, snapshot: OPMLLibrarySnapshot, baseURL: URL?) {
    self.store = store
    self.baseURL = baseURL
    self.existingFeeds = Set(snapshot.feeds.map(\.feed.normalizedURL))
    let knownPaths = snapshot.folders + snapshot.feeds.flatMap(\.folders)
    for path in knownPaths {
      for prefix in path.prefixes where folders[Self.key(prefix.components)] == nil {
        folders[Self.key(prefix.components)] = prefix
      }
    }
  }

  private static func key(_ components: [String]) -> [String] {
    components.map { $0.collapsingWhitespace.lowercased() }
  }

  private enum Kind {
    case feed(rawURL: String)
    case notAFeed
    case folder(name: String?)
    case ignored
  }

  private static let nonFeedTypes: Set<String> = ["link", "include", "html", "text", "song", "image"]

  private static func classify(_ outline: OPMLOutline) -> Kind {
    let type = outline.type?.collapsingWhitespace.lowercased()
    let hasChildren = !outline.children.isEmpty

    if let xmlURL = outline.xmlURL {
      if xmlURL.collapsingWhitespace.isEmpty, hasChildren {
        return .folder(name: cleanName(outline.text) ?? cleanName(outline.title))
      }
      return .feed(rawURL: xmlURL)
    }
    if let url = outline.url, !url.collapsingWhitespace.isEmpty {
      if let type, nonFeedTypes.contains(type) { return .notAFeed }
      if !hasChildren { return .feed(rawURL: url) }
    }
    if let type, nonFeedTypes.contains(type), !hasChildren { return .ignored }
    let name = cleanName(outline.text) ?? cleanName(outline.title)
    if !hasChildren, name == nil { return .ignored }
    return .folder(name: name)
  }

  /// Entity-decodes (double-escaped titles are common), collapses whitespace, empty → nil.
  private static func cleanName(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let cleaned = HTMLEntities.decode(raw).collapsingWhitespace
    return cleaned.isEmpty ? nil : cleaned
  }

  mutating func walk(_ outlines: [OPMLOutline], folderNames: [String]) async {
    for outline in outlines {
      switch Self.classify(outline) {
      case .feed(let rawURL):
        await importFeed(outline, rawURL: rawURL, folderNames: folderNames)
        // Children of a feed outline (unclosed tags, odd exporters) stay at the same level.
        await walk(outline.children, folderNames: folderNames)
      case .notAFeed:
        summary.skippedEntries.append(
          .init(normalizedURL: nil, name: Self.cleanName(outline.text) ?? Self.cleanName(outline.title), reason: .notAFeed)
        )
        await walk(outline.children, folderNames: folderNames)
      case .folder(let name):
        if let name {
          let names = folderNames + [name]
          _ = await resolveFolder(names)
          await walk(outline.children, folderNames: names)
        } else {
          await walk(outline.children, folderNames: folderNames)
        }
      case .ignored:
        break
      }
    }
  }

  private mutating func importFeed(_ outline: OPMLOutline, rawURL: String, folderNames: [String]) async {
    let text = Self.cleanName(outline.text)
    let titleAttribute = Self.cleanName(outline.title)
    let folderPath = OPMLFolderPath(folderNames)

    let siteBase = outline.htmlURL.flatMap { raw -> URL? in
      guard case .success(let url) = OPMLFeedURL.resolve(raw, base: nil) else { return nil }
      return url
    }
    let resolved: URL
    switch OPMLFeedURL.resolve(rawURL, base: siteBase ?? baseURL) {
    case .success(let url):
      resolved = url
    case .failure(let reason):
      summary.failures.append(.init(rawURL: rawURL, name: text ?? titleAttribute, folder: folderPath, reason: reason))
      return
    }
    let normalized = FeedURLIdentity.normalize(resolved)

    // Names equal to the URL are placeholders, not titles.
    let urlLike: Set<String> = [rawURL.trimmingCharacters(in: .whitespacesAndNewlines), normalized, resolved.absoluteString]
    let textName = text.flatMap { urlLike.contains($0) ? nil : $0 }
    let titleName = titleAttribute.flatMap { urlLike.contains($0) ? nil : $0 }

    // OPML 2.0: `text` is what's displayed, `title` is the feed's own title.
    let feedTitle: String?
    let customTitle: String?
    if let textName, let titleName, textName != titleName {
      feedTitle = titleName
      customTitle = textName
    } else {
      feedTitle = textName ?? titleName
      customTitle = nil
    }

    if seenInFile.contains(normalized) {
      summary.skippedEntries.append(.init(normalizedURL: normalized, name: customTitle ?? feedTitle, reason: .duplicateInFile))
    } else if existingFeeds.contains(normalized) {
      seenInFile.insert(normalized)
      summary.skippedEntries.append(.init(normalizedURL: normalized, name: customTitle ?? feedTitle, reason: .alreadySubscribed))
    } else {
      let feed = OPMLFeed(
        normalizedURL: normalized,
        title: feedTitle,
        customTitle: customTitle,
        siteURL: OPMLFeedURL.siteURL(fromRaw: outline.htmlURL, feedURL: resolved)
      )
      do {
        switch try await store.insertFeedIfAbsent(feed) {
        case .inserted:
          summary.addedFeeds.append(normalized)
        case .alreadyExists:
          summary.skippedEntries.append(.init(normalizedURL: normalized, name: feed.displayName, reason: .alreadySubscribed))
        }
        seenInFile.insert(normalized)
        existingFeeds.insert(normalized)
      } catch {
        summary.failures.append(
          .init(rawURL: rawURL, name: text ?? titleAttribute, folder: folderPath, reason: .storeError(String(describing: error)))
        )
        return
      }
    }

    guard !folderNames.isEmpty, let path = await resolveFolder(folderNames) else { return }
    do {
      if try await store.linkFeed(normalizedURL: normalized, toFolder: path) {
        summary.membershipsCreated += 1
      }
    } catch {
      summary.warnings.append("Couldn't add \(normalized) to folder \(path): \(error)")
    }
  }

  /// Maps file folder names onto existing folders (case-insensitive), creating missing levels
  /// parent-first. Returns the stored path, or `nil` if the store failed.
  private mutating func resolveFolder(_ names: [String]) async -> OPMLFolderPath? {
    var current = OPMLFolderPath.root
    for name in names {
      let candidate = current.appending(name)
      let key = Self.key(candidate.components)
      if let existing = folders[key] {
        current = existing
        continue
      }
      do {
        if try await store.ensureFolder(candidate) {
          summary.foldersCreated += 1
        }
      } catch {
        summary.warnings.append("Couldn't create folder \(candidate): \(error)")
        return nil
      }
      folders[key] = candidate
      current = candidate
    }
    return current
  }
}
