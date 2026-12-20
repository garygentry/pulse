import ConnectionStore
import Foundation
import GlanceCore
import Notifications
import Observation
import OSLog
import PulseKit

extension DeviceWriteHint {
  /// From ConnectionStore's record. Normalises the invariant: both true → denial nil; otherwise a nil denial becomes
  /// `.server(.known(.capabilityFalse))`. Denials are parsed with `WriteDenial.init(stableString:)`, which is total.
  public init(_ record: DeviceWriteHintRecord) {
    let denial: WriteDenial?
    if record.ack && record.silence {
      denial = nil
    } else {
      denial = record.denial.map(WriteDenial.init(stableString:)) ?? .server(.known(.capabilityFalse))
    }
    self.init(ack: record.ack, silence: record.silence, denial: denial, at: record.at)
  }

  /// To ConnectionStore's record; the denial is written as its stable string.
  public var record: DeviceWriteHintRecord {
    DeviceWriteHintRecord(ack: ack, silence: silence, denial: denial?.stableString, at: at)
  }
}

/// The per-server write hint, kept on `HandshakeRecord.device` in `servers.v1`. A hint, never authority: the server
/// decides every write. This type stores and reports hints; it never decides availability.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class WriteHintStore {
  private static let log = Logger.pulse(.glance)

  private let store: ConnectionStore
  private let identity: DeviceIdentityProvider
  private let wallClock: @Sendable () -> Date
  private var started = false
  private var last: Snapshot?

  /// Called after any effective hint change (handshake or refusal). Install composes the collaborators into this
  /// single slot.
  var onChange: (@MainActor () -> Void)?
  /// Called after a server-reported refusal is persisted, with the refused server.
  var onServerRefusal: (@MainActor (ServerID) -> Void)?

  init(store: ConnectionStore, identity: DeviceIdentityProvider, wallClock: @escaping @Sendable () -> Date) {
    self.store = store
    self.identity = identity
    self.wallClock = wallClock
  }

  /// Arms observation of `store.servers` and the push identity. Idempotent.
  func start() {
    guard !started else { return }
    started = true
    last = snapshot()
    observe()
  }

  /// The hint for `server` from its latest handshake, or nil when the record has no `device`.
  public func hint(for server: ServerID) -> DeviceWriteHint? {
    store.server(server)?.lastHandshake?.device.map(DeviceWriteHint.init)
  }

  /// The push server and its hint, or nil while push is off. A push server with no hint yields `.unknown(at:)`.
  public func pushServerHint() -> (server: ServerID, hint: DeviceWriteHint)? {
    guard let server = identity.identity?.server else { return nil }
    return (server, hint(for: server) ?? .unknown(at: wallClock()))
  }

  /// Every saved server's hint that exists, keyed by server.
  public func allHints() -> [GlanceServerKey: DeviceWriteHint] {
    var result: [GlanceServerKey: DeviceWriteHint] = [:]
    for server in store.servers {
      if let device = server.lastHandshake?.device {
        result[GlanceServerKey(server.id)] = DeviceWriteHint(device)
      }
    }
    return result
  }

  /// Applies a write outcome's hint effect. Returns true when the stored hint changed. The handshake's `at`,
  /// outcome, contract and capabilities are kept, so observers never see a new handshake; only `device` changes.
  @discardableResult
  public func record(_ outcome: WriteOutcome, on server: ServerID) async -> Bool {
    guard let denial = outcome.hintEffect else { return false }
    // Read and enqueue in one main-actor turn, so a newer handshake recorded later is never overwritten.
    guard let saved = store.server(server), var handshake = saved.lastHandshake else { return false }
    if let current = hint(for: server), !current.ack, !current.silence, current.denial == denial { return false }
    let next = DeviceWriteHint(ack: false, silence: false, denial: denial, at: wallClock())
    handshake.device = next.record
    await store.recordHandshake(handshake, for: server)
    guard store.server(server)?.lastHandshake?.device == next.record else {
      Self.log.error("glance.hint.persist.failed server=\(server, privacy: .public)")
      return false
    }
    Self.log.info(
      "glance.hint.updated server=\(server, privacy: .public) source=refusal denial=\(denial.stableString, privacy: .public)")
    if case .refused = denial { onServerRefusal?(server) }
    return true
  }

  // MARK: Observation

  /// What `onChange` compares. The push server's raw hint (not the `.unknown(at:)` stand-in, whose date moves).
  private struct Snapshot: Equatable {
    var pushServer: ServerID?
    var pushHint: DeviceWriteHint?
    var all: [GlanceServerKey: DeviceWriteHint]
  }

  private func snapshot() -> Snapshot {
    let push = identity.identity?.server
    return Snapshot(pushServer: push, pushHint: push.flatMap { hint(for: $0) }, all: allHints())
  }

  private func observe() {
    withObservationTracking {
      _ = store.servers.map { ($0.id, $0.lastHandshake?.device) }
      _ = identity.identity?.server
    } onChange: { [weak self] in
      Task { @MainActor in self?.observedChange() }
    }
  }

  private func observedChange() {
    observe()
    let now = snapshot()
    guard now != last else { return }
    last = now
    onChange?()
  }
}
