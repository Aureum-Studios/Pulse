import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

// AUR-55 PQ2 / r2 B3 / r3 PQ5: widget thumbnails. The app downloads the images of the cards the
// snapshot keeps into `<app group>/Thumbnails/`, named `sha256(url).jpg`, and the snapshot stores
// only those bare file names. Widgets read the files; they never touch the network. Downloads run
// in the background (``ThumbnailPrefetcher``); a failed or rejected download leaves that card
// text-only.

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
  /// The local file name for `url`'s image when it is already stored; never touches the network.
  func storedThumbnail(for url: URL) -> String?
  /// The file name `url`'s image is (or would be) stored under.
  func fileName(for url: URL) -> String
  /// Deletes every stored thumbnail whose name isn't in `names`. Keeps going after a failed delete
  /// and then throws ``ThumbnailPruneError`` naming every file it couldn't delete.
  func prune(keeping names: Set<String>) throws
}

/// The files a prune couldn't delete (r3 O9).
public struct ThumbnailPruneError: Error, Equatable {
  public var failedNames: [String]
}

/// No thumbnails: every card is text-only (tests, and the default).
public struct NoThumbnailStore: ThumbnailStoring {
  public init() {}
  public func thumbnail(for url: URL) async -> String? { nil }
  public func storedThumbnail(for url: URL) -> String? { nil }
  public func fileName(for url: URL) -> String { FileThumbnailStore.fileName(for: url) }
  public func prune(keeping names: Set<String>) throws {}
}

/// Accepts JPEG, PNG, GIF, WebP and HEIF/HEIC bodies (the ``ThumbnailImageFormat`` list) by their leading bytes and keeps them as is.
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
        && ["heic", "heix", "hevc", "mif1", "msf1"].contains { starts(Array($0.utf8), at: 8) })
  }
}

#if canImport(ImageIO)
/// Decodes the image, rejects any format outside ``ThumbnailImageFormat/allowedTypeIdentifiers``
/// and anything above `maxSourcePixels` (both checked from the header, before decoding), downsizes it so its longer side is at most `maxPixelSize`, and re-encodes it as JPEG.
public struct ImageIOThumbnailProcessor: ThumbnailImageProcessing {
  /// Large enough for the hero of a large widget at 3x.
  public static let defaultMaxPixelSize = 600
  public static let defaultMaxSourcePixels = 16_000_000

  public let maxPixelSize: Int
  public let maxSourcePixels: Int

  public init(maxPixelSize: Int = defaultMaxPixelSize, maxSourcePixels: Int = defaultMaxSourcePixels) {
    self.maxPixelSize = maxPixelSize
    self.maxSourcePixels = maxSourcePixels
  }

  public func thumbnailData(from data: Data) -> Data? {
    let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, noCache),
      let type = CGImageSourceGetType(source) as String?,
      ThumbnailImageFormat.allowedTypeIdentifiers.contains(type),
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
  private let removeItem: @Sendable (URL) throws -> Void

  public init(
    container: URL, fetcher: any ThumbnailFetching,
    processor: any ThumbnailImageProcessing = FileThumbnailStore.defaultProcessor,
    maxBytes: Int = FileThumbnailStore.defaultMaxBytes
  ) {
    self.init(container: container, fetcher: fetcher, processor: processor, maxBytes: maxBytes) {
      try FileManager.default.removeItem(at: $0)
    }
  }

  /// Test seam: `removeItem` deletes one file during a prune.
  init(
    container: URL, fetcher: any ThumbnailFetching, processor: any ThumbnailImageProcessing,
    maxBytes: Int, removeItem: @escaping @Sendable (URL) throws -> Void
  ) {
    directory = container.appendingPathComponent(Self.directoryName, isDirectory: true)
    self.fetcher = fetcher
    self.processor = processor
    self.maxBytes = maxBytes
    self.removeItem = removeItem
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

  public func fileName(for url: URL) -> String { Self.fileName(for: url) }

  public func storedThumbnail(for url: URL) -> String? {
    let name = Self.fileName(for: url)
    return FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) ? name : nil
  }

  public func thumbnail(for url: URL) async -> String? {
    if let stored = storedThumbnail(for: url) { return stored }
    let name = Self.fileName(for: url)
    let file = directory.appendingPathComponent(name, isDirectory: false)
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
    var failed: [String] = []
    for name in stored.sorted() where !names.contains(name) {
      do { try removeItem(directory.appendingPathComponent(name)) } catch { failed.append(name) }
    }
    if !failed.isEmpty { throw ThumbnailPruneError(failedNames: failed) }
  }

  static func isImageContentType(_ contentType: String?) -> Bool {
    guard let contentType else { return false }
    let mime = contentType.split(separator: ";").first.map(String.init) ?? ""
    return mime.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("image/")
  }
}

#if canImport(Darwin)
/// Production fetcher: an ephemeral session with no credential storage, cookies or cache, a
/// timeout, 2xx only, ``ThumbnailRequestPolicy`` on the URL and on every redirect, and the body
/// read in the chunks URLSession delivers into one buffer capped at `maxBytes`.
public struct URLSessionThumbnailFetcher: ThumbnailFetching {
  private let session: URLSession
  private let maxBytes: Int

  public init(maxBytes: Int = FileThumbnailStore.defaultMaxBytes, timeout: TimeInterval = 15) {
    self.init(maxBytes: maxBytes, timeout: timeout, protocolClasses: nil)
  }

  /// `protocolClasses` is a test seam (a `URLProtocol` stub in front of the network).
  init(maxBytes: Int = FileThumbnailStore.defaultMaxBytes, timeout: TimeInterval = 15, protocolClasses: [AnyClass]?) {
    let configuration = URLSessionConfiguration.ephemeral
    if let protocolClasses { configuration.protocolClasses = protocolClasses }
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
    guard let allowed = ThumbnailRequestPolicy.requestTarget(url) else { throw URLError(.badURL) }
    var request = URLRequest(url: allowed)
    request.setValue("image/*", forHTTPHeaderField: "Accept")
    let download = ThumbnailDownload(maxBytes: maxBytes)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        download.start(session.dataTask(with: request), continuation: continuation)
      }
    } onCancel: {
      download.cancel()
    }
  }
}

/// One download's task delegate: checks the status and declared length, appends each delivered
/// chunk to a capped buffer, and applies ``ThumbnailRequestPolicy`` to redirects.
private final class ThumbnailDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let maxBytes: Int
  private let lock = NSLock()
  private var task: URLSessionDataTask?
  private var continuation: CheckedContinuation<ThumbnailResponse, any Error>?
  private var response: HTTPURLResponse?
  private var body = Data()
  private var cancelled = false

  init(maxBytes: Int) { self.maxBytes = maxBytes }

  func start(_ task: URLSessionDataTask, continuation: CheckedContinuation<ThumbnailResponse, any Error>) {
    let alreadyCancelled = lock.withLock {
      self.task = task
      self.continuation = continuation
      return cancelled
    }
    if alreadyCancelled { return finish(URLError(.cancelled)) }
    task.delegate = self
    task.resume()
  }

  func cancel() {
    let task = lock.withLock {
      cancelled = true
      return self.task
    }
    task?.cancel()
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    guard let target = ThumbnailRequestPolicy.requestTarget(request.url) else { return completionHandler(nil) }
    var allowed = request
    allowed.url = target
    completionHandler(allowed)
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      finish(URLError(.badServerResponse))
      return completionHandler(.cancel)
    }
    guard http.expectedContentLength <= Int64(maxBytes) else {
      finish(URLError(.dataLengthExceedsMaximum))
      return completionHandler(.cancel)
    }
    lock.withLock {
      self.response = http
      if http.expectedContentLength > 0 { body.reserveCapacity(Int(http.expectedContentLength)) }
    }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    let tooLarge = lock.withLock {
      body.append(data)
      return body.count > maxBytes
    }
    if tooLarge {
      finish(URLError(.dataLengthExceedsMaximum))
      dataTask.cancel()
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
    if let error { return finish(error) }
    let result = lock.withLock { response.map { ThumbnailResponse(data: body, contentType: $0.value(forHTTPHeaderField: "Content-Type")) } }
    if let result { finish(result) } else { finish(URLError(.badServerResponse)) }
  }

  private func finish(_ error: any Error) { take()?.resume(throwing: error) }
  private func finish(_ result: ThumbnailResponse) { take()?.resume(returning: result) }

  private func take() -> CheckedContinuation<ThumbnailResponse, any Error>? {
    lock.withLock {
      defer { continuation = nil }
      return continuation
    }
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
