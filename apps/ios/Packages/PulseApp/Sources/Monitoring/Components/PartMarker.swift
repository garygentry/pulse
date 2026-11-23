import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The marker for a part that is not current. Renders nothing for `.current`; stale content stays visible under it.
struct PartMarker: View {
  /// The part's state.
  let state: PartState
  /// The operator-facing source name, or `nil` for a nameless part.
  let source: LocalizedStringResource?
  /// Formats the last good time in the estate zone.
  let clock: EstateClock
  /// Accessibility identifier, such as `alerts.source.alertmanager`.
  let identifier: String

  var body: some View {
    if !state.isCurrent {
      VStack(alignment: .leading, spacing: 4) {
        StatusLabel(StatusTables.availability(state.availability))
        if let headline = MonitoringStrings.partHeadline(state, source: source, at: lastGoodText) {
          Text(headline).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
        if let message = state.message, !message.isEmpty {
          Text(verbatim: message).font(.footnote).foregroundStyle(Tone.supportingText)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier(identifier)
    }
  }

  /// The last good time in the estate zone (with the fallback marker on a fallback zone), or "time unknown".
  private var lastGoodText: String { Self.lastGoodText(state.lastGoodAt, clock: clock) }

  static func lastGoodText(_ date: Date?, clock: EstateClock) -> String {
    guard let date else { return String(localized: MonitoringStrings.timeUnknown) }
    let time = clock.format(date)
    return clock.showsFallbackMarker ? String(localized: MonitoringStrings.timeWithFallback(time)) : time
  }
}

extension PartState {
  /// The contract's message for `.stale` and `.unavailable`, else `nil`.
  var message: String? {
    switch self {
    case .stale(_, let message), .unavailable(_, let message): message
    case .current, .notConfigured: nil
    }
  }

  /// The availability state this part presents as.
  var availability: OpenEnum<AvailabilityState> {
    switch self {
    case .current: .known(.current)
    case .stale: .known(.stale)
    case .unavailable: .known(.unavailable)
    case .notConfigured: .known(.notConfigured)
    }
  }
}
