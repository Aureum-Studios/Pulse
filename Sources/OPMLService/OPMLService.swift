import Foundation

/// Imports OPML into, and exports OPML from, an ``OPMLLibraryStore`` (SyncStore in the app).
///
/// **Folders are flat** (SyncStore's `Folder` is a named tag, many-to-many with feeds). Nested
/// outlines map by the *every-ancestor* rule: a feed under `Tech › Swift` is added to both a
/// `Tech` and a `Swift` folder. Folder names match case- and whitespace-insensitively (the first
/// spelling seen, or the library's existing spelling, wins), so an ancestor and a descendant with
/// the same name are one folder. A named outline with no URL and no children is an empty folder.
/// A feed gets at most ``maxFolderDepth`` ancestor folders; deeper folder outlines are skipped
/// with a warning.
///
/// Export writes a flat OPML 2.0 file: one top-level folder outline per folder (in store order)
/// containing its feeds, so a feed in several folders is repeated in each, followed by unfiled
/// feeds. Re-importing that file yields an equivalent flat library.
///
/// Import is idempotent: feeds are keyed by normalized URL and never overwritten, memberships are
/// only added, and the store is only written for things the snapshot shows are missing, so
/// re-importing a file after it has been imported makes no writes at all.
///
/// Import is **not atomic**: each outline is written through the store as it is visited, so a
/// store error or cancellation part-way leaves the earlier entries in place. Because import is
/// idempotent, importing the same file again completes it without duplicates.
///
/// Out of scope: OPML 2.0 `category` attributes are not mapped to folders (only outline nesting
/// is), and `type="include"` outlines are reported as ``OPMLImportSummary/SkipReason/notAFeed``
/// and never fetched.
public struct OPMLService: Sendable {
  public static let fileExtension = "opml"
  public static let mimeType = "text/x-opml"
  public static let defaultExportTitle = "Pulse Subscriptions"
  /// Maximum number of ancestor folders a single feed is added to (see the every-ancestor rule).
  public static let maxFolderDepth = 64

  private let store: any OPMLLibraryStore

  public init(store: any OPMLLibraryStore) {
    self.store = store
  }

  // MARK: - Import

  /// Parses and imports OPML 1.0/2.0 bytes.
  ///
  /// Tolerates BOMs, leading/trailing junk, UTF-16/Latin-1, HTML entities, bare `&`, attribute
  /// casing, `url` instead of `xmlUrl`, missing title/text/version, and `feed://`, protocol-relative,
  /// bare-host and relative URLs. On a **fatal XML error** (e.g. an unquoted attribute, `<` inside
  /// an attribute value, a stray end tag, a truncated file) parsing stops at the first error on every
  /// platform: only outlines before it are imported and
  /// ``OPMLImportSummary/recoveredFromMalformedXML`` is set.
  ///
  /// - Parameter baseURL: Where the file came from, if known; used to resolve relative `xmlUrl`s
  ///   that have no absolute `htmlUrl` on the same outline.
  /// - Throws: ``OPMLError`` if the data isn't OPML at all; errors from
  ///   `librarySnapshot()`. Per-feed problems are reported in the summary instead.
  public func importOPML(_ data: Data, baseURL: URL? = nil) async throws -> OPMLImportSummary {
    let document = try OPMLDocument.parse(data)
    return try await importDocument(document, baseURL: baseURL)
  }

  func importDocument(_ document: OPMLDocument, baseURL: URL? = nil) async throws -> OPMLImportSummary {
    let snapshot = try await store.librarySnapshot()
    var importer = Importer(store: store, snapshot: snapshot, baseURL: baseURL)
    importer.summary.recoveredFromMalformedXML = document.recoveredFromMalformedXML
    await importer.walk(document.outlines, ancestors: [])
    return importer.summary
  }

  // MARK: - Export

  /// All subscriptions, folders (including empty ones), and custom titles as OPML 2.0 UTF-8 data,
  /// ready for a share sheet or file exporter.
  public func exportOPML(title: String = defaultExportTitle, now: Date = Date()) async throws -> Data {
    Data(try await exportOPMLString(title: title, now: now).utf8)
  }

  func exportOPMLString(title: String = defaultExportTitle, now: Date = Date()) async throws -> String {
    let snapshot = try await store.librarySnapshot()
    return Self.render(snapshot, title: title, now: now)
  }

  static func render(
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
  /// ``OPMLFolderName/key(_:)`` → the folder name as stored.
  private var foldersByKey: [String: String] = [:]
  /// Folders whose creation failed this import (not retried).
  private var failedFolderKeys: Set<String> = []
  /// Known feed↔folder links as `normalizedURL` + folder key, so existing links aren't rewritten.
  private var memberships: Set<Membership> = []
  private var reportedSkippedFolders: Set<String> = []

  private struct Membership: Hashable {
    let normalizedURL: String
    let folderKey: String
  }

  init(store: any OPMLLibraryStore, snapshot: OPMLLibrarySnapshot, baseURL: URL?) {
    self.store = store
    self.baseURL = baseURL
    self.existingFeeds = Set(snapshot.feeds.map(\.feed.normalizedURL))
    for name in snapshot.folders + snapshot.feeds.flatMap(\.folders) {
      let key = OPMLFolderName.key(name)
      if foldersByKey[key] == nil {
        foldersByKey[key] = name
      }
    }
    for entry in snapshot.feeds {
      for name in entry.folders {
        memberships.insert(Membership(normalizedURL: entry.feed.normalizedURL, folderKey: OPMLFolderName.key(name)))
      }
    }
  }

  /// - Parameter ancestors: Stored names of the folders enclosing these outlines (distinct by key).
  mutating func walk(_ outlines: [OPMLOutline], ancestors: [String]) async {
    for outline in outlines {
      switch OutlineClassifier.classify(outline) {
      case .feed(let rawURL):
        await importFeed(outline, rawURL: rawURL, ancestors: ancestors)
        // Children of a feed outline (unclosed tags, odd exporters) stay at the same level.
        await walk(outline.children, ancestors: ancestors)
      case .feedMissingURL:
        summary.failures.append(
          .init(rawURL: nil, name: OutlineClassifier.name(of: outline), folders: ancestors, reason: .missingURL)
        )
      case .notAFeed:
        summary.skippedEntries.append(.init(normalizedURL: nil, name: OutlineClassifier.name(of: outline), reason: .notAFeed))
        await walk(outline.children, ancestors: ancestors)
      case .folder(let name?):
        await walk(outline.children, ancestors: await enterFolder(named: name, ancestors: ancestors))
      case .folder(nil):
        await walk(outline.children, ancestors: ancestors)
      case .ignored:
        break
      }
    }
  }

  /// Applies the every-ancestor rule: returns the ancestor list for this folder's children.
  private mutating func enterFolder(named name: String, ancestors: [String]) async -> [String] {
    let key = OPMLFolderName.key(name)
    if ancestors.contains(where: { OPMLFolderName.key($0) == key }) {
      return ancestors  // Tech › Tech is one folder.
    }
    guard ancestors.count < OPMLService.maxFolderDepth else {
      if reportedSkippedFolders.insert(key).inserted {
        summary.warnings.append(.folderNestingTooDeep(skippedFolder: name, maxDepth: OPMLService.maxFolderDepth))
      }
      return ancestors
    }
    guard let stored = await resolveFolder(named: name) else { return ancestors }
    return ancestors + [stored]
  }

  private mutating func importFeed(_ outline: OPMLOutline, rawURL: String, ancestors: [String]) async {
    let text = OutlineClassifier.cleanName(outline.text)
    let titleAttribute = OutlineClassifier.cleanName(outline.title)
    // `title=""` written explicitly (Pulse does this for a renamed feed with no feed title).
    let titleExplicitlyEmpty = outline.title != nil && titleAttribute == nil

    let siteBase = outline.htmlURL.flatMap { raw -> URL? in
      guard case .success(let url) = OPMLFeedURL.resolve(raw, base: nil) else { return nil }
      return url
    }
    let resolved: URL
    switch OPMLFeedURL.resolve(rawURL, base: siteBase ?? baseURL) {
    case .success(let url):
      resolved = url
    case .failure(let reason):
      summary.failures.append(.init(rawURL: rawURL, name: text ?? titleAttribute, folders: ancestors, reason: reason))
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
    } else if let textName, titleExplicitlyEmpty {
      feedTitle = nil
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
          .init(
            rawURL: rawURL,
            name: text ?? titleAttribute,
            folders: ancestors,
            reason: .store(OPMLStoreError(operation: .insertFeed, underlying: error))
          )
        )
        return
      }
    }

    for folder in ancestors {
      await link(normalized, to: folder)
    }
  }

  private mutating func link(_ normalizedURL: String, to folder: String) async {
    let membership = Membership(normalizedURL: normalizedURL, folderKey: OPMLFolderName.key(folder))
    guard !memberships.contains(membership) else { return }
    do {
      if try await store.linkFeed(normalizedURL: normalizedURL, toFolderNamed: folder) {
        summary.membershipsCreated += 1
      }
      memberships.insert(membership)
    } catch {
      summary.warnings.append(
        .folderLinkFailed(normalizedURL: normalizedURL, folder: folder, error: OPMLStoreError(operation: .linkFeed, underlying: error))
      )
    }
  }

  /// Finds the library folder matching `name` (case/whitespace-insensitive) or creates it.
  /// Returns the stored name, or `nil` if creation failed (reported once).
  private mutating func resolveFolder(named name: String) async -> String? {
    let key = OPMLFolderName.key(name)
    if let existing = foldersByKey[key] { return existing }
    guard !failedFolderKeys.contains(key) else { return nil }
    do {
      if try await store.ensureFolder(named: name) {
        summary.foldersCreated += 1
      }
    } catch {
      failedFolderKeys.insert(key)
      summary.warnings.append(.folderNotCreated(name: name, error: OPMLStoreError(operation: .ensureFolder, underlying: error)))
      return nil
    }
    foldersByKey[key] = name
    return name
  }
}
