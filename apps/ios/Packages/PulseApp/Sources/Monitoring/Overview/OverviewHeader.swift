import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The estate name (the screen's one header), the time zone with the fallback marker, the server's generation time
/// and the data age.
struct OverviewHeader: View {
  let estate: OverviewEstate
  let generatedAt: WireTimestamp
  let receivedAt: Date
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(verbatim: estate.name)
        .font(.title2.weight(.semibold))
        .foregroundStyle(.primary)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("overview.estateName")
      Text(MonitoringStrings.timezone(clock.zoneIdentifier))
        .accessibilityIdentifier("overview.timezone")
      if clock.showsFallbackMarker {
        Label {
          Text(MonitoringStrings.tzFallbackMarker)
        } icon: {
          Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("overview.tzFallback")
      }
      Text(MonitoringStrings.generatedAt(Self.generatedText(generatedAt, clock: clock)))
        .accessibilityIdentifier("overview.generatedAt")
      LastUpdatedText(since: receivedAt)
        .accessibilityIdentifier("overview.lastUpdated")
    }
    .font(.subheadline)
    .foregroundStyle(Tone.supportingText)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("overview.header")
  }

  /// The generation time in estate time, or "time unknown" when it cannot be read.
  static func generatedText(_ generatedAt: WireTimestamp, clock: EstateClock) -> String {
    guard let date = generatedAt.date else { return String(localized: MonitoringStrings.timeUnknown) }
    return clock.format(date)
  }
}
