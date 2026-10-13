import Foundation

/// Assigns a card date to a ``TodayTimeBucket`` relative to `now`, using calendar days in
/// `calendar` (so DST days of 23h/25h still map to "yesterday" correctly).
struct TodayTimeBucketer {
  var now: Date
  var calendar: Calendar

  /// Strictly under one hour old is `.lastHour`; exactly one hour is not.
  static let lastHourInterval: TimeInterval = 3600

  func bucket(for date: Date) -> TodayTimeBucket {
    if now.timeIntervalSince(date) < Self.lastHourInterval { return .lastHour }
    if calendar.isDate(date, inSameDayAs: now) { return .earlierToday }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
       calendar.isDate(date, inSameDayAs: yesterday) {
      return .yesterday
    }
    if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) { return .thisWeek }
    return .older
  }
}
