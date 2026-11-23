import Foundation
import PulseKit

/// The state of one source or section of a view. Separate from the connection state.
///
/// Every part view renders a marker from this. A part that is not `.current` never renders as empty or healthy.
public enum PartState: Sendable, Equatable {
  /// Current: render normally.
  case current
  /// Content visible, marked stale with its last good time.
  case stale(lastGoodAt: Date?, message: String?)
  /// "Unavailable" with the contract's message. A carried value is shown as of `lastGoodAt`.
  case unavailable(lastGoodAt: Date?, message: String?)
  /// "Not configured".
  case notConfigured

  /// From a wire availability. An unknown `state` resolves to `.unavailable` (the contract fallback).
  /// `lastGoodAt` is parsed with `WireTimestamp.date`; an unparseable timestamp becomes `nil`.
  public init(_ availability: DataAvailability) {
    let lastGood = availability.lastGoodAt?.date
    switch availability.state.resolved {
    case .current: self = .current
    case .stale: self = .stale(lastGoodAt: lastGood, message: availability.message)
    case .unavailable: self = .unavailable(lastGoodAt: lastGood, message: availability.message)
    case .notConfigured: self = .notConfigured
    }
  }

  /// From the overview's legacy `sources.alerts|checks|metrics`: `ok == true` → `.current`; otherwise
  /// `.unavailable(lastGoodAt: lastSuccess?.date, message: error)`.
  public init(compat: SourceHealthCompat) {
    self = compat.ok ? .current : .unavailable(lastGoodAt: compat.lastSuccess?.date, message: compat.error)
  }

  /// `true` only for `.current`.
  public var isCurrent: Bool { if case .current = self { true } else { false } }

  /// The last good time for `.stale` and `.unavailable`, else `nil`.
  public var lastGoodAt: Date? {
    switch self {
    case .stale(let date, _), .unavailable(let date, _): date
    case .current, .notConfigured: nil
    }
  }
}
