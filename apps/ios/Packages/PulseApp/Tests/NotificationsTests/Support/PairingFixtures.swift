import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
@testable import Notifications

/// Placeholder pairing state for the Notifications tests. Only the public-safe placeholders: a credential of 43 `A`s,
/// device id `dev_AAAAAAAAAAA`, and an all-zero APNs token.
enum PairingFixtures {
  /// The placeholder credential text (43 `A`s).
  static let credentialText = String(repeating: "A", count: 43)
  /// The placeholder credential.
  static var credential: DeviceCredential { DeviceCredential(validating: credentialText)! }
  /// The placeholder device id text.
  static let deviceIDText = "dev_AAAAAAAAAAA"
  /// The placeholder device id.
  static var deviceID: DeviceID { DeviceID(validating: deviceIDText)! }
  /// The placeholder display name.
  static let displayName = "iPhone"
  /// The hex of `StubPlatform.placeholderToken` (64 zeros).
  static let apnsTokenHex = String(repeating: "0", count: 64)
  /// A fixed instant for registration dates.
  static let registeredAt = Date(timeIntervalSince1970: 1_800_000_000)

  /// A fresh record (never registered) or a confirmed one (registered at `at`, preferences confirmed, token known).
  static func record(confirmed: Bool, at: Date = registeredAt,
                     environment: PushEnvironment = .sandbox) -> PairingRecord {
    var record = PairingRecord.fresh(deviceID: deviceID, displayName: displayName, environment: environment)
    guard confirmed else { return record }
    record.confirmedPreferences = record.preferences
    record.confirmedApnsTokenHex = apnsTokenHex
    record.registeredAt = at
    record.lastRefreshAt = at
    record.lastRefreshAttemptAt = at
    return record
  }

  /// Writes the placeholder credential and a confirmed (default) or fresh record for `server`, through `PairingStore`.
  @discardableResult
  @MainActor static func seedPairing(store: ConnectionStore, server: ServerID, confirmed: Bool = true,
                          at: Date = registeredAt) throws -> PairingRecord {
    try seedPairing(store: PairingStore(attachments: store.attachments), server: server, confirmed: confirmed, at: at)
  }

  /// As above, over a `PairingStore` directly.
  @discardableResult
  static func seedPairing(store: PairingStore, server: ServerID, confirmed: Bool = true,
                          at: Date = registeredAt) throws -> PairingRecord {
    let record = record(confirmed: confirmed, at: at)
    try store.saveNewPairing(credential: credential, record: record, for: server)
    return record
  }
}
