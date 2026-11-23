import Foundation
import PulseKit

/// Formats absolute times in the estate's time zone. Mirrors the web's estate clock, pinned under the parity key
/// `clock`.
public struct EstateClock: Sendable, Equatable {
  /// The marker screens show whenever `showsFallbackMarker` is set.
  public static let fallbackMarker = "TZ not configured — showing UTC"
  /// The literal the web prints for an unparseable instant.
  public static let unparseable = "—"
  /// UTC **with** the fallback marker, for the window before any overview has arrived: a time is never shown
  /// unmarked before the estate's zone is known.
  public static let utc = EstateClock(timezone: "UTC", fallback: true)

  /// Zone identifiers whose abbreviation always reads `UTC`.
  static let utcAliases: Set<String> = [
    "UTC", "Etc/UTC", "Etc/UCT", "UCT", "Etc/Universal", "Universal", "Etc/Zulu", "Zulu", "GMT", "Etc/GMT",
  ]

  let zone: TimeZone
  /// The zone name as requested, or `"UTC"` after a fallback. Apple platforms canonicalise `UTC` to `GMT` in
  /// `TimeZone.identifier`, so the requested name is kept.
  let identifier: String
  let marker: Bool
  let style: Date.VerbatimFormatStyle

  /// - Parameters:
  ///   - timezone: an IANA zone name from the estate header.
  ///   - fallback: the server's time-zone fallback flag.
  /// An unknown (or empty) zone name resolves to UTC and sets `showsFallbackMarker`.
  public init(timezone: String, fallback: Bool) {
    if !timezone.isEmpty, let resolved = TimeZone(identifier: timezone) {
      zone = resolved
      identifier = timezone
      marker = fallback
    } else {
      zone = TimeZone(identifier: "UTC") ?? .gmt
      identifier = "UTC"
      marker = true
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    style = Date.VerbatimFormatStyle(
      format: """
        \(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \
        \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\
        \(second: .twoDigits) \(timeZone: .specificName(.short))
        """,
      locale: Locale(identifier: "en_US_POSIX"), timeZone: zone, calendar: calendar)
  }

  /// `"YYYY-MM-DD HH:MM:SS <abbr>"` in the zone, Gregorian calendar, ASCII digits, hour 00–23.
  public func format(_ instant: Date) -> String {
    let rendered = style.format(instant)
    guard let space = rendered.lastIndex(of: " ") else {
      return rendered.trimmingCharacters(in: .whitespaces)
    }
    let head = rendered[..<space]
    let abbreviation = Self.normalisedAbbreviation(String(rendered[rendered.index(after: space)...]),
                                                   zoneIdentifier: identifier)
    return "\(head) \(abbreviation)".trimmingCharacters(in: .whitespaces)
  }

  /// The web's relative form: a future instant reads `"just now"`, then `"<n>s ago"`, `"<n>m ago"`, `"<n>h ago"`,
  /// `"<n>d ago"`. Zone-independent.
  public func relative(_ instant: Date, now: Date) -> String {
    let diff = now.timeIntervalSince(instant)
    if diff < 0 { return "just now" }
    let seconds = Int(diff.rounded(.down))
    if seconds < 60 { return "\(seconds)s ago" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes)m ago" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours)h ago" }
    return "\(hours / 24)d ago"
  }

  /// `true` when `fallback` was set or the zone was invalid; screens then show `fallbackMarker`.
  public var showsFallbackMarker: Bool { marker }
  /// The resolved zone identifier (for example `"UTC"` after a fallback).
  public var zoneIdentifier: String { identifier }

  /// Brings the platform's short zone name to the web's form: `UTC` for every UTC alias, a bare `GMT` (zero
  /// offset in a non-UTC zone) as `GMT+0`, and `GMT±0H[:MM]` without the hour's leading zero or a `:00` suffix.
  static func normalisedAbbreviation(_ raw: String, zoneIdentifier: String) -> String {
    if utcAliases.contains(zoneIdentifier) { return "UTC" }
    if raw == "GMT" { return "GMT+0" }
    guard raw.hasPrefix("GMT"), raw.count > 4 else { return raw }
    let sign = raw[raw.index(raw.startIndex, offsetBy: 3)]
    guard sign == "+" || sign == "-" else { return raw }
    let rest = raw.dropFirst(4)
    let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
    guard let hourText = parts.first, !hourText.isEmpty, hourText.allSatisfy(\.isASCII),
          let hour = Int(hourText) else { return raw }
    var result = "GMT\(sign)\(hour)"
    if parts.count == 2, parts[1] != "00" { result += ":\(parts[1])" }
    return result
  }
}
