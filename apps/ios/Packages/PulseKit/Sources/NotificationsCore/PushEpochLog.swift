import Foundation
import PulseKit

/// A server identity NotificationsCore can name. It carries the same UUID as the app's saved-server id, which lives in
/// a module NotificationsCore cannot import; the Notifications module converts between the two.
public struct PushServerKey: Hashable, Codable, Sendable {
  public let raw: UUID

  public init(raw: UUID) {
    self.raw = raw
  }
}

/// One entry of the append-only push-server log. `server == nil` means push was off from `since`.
public struct PushEpoch: Codable, Sendable, Equatable {
  /// The push server from `since` on; `nil` means push was off.
  public let server: PushServerKey?
  /// When this epoch began.
  public let since: Date

  public init(server: PushServerKey?, since: Date) {
    self.server = server
    self.since = since
  }
}

/// Who a delivered notification belongs to.
/// Named `PushAttribution` because PulseKit already has a type of the bare name; the two would be ambiguous in a
/// module that imports both.
public enum PushAttribution: Sendable, Equatable {
  /// The current push server, which is saved.
  case pushServer(PushServerKey)
  /// A server that was the push server when the notification was delivered but no longer is, or is no longer saved.
  case formerServer(PushServerKey)
  /// Push was off when the notification was delivered, or is off now with no matching epoch.
  case pushOff
}

/// Pure operations over the push-server epoch log. No clock is read here: every date comes from the caller.
public enum PushEpochLog {
  /// The newest 16 entries are kept; older ones are dropped on append.
  public static let capacity = 16

  /// Appends `epoch` and keeps the newest `capacity` entries.
  ///
  /// - The log stays in non-decreasing `since` order. An epoch older than the last entry (wall clock moved back) is
  ///   clamped to the last entry's `since`. Equal `since` values are allowed; the later entry wins in
  ///   `epochInForce`, so the newest change is the one in force.
  /// - No de-duplication: a re-pair appends `{B, now}` after `{nil, now}` on purpose.
  /// - Trimming drops from the front. A notification older than the oldest kept entry then attributes to `.pushOff`,
  ///   which is the safe answer: it was not delivered by the current pairing.
  public static func appending(_ epoch: PushEpoch, to log: [PushEpoch]) -> [PushEpoch] {
    var entry = epoch
    if let last = log.last, epoch.since < last.since {
      entry = PushEpoch(server: epoch.server, since: last.since)
    }
    var result = log
    result.append(entry)
    return result.count > capacity ? Array(result.suffix(capacity)) : result
  }

  /// After a reinstall (defaults lost, Keychain pairing kept): an empty log with a located push server becomes
  /// `[{current, .distantPast}]`, so every delivered notification attributes to it. A non-empty log, or
  /// `current == nil`, is returned unchanged.
  public static func seeded(_ log: [PushEpoch], current: PushServerKey?) -> [PushEpoch] {
    guard log.isEmpty, let current else { return log }
    return [PushEpoch(server: current, since: .distantPast)]
  }

  /// The entry with the greatest `since <= at`; among equal `since`, the one latest in the array. A linear scan, so an
  /// out-of-order log (a hand-edited or corrupted defaults record) still gives a defined answer. `nil` when every
  /// entry is after `at` or the log is empty.
  public static func epochInForce(at: Date, in epochs: [PushEpoch]) -> PushEpoch? {
    var best: PushEpoch?
    for epoch in epochs where epoch.since <= at {
      if let current = best, epoch.since < current.since { continue }
      best = epoch
    }
    return best
  }

  /// Who a delivered notification belongs to.
  /// - Parameters:
  ///   - deliveredAt: the notification's delivery date, from the same system clock that stamped `since`.
  ///   - epochs: the persisted epoch log.
  ///   - current: the located push server now, `nil` when push is off.
  ///   - saved: the keys of every saved server.
  public static func attribute(deliveredAt: Date, epochs: [PushEpoch], current: PushServerKey?,
                               saved: Set<PushServerKey>) -> PushAttribution {
    if epochs.isEmpty {
      if let current, saved.contains(current) { return .pushServer(current) }
      return .pushOff
    }
    guard let epoch = epochInForce(at: deliveredAt, in: epochs), let server = epoch.server else { return .pushOff }
    if server == current, saved.contains(server) { return .pushServer(server) }
    return .formerServer(server)
  }
}
