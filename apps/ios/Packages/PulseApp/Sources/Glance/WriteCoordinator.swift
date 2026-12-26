import ConnectionStore
import Foundation
import GlanceCore
import Monitoring
import MonitoringCore
import Notifications
import Observation
import OSLog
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

/// The last write with its timing. No key, note or rationale.
struct LastWriteRecord: Sendable, Equatable {
  /// The server written to.
  let server: ServerID
  /// The write's kind.
  let kind: AlertWriteKind
  /// Where the write came from.
  let origin: WriteOrigin
  /// A stable, value-free outcome name, e.g. "applied", "timedOut", "refused.device-unauthorized".
  let outcome: String
  /// Wall-clock time the outcome was decided.
  let at: Date
  /// From `perform` entry to the outcome.
  let elapsed: Duration

  /// A record from its parts.
  init(server: ServerID, kind: AlertWriteKind, origin: WriteOrigin, outcome: String, at: Date,
              elapsed: Duration) {
    self.server = server
    self.kind = kind
    self.origin = origin
    self.outcome = outcome
    self.at = at
    self.elapsed = elapsed
  }
}

/// The last finished write, kept in memory only (not persisted, not secret). Read by diagnostics.
public struct GlanceWriteRecord: Sendable, Equatable {
  /// The server written to.
  public var server: GlanceServerKey
  /// The alert fingerprint.
  public var fingerprint: String
  /// The write's kind.
  public var kind: AlertWriteKind
  /// Where the write came from.
  public var origin: WriteOrigin
  /// The outcome, including the post-write read for `.applied`.
  public var outcome: WriteOutcome
  /// Wall-clock time the outcome was decided.
  public var at: Date

  /// A record from its parts.
  public init(server: GlanceServerKey, fingerprint: String, kind: AlertWriteKind, origin: WriteOrigin,
              outcome: WriteOutcome, at: Date) {
    self.server = server
    self.fingerprint = fingerprint
    self.kind = kind
    self.origin = origin
    self.outcome = outcome
    self.at = at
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
@MainActor public protocol ActiveAlertsRefreshing: AnyObject, Sendable {
  /// The server the store belongs to.
  var serverID: ServerID { get }
  /// Fetch now; returns when applied or dropped (or at once when nothing may be issued).
  func refreshAlerts() async
  /// The last applied alerts value and when it was requested (wall clock); nil before the first.
  var alertsValue: (payload: AlertsPayload, requestedAt: Date)? { get }
}

extension MonitoringSession: ActiveAlertsRefreshing {
  /// The session's server.
  public var serverID: ServerID { server.id }
  /// Refreshes the alerts view store.
  public func refreshAlerts() async { await alerts.refresh() }
  /// The alerts view store's value, when loaded.
  public var alertsValue: (payload: AlertsPayload, requestedAt: Date)? {
    guard let at = alerts.requestedAt, let value = alerts.value else { return nil }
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
  private(set) var lastWrite: LastWriteRecord?
  /// The newest write per server.
  private(set) var lastWriteByServer: [ServerID: LastWriteRecord] = [:]
  /// The newest post-write read per alert.
  public private(set) var readAfterWrite: [AlertKey: AlertSnapshotAfterWrite] = [:]
  /// The newest finished write anywhere, with its full outcome (diagnostics seam). `alreadyInFlight` is not recorded.
  public private(set) var lastRecord: GlanceWriteRecord?

  @ObservationIgnored private let deps: WriteCoordinatorDependencies
  /// Exact bodies sent per key. FIFO, at most `attemptedWritesLimit` entries; memory only.
  @ObservationIgnored private var attemptedWrites: [(key: IdempotencyKey, write: AlertWrite)] = []
  /// The newest unawaited re-read (after a non-applied sent outcome). Tests await it.
  @ObservationIgnored private(set) var backgroundReRead: Task<Void, Never>?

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
    let started = deps.clock.now()

    // 2–9.
    var outcome: WriteOutcome
    var sent: (client: any GlanceWriteClient, finishedAt: Date)?
    switch await attempt(write, on: target, key: key, deadline: deadline) {
    case .early(let early):
      outcome = early
    case .sent(let mapped, let client, let finishedAt):
      outcome = mapped
      sent = (client, finishedAt)
    }

    // 10. Hint effect: the store ignores outcomes without one.
    await deps.hints.record(outcome, on: target.server)

    // 11. Re-read after every sent request, success or failure.
    if let sent {
      if case .applied = outcome {
        let until = WriteDeadline(offset: deadline.offset + Self.reReadGrace)
        outcome = .applied(await reRead(target, client: sent.client, writeFinishedAt: sent.finishedAt, until: until))
      } else {
        let finishedAt = sent.finishedAt
        let client = sent.client
        backgroundReRead = Task { @MainActor [weak self] in
          _ = await self?.reRead(target, client: client, writeFinishedAt: finishedAt, until: nil)
        }
      }
    }

    // 12. Record and log.
    record(outcome, write: write, target: target, origin: origin, elapsed: deps.clock.now() - started)
    return outcome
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

  /// The saved nickname of `server`, for outcome copy; nil when it has none.
  public func nickname(for server: ServerID) -> String? {
    deps.nickname(server)
  }

  /// The body last sent under `key` in this process, if remembered.
  public func attemptedWrite(for key: IdempotencyKey) -> AlertWrite? {
    attemptedWrites.last { $0.key == key }?.write
  }

  /// The key to offer for trying a write again after `outcome`. When that is a fresh one, the body is remembered under it
  /// too, so the retry can still resend exactly what was sent.
  public func retryKey(after outcome: WriteOutcome, sent key: IdempotencyKey) -> IdempotencyKey {
    let next = outcome.retryKey(sent: key)
    if next != key, let write = attemptedWrite(for: key) { remember(write, under: next) }
    return next
  }

  // MARK: Private

  private enum Attempt {
    case early(WriteOutcome)
    case sent(WriteOutcome, client: any GlanceWriteClient, finishedAt: Date)
  }

  private enum RaceResult: Sendable { case response(PulseError?), deadline }

  /// Steps 2–9: checks, then the deadline race and the outcome mapping.
  private func attempt(_ write: AlertWrite, on target: AlertWriteTarget, key: IdempotencyKey,
                       deadline: WriteDeadline) async -> Attempt {
    // 2. Push server.
    guard let push = deps.credentials.pushServer else { return .early(.notPermitted(.pushOff)) }
    guard push == target.server else { return .early(.notPermitted(.notPushServer)) }

    // 3. Client (nil when the server is no longer saved).
    guard let client = deps.client(target.server) else { return .early(.notPermitted(.notPushServer)) }

    // 4. Availability.
    let available = availability(for: target)
    let offered: Bool = switch write.kind {
    case .ack, .removeAck: available.ack
    case .silence, .expireSilence: available.silence
    }
    guard offered else { return .early(.notPermitted(.unavailable(available.reason ?? .unsupported))) }

    // 5. Validation.
    let rules = MutationValidator.validate(write, fingerprint: target.fingerprint, alertName: target.alertName,
                                           now: deps.wallNow())
    if let first = rules.first { return .early(.invalid(first)) }

    // 6. Credential.
    guard let credential = deps.credentials.credential(for: target.server) else {
      return .early(.notPermitted(.noDevice))
    }

    // 7. Remember the body.
    remember(write, under: key)

    // 8. Deadline race. A spent deadline sends nothing.
    let remaining = deadline.offset - deps.clock.now()
    guard remaining > .zero else { return .early(.timedOut) }
    let timeout = max(GlanceTiming.writeMinimumTimeout, remaining)
    let clock = deps.clock
    let fingerprint = target.fingerprint
    let result: RaceResult = await withTaskGroup(of: RaceResult?.self) { group in
      group.addTask {
        // Untyped closure, converted inside: a typed-throws task closure crashes the compiler.
        do throws(PulseError) {
          try await Self.send(write, fingerprint: fingerprint, client: client, key: key, credential: credential,
                              timeout: timeout)
          return .response(nil)
        } catch {
          return .response(error)
        }
      }
      group.addTask {
        do {
          try await clock.sleep(deadline.offset)
          return .deadline
        } catch {
          return nil  // the cancelled loser
        }
      }
      var winner: RaceResult = .deadline
      for await next in group {
        if let next {
          winner = next
          break
        }
      }
      group.cancelAll()
      return winner
    }

    // 9. Map. `.cancelled` means the request may have left: report it as a timeout.
    let outcome: WriteOutcome = switch result {
    case .deadline: .timedOut
    case .response(nil): .applied(nil)
    case .response(.cancelled?): .timedOut
    case .response(let error?): WriteOutcome(error)
    }
    return .sent(outcome, client: client, finishedAt: deps.wallNow())
  }

  /// Sends `write` with the matching client call. Results are discarded: the re-read is the authority.
  nonisolated static func send(_ write: AlertWrite, fingerprint: String, client: any GlanceWriteClient,
                               key: IdempotencyKey, credential: DeviceCredential,
                               timeout: Duration) async throws(PulseError) {
    switch MutationValidator.normalized(write) {
    case .ack(let note):
      _ = try await client.acknowledge(fingerprint: fingerprint, note: note, key: key, credential: credential,
                                       timeout: timeout)
    case .removeAck:
      _ = try await client.removeAcknowledgement(fingerprint: fingerprint, key: key, credential: credential,
                                                 timeout: timeout)
    case .silence(let matchers, let endsAt, let rationale):
      let body = CreateSilenceBody(fingerprint: fingerprint, matchers: matchers, endsAt: WireTimestamp(endsAt),
                                   rationale: rationale)
      _ = try await client.createSilence(body, key: key, credential: credential, timeout: timeout)
    case .expireSilence(let id, let reason):
      _ = try await client.expireSilence(id: id, rationale: reason, key: key, credential: credential,
                                         timeout: timeout)
    }
  }

  /// Read the alert after a write. Never throws; nil when no read finished before `until` (nil = no limit).
  private func reRead(_ target: AlertWriteTarget, client: any GlanceWriteClient, writeFinishedAt: Date,
                      until: WriteDeadline?) async -> AlertSnapshotAfterWrite? {
    // 1. The active session's store, when it serves this server and its data was requested after the write.
    if let session = deps.activeAlerts(), session.serverID == target.server {
      _ = await race(until: until) { await session.refreshAlerts() }
      if let value = session.alertsValue, value.requestedAt >= writeFinishedAt {
        return snapshot(target, from: value.payload)
      }
    }
    // 2. A one-shot read, if time remains.
    if let until, until.offset <= deps.clock.now() { return nil }
    let read: Result<AlertsPayload, PulseError>? = await race(until: until) {
      do throws(PulseError) {
        return .success(try await client.alerts())
      } catch {
        return .failure(error)
      }
    }
    switch read {
    case .success(let payload)?:
      return snapshot(target, from: payload)
    case .failure(let error)?:
      Self.log.error("glance.write.reread.failed error=\(error.logName, privacy: .public)")
      return nil
    case nil:
      return nil
    }
  }

  /// Runs `operation`, giving up (nil) at `until` even when it ignores cancellation. With no limit it simply awaits the
  /// operation.
  private func race<T: Sendable>(until: WriteDeadline?,
                                 _ operation: @escaping @Sendable () async -> T) async -> T? {
    guard let until else { return await operation() }
    let clock = deps.clock
    // Not a task group: a group returns only when every child has, so a stuck operation would outlast the limit.
    let (results, finish) = AsyncStream.makeStream(of: T?.self, bufferingPolicy: .bufferingOldest(1))
    let work = Task { _ = finish.yield(await operation()) }
    let limit = Task {
      try? await clock.sleep(until.offset)
      finish.yield(nil)
    }
    defer {
      work.cancel()
      limit.cancel()
    }
    for await first in results { return first }
    return nil
  }

  /// Step 3 of the re-read: the alert plus the silences it names, in `silencedBy` order.
  private func snapshot(_ target: AlertWriteTarget, from payload: AlertsPayload) -> AlertSnapshotAfterWrite {
    let alert = payload.alerts.first { $0.fingerprint == target.fingerprint }
    let silences: [ActiveSilence] = alert.map { alert in
      alert.silencedBy.compactMap { id in payload.silences.first { $0.id == id } }
    } ?? []
    let result = AlertSnapshotAfterWrite(alert: alert, silences: silences, readAt: deps.wallNow())
    readAfterWrite[AlertKey(server: target.server, fingerprint: target.fingerprint)] = result
    return result
  }

  /// Step 12: the diagnostics records and the outcome log line. Never logs keys or written values.
  private func record(_ outcome: WriteOutcome, write: AlertWrite, target: AlertWriteTarget, origin: WriteOrigin,
                      elapsed: Duration) {
    if case .alreadyInFlight = outcome { return }
    let name = Self.outcomeName(outcome)
    let at = deps.wallNow()
    let last = LastWriteRecord(server: target.server, kind: write.kind, origin: origin, outcome: name, at: at,
                               elapsed: elapsed)
    lastWrite = last
    lastWriteByServer[target.server] = last
    lastRecord = GlanceWriteRecord(server: GlanceServerKey(target.server), fingerprint: target.fingerprint,
                                   kind: write.kind, origin: origin, outcome: outcome, at: at)
    let (seconds, attoseconds) = elapsed.components
    let ms = seconds * 1000 + attoseconds / 1_000_000_000_000_000
    Self.log.notice(
      "glance.write.outcome kind=\(write.kind.rawValue, privacy: .public) origin=\(origin.rawValue, privacy: .public) outcome=\(name, privacy: .public) ms=\(ms, privacy: .public)")
  }

  /// A stable, value-free outcome name for records and logs.
  static func outcomeName(_ outcome: WriteOutcome) -> String {
    switch outcome {
    case .applied: "applied"
    case .alreadyInFlight: "alreadyInFlight"
    case .timedOut: "timedOut"
    case .unreachable: "unreachable"
    case .refused(.server(let reason)): "refused.\(reason.rawValue)"
    case .refused(.crossOrigin): "refused.crossOrigin"
    case .refused(.proxy): "refused.proxy"
    case .notPermitted(.noDevice): "notPermitted.noDevice"
    case .notPermitted(.pushOff): "notPermitted.pushOff"
    case .notPermitted(.notPushServer): "notPermitted.notPushServer"
    case .notPermitted(.unavailable): "notPermitted.unavailable"
    case .failed(.alertNotFiring): "failed.alertNotFiring"
    case .failed(.silenceGone): "failed.silenceGone"
    case .failed(.conflict): "failed.conflict"
    case .failed(.invalidRequest): "failed.invalidRequest"
    case .failed(.handler): "failed.handler"
    case .failed(.upstreamTimeout): "failed.upstreamTimeout"
    case .failed(.server): "failed.server"
    case .invalid(let rule): "invalid.\(rule)"
    }
  }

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
  private static let log = Logger.pulse(.glance)
  /// Extra time after the write deadline for the re-read: 4 s + 0.5 s, inside the 5 s write budget.
  static let reReadGrace: Duration = .milliseconds(500)
  /// `attemptedWrites` bound.
  static let attemptedWritesLimit = 32
  /// Pending-retry lifetime (the server's in-memory idempotency window).
  static let pendingRetryLifetime: Duration = .seconds(24 * 3600)
}
