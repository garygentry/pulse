import SwiftUI

/// "Last updated 20 seconds ago", updated every second. The banner shows it for stale states, and screens may show it
/// beside data.
public struct LastUpdatedText: View {
  private let since: Date

  /// - Parameter since: the last time data or a keep-alive was heard (`ConnectionState.lastHeard`).
  public init(since: Date) { self.since = since }

  public var body: some View {
    TimelineView(.periodic(from: since, by: Self.cadence)) { context in
      Text(ShellStrings.lastUpdated(Self.age(since: since, now: context.date)))
        .font(.footnote)
        .foregroundStyle(Tone.supportingText)
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// Refresh cadence in seconds.
  nonisolated static let cadence: TimeInterval = 1

  /// The relative age phrase, numeric and wide ("20 seconds ago", "3 minutes ago"). An age under one second, including
  /// a `since` in the future (clock skew), reads "now": the numeric form would say "in 0 seconds". `locale` is
  /// injectable for tests.
  nonisolated static func age(since: Date, now: Date, locale: Locale = .autoupdatingCurrent) -> String {
    let anchor = min(since, now)
    let presentation: Date.AnchoredRelativeFormatStyle.Presentation =
      now.timeIntervalSince(anchor) < 1 ? .named : .numeric
    return Date.AnchoredRelativeFormatStyle(anchor: anchor, presentation: presentation, unitsStyle: .wide,
                                            locale: locale)
      .format(now)
  }
}
