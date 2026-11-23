import Foundation
import PulseKit

/// One non-current source notice for an Alerts tab.
public struct SourceHeadline: Sendable, Equatable {
  /// The source, with its display label as the raw value.
  public enum Source: String, Sendable { case alertmanager = "Alertmanager", vmalert = "vmalert" }
  public let source: Source
  /// Never `.current`: a current source has no headline.
  public let part: PartState
  /// `availability.lastGoodAt` as received.
  public let lastGoodAtRaw: WireTimestamp?
  /// `availability.message`, shown as the notice's detail line when non-nil.
  public let message: String?

  public init(source: Source, part: PartState, lastGoodAtRaw: WireTimestamp?, message: String?) {
    self.source = source
    self.part = part
    self.lastGoodAtRaw = lastGoodAtRaw
    self.message = message
  }
}

/// The Alerts source notices.
public enum AlertsSourceSummary {
  /// Alertmanager governs Firing; `nil` when the source is current.
  public static func firing(_ payload: AlertsPayload) -> SourceHeadline? {
    headline(.alertmanager, payload.alertmanager)
  }

  /// vmalert governs Catalog; `nil` when the source is current.
  public static func catalog(_ payload: AlertsPayload) -> SourceHeadline? {
    headline(.vmalert, payload.vmalert)
  }

  /// Alertmanager governs Silences; `nil` when the source is current.
  public static func silences(_ payload: AlertsPayload) -> SourceHeadline? {
    headline(.alertmanager, payload.alertmanager)
  }

  /// The headline text. A missing or unparseable last good time reads "time unknown".
  public static func text(_ headline: SourceHeadline, clock: EstateClock) -> String {
    let label = headline.source.rawValue
    let at: String
    if let date = headline.lastGoodAtRaw?.date {
      let formatted = clock.format(date)
      at = clock.showsFallbackMarker ? "\(formatted) (\(EstateClock.fallbackMarker))" : formatted
    } else {
      at = "time unknown"
    }
    switch headline.part {
    case .stale: return "\(label) data is stale — last updated \(at)"
    case .unavailable: return "\(label) unreachable — showing data as of \(at)"
    case .notConfigured: return "\(label) is not configured"
    case .current: return "\(label) data is current"
    }
  }

  static func headline(_ source: SourceHeadline.Source, _ availability: DataAvailability) -> SourceHeadline? {
    let part = PartState(availability)
    if part.isCurrent { return nil }
    return SourceHeadline(source: source, part: part, lastGoodAtRaw: availability.lastGoodAt,
                          message: availability.message)
  }
}
