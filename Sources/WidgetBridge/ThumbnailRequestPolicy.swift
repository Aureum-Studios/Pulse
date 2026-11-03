import Foundation
import WebLink

/// Which feed-supplied image URLs Pulse may fetch for widget thumbnails (AUR-55 r3 B6). Image URLs
/// come from feed authors, and thumbnails download in the background without the user asking, so
/// a URL must not be able to make Pulse probe the user's machine or network (SSRF), raise the iOS
/// Local Network prompt, or carry credentials. The same rule applies to the first URL and to every
/// redirect (`URLSessionThumbnailFetcher` asks ``requestTarget(_:)``).
///
/// Allowed: `http` / `https` (any case) to a public host on the default port, user name and
/// password removed. Refused:
/// - any other scheme (data:, file:, javascript:, ftp:, ...);
/// - `localhost`, `*.localhost`, `*.local` (mDNS), `*.home.arpa`, `*.internal`, `*.lan`, `*.arpa`,
///   and unqualified names (no dot), which resolve on the local network;
/// - IPv4 literals that aren't public: 0/8, 10/8, 100.64/10 (CGNAT), 127/8, 169.254/16 (link-local,
///   cloud metadata), 172.16/12, 192.0.0/24, 192.0.2/24, 192.88.99/24, 192.168/16, 198.18/15,
///   198.51.100/24, 203.0.113/24, 224/4 (multicast), 240/4 (reserved, broadcast);
/// - numeric hosts in any form but canonical dotted decimal (`2130706433`, `0x7f.1`, `127.1`,
///   `010.0.0.1`), which resolvers may read as a private address;
/// - IPv6 literals outside global unicast 2000::/3, and inside it 2001::/32 (Teredo),
///   2001:db8::/32 (documentation) and 2002::/16 (6to4); this refuses ::, ::1, fc00::/7
///   (unique local), fe80::/10 (link-local), ff00::/8 (multicast), IPv4-mapped and NAT64 forms;
/// - zone ids, percent-encoded hosts and ports other than 80 / 443.
///
/// A public name that resolves to a private address (DNS rebinding) isn't caught here; that would
/// need resolving the name before connecting.
///
/// On Apple platforms App Transport Security also blocks plain `http` to named hosts (Pulse declares
/// no ATS exceptions), so in practice only `https` image hosts work.
public enum ThumbnailRequestPolicy {
  /// The URL to fetch for a feed's `imageURL`, or nil when it may not be fetched.
  public static func sourceURL(_ raw: String?) -> URL? {
    WebURLPolicy.webURL(from: raw).flatMap(allowedURL)
  }

  /// The URL to request for `url` (the first request, or a redirect's target) without its
  /// credentials, or nil to refuse it.
  public static func requestTarget(_ url: URL?) -> URL? {
    url.flatMap(allowedURL)
  }

  /// `url` without user name or password when it is allowed; nil otherwise.
  static func allowedURL(_ url: URL) -> URL? {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = url.host, isPublicHost(host)
    else { return nil }
    if let port = url.port, port != 80, port != 443 { return nil }
    guard url.user != nil || url.password != nil else { return url }
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    components.user = nil
    components.password = nil
    return components.url
  }

  static func isPublicHost(_ rawHost: String) -> Bool {
    var host = rawHost.lowercased()
    if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
    if host.contains(":") { return ipv6(host).map(isPublicIPv6) ?? false }
    if host.hasSuffix(".") { host.removeLast() }
    guard !host.isEmpty, !host.contains("%") else { return false }
    let labels = host.split(separator: ".", omittingEmptySubsequences: false)
    guard let last = labels.last, labels.allSatisfy({ !$0.isEmpty }) else { return false }
    if last.allSatisfy(\.isNumber) || labels.contains(where: { $0.hasPrefix("0x") }) {
      return ipv4(host).map(isPublicIPv4) ?? false  // numeric: only canonical dotted decimal
    }
    let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
    guard labels.count > 1, host.allSatisfy({ $0 == "." || allowed.contains($0) }) else { return false }
    let blockedSuffixes = ["localhost", "local", "home.arpa", "internal", "lan", "arpa"]
    return !blockedSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
  }

  /// Four decimal octets, no leading zeros.
  static func ipv4(_ host: String) -> [UInt8]? {
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4 else { return nil }
    var octets: [UInt8] = []
    for part in parts {
      guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
        part == "0" || !part.hasPrefix("0"), let value = UInt8(part)
      else { return nil }
      octets.append(value)
    }
    return octets
  }

  static func isPublicIPv4(_ a: [UInt8]) -> Bool {
    let (b0, b1, b2) = (a[0], a[1], a[2])
    switch b0 {
    case 0, 10, 127: return false
    case 100 where (64...127).contains(b1): return false
    case 169 where b1 == 254: return false
    case 172 where (16...31).contains(b1): return false
    case 192 where b1 == 168: return false
    case 192 where b1 == 0 && (b2 == 0 || b2 == 2): return false
    case 192 where b1 == 88 && b2 == 99: return false
    case 198 where b1 == 18 || b1 == 19: return false
    case 198 where b1 == 51 && b2 == 100: return false
    case 203 where b1 == 0 && b2 == 113: return false
    case 224...255: return false
    default: return true
    }
  }

  /// 16 bytes for an IPv6 literal (hex groups, at most one `::`, an optional dotted IPv4 tail);
  /// nil for anything else, including zone ids.
  static func ipv6(_ host: String) -> [UInt8]? {
    guard !host.contains("%"), host.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return nil }
    let halves = host.components(separatedBy: "::")
    guard halves.count <= 2 else { return nil }
    func groups(_ part: String, allowIPv4Tail: Bool) -> [UInt16]? {
      guard !part.isEmpty else { return [] }
      var result: [UInt16] = []
      let pieces = part.split(separator: ":", omittingEmptySubsequences: false)
      for (index, piece) in pieces.enumerated() {
        if piece.contains(".") {
          guard allowIPv4Tail, index == pieces.count - 1, let v4 = ipv4(String(piece)) else { return nil }
          result.append(UInt16(v4[0]) << 8 | UInt16(v4[1]))
          result.append(UInt16(v4[2]) << 8 | UInt16(v4[3]))
        } else {
          guard (1...4).contains(piece.count), let value = UInt16(piece, radix: 16) else { return nil }
          result.append(value)
        }
      }
      return result
    }
    let head: [UInt16]
    let tail: [UInt16]
    if halves.count == 2 {
      guard let h = groups(halves[0], allowIPv4Tail: false), let t = groups(halves[1], allowIPv4Tail: true),
        h.count + t.count <= 7
      else { return nil }
      head = h + Array(repeating: 0, count: 8 - h.count - t.count)
      tail = t
    } else {
      guard let all = groups(halves[0], allowIPv4Tail: true), all.count == 8 else { return nil }
      head = all
      tail = []
    }
    return (head + tail).flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
  }

  static func isPublicIPv6(_ a: [UInt8]) -> Bool {
    guard a[0] & 0xE0 == 0x20 else { return false }  // global unicast 2000::/3 only
    if a[0] == 0x20 && a[1] == 0x02 { return false }  // 2002::/16 6to4
    if a[0] == 0x20 && a[1] == 0x01 && a[2] == 0x00 && a[3] == 0x00 { return false }  // 2001::/32 Teredo
    if a[0] == 0x20 && a[1] == 0x01 && a[2] == 0x0D && a[3] == 0xB8 { return false }  // 2001:db8::/32
    return true
  }
}

/// The image formats Pulse decodes for thumbnails (r3 B6), by Uniform Type Identifier. The
/// production processor checks ImageIO's detected type against this list before decoding, so the
/// many other formats ImageIO understands (TIFF, BMP, PSD, ICNS, raw camera, PDF, ...) are refused.
public enum ThumbnailImageFormat {
  public static let allowedTypeIdentifiers: Set<String> = [
    "public.jpeg", "public.png", "com.compuserve.gif", "org.webmproject.webp", "public.heic", "public.heif",
  ]
}
