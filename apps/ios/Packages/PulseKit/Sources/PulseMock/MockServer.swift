import Foundation
import Network
import OSLog
import PulseKit
import Synchronization

/// A minimal HTTP/1.1 Pulse server on `127.0.0.1` that serves `contract/` fixtures.
///
/// Concurrency: `Sendable` final class. Mutable state is in a `Mutex`; network callbacks run on one private serial
/// queue. Every member is safe to call from any isolation domain, including `@MainActor` XCTest methods. A lock is
/// never held across a Network.framework call or a `send`.
///
/// ```swift
/// let mock = try await MockServer.start()                      // OS-chosen port, condition .normal
/// app.launchArguments = ["-PulseResetState", "-PulseDebugMockServer", mock.baseURL.absoluteString]
/// app.launch()
/// mock.condition = .silent                                     // fire-and-forget
/// try await mock.apply(.unreachable)                           // returns once the listener is down
/// let tick = mock.emitTick(changing: [.overview])
/// await mock.stop()
/// ```
public final class MockServer: Sendable {
  /// The catalog the fixtures were loaded from (its `source` is printed by `pulse-mock`).
  public let catalog: FixtureCatalog
  let configuration: Configuration
  let fixtures: MockFixtureSet
  let playback: SSEPlayback
  let queue = DispatchQueue(label: "PulseMock.server")
  let state: Mutex<ServerState>
  let logger = Logger(subsystem: "PulseMock", category: "server")

  private init(
    catalog: FixtureCatalog, configuration: Configuration, fixtures: MockFixtureSet, playback: SSEPlayback,
    condition: MockCondition
  ) {
    self.catalog = catalog
    self.configuration = configuration
    self.fixtures = fixtures
    self.playback = playback
    let initial = playback.initialTick
    var initialState = ServerState(
      condition: condition, ticks: TickState(current: initial, emitted: 0, template: initial.data))
    initialState.push = PushSwitches(capability: configuration.pushCapability, revoked: configuration.deviceRevoked)
    initialState.writes = WriteSwitches(mode: configuration.writes, latency: configuration.writeLatency)
    self.state = Mutex(initialState)
  }

  /// Starts a server and waits until it accepts connections.
  /// - Parameters:
  ///   - contractRoot: The `contract/` directory; `nil` uses `FixtureCatalog.locate()`.
  ///   - port: A fixed port; `nil` (or 0) lets the OS choose. The chosen port is kept for the server's lifetime,
  ///     including restarts after `.unreachable`.
  ///   - condition: The initial condition.
  ///   - configuration: Timing and playback knobs.
  /// - Throws: `.fixtures(_)` when a required fixture is missing (checked before binding);
  ///   `.unknownScenario` when `configuration.scenarios` names a scenario the index does not list (before binding);
  ///   `.bindFailed` when the port cannot be bound or the listener is not ready within `configuration.readyTimeout`.
  public static func start(
    contractRoot: URL? = nil,
    port: UInt16? = nil,
    condition: MockCondition = .normal,
    configuration: Configuration = .init()
  ) async throws(MockServerError) -> MockServer {
    let catalog: FixtureCatalog
    let fixtures: MockFixtureSet
    let playback: SSEPlayback
    do throws(FixtureCatalogError) {
      if let contractRoot {
        catalog = try FixtureCatalog(root: contractRoot)
      } else {
        catalog = try FixtureCatalog.locate()
      }
      fixtures = try MockFixtureSet.load(from: catalog, transcriptScenario: configuration.transcriptScenario)
      playback = try SSEPlayback(transcript: fixtures.transcript, retryOverride: configuration.retryMillisecondsOverride)
    } catch {
      throw .fixtures(error)
    }
    let server = MockServer(
      catalog: catalog, configuration: configuration, fixtures: fixtures, playback: playback, condition: condition)
    // Configured scenarios apply before binding and emit no tick: no app is connected yet.
    for (operation, scenario) in configuration.scenarios.sorted(by: { $0.key.description < $1.key.description }) {
      try server.storeSelection(scenario: scenario, for: operation)
    }
    let (listener, bound) = try await server.bind(port: port ?? 0)
    server.state.withLock { s in
      s.port = bound
      s.listener = listener
    }
    server.startHeartbeats()
    server.logger.info("listening on 127.0.0.1:\(bound, privacy: .public)")
    if condition.effective != .normal || condition.endsOpenStreams {
      // An initial `.unreachable` still binds once, so the port is fixed; the transition then stops the listener.
      _ = await server.enqueueTransition(to: condition).value
    }
    return server
  }

  /// `http://127.0.0.1:<port>`, no trailing slash. Stable for the server's lifetime.
  public var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

  /// The bound port.
  public var port: UInt16 { state.withLock { $0.port } }

  /// The current condition. Setting it is synchronous and non-blocking; listener and stream effects run on the
  /// server queue shortly after. Reading after `.displaceStream` returns `.normal` once the displacement has run.
  /// A rebind failure while leaving `.unreachable` is logged and recorded in `lastError`; use `apply(_:)` to observe it.
  public var condition: MockCondition {
    get { state.withLock { $0.condition } }
    set { _ = enqueueTransition(to: newValue) }
  }

  /// Sets the condition and returns once its effects have completed (listener stopped or rebound, streams closed).
  /// - Throws: `.rebindFailed` when the listener cannot be rebound on `port`; `.stopped` after `stop()`.
  public func apply(_ condition: MockCondition) async throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    if let failure = await enqueueTransition(to: condition).value { throw failure }
  }

  /// Publishes a new tick with fresh identities and writes it to every stream that is currently emitting.
  /// - Parameter views: Identity keys to change; `nil` changes every key in the tick (including unmodelled ones).
  /// - Returns: The new current tick. It becomes the tick served on the next connect, whatever the condition.
  @discardableResult
  public func emitTick(changing views: Set<ViewKind>? = nil) -> MockTick {
    let (tick, targets) = state.withLock { s -> (MockTick, [MockConnection]) in
      let next = SSEPlayback.next(after: s.ticks.current, template: s.ticks.template, changing: views)
      s.ticks.current = next
      s.ticks.emitted += 1
      return (next, s.condition.emitsTicks && !s.stopped ? Array(s.streams.values) : [])
    }
    if !targets.isEmpty {
      let chunk = SSEPlayback.chunk(SSEPlayback.block(for: tick))
      queue.async { [weak self] in
        for connection in targets { self?.write(chunk, to: connection) }
      }
    }
    return tick
  }

  /// The tick a new stream connection would receive as "current".
  public var currentTick: MockTick { state.withLock { $0.ticks.current } }

  /// Every request received, oldest first (capped at `configuration.requestLogLimit`, oldest dropped).
  public var requests: [MockRequestRecord] { state.withLock { $0.requests } }

  /// Clears `requests`.
  public func clearRequests() { state.withLock { $0.requests.removeAll() } }

  /// Number of SSE connections currently open.
  public var openStreamCount: Int { state.withLock { $0.streams.count } }

  /// The last asynchronous failure (a rebind failure from the `condition` setter), or `nil`.
  public var lastError: MockServerError? { state.withLock { $0.lastError } }

  /// Stops the listener and closes every connection. Idempotent. After `stop()`, `apply` throws `.stopped`.
  public func stop() async {
    let taken = state.withLock { s -> (NWListener?, [MockConnection])? in
      guard !s.stopped else { return nil }
      s.stopped = true
      s.heartbeat?.cancel()
      s.heartbeat = nil
      return s.takeNetwork()
    }
    guard let (listener, connections) = taken else { return }
    await onQueue {
      for connection in connections { connection.nw.cancel() }
    }
    if let listener { await cancel(listener) }
    logger.info("stopped")
  }

  deinit {
    let (listener, connections) = state.withLock { s -> (NWListener?, [MockConnection]) in
      s.stopped = true
      s.heartbeat?.cancel()
      s.heartbeat = nil
      return s.takeNetwork()
    }
    listener?.cancel()
    for connection in connections { connection.nw.cancel() }
  }
}

// MARK: - Configuration

extension MockServer {
  /// Knobs with contract-faithful defaults. Tests shorten timings; nothing else changes behaviour.
  public struct Configuration: Sendable, Hashable {
    /// Interval between `: heartbeat` comments. Default 5 s (the contract's heartbeat interval).
    public var heartbeatInterval: Duration
    /// When set, replaces the transcript's `retry:` value (milliseconds). Default `nil` (the transcript's 10000).
    /// Lets PulseKit reconnect tests run with a short floor.
    public var retryMillisecondsOverride: Int?
    /// The `stream` fixture played on first connect. Default `stream-typical`.
    public var transcriptScenario: String
    /// How long `start` / a rebind waits for the listener to become ready. Default 5 s.
    public var readyTimeout: Duration
    /// Maximum request-head size before `431`. Default 16 384 bytes.
    public var maxHeaderBytes: Int
    /// Maximum entries kept in `requests`. Default 1 000.
    public var requestLogLimit: Int
    /// Serve the developer control route `POST /__mock/writes` (`MockWritesControl`): it sets write availability
    /// (`available`, `denied` with a `DeviceWriteDenialCode`, `omit-device`) and mutation latency, answering 204, or
    /// `400 {"error":"invalid-control"}` for an invalid body. Turned on by `pulse-mock --control` or by a UI test
    /// that starts the in-process mock with it. Default `false`: every `/__mock/*` path answers 404 like any unknown
    /// route. Never part of the contract.
    public var controlRoutes: Bool
    /// Scenarios applied by `start` before the listener binds (`pulse-mock --scenario`). Default empty.
    public var scenarios: [MockOperation: String]
    /// Serve the push capability from the start. Default `false` (every push route answers 405).
    public var pushCapability: Bool
    /// Start with the revoke switch on (`PUT` and `DELETE /api/push/device` answer 401). Default `false`.
    public var deviceRevoked: Bool
    /// How long a `timeout` push selection holds before closing with no response. Default
    /// `Timing.pushWriteTimeout + 5 s`, so the client's own timeout always fires first.
    public var pushHold: Duration
    /// The largest request body accepted; a larger `Content-Length` answers 413 and closes. Default 17 408: above
    /// `MutationLimits.bodyBytes`, so an oversized mutation body reaches the mutation route's own 413.
    public var maxBodyBytes: Int
    /// The write mode in force from the start. Default `.unsupported` (mutation routes answer 404).
    public var writes: MockWriteMode
    /// Delay added before every mutation response. Default zero.
    public var writeLatency: Duration

    /// The default `pushHold`.
    public static let defaultPushHold: Duration = Timing.pushWriteTimeout + .seconds(5)

    public init(
      heartbeatInterval: Duration = .seconds(5),
      retryMillisecondsOverride: Int? = nil,
      transcriptScenario: String = "stream-typical",
      readyTimeout: Duration = .seconds(5),
      maxHeaderBytes: Int = 16_384,
      requestLogLimit: Int = 1_000,
      controlRoutes: Bool = false,
      scenarios: [MockOperation: String] = [:],
      pushCapability: Bool = false,
      deviceRevoked: Bool = false,
      pushHold: Duration = Configuration.defaultPushHold,
      maxBodyBytes: Int = 17_408,
      writes: MockWriteMode = .unsupported,
      writeLatency: Duration = .zero
    ) {
      self.heartbeatInterval = heartbeatInterval
      self.retryMillisecondsOverride = retryMillisecondsOverride
      self.transcriptScenario = transcriptScenario
      self.readyTimeout = readyTimeout
      self.maxHeaderBytes = maxHeaderBytes
      self.requestLogLimit = requestLogLimit
      self.controlRoutes = controlRoutes
      self.scenarios = scenarios
      self.pushCapability = pushCapability
      self.deviceRevoked = deviceRevoked
      self.pushHold = pushHold
      self.maxBodyBytes = maxBodyBytes
      self.writes = writes
      self.writeLatency = writeLatency
    }
  }
}

// MARK: - Supporting public types

/// A tick the mock has published.
public struct MockTick: Sendable, Hashable {
  /// The SSE `id`, `<generation>:<seq>`; the generation is the transcript's.
  public let id: String
  /// `seq` parsed from `id`.
  public let seq: Int
  /// Every identity key (`alerts`, `engine`, `estate`, `overview`, `timeline`, …) and its value.
  public let identities: [String: String]
  /// The single-line JSON `data` written on the wire.
  public let data: Data
}

/// One request as the mock saw it. Header names are lower-cased; the first value of a repeated header is kept.
/// Secrets are redacted when the record is made, so no raw credential, pairing token or APNs token is ever stored.
public struct MockRequestRecord: Sendable, Hashable {
  /// The HTTP method as received (for example `GET`).
  public let method: String
  /// Raw request-target, still percent-encoded (e.g. `/api/history/checks/a%2Fb?range=24h`).
  public let target: String
  /// The matched operation, or `nil` for an unrouted path.
  public let operation: ContractOperation?
  /// Request headers keyed by lower-cased name, first value of a repeated header only. `authorization`,
  /// `proxy-authorization`, `cookie` and `x-pulse-device` are replaced by `"<redacted>"` before the record is made.
  public let headers: [String: String]
  /// The status sent (`200` for an SSE stream); `0` when the request was held with no response (`timeout`).
  public let status: Int
  /// Monotonic receive time (lets tests measure reconnect gaps).
  public let receivedAt: ContinuousClock.Instant
  /// What the `Authorization` header looked like, without its value.
  public let authorization: MockAuthorizationSummary
  /// What the `X-Pulse-Device` header looked like, without its value. `scheme` is always `nil` (the field is the bare
  /// credential).
  public let deviceHeader: MockAuthorizationSummary
  /// The request body with secret members redacted, or `nil` when the request had no body. `token` becomes
  /// `"<redacted>"`; `apnsToken` and `activityToken` become `"…"` followed by their last 6 characters. A body that is not a JSON object is
  /// recorded as `"<non-json N bytes>"`, never verbatim.
  public let redactedBody: Data?
}

/// Non-secret facts about the `Authorization` header, enough to assert "exactly once, bearer, the issued credential".
public struct MockAuthorizationSummary: Sendable, Hashable, CustomStringConvertible {
  /// How many `Authorization` fields the request carried.
  public let count: Int
  /// The scheme word of the first field (for example `"Bearer"`), or `nil`.
  public let scheme: String?
  /// The first field's credential is 43 base64url characters.
  public let wellFormed: Bool
  /// The first field's credential equals the credential the `redeemed` fixture issues, compared at record time.
  public let matchesIssuedCredential: Bool

  /// `"count=1 scheme=Bearer wellFormed=true matchesIssued=true"`; never the value.
  public var description: String {
    "count=\(count) scheme=\(scheme ?? "none") wellFormed=\(wellFormed) matchesIssued=\(matchesIssuedCredential)"
  }

  /// Summarises the `Authorization` field values of one request. Only booleans and the scheme word survive.
  init(values: [String], issuedCredential: String?) {
    count = values.count
    guard let first = values.first else {
      scheme = nil
      wellFormed = false
      matchesIssuedCredential = false
      return
    }
    let parts = first.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
    let word = parts.first.map(String.init) ?? ""
    scheme = word.isEmpty ? nil : word
    let credential = parts.count == 2 ? parts[1] : Substring()
    wellFormed = PushRouter.isCredential(credential)
    matchesIssuedCredential = issuedCredential.map { credential == Substring($0) } ?? false
  }

  /// Summarises the `X-Pulse-Device` field values of one request: the field is the bare credential, so `scheme` is
  /// always `nil`.
  init(deviceValues values: [String], issuedCredential: String?) {
    count = values.count
    scheme = nil
    let credential = values.first.map { Substring($0) } ?? Substring()
    wellFormed = values.first != nil && PushRouter.isCredential(credential)
    matchesIssuedCredential = values.first != nil && issuedCredential.map { credential == Substring($0) } ?? false
  }
}

/// Redaction applied when a request is recorded.
enum MockRedaction {
  /// The replacement for a secret value.
  static let placeholder = "<redacted>"
  /// Header names whose values are never stored.
  static let secretHeaders: Set<String> = ["authorization", "proxy-authorization", "cookie", "x-pulse-device"]
  /// How many trailing characters of an APNs or activity token are kept (the server's `tokenSuffix` convention).
  static let apnsSuffixLength = 6
  /// Body members kept only as `"…"` and their last `apnsSuffixLength` characters.
  static let suffixedTokens = ["apnsToken", "activityToken"]

  /// Lower-cased first values with the secret headers replaced.
  static func headers(_ headers: HTTPHeaders) -> [String: String] {
    var result = headers.lowercasedFirstValues
    for name in secretHeaders where result[name] != nil { result[name] = placeholder }
    return result
  }

  /// The body with `token`, `apnsToken` and `activityToken` redacted, `nil` when empty, or a size marker for a
  /// non-object body.
  static func body(_ body: Data) -> Data? {
    guard !body.isEmpty else { return nil }
    guard var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
      return Data("<non-json \(body.count) bytes>".utf8)
    }
    if object["token"] != nil { object["token"] = placeholder }
    for name in suffixedTokens {
      guard let value = object[name] else { continue }
      if let text = value as? String {
        object[name] = "\u{2026}" + String(text.suffix(apnsSuffixLength))
      } else {
        object[name] = placeholder
      }
    }
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    else { return Data("<non-json \(body.count) bytes>".utf8) }
    return data
  }
}

/// Errors from starting or driving a `MockServer`. `description` is the test-failure message.
public enum MockServerError: Error, Sendable, Hashable, CustomStringConvertible {
  /// A required fixture could not be located or read.
  case fixtures(FixtureCatalogError)
  /// The listener failed or was not ready in time; `port` is `nil` for an OS-chosen port.
  case bindFailed(port: UInt16?, reason: String)
  /// Leaving `.unreachable`, the listener could not be rebound on the same port.
  case rebindFailed(port: UInt16, reason: String)
  /// The server was stopped.
  case stopped
  /// Remote control only: the control request failed.
  case control(String)
  /// `scenario` has no `response` or `error` fixture for `operation` in `contract/index.json`, or a scoped query id
  /// is unknown. `operation` is `MockOperation.description`.
  case unknownScenario(operation: String, scenario: String)

  public var description: String {
    switch self {
    case .fixtures(let error): "PulseMock could not load its fixtures: \(error.description)"
    case .bindFailed(nil, let reason): "PulseMock could not listen on 127.0.0.1 (OS-chosen port): \(reason)."
    case .bindFailed(let port?, let reason):
      "PulseMock could not listen on 127.0.0.1:\(port): \(reason). Is another process using the port? "
        + "Pass --port 0 to let the OS choose."
    case .rebindFailed(let port, let reason):
      "PulseMock could not restart on 127.0.0.1:\(port) after .unreachable: \(reason)."
    case .stopped: "PulseMock was stopped."
    case .control(let message): "pulse-mock control request failed: \(message)."
    case .unknownScenario(let operation, let scenario):
      "contract/index.json has no response or error fixture '\(scenario)' for \(operation). Pick a scenario listed for "
        + "that operation in contract/index.json."
        + (scenario == "unreachable" && (MockOperation(argument: operation)?.isPush ?? false)
          ? " Use apply(.unreachable): the whole mock stops listening." : "")
    }
  }
}

/// Something that can drive a mock: the in-process `MockServer`, or a remote `pulse-mock` process. UI-test helpers
/// program against this, so swapping the mock's host is local to the harness.
public protocol MockControlling: Sendable {
  var baseURL: URL { get }
  func apply(_ condition: MockCondition) async throws(MockServerError)
  func emitTick(changing views: Set<ViewKind>?) async throws(MockServerError) -> MockTick
  func recordedRequests() async throws(MockServerError) -> [MockRequestRecord]
  /// Serves `scenario` from `index.json` for `operation` (status, body and, for `error-history-overloaded`, a
  /// `Retry-After: 1` header). Clears any body override for it. Bumps the view's identity for current views.
  func select(scenario: String, for operation: MockOperation) async throws(MockServerError)
  /// Serves `body` (200, JSON) for `operation` and bumps its identity and ETag; `nil` clears the override.
  func overrideBody(_ body: Data?, for operation: MockOperation) async throws(MockServerError)
  /// Turns the push capability on or off: the session's `contract.capabilities` and the 405 on every push route.
  /// Takes effect for the next request. Emits no tick.
  /// - Throws: `.stopped` after `stop()`.
  func setPushCapability(_ enabled: Bool) async throws(MockServerError)
  /// Turns the revoke switch on or off: `PUT` and `DELETE /api/push/device` answer 401 while on. Turning it on
  /// clears the followed fingerprints.
  /// - Throws: `.stopped` after `stop()`.
  func setDeviceRevoked(_ revoked: Bool) async throws(MockServerError)
  /// Sets the write mode. Takes effect for the next request; emits no tick; clears nothing.
  /// - Throws: `.stopped` after `stop()`.
  func setWrites(_ mode: MockWriteMode) async throws(MockServerError)
  /// Delays every mutation response by `latency` (`.zero` turns it off).
  /// - Throws: `.stopped` after `stop()`.
  func setWriteLatency(_ latency: Duration) async throws(MockServerError)
  /// While `true`, the session response omits its `device` block even when `X-Pulse-Device` was sent (the client
  /// then reports `credentialNotReceived`). Takes effect for the next request; emits no tick.
  /// - Throws: `.stopped` after `stop()`.
  func setDeviceBlockOmitted(_ omitted: Bool) async throws(MockServerError)
  /// Applied (non-replayed, succeeded) writes, oldest first. No credential, key or body text.
  /// - Throws: `.stopped` after `stop()`.
  func recordedWrites() async throws(MockServerError) -> [MockWriteRecord]
  /// The followed fingerprints, oldest first.
  /// - Throws: `.stopped` after `stop()`.
  func followedFingerprints() async throws(MockServerError) -> [String]
}

extension MockControlling {
  /// Writes available (`nil`) or denied as `denial` describes: `setWrites(denial.map(MockWriteMode.denied) ??
  /// .available)`.
  /// - Throws: `.stopped` after `stop()`.
  public func setWriteDenial(_ denial: MockWriteDenial?) async throws(MockServerError) {
    try await setWrites(denial.map(MockWriteMode.denied) ?? .available)
  }
}

extension MockServer: MockControlling {
  /// `requests`.
  public func recordedRequests() async throws(MockServerError) -> [MockRequestRecord] { requests }

  /// Serves `scenario` from `contract/index.json` for `operation`: its status and body, plus `Retry-After: 1` for
  /// `error-history-overloaded`. Clears any override for the same key. For a current view, bumps that view's identity
  /// (an `emitTick(changing: [view])`), so a connected app refetches. `typical` restores the default.
  ///
  /// Thread-safety: the fixture is read outside the lock (file I/O), then stored under `state` in one `withLock`,
  /// then the tick is emitted (`emitTick` takes the lock itself). Concurrent calls for one key: the last `withLock`
  /// wins. A request served between the store and the tick already gets the new body; the tick only makes the app ask.
  ///
  /// - Throws: `.stopped` after `stop()`; `.unknownScenario` when the scenario has no `response`/`error` entry for the
  ///   operation, or a scoped query is unknown; `.fixtures(_)` for an ambiguous entry or an unreadable file.
  public func select(scenario: String, for operation: MockOperation) async throws(MockServerError) {
    try storeSelection(scenario: scenario, for: operation)
    if let view = operation.view { emitTick(changing: [view]) }
  }

  /// Serves `body` (status 200, `application/json`) for `operation` until cleared; `nil` clears the override. For a
  /// current view, bumps the view's identity (`emitTick(changing: [view])`); the ETag changes because it hashes the
  /// body and the identity. The body is not validated, so a test may serve malformed JSON on purpose. Clearing
  /// restores the selection for the key, if any, else the typical body, and also bumps the identity.
  ///
  /// - Throws: `.stopped` after `stop()`; `.unknownScenario` for an unknown scoped query id. No file I/O happens.
  public func overrideBody(_ body: Data?, for operation: MockOperation) async throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    try operation.validate(scenario: "override")
    state.withLock { $0.overrides[operation] = body }
    if let view = operation.view { emitTick(changing: [view]) }
  }

  /// Turns the push capability on or off. One locked write; emits no tick (the session is not a view).
  /// - Throws: `.stopped` after `stop()`.
  public func setPushCapability(_ enabled: Bool) async throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    state.withLock { $0.push.capability = enabled }
  }

  /// Turns the revoke switch on or off. One locked write; emits no tick. Turning it on clears the followed
  /// fingerprints (the server deletes a revoked device's follows). A later 201 redeem turns it off again.
  /// - Throws: `.stopped` after `stop()`.
  public func setDeviceRevoked(_ revoked: Bool) async throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    state.withLock { s in
      s.push.revoked = revoked
      if revoked { s.writes.follows.removeAll() }
    }
  }

  /// Sets the write mode. One locked write; emits no tick; the idempotency store, follows and records are kept. Clears
  /// a session denial set by the `/__mock/writes` control route.
  /// - Throws: `.stopped` after `stop()`.
  public func setWrites(_ mode: MockWriteMode) async throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    state.withLock { s in
      s.writes.mode = mode
      s.writes.sessionDenial = nil
    }
  }

  /// Omits (or restores) the session's `device` block. One locked write; emits no tick.
  /// - Throws: `.stopped` after `stop()`.
  public func setDeviceBlockOmitted(_ omitted: Bool) async throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    state.withLock { $0.writes.deviceBlockOmitted = omitted }
  }

  /// Sets the delay added before every mutation response. One locked write.
  /// - Throws: `.stopped` after `stop()`.
  public func setWriteLatency(_ latency: Duration) async throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    state.withLock { $0.writes.latency = latency }
  }

  /// Applied (non-replayed, 2xx) writes, oldest first. One locked read.
  /// - Throws: `.stopped` after `stop()`.
  public func recordedWrites() async throws(MockServerError) -> [MockWriteRecord] {
    try state.withLock { s throws(MockServerError) in
      if s.stopped { throw .stopped }
      return s.writes.applied
    }
  }

  /// The followed fingerprints, oldest first. One locked read.
  /// - Throws: `.stopped` after `stop()`.
  public func followedFingerprints() async throws(MockServerError) -> [String] {
    try state.withLock { s throws(MockServerError) in
      if s.stopped { throw .stopped }
      return s.writes.follows
    }
  }

  /// The current push capability switch (printed by the `pulse-mock` `status` command).
  var pushCapability: Bool { state.withLock { $0.push.capability } }

  /// The current revoke switch (printed by the `pulse-mock` `status` command).
  var deviceRevoked: Bool { state.withLock { $0.push.revoked } }

  /// The current write mode (printed by the `pulse-mock` `status` command).
  var writeMode: MockWriteMode { state.withLock { $0.writes.mode } }

  /// The current write latency (printed by the `pulse-mock` `status` command).
  var writeLatency: Duration { state.withLock { $0.writes.latency } }

  /// Steps 1–4 of `select`: validate, load the fixture outside the lock, store it under the lock. Emits no tick.
  func storeSelection(scenario: String, for operation: MockOperation) throws(MockServerError) {
    if state.withLock({ $0.stopped }) { throw .stopped }
    try operation.validate(scenario: scenario)
    if scenario == "typical" {
      state.withLock { s in
        s.selections[operation] = nil
        s.overrides[operation] = nil
      }
      return
    }
    var lookup = operation.contractOperation
    if operation.isPush || operation.isMutation {
      if let synth = PushScenario(rawValue: scenario), synth.applies(to: operation) {
        let body = fixtures.push.synthesized(synth, for: operation)
        state.withLock { s in
          s.selections[operation] = ServerState.SelectedBody(scenario: scenario, body: body)
          s.overrides[operation] = nil
        }
        return
      }
      // deviceRemove borrows the PUT error fixtures of the same name (no DELETE fixture exists).
      if operation == .deviceRemove {
        guard PushScenario.borrowedByRemove.contains(scenario) else {
          throw .unknownScenario(operation: operation.description, scenario: scenario)
        }
        lookup = ContractOperation.deviceRegister.rawValue
      }
    }
    let entries: [FixtureEntry]
    do throws(FixtureCatalogError) { entries = try catalog.entries() } catch { throw .fixtures(error) }
    let matches = entries.filter { entry in
      entry.operation == lookup && entry.scenario == scenario
        && (entry.kind == .known(.response) || entry.kind == .known(.error))
    }
    guard let entry = matches.first else {
      throw .unknownScenario(operation: operation.description, scenario: scenario)
    }
    guard matches.count == 1 else {
      throw .fixtures(.ambiguousEntry(
        operation: lookup, kind: entry.kind.rawValue, scenario: scenario))
    }
    let data: Data
    do throws(FixtureCatalogError) { data = try catalog.data(for: entry) } catch { throw .fixtures(error) }
    let selected = ServerState.SelectedBody(
      scenario: scenario, body: MockFixtureSet.Body(status: entry.status ?? 200, data: data))
    state.withLock { s in
      s.selections[operation] = selected
      s.overrides[operation] = nil
    }
  }
}

// MARK: - State

/// All mutable server state. Guarded by `MockServer.state`.
struct ServerState {
  var condition: MockCondition
  /// `nil` while `.unreachable` or stopped.
  var listener: NWListener?
  /// Fixed after the first bind.
  var port: UInt16 = 0
  var connections: [ObjectIdentifier: MockConnection] = [:]
  /// The subset of `connections` that are SSE streams.
  var streams: [ObjectIdentifier: MockConnection] = [:]
  var ticks: TickState
  var requests: [MockRequestRecord] = []
  var lastError: MockServerError?
  var stopped = false
  /// The server-wide heartbeat timer.
  var heartbeat: (any DispatchSourceTimer)?
  /// The last queued condition transition; transitions run strictly one after another.
  var transition: Task<MockServerError?, Never>?
  /// Whether `.incompatible(.compatible)` has been logged.
  var loggedCompatible = false

  /// A selected fixture.
  struct SelectedBody: Sendable, Hashable {
    let scenario: String
    let body: MockFixtureSet.Body
  }
  /// `select(scenario:for:)` results. `typical` is never stored (selecting it removes the key).
  var selections: [MockOperation: SelectedBody] = [:]
  /// `overrideBody(_:for:)` bodies, served 200 JSON.
  var overrides: [MockOperation: Data] = [:]
  /// The push capability and revoke switches.
  var push = PushSwitches(capability: false, revoked: false)
  /// The write mode, latency, idempotency store, follows and sequence.
  var writes = WriteSwitches()

  /// Removes and returns the listener and every connection.
  mutating func takeNetwork() -> (NWListener?, [MockConnection]) {
    let taken = (listener, Array(connections.values))
    listener = nil
    connections = [:]
    streams = [:]
    return taken
  }
}

/// The current tick and how many ticks have been emitted since start.
struct TickState: Sendable, Hashable {
  var current: MockTick
  var emitted: Int
  /// The transcript's last tick `data`, re-parsed on each emit.
  var template: Data
}

/// One accepted connection.
final class MockConnection: Sendable {
  struct State {
    var parser: HTTPParser
    /// Set once the connection answers with an SSE stream; no further request is read.
    var isStream = false
    /// Set once a `Connection: close` or error response is queued.
    var closing = false
  }

  let nw: NWConnection
  let state: Mutex<State>
  var id: ObjectIdentifier { ObjectIdentifier(self) }

  init(_ connection: NWConnection, maxHeaderBytes: Int, maxBodyBytes: Int) {
    self.nw = connection
    self.state = Mutex(State(parser: HTTPParser(maxHeaderBytes: maxHeaderBytes, maxBodyBytes: maxBodyBytes)))
  }
}

/// Resumes a continuation exactly once.
final class OnceFlag: Sendable {
  private let fired = Mutex(false)
  /// `true` for the first caller only.
  func claim() -> Bool {
    fired.withLock { fired in
      defer { fired = true }
      return !fired
    }
  }
}

// MARK: - Listener lifecycle

extension MockServer {
  /// Creates and starts a listener bound to 127.0.0.1:`port` (0 = OS-chosen). Resolves once `.ready` or fails.
  func bind(port: UInt16) async throws(MockServerError) -> (NWListener, UInt16) {
    let requested: UInt16? = port == 0 ? nil : port
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(
      host: "127.0.0.1", port: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!)
    parameters.allowLocalEndpointReuse = true
    let listener: NWListener
    do { listener = try NWListener(using: parameters) } catch {
      throw .bindFailed(port: requested, reason: String(describing: error))
    }
    listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }

    let timeout = configuration.readyTimeout
    let result: Result<UInt16, MockServerError> = await withCheckedContinuation { continuation in
      let once = OnceFlag()
      let finish: @Sendable (Result<UInt16, MockServerError>) -> Void = { result in
        if once.claim() { continuation.resume(returning: result) }
      }
      listener.stateUpdateHandler = { [weak listener] newState in
        switch newState {
        case .ready:
          if let bound = listener?.port?.rawValue {
            finish(.success(bound))
          } else {
            finish(.failure(.bindFailed(port: requested, reason: "no port after ready")))
          }
        case .failed(let error), .waiting(let error):
          listener?.cancel()
          finish(.failure(.bindFailed(port: requested, reason: String(describing: error))))
        case .cancelled:
          finish(.failure(.bindFailed(port: requested, reason: "cancelled")))
        default:
          break
        }
      }
      queue.asyncAfter(deadline: .now() + timeout.intervalSeconds) { [weak listener] in
        guard once.claim() else { return }
        listener?.cancel()
        continuation.resume(returning: .failure(.bindFailed(
          port: requested, reason: "not ready within \(timeout.components.seconds) s")))
      }
      listener.start(queue: queue)
    }
    return (listener, try result.get())
  }

  /// Queues a condition change behind any earlier one and returns the task that performs its effects.
  @discardableResult
  func enqueueTransition(to condition: MockCondition) -> Task<MockServerError?, Never> {
    state.withLock { s in
      s.condition = condition
      if condition == .incompatible(.compatible), !s.loggedCompatible {
        s.loggedCompatible = true
        logger.info("condition incompatible(compatible) is served as normal")
      }
      let previous = s.transition
      let task = Task { [self] in
        _ = await previous?.value
        return await self.performTransition(to: condition)
      }
      s.transition = task
      return task
    }
  }

  /// Applies a condition's listener and stream effects.
  private func performTransition(to condition: MockCondition) async -> MockServerError? {
    let (stopped, port) = state.withLock { ($0.stopped, $0.port) }
    if stopped { return .stopped }
    logger.info("condition \(condition.name, privacy: .public)")

    if condition == .unreachable {
      let (listener, connections) = state.withLock { $0.takeNetwork() }
      await onQueue {
        for connection in connections { connection.nw.cancel() }
      }
      if let listener { await cancel(listener) }
      return nil
    }

    if state.withLock({ $0.listener == nil }) {
      do {
        let (listener, _) = try await bind(port: port)
        let kept = state.withLock { s -> Bool in
          guard !s.stopped else { return false }
          s.listener = listener
          s.lastError = nil
          return true
        }
        if !kept {
          listener.cancel()
          return .stopped
        }
      } catch {
        let reason: String
        if case .bindFailed(_, let why) = error { reason = why } else { reason = error.description }
        let failure = MockServerError.rebindFailed(port: port, reason: reason)
        state.withLock { $0.lastError = failure }
        logger.error("\(failure.description, privacy: .public)")
        return failure
      }
    }

    if condition.endsOpenStreams {
      let ended = state.withLock { s -> [MockConnection] in
        let streams = Array(s.streams.values)
        s.streams = [:]
        if s.condition == .displaceStream { s.condition = .normal }
        return streams
      }
      await onQueue {
        for connection in ended { self.end(connection) }
      }
    }
    return nil
  }

  /// Cancels a listener and returns once it reports `.cancelled`, so new connects are refused from then on.
  func cancel(_ listener: NWListener) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      queue.async {
        let once = OnceFlag()
        if case .cancelled = listener.state {
          continuation.resume()
          return
        }
        listener.stateUpdateHandler = { newState in
          if case .cancelled = newState, once.claim() { continuation.resume() }
        }
        listener.cancel()
      }
    }
  }

  /// Runs `body` on the server queue and returns once it has run.
  func onQueue(_ body: @escaping @Sendable () -> Void) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      queue.async {
        body()
        continuation.resume()
      }
    }
  }

  /// Starts the server-wide heartbeat timer.
  private func startHeartbeats() {
    let timer = DispatchSource.makeTimerSource(queue: queue)
    let interval = max(configuration.heartbeatInterval.intervalSeconds, 0.001)
    timer.schedule(deadline: .now() + interval, repeating: interval)
    timer.setEventHandler { [weak self] in self?.sendHeartbeats() }
    state.withLock { s in
      if s.stopped { return }
      s.heartbeat = timer
      timer.resume()
    }
  }

  private func sendHeartbeats() {
    let targets = state.withLock { s in s.condition.sendsHeartbeats ? Array(s.streams.values) : [] }
    guard !targets.isEmpty else { return }
    let chunk = SSEPlayback.chunk(SSEPlayback.heartbeat)
    for connection in targets { write(chunk, to: connection) }
  }
}

// MARK: - Connections

extension MockServer {
  private func accept(_ nw: NWConnection) {
    let connection = MockConnection(
      nw, maxHeaderBytes: configuration.maxHeaderBytes, maxBodyBytes: configuration.maxBodyBytes)
    let accepted = state.withLock { s -> Bool in
      guard !s.stopped, s.listener != nil else { return false }
      s.connections[connection.id] = connection
      return true
    }
    guard accepted else {
      nw.cancel()
      return
    }
    nw.stateUpdateHandler = { [weak self, weak connection] newState in
      switch newState {
      case .failed, .cancelled:
        if let self, let connection { self.forget(connection) }
      default:
        break
      }
    }
    nw.start(queue: queue)
    receive(on: connection)
  }

  private func forget(_ connection: MockConnection) {
    state.withLock { s in
      s.connections[connection.id] = nil
      s.streams[connection.id] = nil
    }
  }

  private func receive(on connection: MockConnection) {
    connection.nw.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
      [weak self] data, _, isComplete, error in
      guard let self else { return }
      if let data, !data.isEmpty { self.handle(data, on: connection) }
      let (isStream, closing) = connection.state.withLock { ($0.isStream, $0.closing) }
      if error != nil {
        connection.nw.cancel()
      } else if isComplete {
        // The peer finished sending; answer what was queued, then close.
        if isStream { self.end(connection) } else if !closing { self.close(connection) }
      } else if !closing {
        // Keep reading a stream too: bytes after the request are ignored, but its end (the client closing) must
        // drop the stream at once, not at the next write.
        self.receive(on: connection)
      }
    }
  }

  /// Parses and serves every complete request in `data`, strictly in order.
  private func handle(_ data: Data, on connection: MockConnection) {
    connection.state.withLock { $0.parser.append(data) }
    while true {
      let next = connection.state.withLock { s -> Result<HTTPRequest?, HTTPParseError> in
        guard !s.isStream, !s.closing else { return .success(nil) }
        do throws(HTTPParseError) {
          return .success(try s.parser.next())
        } catch {
          s.closing = true
          return .failure(error)
        }
      }
      switch next {
      case .success(nil):
        return
      case .success(let request?):
        serve(request, on: connection)
      case .failure(let error):
        let response = HTTPResponse(status: error.status, headers: [], body: Data())
        connection.nw.send(content: response.serialized(keepAlive: false), completion: .idempotent)
        close(connection)
        return
      }
    }
  }

  private func serve(_ request: HTTPRequest, on connection: MockConnection) {
    if let outcome = MockControlRouter.outcome(for: request, enabled: configuration.controlRoutes) {
      serveControl(request, outcome: outcome, on: connection)
      return
    }
    let route = MockRouter.match(request)
    let (condition, ticks, selection, push, before) = state.withLock {
      ($0.condition, $0.ticks, MockSelection(selections: $0.selections, overrides: $0.overrides), $0.push, $0.writes)
    }
    var writes = before
    let reply = MockRouter.reply(
      to: request, route: route, condition: condition, fixtures: fixtures, playback: playback, ticks: ticks,
      selection: selection, push: push, pushHold: configuration.pushHold, writes: &writes)
    // Requests are served one at a time on `queue`, so only the router's own updates are written back; a mode or
    // latency set meanwhile is kept.
    if writes != before {
      state.withLock { s in
        s.writes.replay = writes.replay
        // A revoke while this request was served has cleared the follows; only the router's change is applied.
        if writes.follows != before.follows { s.writes.follows = writes.follows }
        s.writes.sequence = writes.sequence
        s.writes.applied.append(contentsOf: writes.applied.dropFirst(before.applied.count))
      }
    }
    // A redeemed pairing models a fresh credential: the revoke switch turns off.
    if case .success(.pairingRedeem) = route, reply.status == 201 {
      state.withLock { $0.push.revoked = false }
    }
    record(request, route: route, status: reply.status)

    switch reply {
    case .response(let response):
      send(response, keepAlive: request.keepAlive, on: connection)
    case .delayed(let response, let delay):
      let keepAlive = request.keepAlive
      if !keepAlive { connection.state.withLock { $0.closing = true } }
      queue.asyncAfter(deadline: .now() + delay.intervalSeconds) { [weak self] in
        guard let self, self.state.withLock({ $0.connections[connection.id] != nil }) else { return }
        self.send(response, keepAlive: keepAlive, on: connection)
      }
    case .stream(let prelude, _):
      connection.state.withLock { $0.isStream = true }
      let registered = state.withLock { s -> Bool in
        guard !s.stopped, s.connections[connection.id] != nil else { return false }
        s.streams[connection.id] = connection
        return true
      }
      var data = SSEPlayback.responseHead
      for block in prelude { data.append(SSEPlayback.chunk(block)) }
      write(data, to: connection)
      if !registered { end(connection) }
    case .hold(let duration):
      // Send nothing and read nothing more; close after `duration` unless the connection is already gone.
      connection.state.withLock { $0.closing = true }
      queue.asyncAfter(deadline: .now() + duration.intervalSeconds) { [weak self] in
        guard let self, self.state.withLock({ $0.connections[connection.id] != nil }) else { return }
        self.close(connection)
      }
    }
  }

  /// Answers a `/__mock/*` path. A valid `POST /__mock/writes` applies its plan in one locked write (the effect of
  /// the setter sequence `MockWritesPlan.apply` documents). Recorded with `operation == nil`.
  private func serveControl(_ request: HTTPRequest, outcome: MockControlRouter.Outcome, on connection: MockConnection) {
    let response: HTTPResponse
    switch outcome {
    case .notFound:
      let body = fixtures.apiNotFound
      response = HTTPResponse(
        status: body.status,
        headers: [("Content-Type", MockRouter.jsonContentType), ("Cache-Control", "no-store")], body: body.data)
    case .apply(let plan):
      state.withLock { plan.apply(to: &$0.writes) }
      response = MockControlRouter.response(for: outcome)
    case .methodNotAllowed, .invalid:
      response = MockControlRouter.response(for: outcome)
    }
    record(request, route: .failure(.unknownPath), status: response.status)
    send(response, keepAlive: request.keepAlive, on: connection)
  }

  /// Sends a complete response; without keep-alive, closes the connection after it.
  private func send(_ response: HTTPResponse, keepAlive: Bool, on connection: MockConnection) {
    connection.nw.send(content: response.serialized(keepAlive: keepAlive), completion: .idempotent)
    if !keepAlive {
      connection.state.withLock { $0.closing = true }
      close(connection)
    }
  }

  private func record(_ request: HTTPRequest, route: Result<MockRoute, RouteRejection>, status: Int) {
    let operation: ContractOperation?
    switch route {
    case .success(let matched): operation = matched.operation
    case .failure(let rejection): operation = rejection.operation
    }
    let entry = MockRequestRecord(
      method: request.method, target: request.target, operation: operation,
      headers: MockRedaction.headers(request.headers), status: status, receivedAt: .now,
      authorization: MockAuthorizationSummary(
        values: request.headers.values("authorization"), issuedCredential: fixtures.push.issuedCredential),
      deviceHeader: MockAuthorizationSummary(
        deviceValues: request.headers.values("x-pulse-device"), issuedCredential: fixtures.push.issuedCredential),
      redactedBody: MockRedaction.body(request.body))
    let limit = max(1, configuration.requestLogLimit)
    state.withLock { s in
      s.requests.append(entry)
      if s.requests.count > limit { s.requests.removeFirst(s.requests.count - limit) }
    }
    logger.debug("\(status, privacy: .public) \(request.method, privacy: .public) \(request.target, privacy: .public)")
  }

  /// Writes stream bytes; a failed send drops the connection.
  private func write(_ data: Data, to connection: MockConnection) {
    connection.nw.send(content: data, completion: .contentProcessed { [weak self] error in
      guard error != nil else { return }
      self?.logger.debug("stream write failed; dropping the connection")
      self?.forget(connection)
      connection.nw.cancel()
    })
  }

  /// Ends a stream cleanly: the chunked terminator, then the connection is cancelled.
  private func end(_ connection: MockConnection) {
    state.withLock { $0.streams[connection.id] = nil }
    connection.nw.send(content: SSEPlayback.terminator, completion: .idempotent)
    close(connection)
  }

  /// Cancels the connection once everything queued before this call has been sent.
  private func close(_ connection: MockConnection) {
    connection.nw.send(
      content: nil, contentContext: .finalMessage, isComplete: true,
      completion: .contentProcessed { _ in connection.nw.cancel() })
  }
}

extension Duration {
  /// The duration in (fractional) seconds, for Dispatch deadlines.
  var intervalSeconds: TimeInterval {
    let (seconds, attoseconds) = components
    return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
  }
}
