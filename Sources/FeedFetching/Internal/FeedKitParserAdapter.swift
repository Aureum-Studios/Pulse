import FeedKit
import Foundation

/// Sole FeedKit import site. Maps FeedKit 9.x results onto `NormalizedFeed`.
struct FeedKitParserAdapter: Sendable {
  func parse(data: Data, sourceFeedURL: URL) throws -> NormalizedFeed {
    switch FeedParser(data: data).parse() {
    case .success(let feed):
      switch feed {
      case .rss(let rss):
        return mapRSS(rss, sourceFeedURL: sourceFeedURL, rawData: data)
      case .atom(let atom):
        return mapAtom(atom, sourceFeedURL: sourceFeedURL, rawData: data)
      case .json(let json):
        return mapJSON(json, sourceFeedURL: sourceFeedURL, rawData: data)
      }
    case .failure(let error):
      throw error
    }
  }

  /// Prefer FeedKit's `Date?`; when nil, recover via `FeedDateParser` on the raw string.
  private func coalesceDate(_ feedKitDate: Date?, raw: String?) -> Date? {
    feedKitDate ?? FeedDateParser.parse(raw)
  }

  // MARK: - RSS

  private func mapRSS(_ rss: RSSFeed, sourceFeedURL: URL, rawData: Data) -> NormalizedFeed {
    let feedID = FeedURLNormalizer.normalize(sourceFeedURL)
    let siteURL = URLResolution.resolve(rss.link, against: sourceFeedURL)
    let iconURL = URLResolution.resolve(rss.image?.url, against: sourceFeedURL)
    let rawPubDates = RawFeedDateExtractor.rssItemPubDates(from: rawData)
    let items = (rss.items ?? []).enumerated().map { index, item in
      let rawPub = index < rawPubDates.count ? rawPubDates[index] : nil
      return mapRSSItem(item, feedID: feedID, sourceFeedURL: sourceFeedURL, rawPubDate: rawPub)
    }
    return NormalizedFeed(
      id: feedID,
      format: .rss,
      title: rss.title,
      siteURL: siteURL,
      iconURL: iconURL,
      items: items
    )
  }

  private func mapRSSItem(
    _ item: RSSFeedItem,
    feedID: String,
    sourceFeedURL: URL,
    rawPubDate: String?
  ) -> NormalizedItem {
    let link = URLResolution.resolve(item.link, against: sourceFeedURL)
    let published = coalesceDate(item.pubDate, raw: rawPubDate)
    let contentHTML = item.content?.contentEncoded
    let summary = item.description
    let local = ItemIdentity.localID(
      guid: item.guid?.value,
      link: link,
      title: item.title,
      date: published
    )
    let imageBase = link ?? sourceFeedURL
    let media = item.media
    let imageURL = ItemImagePicker.pick(
      enclosureURL: item.enclosure?.attributes?.url,
      enclosureMIME: item.enclosure?.attributes?.type,
      mediaThumbnailURLs: mediaThumbnailURLs(media),
      mediaContentImageURLs: mediaContentImageURLs(media),
      jsonImage: nil,
      jsonBannerImage: nil,
      contentHTML: contentHTML,
      summary: summary,
      baseURL: imageBase
    )
    return NormalizedItem(
      id: ItemIdentity.itemID(feedID: feedID, localID: local),
      title: item.title,
      link: link,
      author: item.author,
      published: published,
      updated: nil,
      summary: summary,
      contentHTML: contentHTML,
      imageURL: imageURL
    )
  }

  // MARK: - Atom

  private func mapAtom(_ atom: AtomFeed, sourceFeedURL: URL, rawData: Data) -> NormalizedFeed {
    let feedID = FeedURLNormalizer.normalize(sourceFeedURL)
    let siteHref = atomAlternateLink(atom.links) ?? atomFirstLink(atom.links)
    let siteURL = URLResolution.resolve(siteHref, against: sourceFeedURL)
    let iconURL =
      URLResolution.resolve(atom.icon, against: sourceFeedURL)
      ?? URLResolution.resolve(atom.logo, against: sourceFeedURL)
    let rawDates = RawFeedDateExtractor.atomEntryDates(from: rawData)
    let items = (atom.entries ?? []).enumerated().map { index, entry in
      let raw = index < rawDates.count ? rawDates[index] : RawFeedDateExtractor.ItemDates()
      return mapAtomEntry(entry, feedID: feedID, sourceFeedURL: sourceFeedURL, rawDates: raw)
    }
    return NormalizedFeed(
      id: feedID,
      format: .atom,
      title: atom.title,
      siteURL: siteURL,
      iconURL: iconURL,
      items: items
    )
  }

  private func mapAtomEntry(
    _ entry: AtomFeedEntry,
    feedID: String,
    sourceFeedURL: URL,
    rawDates: RawFeedDateExtractor.ItemDates
  ) -> NormalizedItem {
    let linkString = atomAlternateLink(entry.links) ?? atomFirstLink(entry.links)
    let link = URLResolution.resolve(linkString, against: sourceFeedURL)
    let published = coalesceDate(entry.published, raw: rawDates.published)
    let updated = coalesceDate(entry.updated, raw: rawDates.updated)
    let contentHTML = entry.content?.value
    let summary = entry.summary?.value
    let author = entry.authors?.first?.name
    let local = ItemIdentity.localID(
      guid: entry.id,
      link: link,
      title: entry.title,
      date: published ?? updated
    )
    let imageBase = link ?? sourceFeedURL
    let media = entry.media
    let imageURL = ItemImagePicker.pick(
      enclosureURL: nil,
      enclosureMIME: nil,
      mediaThumbnailURLs: mediaThumbnailURLs(media),
      mediaContentImageURLs: mediaContentImageURLs(media),
      jsonImage: nil,
      jsonBannerImage: nil,
      contentHTML: contentHTML,
      summary: summary,
      baseURL: imageBase
    )
    return NormalizedItem(
      id: ItemIdentity.itemID(feedID: feedID, localID: local),
      title: entry.title,
      link: link,
      author: author,
      published: published,
      updated: updated,
      summary: summary,
      contentHTML: contentHTML,
      imageURL: imageURL
    )
  }

  private func atomAlternateLink(_ links: [AtomFeedLink]?) -> String? {
    guard let links else { return nil }
    if let alt = links.first(where: { ($0.attributes?.rel ?? "alternate") == "alternate" })?.attributes?.href {
      return alt
    }
    return nil
  }

  private func atomAlternateLink(_ links: [AtomFeedEntryLink]?) -> String? {
    guard let links else { return nil }
    if let alt = links.first(where: { ($0.attributes?.rel ?? "alternate") == "alternate" })?.attributes?.href {
      return alt
    }
    return nil
  }

  private func atomFirstLink(_ links: [AtomFeedLink]?) -> String? {
    links?.first?.attributes?.href
  }

  private func atomFirstLink(_ links: [AtomFeedEntryLink]?) -> String? {
    links?.first?.attributes?.href
  }

  // MARK: - JSON Feed

  private func mapJSON(_ json: JSONFeed, sourceFeedURL: URL, rawData: Data) -> NormalizedFeed {
    let feedID = FeedURLNormalizer.normalize(sourceFeedURL)
    let siteURL = URLResolution.resolve(json.homePageURL, against: sourceFeedURL)
    let iconURL =
      URLResolution.resolve(json.icon, against: sourceFeedURL)
      ?? URLResolution.resolve(json.favicon, against: sourceFeedURL)
    let rawDates = RawFeedDateExtractor.jsonItemDates(from: rawData)
    let items = (json.items ?? []).enumerated().map { index, item in
      let raw = index < rawDates.count ? rawDates[index] : RawFeedDateExtractor.ItemDates()
      return mapJSONItem(item, feedID: feedID, sourceFeedURL: sourceFeedURL, rawDates: raw)
    }
    return NormalizedFeed(
      id: feedID,
      format: .json,
      title: json.title,
      siteURL: siteURL,
      iconURL: iconURL,
      items: items
    )
  }

  private func mapJSONItem(
    _ item: JSONFeedItem,
    feedID: String,
    sourceFeedURL: URL,
    rawDates: RawFeedDateExtractor.ItemDates
  ) -> NormalizedItem {
    let link = URLResolution.resolve(item.url, against: sourceFeedURL)
    let published = coalesceDate(item.datePublished, raw: rawDates.published)
    let updated = coalesceDate(item.dateModified, raw: rawDates.updated)
    let contentHTML = item.contentHtml
    let summary = item.summary ?? item.contentText
    let local = ItemIdentity.localID(
      guid: item.id,
      link: link,
      title: item.title,
      date: published ?? updated
    )
    let imageBase = link ?? sourceFeedURL
    let imageURL = ItemImagePicker.pick(
      enclosureURL: nil,
      enclosureMIME: nil,
      mediaThumbnailURLs: [],
      mediaContentImageURLs: [],
      jsonImage: item.image,
      jsonBannerImage: item.bannerImage,
      contentHTML: contentHTML,
      summary: summary,
      baseURL: imageBase
    )
    return NormalizedItem(
      id: ItemIdentity.itemID(feedID: feedID, localID: local),
      title: item.title,
      link: link,
      author: item.author?.name,
      published: published,
      updated: updated,
      summary: summary,
      contentHTML: contentHTML,
      imageURL: imageURL
    )
  }

  // MARK: - Media helpers

  private func mediaThumbnailURLs(_ media: MediaNamespace?) -> [String] {
    guard let media else { return [] }
    var urls: [String] = []
    if let thumbs = media.mediaThumbnails {
      urls.append(contentsOf: thumbs.compactMap { $0.attributes?.url })
    }
    if let contents = media.mediaContents {
      for content in contents {
        if let thumbs = content.mediaThumbnails {
          urls.append(contentsOf: thumbs.compactMap { $0.attributes?.url })
        }
      }
    }
    if let groupContents = media.mediaGroup?.mediaContents {
      for content in groupContents {
        if let thumbs = content.mediaThumbnails {
          urls.append(contentsOf: thumbs.compactMap { $0.attributes?.url })
        }
      }
    }
    return urls
  }

  private func mediaContentImageURLs(_ media: MediaNamespace?) -> [String] {
    guard let media else { return [] }
    var urls: [String] = []
    let allContents =
      (media.mediaContents ?? []) + (media.mediaGroup?.mediaContents ?? [])
    for content in allContents {
      guard let attrs = content.attributes, let url = attrs.url else { continue }
      let type = attrs.type?.lowercased() ?? ""
      let medium = attrs.medium?.lowercased() ?? ""
      if type.hasPrefix("image/") || medium == "image" {
        urls.append(url)
      }
    }
    return urls
  }
}
