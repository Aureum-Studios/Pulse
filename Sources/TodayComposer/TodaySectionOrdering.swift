import Foundation

/// Display order of sections: time buckets newest first; within a bucket (or in `.folder`
/// mode) named folders by normalised name (``TodayFolderNameKey``, `localizedStandardCompare`),
/// then folder id, with unfiled last.
enum TodaySectionOrdering {
  static func precedes(_ lhs: TodaySectionKind, _ rhs: TodaySectionKind) -> Bool {
    switch (lhs, rhs) {
    case (.time(let a), .time(let b)):
      return a < b
    case (.timeAndFolder(let a, let fa), .timeAndFolder(let b, let fb)):
      return a != b ? a < b : precedes(fa, fb)
    case (.folder(let idA, let nameA), .folder(let idB, let nameB)):
      return folderPrecedes(name: nameA, id: idA, name: nameB, id: idB)
    case (.folder, .unfiled):
      return true
    default:
      // Same-kind unfiled, or kinds that never share a layout.
      return false
    }
  }

  static func folderPrecedes(name a: String, id idA: String, name b: String, id idB: String) -> Bool {
    switch TodayFolderNameKey.key(a).localizedStandardCompare(TodayFolderNameKey.key(b)) {
    case .orderedAscending: return true
    case .orderedDescending: return false
    case .orderedSame: return idA < idB
    }
  }
}
