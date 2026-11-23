import Foundation
import PulseKit

/// The visible window. `end == nil` means live.
public struct TimelineWindow: Sendable, Equatable {
  /// The window length.
  public var range: RangeID
  /// The paused end; `nil` is live.
  public var end: Date?

  /// Memberwise initialiser.
  public init(range: RangeID, end: Date?) {
    self.range = range
    self.end = end
  }

  /// `[resolvedEnd - range, resolvedEnd]`, with `resolvedEnd = end ?? now`.
  public func interval(now: Date) -> DateInterval {
    let resolvedEnd = end ?? now
    let length = Self.seconds(range)
    return DateInterval(start: resolvedEnd.addingTimeInterval(-length), end: resolvedEnd)
  }

  /// A paused window older than the server's servable history (web `pausedWindowOutsideHistory`):
  /// `floor(end) < floor(now) − range`, in whole epoch seconds. Always `false` when live.
  public func outsideHistory(now: Date) -> Bool {
    guard let end else { return false }
    let endSeconds = end.timeIntervalSince1970.rounded(.down)
    let nowSeconds = now.timeIntervalSince1970.rounded(.down)
    return endSeconds < nowSeconds - Self.seconds(range)
  }

  /// `RangeID` → `Duration` (web `RANGE_MS`).
  public static func duration(of range: RangeID) -> Duration {
    .seconds(Int64(seconds(range)))
  }

  /// The range length in seconds.
  static func seconds(_ range: RangeID) -> Double {
    switch range {
    case .h1: 3_600
    case .h6: 21_600
    case .h24: 86_400
    case .d7: 604_800
    }
  }
}
