import Foundation

extension KeyedDecodingContainer {
  /// `decode(_:forKey:)` with the type inferred from the destination, to keep hand-written
  /// record decoders to one line per field.
  func value<T: Decodable>(_ key: Key) throws -> T {
    try decode(T.self, forKey: key)
  }

  /// A field added after the record shipped: absent in older records, decoded as `fallback`.
  func value<T: Decodable>(_ key: Key, ifAbsent fallback: T) throws -> T {
    try decodeIfPresent(T.self, forKey: key) ?? fallback
  }
}
