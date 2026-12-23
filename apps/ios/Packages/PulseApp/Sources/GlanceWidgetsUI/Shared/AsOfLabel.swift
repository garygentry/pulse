import Foundation
import SwiftUI

/// "As of {time}" for the data's fetch time: time only when it is the same day as the entry, otherwise an
/// abbreviated date and the time. Renders nothing when there is no fetch time.
struct AsOfLabel: View {
  let fetchedAt: Date?
  let now: Date
  /// Large text in a narrow column: an earlier day shows its short date only, which fits without being cut off.
  var isCompact: Bool = false

  /// The formatted time, or nil when there is nothing to show.
  static func time(fetchedAt: Date?, now: Date, calendar: Calendar = .current, isCompact: Bool = false) -> String? {
    guard let fetchedAt else { return nil }
    if calendar.isDate(fetchedAt, inSameDayAs: now) {
      return fetchedAt.formatted(date: .omitted, time: .shortened)
    }
    if isCompact { return fetchedAt.formatted(.dateTime.month(.abbreviated).day()) }
    return fetchedAt.formatted(date: .abbreviated, time: .shortened)
  }

  var body: some View {
    if let time = Self.time(fetchedAt: fetchedAt, now: now, isCompact: isCompact) {
      Text(GlanceWidgetsStrings.asOf(time))
        .font(.caption2)
        .toneStyle(.neutral)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
  }
}
