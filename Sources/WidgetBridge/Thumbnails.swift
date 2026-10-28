import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

// AUR-55 PQ2 / r2 B3: widget thumbnails. At refresh (after compose, before the snapshot write) the
// app downloads the images of the cards the snapshot keeps into `<app group>/Thumbnails/`, named
// `sha256(url).jpg`, and the snapshot stores only those bare file names. Widgets read the files;
// they never touch the network. A failed or rejected download leaves that card text-only.

/// A downloaded image body and its Content-Type header.
public struct ThumbnailResponse: Sendable, Equatable {
  public var data: Data
  public var contentType: String?

  public init(data: Data, contentType: String?) {
    self.data = data
    self.contentType = contentType
  }
}

/// Downloads one thumbnail source. Implementations send no credentials or cookies.
public protocol ThumbnailFetching: Sendable {
  func fetch(_ url: URL) async throws -> ThumbnailResponse
}

/// Turns downloaded bytes into the stored thumbnail, or nil when they aren't an acceptable image.
public protocol ThumbnailImageProcessing: Sendable {
  func thumbnailData(from data: Data) -> Data?
}

/// Where the bridge keeps thumbnails.
public protocol ThumbnailStoring: Sendable {
  /// The local file name for `url`'s image, downloading it if it isn't stored yet; nil when the
  /// download fails or is rejected.
  func thumbnail(for url: URL) async -> String?
  /// Deletes every stored thumbnail whose name isn't in `names`.
  func prune(keeping names: Set<String>) throws
}

/// No thumbnails: every card is text-only (tests, and the default).
public struct NoThumbnailStore: ThumbnailStoring {
  public init() {}
  public func thumbnail(for url: URL) async -> String? { nil }
  public func prune(keeping names: Set<String>) throws {}
}

/// Accepts JPEG, PNG, GIF, WebP and HEIF/HEIC bodies by their leading bytes and keeps them as is.
/// Used where ImageIO isn't available (Linux) and in tests; production uses
/// ``ImageIOThumbnailProcessor``.
public struct SniffingThumbnailProcessor: ThumbnailImageProcessing {
  public init() {}

  public func thumbnailData(from data: Data) -> Data? {
    Self.looksLikeImage(data) ? data : nil
  }

  static func looksLikeImage(_ data: Data) -> Bool {
    let b = [UInt8](data.prefix(12))
    func starts(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
      b.count >= offset + prefix.count && Array(b[offset..<offset + prefix.count]) == prefix
    }
    return starts([0xFF, 0xD8, 0xFF])  // JPEG
      || starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])  // PNG
      || starts(Array("GIF87a".utf8)) || starts(Array("GIF89a".utf8))
      || (starts(Array("RIFF".utf8)) && starts(Array("WEBP".utf8), at: 8))
      || (starts(Array("ftyp".utf8), at: 4)
        && ["heic", "heix", "hevc", "mif1", "msf1", "avif"].contains { starts(Array($0.utf8), at: 8) })
  }
}

#if canImport(ImageIO)
/// Decodes the image, rejects it above `maxSourcePixels` (checked from the header, before
/// decoding), downsizes it so its longer side is at most `maxPixelSize`, and re-encodes it as JPEG.
public struct ImageIOThumbnailProcessor: ThumbnailImageProcessing {
  /// Large enough for the hero of a large widget at 3x.
  public static let defaultMaxPixelSize = 600
  public static let defaultMaxSourcePixels = 40_000_000

  public let maxPixelSize: Int
  public let maxSourcePixels: Int

  public init(maxPixelSize: Int = defaultMaxPixelSize, maxSourcePixels: Int = defaultMaxSourcePixels) {
    self.maxPixelSize = maxPixelSize
    self.maxSourcePixels = maxSourcePixels
  }

  public func thumbnailData(from data: Data) -> Data? {
    let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, noCache),
      CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any],
      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
      let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
      width > 0, height > 0, width <= maxSourcePixels / height
    else { return nil }
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ] as CFDictionary
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    let out = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? out as Data : nil
  }
}
#endif

/// Thumbnails as files in `<container>/Thumbnails/`, one per source URL, named
/// `sha256(url).jpg`, so the same URL always maps to the same file and is downloaded once.
/// A download is rejected unless its Content-Type is `image/*`, it is at most `maxBytes`, and the
/// processor accepts it. Files are written atomically.
public struct FileThumbnailStore: ThumbnailStoring {
  public static let directoryName = "Thumbnails"
  public static let defaultMaxBytes = 5 * 1024 * 1024

  public let directory: URL
  private let fetcher: any ThumbnailFetching
  private let processor: any ThumbnailImageProcessing
  private let maxBytes: Int

  public init(
    container: URL, fetcher: any ThumbnailFetching,
    processor: any ThumbnailImageProcessing = FileThumbnailStore.defaultProcessor,
    maxBytes: Int = FileThumbnailStore.defaultMaxBytes
  ) {
    directory = container.appendingPathComponent(Self.directoryName, isDirectory: true)
    self.fetcher = fetcher
    self.processor = processor
    self.maxBytes = maxBytes
  }

  public static var defaultProcessor: any ThumbnailImageProcessing {
    #if canImport(ImageIO)
    ImageIOThumbnailProcessor()
    #else
    SniffingThumbnailProcessor()
    #endif
  }

  public static func fileName(for url: URL) -> String {
    SHA256Hex.digest(of: Data(url.absoluteString.utf8)) + ".jpg"
  }

  /// Where the widget finds `name` in the app-group `container`, or nil when `name` isn't a safe
  /// bare file name (``TodayWidgetCard/isSafeThumbnailFileName(_:)``).
  public static func fileURL(named name: String, inContainer container: URL) -> URL? {
    guard TodayWidgetCard.isSafeThumbnailFileName(name) else { return nil }
    return container.appendingPathComponent(directoryName, isDirectory: true)
      .appendingPathComponent(name, isDirectory: false)
  }

  public func thumbnail(for url: URL) async -> String? {
    let name = Self.fileName(for: url)
    let file = directory.appendingPathComponent(name, isDirectory: false)
    if FileManager.default.fileExists(atPath: file.path) { return name }
    guard let response = try? await fetcher.fetch(url),
      Self.isImageContentType(response.contentType),
      response.data.count <= maxBytes,
      let image = processor.thumbnailData(from: response.data)
    else { return nil }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try image.write(to: file, options: .atomic)
      return name
    } catch {
      return nil
    }
  }

  public func prune(keeping names: Set<String>) throws {
    let stored: [String]
    do {
      stored = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    } catch {
      if FileManager.default.fileExists(atPath: directory.path) { throw error }
      return  // nothing stored yet
    }
    for name in stored where !names.contains(name) {
      try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
  }

  static func isImageContentType(_ contentType: String?) -> Bool {
    guard let contentType else { return false }
    let mime = contentType.split(separator: ";").first.map(String.init) ?? ""
    return mime.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("image/")
  }
}

#if canImport(Darwin)
/// Production fetcher: an ephemeral session with no credential storage, cookies or cache, a
/// timeout, 2xx only, and the body capped at `maxBytes` while streaming.
public struct URLSessionThumbnailFetcher: ThumbnailFetching {
  private let session: URLSession
  private let maxBytes: Int

  public init(maxBytes: Int = FileThumbnailStore.defaultMaxBytes, timeout: TimeInterval = 15) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCredentialStorage = nil
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = timeout
    configuration.timeoutIntervalForResource = timeout * 2
    session = URLSession(configuration: configuration)
    self.maxBytes = maxBytes
  }

  public func fetch(_ url: URL) async throws -> ThumbnailResponse {
    var request = URLRequest(url: url)
    request.setValue("image/*", forHTTPHeaderField: "Accept")
    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw URLError(.badServerResponse)
    }
    if http.expectedContentLength > Int64(maxBytes) { throw URLError(.dataLengthExceedsMaximum) }
    var data = Data()
    for try await byte in bytes {
      data.append(byte)
      if data.count > maxBytes { throw URLError(.dataLengthExceedsMaximum) }
    }
    return ThumbnailResponse(data: data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
  }
}

extension FileThumbnailStore {
  /// The store in the shared app-group container with the production fetcher and processor, or
  /// nil when this process can't reach the group.
  public static func appGroup(_ identifier: String = PulseAppGroup.identifier) -> FileThumbnailStore? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
      .map { FileThumbnailStore(container: $0, fetcher: URLSessionThumbnailFetcher()) }
  }
}
#endif
