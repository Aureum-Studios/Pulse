import Foundation
import Testing
@testable import StarterCatalog

private func fixture(_ name: String) throws -> Data {
  let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
  return try Data(contentsOf: url)
}

private func catalogJSON(_ body: String) -> Data { Data(body.utf8) }

/// Test seam from AUR-44: catalog fixture load.
struct StarterCatalogFixtureLoadTests {
  @Test
  func decodesFixture() throws {
    let catalog = try StarterCatalogDecoder.decode(fixture("catalog-valid"))
    #expect(catalog.schemaVersion == 1)
    #expect(catalog.categories.map(\.id) == ["alpha", "beta"])
    let alpha = try #require(catalog.category(id: "alpha"))
    #expect(alpha.symbol == "a.circle")
    #expect(alpha.feeds.map(\.title) == ["Shared", "Alpha One"])
    #expect(alpha.feeds[0].feedURL == URL(string: "https://example.com/shared.xml"))
    #expect(alpha.feeds[0].siteURL == URL(string: "https://example.com"))
    #expect(alpha.feeds[0].summary?.resolved(for: Locale(identifier: "es")) == "Fuente compartida")
    #expect(alpha.feeds[1].siteURL == nil)
    #expect(catalog.category(id: "beta")?.symbol == nil)
  }

  @Test
  func bundledPackLoadsThroughProviderSeam() async throws {
    let provider: any StarterCatalogProviding = BundledStarterCatalogProvider()
    let catalog = try await provider.loadCatalog()
    #expect(catalog.categories.count >= 4)
    for category in catalog.categories {
      #expect(!category.feeds.isEmpty)
      #expect(category.symbol != nil)
      // Every bundled category ships at least English + Spanish names.
      #expect(category.name.translations["en"] != nil)
      #expect(category.name.translations["es"] != nil)
    }
  }

  @Test
  func providerIsSwappable() async throws {
    let custom = StarterCatalog(categories: [
      StarterCategory(
        id: "remote", name: LocalizedText(["en": "Remote"]),
        feeds: [StarterFeed(feedURL: URL(string: "https://r.example/feed")!, title: "R")])
    ])
    let provider: any StarterCatalogProviding = StaticStarterCatalogProvider(custom)
    #expect(try await provider.loadCatalog() == custom)
  }

  @Test
  func missingBundledResourceThrows() async {
    let provider = BundledStarterCatalogProvider(resourceName: "does-not-exist")
    await #expect(throws: StarterCatalogError.resourceMissing("does-not-exist.json")) {
      try await provider.loadCatalog()
    }
  }
}

struct StarterCatalogValidationTests {
  @Test
  func rejectsUnsupportedVersion() {
    #expect(throws: StarterCatalogError.unsupportedSchemaVersion(2)) {
      try StarterCatalogDecoder.decode(catalogJSON(#"{"schemaVersion":2,"categories":[]}"#))
    }
  }

  @Test
  func rejectsEmptyCatalog() {
    #expect(throws: StarterCatalogError.empty) {
      try StarterCatalogDecoder.decode(catalogJSON(#"{"schemaVersion":1,"categories":[]}"#))
    }
  }

  @Test(arguments: [
    #"not json"#,
    // duplicate category id
    #"{"schemaVersion":1,"categories":[{"id":"a","name":{"en":"A"},"feeds":[{"title":"t","feedURL":"https://x.example/f"}]},{"id":"a","name":{"en":"A"},"feeds":[{"title":"t","feedURL":"https://x.example/f"}]}]}"#,
    // missing en name
    #"{"schemaVersion":1,"categories":[{"id":"a","name":{"es":"A"},"feeds":[{"title":"t","feedURL":"https://x.example/f"}]}]}"#,
    // no feeds
    #"{"schemaVersion":1,"categories":[{"id":"a","name":{"en":"A"},"feeds":[]}]}"#,
    // non-http feed URL
    #"{"schemaVersion":1,"categories":[{"id":"a","name":{"en":"A"},"feeds":[{"title":"t","feedURL":"ftp://x.example/f"}]}]}"#,
    // duplicate feed within one category
    #"{"schemaVersion":1,"categories":[{"id":"a","name":{"en":"A"},"feeds":[{"title":"t","feedURL":"https://x.example/f"},{"title":"u","feedURL":"https://x.example/f"}]}]}"#,
  ])
  func rejectsMalformed(_ json: String) {
    #expect {
      try StarterCatalogDecoder.decode(catalogJSON(json))
    } throws: { error in
      if case .malformed = error as? StarterCatalogError { return true }
      return false
    }
  }
}

struct LocalizedCategoryNameTests {
  private let name = LocalizedText(["en": "Alpha", "es": "Alfa", "pt-BR": "Alfa (Brasil)", "pt": "Alfa (Portugal)"])

  @Test(arguments: [
    ("en_US", "Alpha"),
    ("es", "Alfa"),
    ("es_MX", "Alfa"),
    ("pt_BR", "Alfa (Brasil)"),
    ("pt_PT", "Alfa (Portugal)"),
    ("ja_JP", "Alpha"),
  ])
  func resolvesWithFallback(_ identifier: String, _ expected: String) {
    #expect(name.resolved(for: Locale(identifier: identifier)) == expected)
  }

  @Test
  func fallsBackDeterministicallyWithoutEnglish() {
    #expect(LocalizedText(["fr": "Bêta", "de": "Beta"]).resolved(for: Locale(identifier: "ja")) == "Beta")
    #expect(LocalizedText([:]).resolved(for: Locale(identifier: "en")) == "")
  }

  @Test
  func categoryDisplayNameUsesLocale() throws {
    let catalog = try StarterCatalogDecoder.decode(fixture("catalog-valid"))
    let alpha = try #require(catalog.category(id: "alpha"))
    #expect(alpha.displayName(locale: Locale(identifier: "es_ES")) == "Alfa")
    #expect(alpha.displayName(locale: Locale(identifier: "fr_FR")) == "Alpha")
  }
}

struct StarterCatalogSelectionTests {
  private func makeSelection() throws -> StarterCatalogSelection {
    StarterCatalogSelection(catalog: try StarterCatalogDecoder.decode(fixture("catalog-valid")))
  }

  @Test
  func previewWorksWithoutSelecting() throws {
    let selection = try makeSelection()
    #expect(selection.preview("beta").map(\.title) == ["Beta One", "Shared"])
    #expect(selection.preview("unknown").isEmpty)
    #expect(selection.feedsToSubscribe.isEmpty)
  }

  @Test
  func multiSelectKeepsCatalogOrderAndDedupesFeeds() throws {
    var selection = try makeSelection()
    selection.select("beta")
    selection.select("alpha")
    selection.select("alpha")
    selection.select("unknown")
    #expect(selection.selectedCategoryIDs == ["alpha", "beta"])
    #expect(selection.feedsToSubscribe.map(\.title) == ["Shared", "Alpha One", "Beta One"])
  }

  @Test
  func toggleAndExcludeFeeds() throws {
    var selection = try makeSelection()
    selection.toggle("alpha")
    selection.toggle("beta")
    selection.toggle("alpha")
    #expect(selection.selectedCategoryIDs == ["beta"])

    let shared = try #require(selection.preview("beta").last)
    selection.setIncluded(false, feed: shared)
    #expect(!selection.isIncluded(shared))
    #expect(selection.feedsToSubscribe.map(\.title) == ["Beta One"])

    selection.setIncluded(true, feed: shared)
    #expect(selection.feedsToSubscribe.map(\.title) == ["Beta One", "Shared"])
  }
}

// MARK: - Review r1 fixes

private func oneCategory(feeds: String, name: String = #"{"en":"A"}"#, id: String = "a") -> Data {
  catalogJSON(#"{"schemaVersion":1,"categories":[{"id":"\#(id)","name":\#(name),"feeds":[\#(feeds)]}]}"#)
}

struct StarterFeedIdentityTests {
  @Test(arguments: [
    ("https://Example.COM/feed", "https://example.com/feed"),  // host case
    ("HTTPS://example.com/feed", "https://example.com/feed"),  // scheme case
    ("https://example.com/feed/", "https://example.com/feed"),  // trailing slash
    ("https://example.com/feed//", "https://example.com/feed"),
    ("https://example.com/", "https://example.com"),
    ("https://example.com:443/feed", "https://example.com/feed"),  // default port
    ("http://example.com:80/feed", "http://example.com/feed"),
    ("https://example.com:8443/feed", "https://example.com:8443/feed"),  // non-default port kept
    ("https://example.com/feed#top", "https://example.com/feed"),  // fragment
    ("https://example.com/Feed?x=1", "https://example.com/Feed?x=1"),  // path/query case kept
  ])
  func normalizesLikeFeedURLNormalizer(_ raw: String, _ expected: String) throws {
    let feed = StarterFeed(feedURL: try #require(URL(string: raw)), title: "t")
    #expect(feed.id == expected)
  }

  @Test
  func selectionDedupesEquivalentURLsAcrossCategories() throws {
    let catalog = try StarterCatalogDecoder.decode(catalogJSON(#"""
      {"schemaVersion":1,"categories":[
        {"id":"a","name":{"en":"A"},"feeds":[{"title":"X","feedURL":"https://Example.com:443/feed/#top"}]},
        {"id":"b","name":{"en":"B"},"feeds":[{"title":"X","feedURL":"https://example.com/feed"}]}]}
      """#))
    var selection = StarterCatalogSelection(catalog: catalog)
    selection.select("a")
    selection.select("b")
    #expect(selection.feedsToSubscribe.count == 1)
    // Unticking is global across categories.
    selection.setIncluded(false, feed: try #require(selection.preview("b").first))
    #expect(selection.feedsToSubscribe.isEmpty)
  }

  @Test(arguments: [
    #"{"title":"t","feedURL":"https://example.com/feed"},{"title":"u","feedURL":"https://EXAMPLE.com/feed/"}"#,
    #"{"title":"t","feedURL":"https://example.com/feed"},{"title":"u","feedURL":"https://example.com:443/feed#x"}"#,
  ])
  func decoderRejectsEquivalentDuplicatesInOneCategory(_ feeds: String) {
    #expect(throws: StarterCatalogError.self) { try StarterCatalogDecoder.decode(oneCategory(feeds: feeds)) }
  }
}

struct LocalizedTextFallbackOrderTests {
  @Test(arguments: [
    ("pt_PT", "Brasil"),  // only pt-BR exists → same language beats English
    ("pt", "Brasil"),
    ("zh_Hant_TW", "Hant"),  // script honored
    ("zh_Hant", "Hant"),
    ("zh_Hans_CN", "Hans"),
    ("ja_JP", "English"),
  ])
  func fallbackOrder(_ identifier: String, _ expected: String) {
    let text = LocalizedText([
      "en": "English", "pt-BR": "Brasil", "zh-Hant": "Hant", "zh-Hans-CN": "Hans", "zh-Hans": "Hans-alpha",
    ])
    #expect(text.resolved(for: Locale(identifier: identifier)) == expected)
  }

  @Test
  func sameLanguageFallbackIsDeterministic() {
    let text = LocalizedText(["en": "E", "pt-PT": "PT", "pt-BR": "BR", "pt-AO": "AO"])
    #expect(text.resolved(for: Locale(identifier: "pt_MZ")) == "AO")
    #expect(text.resolved(for: Locale(identifier: "pt_PT")) == "PT")
  }

  @Test
  func scriptCandidatesPreferSameScriptOverOtherScript() {
    let text = LocalizedText(["en": "E", "zh-Hans": "S", "zh-Hant-HK": "T-HK"])
    #expect(text.resolved(for: Locale(identifier: "zh_Hant_TW")) == "T-HK")
  }
}

struct StarterCatalogStrictValidationTests {
  @Test(arguments: [
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f"}"#, id: "   "),
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f"}"#, name: #"{"en":"  "}"#),
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f"}"#, name: #"{"en":"A","es":" "}"#),
    oneCategory(feeds: #"{"title":"","feedURL":"https://x.example/f"}"#),
    oneCategory(feeds: #"{"title":" \n","feedURL":"https://x.example/f"}"#),
    oneCategory(feeds: #"{"title":"t","feedURL":"http://x.example/f"}"#),  // https only
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f","siteURL":"not a url"}"#),
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f","siteURL":"ftp://x.example"}"#),
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f","siteURL":"/relative"}"#),
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f","siteURL":""}"#),
    oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f","summary":{"en":" "}}"#),
  ])
  func rejects(_ data: Data) {
    #expect {
      try StarterCatalogDecoder.decode(data)
    } throws: { error in
      if case .malformed = error as? StarterCatalogError { return true }
      return false
    }
  }

  @Test
  func acceptsValidHTTPSiteURL() throws {
    let catalog = try StarterCatalogDecoder.decode(
      oneCategory(feeds: #"{"title":"t","feedURL":"https://x.example/f","siteURL":"http://x.example"}"#))
    #expect(catalog.categories[0].feeds[0].siteURL == URL(string: "http://x.example"))
  }

  @Test
  func bundledPackSummariesCoverAllCategoryLanguages() async throws {
    let catalog = try await BundledStarterCatalogProvider().loadCatalog()
    for feed in catalog.categories.flatMap(\.feeds) {
      let summary = try #require(feed.summary)
      #expect(Set(summary.translations.keys) == ["en", "es", "fr", "de", "pt-BR"])
      #expect(feed.feedURL.scheme == "https")
    }
  }
}
