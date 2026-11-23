import MonitoringCore
import PulseKit
import SwiftUI

/// An alert's coarse age ("42s", "5m", "3h", "2d"), refreshed every minute. An unparseable start renders "—".
struct AgeText: View {
  let startsAt: WireTimestamp

  var body: some View {
    TimelineView(.everyMinute) { context in
      Text(verbatim: AlertRows.ageText(startsAt: startsAt, now: context.date))
        .monospacedDigit()
        .accessibilityLabel(Text(MonitoringStrings.ageA11y(Self.spokenAge(startsAt: startsAt, now: context.date))))
    }
  }

  /// The spoken relative age, such as "5 minutes ago"; "—" when the start cannot be read.
  static func spokenAge(startsAt: WireTimestamp, now: Date) -> String {
    guard let start = startsAt.date else { return EstateClock.unparseable }
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.unitsStyle = .full
    return formatter.localizedString(for: min(start, now), relativeTo: now)
  }
}
