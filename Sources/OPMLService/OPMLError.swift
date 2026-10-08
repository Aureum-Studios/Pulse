import Foundation

/// Whole-file failures. Per-outline problems are reported in ``OPMLImportSummary`` instead.
public enum OPMLError: Error, Equatable, Sendable {
  /// No bytes / only whitespace.
  case empty
  /// The data isn't OPML (no `<opml>` root and no `<outline>` elements could be recovered).
  case notOPML
}
