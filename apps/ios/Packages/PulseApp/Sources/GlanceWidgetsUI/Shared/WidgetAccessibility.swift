import Foundation
import GlanceCore

/// The VoiceOver label of a widget. Every family, including circular and inline that draw no nickname, uses it, so
/// VoiceOver always names the server, says "pinned" when the widget is pinned elsewhere, and reads the data's age.
public enum WidgetAccessibility {
  /// The combined label for `entry`; the age is relative to `entry.date`.
  public static func label(for entry: GlanceEntry, locale: Locale = .current) -> String {
    let state = String(localized: WidgetStatePresentation.badge(for: entry.state, now: entry.date).label)
    let age = fetchedAt(entry.state).map { relativeAge(of: $0, to: entry.date, locale: locale) }
    return GlanceWidgetsStrings.accessibilitySummary(nickname: entry.nickname, pinned: entry.isPinnedElsewhere,
                                                     state: state,
                                                     count: WidgetStatePresentation.lastCount(for: entry.state),
                                                     age: age)
  }

  /// When the shown values were fetched; nil for states that show no values.
  static func fetchedAt(_ state: WidgetState) -> Date? {
    WidgetPresentation.make(state).asOf
  }

  /// "42 minutes ago", in full units; "now" for data as old as the entry (numeric style would say "in 0 seconds").
  static func relativeAge(of date: Date, to now: Date, locale: Locale) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    formatter.dateTimeStyle = .named
    formatter.locale = locale
    return formatter.localizedString(for: date, relativeTo: now)
  }
}
