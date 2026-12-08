import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit

/// The pairing with the push server, stored as the `push/pairing` attachment beside the credential (`push/credential`).
/// Keychain class `AfterFirstUnlockThisDeviceOnly`, never synchronised. Deleted whenever push ends for the server.
/// JSON; unknown members are ignored on read.
struct PairingRecord: Codable, Sendable, Equatable {
  /// `DeviceID.rawValue`.
  var deviceID: String
  /// The name sent at redemption, as shown in the server's device list.
  var displayName: String
  /// The environment last confirmed by the server; the build's value until the first 200.
  var environment: PushEnvironment
  /// Desired preferences, saved locally at once.
  var preferences: NotificationPreferences
  /// Last echoed by the server; `nil` = never registered.
  var confirmedPreferences: NotificationPreferences?
  /// Lowercase hex the server last confirmed (set only on a 200). Never logged.
  var confirmedApnsTokenHex: String?
  /// The most recent PUT failed; cleared on 200.
  var lastRefreshFailed: Bool
  /// Local time of the first 200; `nil` = never registered.
  var registeredAt: Date?
  /// Local time of the last 200.
  var lastRefreshAt: Date?
  /// Local time of the last PUT attempt, whatever its outcome.
  var lastRefreshAttemptAt: Date?
  /// Why the last attempt failed; cleared on 200.
  var lastError: RegistrationErrorSummary?
  /// The server stopped advertising push; registration is suspended until it returns.
  var capabilitySuspended: Bool
  /// The last 200 returned an unknown environment: refresh once at the next activation.
  var needsRefresh: Bool

  /// A new pairing at default preferences, never registered.
  static func fresh(deviceID: DeviceID, displayName: String, environment: PushEnvironment) -> PairingRecord {
    PairingRecord(
      deviceID: deviceID.rawValue, displayName: displayName, environment: environment,
      preferences: .defaults, confirmedPreferences: nil, confirmedApnsTokenHex: nil, lastRefreshFailed: false,
      registeredAt: nil, lastRefreshAt: nil, lastRefreshAttemptAt: nil, lastError: nil,
      capabilitySuspended: false, needsRefresh: false)
  }

  /// The desired preferences differ from the ones the server last confirmed.
  var isPendingSync: Bool { preferences != confirmedPreferences }
}

/// Secret-free error record.
struct RegistrationErrorSummary: Codable, Sendable, Equatable {
  /// What failed.
  var code: RegistrationErrorCode
  /// When it failed.
  var at: Date
}

/// The JSON settings shared by the push records: sorted keys, unescaped slashes, dates as seconds since 1970.
enum PushRecordCoding {
  static func encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .secondsSince1970
    return encoder
  }

  static func decoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    return decoder
  }
}

/// Failures of the push attachments.
enum PairingStoreError: Error, Sendable, Equatable {
  case keychain(OSStatus)
  case corruptRecord
  case invalidCredential
  /// `StoreError.invalidAttachmentKey`: a programmer error (the keys are constants).
  case invalidKey

  /// Replaces the Debug trap for the invalid-key case, so a test can drive that mapping.
  @TaskLocal static var programmerErrorHook: (@Sendable () -> Void)?

  init(_ error: StoreError) {
    switch error {
    case .keychain(let status): self = .keychain(status)
    case .invalidAttachmentKey:
      if let hook = Self.programmerErrorHook { hook() } else { assertionFailure("push attachment keys are constants") }
      self = .invalidKey
    case .corruptRecord, .unknownServer: self = .corruptRecord
    }
  }
}

/// What `PairingStore.locate(in:)` found.
struct LocateResult: Sendable {
  /// The push server and its record, or `nil`.
  var located: (server: SavedServer, record: PairingRecord)?
  /// Servers with a credential but no readable record.
  var orphans: [ServerID]
  /// Servers whose credential could not be read. Retried at each activation.
  var unreadable: [ServerID]
  /// Duplicates deleted.
  var duplicatesRemoved: Int
}

/// The push attachments of one server: `push/credential` (UTF-8 credential) and `push/pairing` (JSON `PairingRecord`).
/// Synchronous and callable from any isolation, like `ServerAttachmentStore`. Never logs a value.
struct PairingStore: Sendable {
  static let namespace = "push"
  static let credentialKey = "credential"
  static let pairingKey = "pairing"

  let attachments: ServerAttachmentStore

  init(attachments: ServerAttachmentStore) {
    self.attachments = attachments
  }

  /// Read fresh on every call; never cached. `nil` when absent.
  /// - Throws: `.keychain`; `.invalidCredential` when the bytes fail the credential pattern.
  func credential(for server: ServerID) throws(PairingStoreError) -> DeviceCredential? {
    let data: Data?
    do {
      data = try attachments.get(Self.credentialKey, namespace: Self.namespace, server: server)
    } catch {
      throw PairingStoreError(error)
    }
    guard let data else { return nil }
    guard let text = String(data: data, encoding: .utf8), let credential = DeviceCredential(validating: text) else {
      throw .invalidCredential
    }
    return credential
  }

  /// `nil` when absent.
  /// - Throws: `.keychain`; `.corruptRecord` when the JSON does not decode (logged as `pairing.decode`).
  func record(for server: ServerID) throws(PairingStoreError) -> PairingRecord? {
    let data: Data?
    do {
      data = try attachments.get(Self.pairingKey, namespace: Self.namespace, server: server)
    } catch {
      throw PairingStoreError(error)
    }
    guard let data else { return nil }
    do {
      return try PushRecordCoding.decoder().decode(PairingRecord.self, from: data)
    } catch {
      PushLog.storeFault("pairing.decode", .corruptRecord)
      throw .corruptRecord
    }
  }

  /// The credential first, then the record. If the record write fails, the credential is removed (best effort)
  /// before rethrowing, so a credential never exists without its record.
  func saveNewPairing(credential: DeviceCredential, record: PairingRecord, for server: ServerID)
    throws(PairingStoreError) {
    let recordData = try Self.encode(record)
    do {
      try attachments.set(Data(credential.revealForAuthorization().utf8), for: Self.credentialKey,
                          namespace: Self.namespace, server: server)
    } catch {
      throw PairingStoreError(error)
    }
    do {
      try attachments.set(recordData, for: Self.pairingKey, namespace: Self.namespace, server: server)
    } catch {
      do {
        try attachments.remove(Self.credentialKey, namespace: Self.namespace, server: server)
      } catch let removal {
        PushLog.storeFault("attachments.delete", PairingStoreError(removal))
      }
      throw PairingStoreError(error)
    }
  }

  /// Replaces the record only. Callers do read-modify-write in one synchronous main-actor segment.
  func update(_ record: PairingRecord, for server: ServerID) throws(PairingStoreError) {
    let data = try Self.encode(record)
    do {
      try attachments.set(data, for: Self.pairingKey, namespace: Self.namespace, server: server)
    } catch {
      throw PairingStoreError(error)
    }
  }

  /// Removes the credential, then the record. Continues past a failure. Returns the number that failed (0–2), each
  /// logged as `attachments.delete`.
  @discardableResult
  func deleteAll(for server: ServerID) -> Int {
    var failures = 0
    for key in [Self.credentialKey, Self.pairingKey] {
      do {
        try attachments.remove(key, namespace: Self.namespace, server: server)
      } catch {
        failures += 1
        PushLog.storeFault("attachments.delete", PairingStoreError(error))
      }
    }
    return failures
  }

  /// Finds the push server among `servers`. A duplicate pairing (which should never happen) is resolved locally:
  /// the newest `registeredAt` wins (`nil` sorts first), ties keep the earlier server, and the others are deleted
  /// with no network call.
  func locate(in servers: [SavedServer]) -> LocateResult {
    var result = LocateResult(located: nil, orphans: [], unreadable: [], duplicatesRemoved: 0)
    var candidates: [(server: SavedServer, record: PairingRecord)] = []
    for server in servers {
      do {
        guard try credential(for: server.id) != nil else { continue }
      } catch .invalidCredential {
        PushLog.storeFault("locate.orphan", .invalidCredential)
        result.orphans.append(server.id)
        continue
      } catch {
        PushLog.storeFault("locate.read", error)
        result.unreadable.append(server.id)
        continue
      }
      do {
        if let record = try record(for: server.id) {
          candidates.append((server, record))
        } else {
          PushLog.storeFault("locate.orphan", nil)
          result.orphans.append(server.id)
        }
      } catch {
        PushLog.storeFault("locate.orphan", error)
        result.orphans.append(server.id)
      }
    }
    guard var kept = candidates.first else { return result }
    for candidate in candidates.dropFirst()
    where (candidate.record.registeredAt ?? .distantPast) > (kept.record.registeredAt ?? .distantPast) {
      kept = candidate
    }
    let others = candidates.filter { $0.server.id != kept.server.id }
    if !others.isEmpty {
      for other in others { deleteAll(for: other.server.id) }
      result.duplicatesRemoved = others.count
      PushLog.logger.fault("push.locate.duplicate count=\(others.count, privacy: .public)")
    }
    result.located = kept
    return result
  }

  /// Encodes a record. A failure is a programmer error and throws `.corruptRecord`.
  private static func encode(_ record: PairingRecord) throws(PairingStoreError) -> Data {
    do {
      return try PushRecordCoding.encoder().encode(record)
    } catch {
      throw .corruptRecord
    }
  }
}
