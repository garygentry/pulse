import Foundation
import SwiftUI

/// "As of {time}" for the data's fetch time: time only when it is the same day as the entry, otherwise an
/// abbreviated date and the time. Renders nothing when there is no fetch time.
struct AsOfLabel: View {
  let fetchedAt: Date?
  let now: Date

  /// The formatted time, or nil when there is nothing to show.
  static func time(fetchedAt: Date?, now: Date, calendar: Calendar = .current) -> String? {
    guard let fetchedAt else { return nil }
    if calendar.isDate(fetchedAt, inSameDayAs: now) {
      return fetchedAt.formatted(date: .omitted, time: .shortened)
    }
    return fetchedAt.formatted(date: .abbreviated, time: .shortened)
  }

  var body: some View {
    if let time = Self.time(fetchedAt: fetchedAt, now: now) {
      Text(GlanceWidgetsStrings.asOf(time))
        .font(.caption2)
        .toneStyle(.neutral)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
  }
}
