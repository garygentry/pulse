import Foundation
import OSLog
import PulseKit

// MARK: - Identity and saved-server types

/// Opaque identity of a saved server. Appears in routes, Keychain account names and logs; the address never does.
public struct ServerID: Hashable, Codable, Sendable, CustomStringConvertible, LosslessStringConvertible {
  public let raw: UUID

  public init(raw: UUID) {
    self.raw = raw
  }

  /// Mints a fresh id.
  public static func make() -> ServerID {
    ServerID(raw: UUID())
  }

  /// Parses the `uuidString` form used in `pulse://open/…?server=`.
  public init?(_ description: String) {
    guard let uuid = UUID(uuidString: description) else { return nil }
    self.raw = uuid
  }

  /// `raw.uuidString`.
  public var description: String { raw.uuidString }
}

/// One saved server.
public struct SavedServer: Identifiable, Hashable, Codable, Sendable {
  public let id: ServerID
  /// A normalised base address; unique across the saved list.
  public let baseURL: URL
  /// Operator-editable; defaults to `baseURL.host()`. Never empty after a rename.
  public var nickname: String
  /// The last handshake result, shown for non-active servers.
  public var lastHandshake: HandshakeRecord?

  public init(id: ServerID, baseURL: URL, nickname: String, lastHandshake: HandshakeRecord?) {
    self.id = id
    self.baseURL = baseURL
    self.nickname = nickname
    self.lastHandshake = lastHandshake
  }
}

/// A persisted handshake result. Metadata, not monitoring data.
public struct HandshakeRecord: Hashable, Codable, Sendable {
  /// Outcome mapping: `.timeout`/`.unreachable` → `unreachable`; `.notReady` → `serverStarting`;
  /// `.server`/`.bundle`/`.decoding` → `serverUnhealthy`.
  public enum Outcome: String, ContractFallback {
    case compatible, serverTooOld, clientTooOld, unreachable, certificateNotTrusted, nonPulse, serverUnhealthy
    /// The server answered `NOT_READY` (before its first cycle). Shown as pending "Server starting", never
    /// unhealthy. Decoded from a newer build's record through `OpenEnum` like any other case.
    case serverStarting
    /// A value written by a newer build resolves to `serverUnhealthy`.
    public static let contractFallback = Outcome.serverUnhealthy
  }

  public let outcome: OpenEnum<Outcome>
  /// The server's contract version, when the session carried one.
  public let contract: ContractVersion?
  /// The server's capability names at that time.
  public let capabilities: [ServerCapability]
  /// When the handshake completed.
  public let at: Date

  /// This device's write hint for the server. Present only when learned from a handshake that carried
  /// `X-Pulse-Device`, carried forward from an earlier one, or set after a refused write. Decoded with
  /// `decodeIfPresent` and encoded only when non-nil, so a record without it is byte-identical to the original format
  /// and `servers.v1` keeps `formatVersion = 1`.
  public var device: DeviceWriteHintRecord?

  public init(outcome: OpenEnum<Outcome>, contract: ContractVersion?, capabilities: [ServerCapability], at: Date,
              device: DeviceWriteHintRecord? = nil) {
    self.outcome = outcome
    self.contract = contract
    self.capabilities = capabilities
    self.at = at
    self.device = device
  }
}

/// ConnectionStore's copy of the device write hint. ConnectionStore cannot import GlanceCore; Glance converts.
public struct DeviceWriteHintRecord: Hashable, Codable, Sendable {
  /// Acknowledge and remove acknowledgement are offered.
  public var ack: Bool
  /// Create and expire silence are offered.
  public var silence: Bool
  /// The denial as its stable string; nil when both writes are true.
  public var denial: String?
  /// When the hint was learned.
  public var at: Date

  public init(ack: Bool, silence: Bool, denial: String?, at: Date) {
    self.ack = ack
    self.silence = silence
    self.denial = denial
    self.at = at
  }

  /// The stable strings ConnectionStore itself writes. Glance owns the full set.
  public enum Denial {
    /// `X-Pulse-Device` was sent but the session had no `device` block, on a server that advertises `writes`.
    public static let credentialNotReceived = "credential-not-received"
    /// The credential was sent to a server that does not advertise `writes`.
    public static let unsupported = "unsupported"
    /// The server's own denial code, prefixed.
    public static func server(_ rawValue: String) -> String { "server:" + rawValue }
  }

  /// From the session's `device` block. A missing denial while a write is false becomes `server:capability-false`,
  /// so "denial is nil exactly when both writes are true" holds even for a malformed block.
  public init(_ device: SessionDevice, at: Date) {
    let ack = device.writes.ack
    let silence = device.writes.silence
    var denial = device.denial.map { Denial.server($0.rawValue) }
    if denial == nil, !(ack && silence) {
      denial = Denial.server(DeviceWriteDenialCode.capabilityFalse.rawValue)
    }
    self.init(ack: ack, silence: silence, denial: denial, at: at)
  }
}

// MARK: - ServerListRecord

/// The persisted saved-server list: the Keychain item `servers.v1`.
///
/// It holds identities, addresses, nicknames and handshake metadata only; no monitoring data is ever persisted.
struct ServerListRecord: Codable, Sendable, Equatable {
  /// The Keychain account name.
  static let account = "servers.v1"
  /// The only format this build reads and writes.
  static let currentFormatVersion = 1
  /// An empty list.
  static let empty = ServerListRecord(formatVersion: 1, servers: [], activeID: nil, recency: [])

  /// Always `1` when written by this build.
  var formatVersion: Int
  /// Display order (order of addition).
  var servers: [SavedServer]
  /// The active server, or `nil` only when `servers` is empty.
  var activeID: ServerID?
  /// Every saved id, most recently active first.
  var recency: [ServerID]

  /// Encodes with sorted keys, unescaped slashes and dates as seconds since 1970.
  /// Encoding failure is a programmer error surfaced as `StoreError.corruptRecord`.
  func encoded() throws(StoreError) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .secondsSince1970
    do {
      return try encoder.encode(self)
    } catch {
      throw .corruptRecord
    }
  }

  /// Decodes (same date strategy) and validates. `formatVersion != 1` or any decoding error → `.corruptRecord`.
  static func decode(_ data: Data) -> Result<ServerListRecord, StoreError> {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    guard let record = try? decoder.decode(ServerListRecord.self, from: data),
          record.formatVersion == currentFormatVersion
    else { return .failure(.corruptRecord) }
    return .success(record)
  }

  /// The `formatVersion` of undecodable bytes, when at least that field reads as an integer (for logging).
  static func peekFormatVersion(_ data: Data) -> Int? {
    struct Probe: Decodable { let formatVersion: Int }
    return (try? JSONDecoder().decode(Probe.self, from: data))?.formatVersion
  }

  /// One invariant repair.
  enum Repair: String, Sendable, Equatable {
    case droppedDuplicateID, droppedDuplicateAddress, droppedUnknownRecency, appendedMissingRecency
    case clearedDanglingActive, activatedMostRecent
  }

  /// Restores the list invariants (unique ids and addresses, consistent recency and active id) and returns the
  /// repaired record plus what was changed, in the order the repairs were applied.
  func repaired() -> (record: ServerListRecord, repairs: [Repair]) {
    var repairs: [Repair] = []
    var next = self

    // 1. Unique ids, first wins.
    var seenIDs = Set<ServerID>()
    let uniqueIDs = next.servers.filter { seenIDs.insert($0.id).inserted }
    if uniqueIDs.count != next.servers.count { repairs.append(.droppedDuplicateID) }
    next.servers = uniqueIDs

    // 2. Unique addresses, first wins.
    var seenAddresses = Set<String>()
    let uniqueAddresses = next.servers.filter { seenAddresses.insert($0.baseURL.absoluteString).inserted }
    if uniqueAddresses.count != next.servers.count { repairs.append(.droppedDuplicateAddress) }
    next.servers = uniqueAddresses

    // 3. Recency holds every saved id exactly once.
    let saved = Set(next.servers.map(\.id))
    var seenRecency = Set<ServerID>()
    let keptRecency = next.recency.filter { saved.contains($0) && seenRecency.insert($0).inserted }
    if keptRecency.count != next.recency.count { repairs.append(.droppedUnknownRecency) }
    let missing = next.servers.map(\.id).filter { !seenRecency.contains($0) }
    if !missing.isEmpty { repairs.append(.appendedMissingRecency) }
    next.recency = keptRecency + missing

    // 4. The active id names a saved server.
    if let active = next.activeID, !saved.contains(active) {
      next.activeID = nil
      repairs.append(.clearedDanglingActive)
    }

    // 5. A non-empty list has an active server.
    if next.activeID == nil, let first = next.recency.first {
      next.activeID = first
      repairs.append(.activatedMostRecent)
    }

    return (next, repairs)
  }

  /// The id of the server whose `baseURL` equals `url` (`absoluteString` comparison), or `nil`.
  func id(matching url: URL) -> ServerID? {
    servers.first { $0.baseURL.absoluteString == url.absoluteString }?.id
  }
}

// MARK: - Load

/// What reading `servers.v1` at launch found.
enum ServerListLoad: Sendable, Equatable {
  /// The stored list (empty when no item existed), already repaired.
  case loaded(ServerListRecord, repairs: [ServerListRecord.Repair])
  /// The stored bytes failed to decode; the caller starts empty. The corrupt item is left in place until the first
  /// successful write replaces it.
  case corrupt(formatVersion: Int?)
  /// The Keychain could not be read. The caller starts empty and must block writes, so an empty list never
  /// overwrites one the device could not read.
  case unavailable(StoreError)

  /// The record the caller should start from.
  var record: ServerListRecord {
    if case .loaded(let record, _) = self { record } else { .empty }
  }
}

extension ServerListRecord {
  /// The account prefix shared by every per-server attachment.
  static let attachmentPrefix = "attachments/"

  /// Reads, decodes and repairs `servers.v1`.
  ///
  /// A repaired record is written back at once (a write failure is logged, not fatal). After a successful read,
  /// attachments whose server is not saved are deleted.
  static func load(from store: any SecureStore, logger: Logger = .pulse(.store)) -> ServerListLoad {
    let bytes: Data?
    do {
      bytes = try store.read(account: account)
    } catch {
      if case .keychain(let status) = error {
        logger.error("store.load.failed status=\(status, privacy: .public)")
      }
      return .unavailable(error)
    }

    guard let bytes else {
      logger.log("store.load servers=0 active=none formatVersion=\(currentFormatVersion, privacy: .public)")
      sweepOrphanedAttachments(in: store, keeping: [], logger: logger)
      return .loaded(.empty, repairs: [])
    }

    switch decode(bytes) {
    case .failure:
      let version = peekFormatVersion(bytes).map(String.init) ?? "unknown"
      logger.fault("store.corrupt-record formatVersion=\(version, privacy: .public)")
      return .corrupt(formatVersion: peekFormatVersion(bytes))
    case .success(let stored):
      let (record, repairs) = stored.repaired()
      if !repairs.isEmpty {
        do {
          try store.write(try record.encoded(), account: account)
        } catch {
          logger.error("store.repair.write-failed error=\(String(describing: error), privacy: .public)")
        }
      }
      let active = record.activeID?.description ?? "none"
      logger.log(
        "store.load servers=\(record.servers.count, privacy: .public) active=\(active, privacy: .public) formatVersion=\(record.formatVersion, privacy: .public)"
      )
      sweepOrphanedAttachments(in: store, keeping: Set(record.servers.map(\.id)), logger: logger)
      return .loaded(record, repairs: repairs)
    }
  }

  /// Deletes every `attachments/<ServerID>/…` account whose server is not in `keeping`. Failures are logged and
  /// ignored; returns how many deletions failed.
  @discardableResult
  static func sweepOrphanedAttachments(
    in store: any SecureStore, keeping saved: Set<ServerID>, logger: Logger = .pulse(.store)
  ) -> Int {
    let accounts: [String]
    do {
      accounts = try store.accounts(withPrefix: attachmentPrefix)
    } catch {
      logger.error("store.sweep.failed error=\(String(describing: error), privacy: .public)")
      return 1
    }
    var failures = 0
    for name in accounts {
      let segment = name.dropFirst(attachmentPrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        .first.map(String.init) ?? ""
      if let id = ServerID(segment), saved.contains(id) { continue }
      do {
        try store.delete(account: name)
      } catch {
        failures += 1
      }
    }
    if failures > 0 {
      logger.error("store.sweep.failed failures=\(failures, privacy: .public)")
    }
    return failures
  }
}
