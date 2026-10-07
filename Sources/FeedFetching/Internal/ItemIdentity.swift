import CryptoKit
import Foundation

enum ItemIdentity {
  static func localID(guid: String?, link: URL?, title: String?, date: Date?) -> String {
    if let guid = guid?.trimmingCharacters(in: .whitespacesAndNewlines), !guid.isEmpty {
      return guid
    }
    if let link {
      return link.absoluteString
    }
    return hashFallback(title: title, date: date)
  }

  static func itemID(feedID: String, localID: String) -> String {
    "\(feedID)|\(localID)"
  }

  static func hashFallback(title: String?, date: Date?) -> String {
    let datePart = date.map { String(describing: $0.timeIntervalSince1970) } ?? ""
    let payload = "\(title ?? "")|\(datePart)"
    let digest = SHA256.hash(data: Data(payload.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return String(hex.prefix(16))
  }
}
