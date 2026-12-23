import Foundation
import GlanceCore
import PulseKit
import StatusUI
import SwiftUI
import WidgetKit

/// Tone + SF Symbol + text for a `WidgetState`, through StatusUI. The inputs come from GlanceCore's
/// `WidgetPresentation`, so the widget, the control and the gallery read the same table.
public enum WidgetStatePresentation {
  /// The badge for `state`. A current state takes the worst host status's tone and symbol, with "{n} firing" when
  /// alerts fire and "All clear" only when the alert data is current, nothing fires and every host is ok. Every
  /// other state uses its own tone, symbol and text, so no two states differ by tone alone.
  /// - Parameter now: the entry date; reserved for relative wording, unused by the badge itself.
  public static func badge(for state: WidgetState, now: Date) -> StatusPresentation {
    let presentation = WidgetPresentation.make(state)
    switch presentation.badge {
    case .health(let worst):
      let health = StatusTables.targetStatus(.known(worst))
      let label: LocalizedStringResource
      if let count = presentation.firingCount, count > 0 {
        label = GlanceWidgetsStrings.stateFiring(count)
      } else if presentation.showsAllClear && worst == .ok {
        label = GlanceWidgetsStrings.stateAllClear
      } else {
        label = health.label
      }
      return StatusPresentation(tone: health.tone, label: label, symbol: health.symbol)
    case .state(let tone, let symbol, let key):
      return StatusPresentation(tone: Self.tone(tone), label: Self.text(key), symbol: symbol)
    }
  }

  /// The badge text for large text in a narrow column. Under a count it has one line, so the longer texts are shortened;
  /// without a count there is room for the badge's own text.
  static func compactLabel(for state: WidgetState, now: Date) -> LocalizedStringResource {
    let presentation = WidgetPresentation.make(state)
    if presentation.firingCount != nil, case .state(_, _, let key) = presentation.badge {
      switch key {
      case .alertDataNotCurrent: return GlanceWidgetsStrings.stateNotCurrentShort
      case .alertDataUnavailable: return GlanceWidgetsStrings.stateUnavailableShort
      case .certificate: return GlanceWidgetsStrings.stateCertificateShort
      case .nonPulse: return GlanceWidgetsStrings.stateNonPulseShort
      default: break
      }
    }
    return badge(for: state, now: now).label
  }

  /// The glyph that marks staleness where there is no room for "as of" (circular, inline): non-nil exactly for
  /// `.stale`.
  public static func staleGlyph(for state: WidgetState) -> String? {
    if case .stale = state { return WidgetPresentation.staleSymbol }
    return nil
  }

  /// A last known firing count to show beside a state that is not current (stale, unreachable with values, alert
  /// data not current); nil for a current state (its badge already says the count) and for states with no values.
  public static func lastCount(for state: WidgetState) -> Int? {
    let presentation = WidgetPresentation.make(state)
    return presentation.countIsCurrent ? nil : presentation.firingCount
  }

  /// StatusUI's tone for a GlanceCore tone (same six raw values).
  static func tone(_ tone: GlanceTone) -> Tone {
    switch tone {
    case .ok: .ok
    case .warn: .warn
    case .danger: .danger
    case .info: .info
    case .pending: .pending
    case .neutral: .neutral
    }
  }

  /// The badge text for a state copy key. Keys that never reach a state badge (list, footer and control keys) map
  /// to the nearest state text so the switch stays total.
  static func text(_ key: WidgetCopyKey) -> LocalizedStringResource {
    switch key {
    case .notSetUp: GlanceWidgetsStrings.stateNotSetUp
    case .serverRemoved: GlanceWidgetsStrings.stateServerRemoved
    case .loading, .moreCount, .asOf: GlanceWidgetsStrings.stateLoading
    case .incompatible: GlanceWidgetsStrings.stateIncompatible
    case .unreachable, .controlUnavailable: GlanceWidgetsStrings.stateUnreachable
    case .timeout: GlanceWidgetsStrings.stateTimeout
    case .certificate: GlanceWidgetsStrings.stateCertificate
    case .nonPulse: GlanceWidgetsStrings.stateNonPulse
    case .serverError: GlanceWidgetsStrings.stateServerError
    case .alertDataNotCurrent, .lastGoodAt: GlanceWidgetsStrings.stateAlertDataNotCurrent
    case .alertDataUnavailable, .lastGoodUnavailable: GlanceWidgetsStrings.stateAlertDataUnavailable
    case .stale, .controlStale: GlanceWidgetsStrings.stateStale
    case .current, .noFiringAlerts: GlanceWidgetsStrings.stateAllClear
    }
  }
}

/// The state badge. In full colour it is a StatusUI `StatusLabel`; in accented and vibrant rendering the tinted chip
/// would be flattened, so it is symbol + text with `ToneStyle`. A label of one word stays on one line and shrinks to fit
/// a narrow column, because it could only wrap between two letters.
public struct WidgetStateBadge: View {
  private let presentation: StatusPresentation
  @Environment(\.widgetRenderingMode) private var mode

  /// - Parameters:
  ///   - state: the entry's state.
  ///   - now: the entry date.
  public init(state: WidgetState, now: Date) {
    presentation = WidgetStatePresentation.badge(for: state, now: now)
  }

  public var body: some View {
    let isOneWord = !String(localized: presentation.label).contains(" ")
    if mode == .fullColor {
      StatusLabel(presentation)
        .lineLimit(isOneWord ? 1 : nil)
        .minimumScaleFactor(isOneWord ? 0.7 : 1)
    } else {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Image(systemName: presentation.symbol)
          .imageScale(.small)
          .widgetAccentable()
          .accessibilityHidden(true)
        Text(presentation.label)
          .lineLimit(isOneWord ? 1 : 2)
          .minimumScaleFactor(isOneWord ? 0.7 : 1)
      }
      .font(.caption.weight(.semibold))
      .toneStyle(presentation.tone)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(presentation.label))
    }
  }
}
