import ConnectionStore
import Foundation
import GlanceCore
import Notifications
import OSLog
import PulseKit

/// Implements `HandshakeCredentialProvider` over `DeviceIdentityProvider.credential(for:)`. Returns a credential only
/// for the push server.
///
/// Concurrency: `@MainActor` class, so `Sendable`.
@MainActor
public final class HandshakeCredentialBridge: HandshakeCredentialProvider {
  private let identity: DeviceIdentityProvider

  init(identity: DeviceIdentityProvider) {
    self.identity = identity
  }

  /// `identity.credential(for: server)`. That method already returns nil unless `server` is the push server, and it
  /// reads the Keychain on every call without caching. This bridge adds no cache and keeps no copy.
  public func credential(for server: ServerID) -> DeviceCredential? {
    identity.credential(for: server)
  }
}

/// Runs a one-shot `session()` with `X-Pulse-Device` for the push server, and records the result with
/// `ConnectionStore.recordHandshake`.
///
/// `launch`, `enabled`, `moved` and `serverRefusal` apply to the push server whether it is active or not, because the
/// store's own handshake may have run without the credential. `foreground` applies only to a non-active push server.
/// A failed one-shot is never recorded for the active server: the store owns its failure state.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class HandshakeRefresher {
  /// Why a one-shot is requested.
  public enum Trigger: String, Sendable {
    /// After Notifications start: the push server is first known in this process.
    case launch
    /// `DeviceIdentityChange.enabled`.
    case enabled
    /// `DeviceIdentityChange.moved(from:to:)` with a non-nil `to`.
    case moved
    /// Scene became active, and the push server is not the active server.
    case foreground
    /// A write was refused for a server-reported reason (`WriteDenial.refused`).
    case serverRefusal
  }

  /// Performs the session request for a saved server with the credential. The live one builds a client through
  /// `ConnectionStore.makeClient(for:)` and releases it when it returns.
  typealias SessionFetch = @MainActor (SavedServer, DeviceCredential) async -> Result<SessionPayload, PulseError>

  private static let log = Logger.pulse(.glance)

  private let store: ConnectionStore
  private let identity: DeviceIdentityProvider
  private let credentials: HandshakeCredentialBridge
  private let wallClock: @Sendable () -> Date
  private let fetch: SessionFetch
  private var changesTask: Task<Void, Never>?
  /// One in-flight one-shot per server; the token tells an old task's cleanup from a newer task's.
  private var inFlight: [ServerID: (token: UUID, task: Task<Void, Never>)] = [:]

  convenience init(store: ConnectionStore, identity: DeviceIdentityProvider, credentials: HandshakeCredentialBridge,
                   wallClock: @escaping @Sendable () -> Date) {
    self.init(store: store, identity: identity, credentials: credentials, wallClock: wallClock,
              fetch: Self.liveFetch(store: store))
  }

  /// Test seam: `fetch` replaces the network request.
  init(store: ConnectionStore, identity: DeviceIdentityProvider, credentials: HandshakeCredentialBridge,
       wallClock: @escaping @Sendable () -> Date, fetch: @escaping SessionFetch) {
    self.store = store
    self.identity = identity
    self.credentials = credentials
    self.wallClock = wallClock
    self.fetch = fetch
  }

  /// The live request: a fresh client per call, never retained.
  static func liveFetch(store: ConnectionStore) -> SessionFetch {
    { server, credential in
      let client = store.makeClient(for: server.baseURL)
      do throws(PulseError) {
        return .success(try await client.session(announcing: .current, credential: credential))
      } catch {
        return .failure(error)
      }
    }
  }

  /// Subscribes to `identity.changes()`. Idempotent.
  func start() {
    guard changesTask == nil else { return }
    let stream = identity.changes()
    changesTask = Task { [weak self] in
      for await change in stream {
        guard let self else { return }
        self.handle(change)
      }
    }
  }

  /// Requests a one-shot for the current push server. Coalesces with one in flight for that server.
  /// - Parameter refused: for `.serverRefusal`, the server whose write was refused; the one-shot runs only while it
  ///   is still the push server. `nil` means the push server.
  public func request(_ trigger: Trigger, for refused: ServerID? = nil) {
    guard let id = identity.identity?.server, let server = store.server(id) else { return }
    guard passesGate(trigger, server: server, refused: refused) else { return }
    guard inFlight[id] == nil else { return }
    guard let credential = credentials.credential(for: id) else {
      Self.log.info(
        "glance.handshake.oneshot server=\(id, privacy: .public) trigger=\(trigger.rawValue, privacy: .public) result=noCredential")
      return
    }
    let token = UUID()
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.finish(id, token: token) }
      let raw = await self.fetch(server, credential)
      guard !Task.isCancelled,
            let record = HandshakeRecord(session: raw, sentCredential: true, at: self.wallClock()) else { return }
      if case .failure = raw, id == self.store.active?.id { return }
      guard self.identity.identity?.server == id, self.store.server(id) != nil,
            !self.store.pendingRemovals.contains(id) else { return }
      await self.store.recordHandshake(record, for: id)
      let device = record.device == nil ? "absent" : "present"
      let denial = record.device?.denial ?? "none"
      Self.log.info(
        "glance.handshake.oneshot server=\(id, privacy: .public) trigger=\(trigger.rawValue, privacy: .public) outcome=\(record.outcome.rawValue, privacy: .public) device=\(device, privacy: .public) denial=\(denial, privacy: .public)")
    }
    inFlight[id] = (token, task)
  }

  /// Scene became active (from `GlanceCoordinator.sceneBecameActive()`).
  func sceneBecameActive() {
    request(.foreground)
  }

  /// Whether a one-shot is in flight for `server` (tests and diagnostics).
  func isInFlight(_ server: ServerID) -> Bool { inFlight[server] != nil }

  // MARK: Private

  private func handle(_ change: DeviceIdentityChange) {
    switch change {
    case .enabled:
      request(.enabled)
    case .moved(let from, let to):
      cancel(from)
      if to != nil { request(.moved) }
    case .revoked(let id), .turnedOff(let id), .serverRemoved(let id):
      cancel(id)
    case .statusChanged:
      break
    }
  }

  private func passesGate(_ trigger: Trigger, server: SavedServer, refused: ServerID?) -> Bool {
    switch trigger {
    case .enabled, .moved:
      return true
    case .launch:
      guard let hint = server.lastHandshake?.device else { return true }
      return isOlderThanRefreshWindow(hint.at)
    case .foreground:
      guard server.id != store.active?.id else { return false }
      guard let handshake = server.lastHandshake else { return true }
      // A failed attempt says nothing about this device's writes, however recent it is.
      return Self.didFail(handshake) || isOlderThanRefreshWindow(handshake.at)
    case .serverRefusal:
      return refused == nil || refused == server.id
    }
  }

  /// Whether the handshake got no usable answer. An incompatible server did answer.
  private static func didFail(_ handshake: HandshakeRecord) -> Bool {
    switch handshake.outcome.resolved {
    case .compatible, .serverTooOld, .clientTooOld: false
    case .unreachable, .certificateNotTrusted, .nonPulse, .serverUnhealthy, .serverStarting: true
    }
  }

  private func isOlderThanRefreshWindow(_ date: Date) -> Bool {
    let window = GlanceTiming.hintRefreshAfter.components
    let seconds = Double(window.seconds) + Double(window.attoseconds) / 1e18
    return wallClock().timeIntervalSince(date) >= seconds
  }

  /// Cancels `server`'s one-shot; its result would describe a credential that no longer exists.
  private func cancel(_ server: ServerID) {
    guard let entry = inFlight.removeValue(forKey: server) else { return }
    entry.task.cancel()
  }

  private func finish(_ server: ServerID, token: UUID) {
    if inFlight[server]?.token == token { inFlight[server] = nil }
  }

  isolated deinit {
    changesTask?.cancel()
    for entry in inFlight.values { entry.task.cancel() }
  }
}
