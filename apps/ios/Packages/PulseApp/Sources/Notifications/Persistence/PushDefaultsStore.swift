import Foundation
import NotificationsCore
import Observation

/// The app-wide push record: `UserDefaults` key `pulse.notifications.v1`, JSON. Non-secret only. Survives app updates,
/// not a reinstall.
struct PushDefaults: Codable, Sendable, Equatable {
  /// At most `PushEpochLog.capacity` entries.
  var epochs: [PushEpoch]
  /// Kept until the operator dismisses them.
  var pendingWarnings: [PushWarning]
  /// The one-time notice, shown at the next foreground.
  var pendingRemovedNotice: RemovedNotice?
  /// When the last background refresh ran.
  var lastBackgroundRunAt: Date?
  /// A badge correction older than this is not applied.
  var lastAppliedBadgeReadAt: Date?

  static let key = "pulse.notifications.v1"
  static let empty = PushDefaults(epochs: [], pendingWarnings: [], pendingRemovedNotice: nil,
                                  lastBackgroundRunAt: nil, lastAppliedBadgeReadAt: nil)
}

/// A warning the operator must see and dismiss.
struct PushWarning: Codable, Sendable, Equatable, Identifiable {
  enum Kind: Codable, Sendable, Equatable {
    /// Unregistering from this server failed; it may keep sending until revoked there or 90 days unseen.
    case oldServerMaySend(nickname: String)
  }
  /// Identifies the warning for dismissal.
  var id: UUID
  /// What the warning is about.
  var kind: Kind
  /// When the warning was recorded.
  var at: Date
}

/// The server refused this device's credential; shown once at the next foreground.
struct RemovedNotice: Codable, Sendable, Equatable {
  /// The removed server's nickname, captured when the notice was posted.
  var nickname: String
  /// When the server refused the credential.
  var at: Date
}

/// The `PushDefaults` record in `UserDefaults` (`PushDefaults.key`, JSON). The decoded value lives in memory and every
/// change writes through.
@MainActor @Observable
final class PushDefaultsStore {
  /// `PushDefaults.empty` when absent or corrupt.
  private(set) var value: PushDefaults

  @ObservationIgnored private let defaults: @Sendable () -> UserDefaults

  /// Reads at once. Corrupt JSON gives `.empty` and logs `defaults.decode`.
  init(defaults: @escaping @Sendable () -> UserDefaults) {
    self.defaults = defaults
    value = Self.read(defaults())
  }

  /// Re-reads the persisted value, replacing the in-memory one. Every update writes through, so this only picks up
  /// writes made through another store over the same defaults (for example a Debug seed before start-up).
  func reload() {
    let next = Self.read(defaults())
    if next != value { value = next }
  }

  private static func read(_ defaults: UserDefaults) -> PushDefaults {
    guard let data = defaults.data(forKey: PushDefaults.key) else { return .empty }
    do {
      return try PushRecordCoding.decoder().decode(PushDefaults.self, from: data)
    } catch {
      PushLog.storeFault("defaults.decode", nil)
      return .empty
    }
  }

  /// Mutates, then writes through. An encoding failure logs `defaults.encode` and keeps the in-memory value.
  func update(_ body: (inout PushDefaults) -> Void) {
    var next = value
    body(&next)
    value = next
    do {
      let data = try PushRecordCoding.encoder().encode(next)
      defaults().set(data, forKey: PushDefaults.key)
    } catch {
      PushLog.storeFault("defaults.encode", nil)
    }
  }
}

extension PushDefaultsStore: BadgeOrderingStore {
  var lastAppliedBadgeReadAt: Date? { value.lastAppliedBadgeReadAt }

  func recordAppliedBadgeRead(at date: Date) {
    update { $0.lastAppliedBadgeReadAt = date }
  }
}
