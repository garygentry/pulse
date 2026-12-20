import ConnectionStore
import Foundation
import GlanceCore
import Monitoring
import MonitoringCore
import Notifications
import Observation
import PulseKit

// MARK: - Targets, keys and records

/// The alert a write is about, on the server it is sent to.
public struct AlertWriteTarget: Sendable, Hashable {
  /// The saved server the write goes to. Must be the push server.
  public let server: ServerID
  /// The alert fingerprint (validated by `MutationValidator`, rule `.fingerprint`).
  public let fingerprint: String
  /// The alert's `alertname` label; nil when absent or empty. Used for silence validation.
  public let alertName: String?

  /// A target from its parts.
  public init(server: ServerID, fingerprint: String, alertName: String?) {
    self.server = server
    self.fingerprint = fingerprint
    self.alertName = alertName
  }

  /// Built from a detail alert: `alertName = alert.labels["alertname"]` when non-empty.
  public init(alert: ActiveAlert, server: ServerID) {
    let name = alert.labels["alertname"]
    self.init(server: server, fingerprint: alert.fingerprint, alertName: (name?.isEmpty ?? true) ? nil : name)
  }
}

/// One in-flight slot: one write per (server, fingerprint, kind) at a time.
public struct InFlightKey: Sendable, Hashable {
  /// The server the write goes to.
  public let server: ServerID
  /// The alert fingerprint.
  public let fingerprint: String
  /// The write's kind.
  public let kind: AlertWriteKind

  /// A slot from its parts.
  public init(server: ServerID, fingerprint: String, kind: AlertWriteKind) {
    self.server = server
    self.fingerprint = fingerprint
    self.kind = kind
  }
}

/// An alert on a server; the key of pending retries and re-read results.
public struct AlertKey: Sendable, Hashable {
  /// The server.
  public let server: ServerID
  /// The alert fingerprint.
  public let fingerprint: String

  /// A key from its parts.
  public init(server: ServerID, fingerprint: String) {
    self.server = server
    self.fingerprint = fingerprint
  }
}

/// A retry handed over from a failure-notice tap.
public struct PendingRetry: Sendable, Equatable {
  /// The key of the failed action; Retry reuses it.
  public let key: IdempotencyKey
  /// Which action failed.
  public let action: AlertWriteKind
  /// When the handoff happened; discarded after 24 h (the server's idempotency window).
  public let at: Date

  /// A pending retry from its parts.
  public init(key: IdempotencyKey, action: AlertWriteKind, at: Date) {
    self.key = key
    self.action = action
    self.at = at
  }
}

/// The last write, for diagnostics. No key, note or rationale.
public struct LastWriteRecord: Sendable, Equatable {
  /// The server written to.
  public let server: ServerID
  /// The write's kind.
  public let kind: AlertWriteKind
  /// Where the write came from.
  public let origin: WriteOrigin
  /// A stable, value-free outcome name, e.g. "applied", "timedOut", "refused.device-unauthorized".
  public let outcome: String
  /// Wall-clock time the outcome was decided.
  public let at: Date
  /// From `perform` entry to the outcome.
  public let elapsed: Duration

  /// A record from its parts.
  public init(server: ServerID, kind: AlertWriteKind, origin: WriteOrigin, outcome: String, at: Date,
              elapsed: Duration) {
    self.server = server
    self.kind = kind
    self.origin = origin
    self.outcome = outcome
    self.at = at
    self.elapsed = elapsed
  }
}

// MARK: - Clock and deadline

/// A clock erased to offsets from a fixed origin, so production uses `ContinuousClock` and tests use a test clock.
public struct WriteClock: Sendable {
  /// The offset of "now" from the origin.
  public let now: @Sendable () -> Duration
  /// Sleeps until the origin + `offset`. Throws `CancellationError` when cancelled.
  public let sleep: @Sendable (_ untilOffset: Duration) async throws -> Void

  /// Erases `clock`, taking its current instant as the origin.
  public init<C: Clock & Sendable>(_ clock: C) where C.Duration == Duration {
    let origin = clock.now
    now = { origin.duration(to: clock.now) }
    sleep = { offset in try await clock.sleep(until: origin.advanced(by: offset), tolerance: nil) }
  }

  /// Production.
  public static let continuous = WriteClock(ContinuousClock())
}

/// A point on the coordinator's `WriteClock`.
public struct WriteDeadline: Sendable, Hashable, Comparable {
  /// The offset from the clock's origin.
  public let offset: Duration

  init(offset: Duration) {
    self.offset = offset
  }

  public static func < (a: Self, b: Self) -> Bool { a.offset < b.offset }
}

// MARK: - Collaborator protocols

/// The device credential and push server for writes.
@MainActor public protocol WriteCredentialSource: AnyObject {
  /// The push server, or nil while push is off.
  var pushServer: ServerID? { get }
  /// The credential, only for the push server (read from the Keychain per call, never cached).
  func credential(for server: ServerID) -> DeviceCredential?
}

extension DeviceIdentityProvider: WriteCredentialSource {
  /// The push server: the current identity's server, or nil while push is off.
  public var pushServer: ServerID? { identity?.server }
}

/// The PulseKit calls a write needs. `PulseClient` conforms unchanged.
public protocol GlanceWriteClient: Sendable {
  /// `POST /api/mutations/acks`.
  func acknowledge(fingerprint: String, note: String?, key: IdempotencyKey, credential: DeviceCredential,
                   timeout: Duration) async throws(PulseError) -> SetAckResult
  /// `POST /api/mutations/acks/remove`.
  func removeAcknowledgement(fingerprint: String, key: IdempotencyKey, credential: DeviceCredential,
                             timeout: Duration) async throws(PulseError) -> RemoveAckResult
  /// `POST /api/mutations/silences`.
  func createSilence(_ body: CreateSilenceBody, key: IdempotencyKey, credential: DeviceCredential,
                     timeout: Duration) async throws(PulseError) -> CreateSilenceResult
  /// `POST /api/mutations/silences/expire`.
  func expireSilence(id: String, rationale: String?, key: IdempotencyKey, credential: DeviceCredential,
                     timeout: Duration) async throws(PulseError) -> ExpireSilenceResult
  /// `GET /api/alerts`.
  func alerts() async throws(PulseError) -> AlertsPayload
}

extension PulseClient: GlanceWriteClient {}

/// The active server's alerts store, as the coordinator needs it.
@MainActor public protocol ActiveAlertsRefreshing: AnyObject {
  /// The server the store belongs to.
  var serverID: ServerID { get }
  /// Fetch now; returns when applied or dropped (or at once when nothing may be issued).
  func refreshAlerts() async
  /// The last applied alerts value and when it was applied (wall clock); nil before the first.
  var alertsValue: (payload: AlertsPayload, receivedAt: Date)? { get }
}

extension MonitoringSession: ActiveAlertsRefreshing {
  /// The session's server.
  public var serverID: ServerID { server.id }
  /// Refreshes the alerts view store.
  public func refreshAlerts() async { await alerts.refresh() }
  /// The alerts view store's value, when loaded.
  public var alertsValue: (payload: AlertsPayload, receivedAt: Date)? {
    guard case .loaded(let at) = alerts.phase, let value = alerts.value else { return nil }
    return (value, at)
  }
}

/// The write-hint store, as the coordinator needs it.
@MainActor public protocol WriteHintAccess: AnyObject {
  /// The hint for `server` from its latest handshake, or nil.
  func hint(for server: ServerID) -> DeviceWriteHint?
  /// Applies `outcome.hintEffect`: writes unavailable until the next handshake. Returns true when the stored hint
  /// changed.
  @discardableResult func record(_ outcome: WriteOutcome, on server: ServerID) async -> Bool
}

extension WriteHintStore: WriteHintAccess {}

// MARK: - Dependencies

/// Everything the coordinator talks to. `live(...)` is used by the module install.
public struct WriteCoordinatorDependencies {
  /// The push server and its credential.
  public var credentials: any WriteCredentialSource
  /// The write-hint store.
  public var hints: any WriteHintAccess
  /// The capabilities a saved server advertised at its latest handshake.
  public var capabilities: @MainActor (ServerID) -> [ServerCapability]
  /// The client for a saved server, or nil when the server is not saved.
  public var client: @MainActor (ServerID) -> (any GlanceWriteClient)?
  /// The active monitoring session, if any.
  public var activeAlerts: @MainActor () -> (any ActiveAlertsRefreshing)?
  /// The server's nickname for copy; nil when not saved.
  public var nickname: @MainActor (ServerID) -> String?
  /// The deadline clock.
  public var clock: WriteClock
  /// The wall clock.
  public var wallNow: @Sendable () -> Date

  /// A dependency set from its parts.
  public init(credentials: any WriteCredentialSource, hints: any WriteHintAccess,
              capabilities: @escaping @MainActor (ServerID) -> [ServerCapability],
              client: @escaping @MainActor (ServerID) -> (any GlanceWriteClient)?,
              activeAlerts: @escaping @MainActor () -> (any ActiveAlertsRefreshing)?,
              nickname: @escaping @MainActor (ServerID) -> String?,
              clock: WriteClock, wallNow: @escaping @Sendable () -> Date) {
    self.credentials = credentials
    self.hints = hints
    self.capabilities = capabilities
    self.client = client
    self.activeAlerts = activeAlerts
    self.nickname = nickname
    self.clock = clock
    self.wallNow = wallNow
  }

  /// Production dependencies. The client is the active connection's when it serves that server, else a one-shot
  /// client for the saved server's base URL.
  @MainActor public static func live(store: ConnectionStore, identity: DeviceIdentityProvider,
                                     hints: any WriteHintAccess,
                                     monitoring: MonitoringCoordinator) -> WriteCoordinatorDependencies {
    WriteCoordinatorDependencies(
      credentials: identity,
      hints: hints,
      capabilities: { store.capabilities(of: $0) },
      client: { id in
        guard let server = store.server(id) else { return nil }
        if store.active?.id == id, let active = store.client, active.baseURL == server.baseURL { return active }
        return store.makeClient(for: server.baseURL)
      },
      activeAlerts: { monitoring.session },
      nickname: { store.server($0)?.nickname },
      clock: .continuous,
      wallNow: { Date() })
  }
}

// MARK: - Coordinator

/// The single entry point for every phone write: detail, notification actions, the Live Activity intent.
/// Concurrency: `@MainActor @Observable`. State is touched on the main actor only.
@MainActor @Observable
public final class WriteCoordinator {
  /// Writes in flight. Observed by detail controls (disabled while their key is present).
  public private(set) var inFlight: Set<InFlightKey> = []
  /// Retries handed over by notice taps, keyed by alert.
  public private(set) var pendingRetries: [AlertKey: PendingRetry] = [:]
  /// The newest write anywhere.
  public private(set) var lastWrite: LastWriteRecord?
  /// The newest write per server.
  public private(set) var lastWriteByServer: [ServerID: LastWriteRecord] = [:]
  /// The newest post-write read per alert.
  public private(set) var readAfterWrite: [AlertKey: AlertSnapshotAfterWrite] = [:]

  @ObservationIgnored private let deps: WriteCoordinatorDependencies
  /// Exact bodies sent per key. FIFO, at most `attemptedWritesLimit` entries; memory only.
  @ObservationIgnored private var attemptedWrites: [(key: IdempotencyKey, write: AlertWrite)] = []

  /// A coordinator over `dependencies`.
  public init(dependencies: WriteCoordinatorDependencies) {
    self.deps = dependencies
  }

  /// A deadline `budget` from now. Call at the operator action.
  public func deadline(after budget: Duration = GlanceTiming.writeDeadline) -> WriteDeadline {
    WriteDeadline(offset: deps.clock.now() + budget)
  }

  /// What detail may offer for `target` now.
  public func availability(for target: AlertWriteTarget) -> WriteAvailability {
    WriteAvailability.decide(server: GlanceServerKey(target.server),
                             isPushServer: deps.credentials.pushServer == target.server,
                             capabilities: deps.capabilities(target.server),
                             hint: deps.hints.hint(for: target.server))
  }

  /// True while a write of `kind` for `target` is in flight.
  public func isInFlight(_ target: AlertWriteTarget, kind: AlertWriteKind) -> Bool {
    inFlight.contains(InFlightKey(server: target.server, fingerprint: target.fingerprint, kind: kind))
  }

  /// Perform one write. Never throws; every path returns an outcome.
  public func perform(_ write: AlertWrite, on target: AlertWriteTarget, key: IdempotencyKey,
                      deadline: WriteDeadline, origin: WriteOrigin) async -> WriteOutcome {
    // 1. Gate.
    let slot = InFlightKey(server: target.server, fingerprint: target.fingerprint, kind: write.kind)
    guard !inFlight.contains(slot) else { return .alreadyInFlight }
    inFlight.insert(slot)
    defer { inFlight.remove(slot) }

    // 2. Push server.
    guard let push = deps.credentials.pushServer else { return .notPermitted(.pushOff) }
    guard push == target.server else { return .notPermitted(.notPushServer) }

    // 3. Client (nil when the server is no longer saved).
    guard deps.client(target.server) != nil else { return .notPermitted(.notPushServer) }

    // 4. Availability.
    let available = availability(for: target)
    let offered: Bool = switch write.kind {
    case .ack, .removeAck: available.ack
    case .silence, .expireSilence: available.silence
    }
    guard offered else { return .notPermitted(.unavailable(available.reason ?? .unsupported)) }

    // 5. Validation.
    let rules = MutationValidator.validate(write, fingerprint: target.fingerprint, alertName: target.alertName,
                                           now: deps.wallNow())
    if let first = rules.first { return .invalid(first) }

    // 6. Credential.
    guard deps.credentials.credential(for: target.server) != nil else { return .notPermitted(.noDevice) }

    // 7. Remember the body.
    remember(write, under: key)

    // 061: send, map, hint effect, re-read and record replace this placeholder. Nothing is sent: it waits for the
    // deadline (returning at once when it is already spent) and reports a timeout.
    if deadline.offset > deps.clock.now() {
      try? await deps.clock.sleep(deadline.offset)
    }
    return .timedOut
  }

  /// Store a pending retry. Latest wins per alert.
  public func setPendingRetry(_ retry: PendingRetry, server: ServerID, fingerprint: String) {
    pruneExpiredRetries()
    pendingRetries[AlertKey(server: server, fingerprint: fingerprint)] = retry
  }

  /// The pending retry for an alert, if any and younger than 24 h. Does not consume it.
  public func pendingRetry(server: ServerID, fingerprint: String) -> PendingRetry? {
    guard let retry = pendingRetries[AlertKey(server: server, fingerprint: fingerprint)],
          !isExpired(retry) else { return nil }
    return retry
  }

  /// Remove the pending retry (Retry tapped, or dismissed).
  public func clearPendingRetry(server: ServerID, fingerprint: String) {
    pruneExpiredRetries()
    pendingRetries[AlertKey(server: server, fingerprint: fingerprint)] = nil
  }

  /// The body last sent under `key` in this process, if remembered.
  public func attemptedWrite(for key: IdempotencyKey) -> AlertWrite? {
    attemptedWrites.last { $0.key == key }?.write
  }

  // MARK: Private

  private func remember(_ write: AlertWrite, under key: IdempotencyKey) {
    attemptedWrites.append((key, write))
    if attemptedWrites.count > Self.attemptedWritesLimit {
      attemptedWrites.removeFirst(attemptedWrites.count - Self.attemptedWritesLimit)
    }
  }

  private func isExpired(_ retry: PendingRetry) -> Bool {
    let lifetime = Double(Self.pendingRetryLifetime.components.seconds)
    return deps.wallNow().timeIntervalSince(retry.at) >= lifetime
  }

  private func pruneExpiredRetries() {
    let expired = pendingRetries.filter { isExpired($0.value) }.map(\.key)
    for key in expired { pendingRetries[key] = nil }
  }
}

extension WriteCoordinator {
  /// Extra time after the write deadline for the re-read: 4.5 s + 0.5 s = the 5 s write budget.
  static let reReadGrace: Duration = .milliseconds(500)
  /// `attemptedWrites` bound.
  static let attemptedWritesLimit = 32
  /// Pending-retry lifetime (the server's in-memory idempotency window).
  static let pendingRetryLifetime: Duration = .seconds(24 * 3600)
}
