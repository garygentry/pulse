import Foundation
import OSLog

/// The HTTP client for one Pulse server.
///
/// Concurrency: an `actor`. Calls may run concurrently; each suspends at its network await, and actor reentrancy
/// is safe because the only mutable state (`cache`, `isInvalidated`) is read into a local snapshot before the await
/// and written after it. Every method inherits the caller's task cancellation.
///
/// Errors: every throwing method uses `throws(PulseError)`. Callers branch on cases, never on messages.
/// Each thrown error is logged exactly once, by the client, before it is thrown; callers must not log the same
/// error again as an error.
///
/// Transport: HTTPS with system trust only. `http` is admitted only under `#if DEBUG` through
/// `TransportPolicy.debug(_:)`, which only DebugSupport constructs.
public actor PulseClient {
  /// The server's normalised base URL (`AddressNormaliser.normaliseBase` output, no trailing slash).
  nonisolated public let baseURL: URL
  /// The scheme policy this client enforces on every request.
  nonisolated public let transport: TransportPolicy

  /// Client-owned unless injected.
  private let urlSession: URLSession
  /// `true` when `session` was `nil` at init.
  private let ownsSession: Bool
  /// `transport.admits(baseURL)`, computed once at init.
  private let transportAdmitted: Bool
  /// ETags and their values for the current views; in memory only.
  private var cache = ConditionalCache()
  /// Set by `invalidate()`.
  private var isInvalidated = false
  private let logger = Logger.pulse(.client)
  /// Default strategies: unknown members ignored, timestamps kept as strings, keys equal property names.
  private let decoder = JSONDecoder()

  /// Creates a client for `baseURL`.
  ///
  /// - Parameters:
  ///   - baseURL: A normalised base URL. If `transport` does not admit it, the client is created but every request
  ///     fails with `.unreachable(.noRoute)` without touching the network, and a `client.transport_refused` fault is
  ///     logged once here.
  ///   - transport: `.httpsOnly` in every Release path.
  ///   - session: **Tests only.** A session to use instead of the one built from `PulseClient.makeConfiguration()`
  ///     (for example one with a stub `URLProtocol`). Production code always passes `nil`. An injected session must
  ///     not have a session delegate that handles authentication challenges; the client never sets one.
  public init(baseURL: URL, transport: TransportPolicy = .httpsOnly, session: URLSession? = nil) {
    self.baseURL = baseURL
    self.transport = transport
    self.transportAdmitted = transport.admits(baseURL)
    if let session {
      self.urlSession = session
      self.ownsSession = false
    } else {
      self.urlSession = URLSession(configuration: PulseClient.makeConfiguration())
      self.ownsSession = true
    }
    if !transportAdmitted {
      Logger.pulse(.client).fault(
        "client.transport_refused scheme=\(baseURL.scheme ?? "", privacy: .public) host=\(baseURL.host() ?? "", privacy: .private)")
    }
  }

  deinit {
    // An owned session is invalidated so it releases its resources; in-flight tasks end as `.cancelled`.
    if ownsSession { urlSession.invalidateAndCancel() }
  }

  /// The configuration of a client-owned session. Internal: tests build stub sessions from it
  /// (adding `protocolClasses`) so stubbed and real sessions differ only in transport.
  static func makeConfiguration() -> URLSessionConfiguration { ClientSessionConfiguration.make() }

  /// `GET /api/session`: the handshake read. Sends the client announcement and uses `Timing.sessionTimeout` (8 s)
  /// so an unanswered handshake fails within 10 s.
  ///
  /// Never conditional and never cached (`private, no-store`). A 200 JSON body without a non-null `authMode` member
  /// throws `.nonPulse(.notJSON(contentType:))`, which takes precedence over the missing-`contract` rule. A
  /// Pulse-shaped body with no `contract` decodes with `contract == nil`; `Compatibility.decide` turns that into
  /// `.serverTooOld`.
  ///
  /// - Parameter requirement: The requirement to announce in `X-Pulse-Contract`. Defaults to
  ///   `ContractRequirement.current`.
  public func session(announcing requirement: ContractRequirement = .current)
    async throws(PulseError) -> SessionPayload {
    try await session(announcing: requirement, credential: nil)
  }

  /// `GET /api/session` with the device credential in `X-Pulse-Device`, so the session's `device` block reports
  /// whether this device may write. With `credential == nil` the request is exactly `session(announcing:)`'s.
  ///
  /// The server never refuses the read for a bad credential; it answers 200 with `device.recognised == false`.
  public func session(announcing requirement: ContractRequirement = .current, credential: DeviceCredential?)
    async throws(PulseError) -> SessionPayload {
    try await perform(.session(announcing: requirement, credential: credential), as: SessionPayload.self).value
  }

  /// `GET /api/overview`, conditional. Returns the cached value on 304.
  public func overview() async throws(PulseError) -> OverviewSnapshotV2 { try await overviewResponse().value }

  /// `GET /api/overview` with response metadata. `etag == nil` on a 200 is the contract's "before the first cycle"
  /// shape, which `ConnectionStore` maps to `loading(serverStarting: true)`.
  public func overviewResponse() async throws(PulseError) -> ViewResponse<OverviewSnapshotV2> {
    try await perform(.view(.overview), as: OverviewSnapshotV2.self)
  }

  /// `GET /api/alerts`, conditional.
  public func alerts() async throws(PulseError) -> AlertsPayload {
    try await perform(.view(.alerts), as: AlertsPayload.self).value
  }

  /// `GET /api/estate`, conditional.
  public func estate() async throws(PulseError) -> EstatePayload {
    try await perform(.view(.estate), as: EstatePayload.self).value
  }

  /// `GET /api/timeline`, conditional.
  public func timeline() async throws(PulseError) -> TimelinePayload {
    try await perform(.view(.timeline), as: TimelinePayload.self).value
  }

  /// `GET /api/history/estate/:queryId[?range=]`. Never conditional.
  ///
  /// - Parameters:
  ///   - query: The query id. `.unknown(raw)` is sent as `raw`; the server answers `404 QUERY_NOT_FOUND` if it does
  ///     not know it.
  ///   - range: `nil` omits the `range` key, so the server applies the query's default range.
  public func estateHistory(_ query: OpenEnum<EstateQueryID>, range: RangeID?)
    async throws(PulseError) -> HistoryPayload {
    try await perform(.estateHistory(query, range: range), as: HistoryPayload.self).value
  }

  /// `GET /api/history/target/:drilldownId/:queryId[?range=]`. Never conditional.
  ///
  /// - Parameters:
  ///   - drilldownID: The exact drill-down id from overview or estate, unencoded. A `/` in it is sent as `%2F`.
  ///   - query: The query id; unknown values are sent raw.
  ///   - range: `nil` omits the `range` key.
  public func targetHistory(drilldownID: String, query: OpenEnum<TargetQueryID>, range: RangeID?)
    async throws(PulseError) -> HistoryPayload {
    try await perform(.targetHistory(drilldownID: drilldownID, query: query, range: range),
                      as: HistoryPayload.self).value
  }

  /// `GET /api/history/alerts[?range=]`. Never conditional. `nil` range means the server default (`6h`).
  public func alertHistory(range: RangeID?) async throws(PulseError) -> IntervalHistoryPayload {
    try await perform(.alertHistory(range: range), as: IntervalHistoryPayload.self).value
  }

  /// `GET /api/history/checks/:endpoint[?range=]`. Never conditional. `nil` range means the server default (`24h`).
  ///
  /// - Parameter endpoint: The exact Gatus endpoint name, unencoded. A `/` in it is sent as `%2F`.
  public func checkHistory(endpoint: String, range: RangeID?) async throws(PulseError) -> EndpointHistoryPayload {
    try await perform(.checkHistory(endpoint: endpoint, range: range), as: EndpointHistoryPayload.self).value
  }

  /// Creates the live event stream for this server (`SSE /api/events`). The stream uses its own ephemeral session
  /// and timeouts; this method only hands over the `/api/events` URL (below `baseURL`, keeping its path prefix) and
  /// the transport policy.
  ///
  /// - Parameter lastEventID: The SSE `id` of the last tick received, sent as `Last-Event-ID`, or `nil`.
  nonisolated public func events(lastEventID: String?) -> EventStream {
    // `Endpoint.url(relativeTo:)` keeps the base's path prefix (`https://h/pulse` → `https://h/pulse/api/events`).
    let url = Endpoint.events(lastEventID: lastEventID).url(relativeTo: baseURL)
      ?? baseURL.appending(path: "api/events")
    return EventStream(url: url, transport: transport, lastEventID: lastEventID)
  }

  /// Cancels every in-flight request made through a client-owned session and makes every later call throw
  /// `.cancelled`. `ConnectionStore` calls it when it replaces the client on a switch or removal. Idempotent.
  /// With an injected session, only the "later calls throw" half applies.
  public func invalidate() {
    guard !isInvalidated else { return }
    isInvalidated = true
    if ownsSession { urlSession.invalidateAndCancel() }
  }
}

// MARK: - Pipeline

extension PulseClient {
  /// The synthesised refusal for a non-mutation request body the client will not send (over
  /// `PushLimits.requestBodyBytes`, or not encodable). It is exactly what the server would answer, so callers need no client-side validation case.
  static var oversizedBodyError: PulseError {
    .server(status: 413, code: .known(.payloadTooLarge), message: "", retryAfter: nil)
  }

  /// Called when `transfer` refuses an over-limit body. The branch is unreachable with validated requests, so the
  /// default traps in Debug. Tests that drive the branch on purpose bind a no-op with `$oversizedBodyHook.withValue`.
  @TaskLocal static var oversizedBodyHook: @Sendable () -> Void = { assertionFailure("request body over limit") }

  /// The synthesised over-limit refusal for `operation`: the mutation routes answer 413 `INVALID_REQUEST` with
  /// `reason: "body-too-large"`; every other route answers `oversizedBodyError`.
  static func oversizedBodyError(for operation: ContractOperation) -> PulseError {
    operation.isMutation
      ? .server(status: 413, code: .known(.invalidRequest), message: "", retryAfter: nil, reason: "body-too-large")
      : oversizedBodyError
  }

  /// The encoded body, or the synthesised 413 for `operation` when encoding fails (unreachable for validated
  /// requests). Logs a thrown error once.
  func requestBody(_ request: some Encodable & Sendable, operation: ContractOperation) throws(PulseError) -> Data {
    guard let data = PushRequestEncoding.encode(request) else {
      let error = Self.oversizedBodyError(for: operation)
      log(error, operation: operation)
      throw error
    }
    return data
  }

  /// The 400 the server would answer for a malformed id or token, synthesised so nothing is sent. Logged once.
  /// `reason` is `"invalid-body"`, so `MutationRefusalReason` reads `.invalidBody`.
  func rejectInvalidInput(_ operation: ContractOperation) -> PulseError {
    let error = PulseError.server(status: 400, code: .known(.invalidRequest), message: "", retryAfter: nil,
                                  reason: "invalid-body")
    log(error, operation: operation)
    return error
  }

  /// Runs one request, decodes a 2xx and logs any thrown error once.
  func perform<Value: Decodable & Sendable>(_ endpoint: Endpoint, as type: Value.Type)
    async throws(PulseError) -> ViewResponse<Value> {
    do throws(PulseError) {
      return try await performUnlogged(endpoint, as: type)
    } catch {
      log(error, operation: endpoint.operation)
      throw error
    }
  }

  /// Runs one request whose success is a body-less 204 (`expects == .none`, Classifier row 6b). The body is never
  /// read. Logs any thrown error once.
  func performNoContent(_ endpoint: Endpoint) async throws(PulseError) {
    do throws(PulseError) {
      let (disposition, status, started) = try await transfer(endpoint, snapshotETag: nil)
      switch disposition {
      case .failure(let error):
        throw error
      case .notModified:
        // Never conditional, so a 304 cannot answer our request; treat it as the refused redirect it is.
        throw .nonPulse(.redirect(status: status))
      case .success:
        logRequest(endpoint.operation, status: status, notModified: false, since: started)
      }
    } catch {
      log(error, operation: endpoint.operation)
      throw error
    }
  }

  /// The decoding finisher of `perform`: session-shape check, decode and the conditional cache.
  private func performUnlogged<Value: Decodable & Sendable>(_ endpoint: Endpoint, as _: Value.Type)
    async throws(PulseError) -> ViewResponse<Value> {
    // Snapshot the conditional entry before suspending (reentrancy-safe).
    let snapshot = endpoint.conditionalView.flatMap { cache.snapshot(for: $0, as: Value.self) }
    let (disposition, status, started) = try await transfer(endpoint, snapshotETag: snapshot?.etag)

    switch disposition {
    case .failure(let error):
      throw error
    case .notModified:
      // Only returned when a conditional request was sent, so `snapshot` is non-nil.
      guard let snapshot else { throw .nonPulse(.redirect(status: status)) }
      logRequest(endpoint.operation, status: status, notModified: true, since: started)
      return ViewResponse(value: snapshot.value, etag: snapshot.etag, origin: .notModified)
    case .success(let body, let etag, let contentType):
      // Session shape check before decoding (a non-Pulse body wins over a missing `contract`).
      if endpoint.operation == .session, !Classifier.hasPulseSessionShape(body) {
        throw .nonPulse(.notJSON(contentType: contentType))
      }
      // Decode; a failure clears the view's entry and surfaces `.decoding`.
      let value: Value
      do throws(PulseError) {
        value = try Classifier.decode(Value.self, from: body, operation: endpoint.operation, decoder: decoder)
      } catch {
        if let view = endpoint.conditionalView { cache.clear(view) }
        throw error
      }
      // Record the ETag (or its absence) for current views.
      if let view = endpoint.conditionalView { cache.record(value, etag: etag, for: view) }
      logRequest(endpoint.operation, status: status, notModified: false, since: started)
      return ViewResponse(value: value, etag: etag, origin: .network)
    }
  }

  /// Preconditions, the body-size check, the request, transport, the cancellation drop and classification. One
  /// call sends at most one request: there are no retries. Never logs.
  private func transfer(_ endpoint: Endpoint, snapshotETag: String?)
    async throws(PulseError) -> (disposition: ResponseDisposition, status: Int, started: ContinuousClock.Instant) {
    // 1. Preconditions: invalidated client, refused transport, already-cancelled task.
    if isInvalidated || Task.isCancelled { throw .cancelled }
    guard transportAdmitted else { throw .unreachable(.noRoute) }

    // 2. Body size: never send a body the server would refuse.
    if let body = endpoint.body, body.count > endpoint.operation.requestBodyLimit {
      Self.oversizedBodyHook()
      throw Self.oversizedBodyError(for: endpoint.operation)
    }

    // 3. Request.
    guard let request = endpoint.urlRequest(baseURL: baseURL, ifNoneMatch: snapshotETag) else {
      throw .unreachable(.noRoute)   // undecomposable base URL
    }

    // 4. Transport. Cancellation of the calling task cancels the URLSession task. Redirects are not followed.
    let started = ContinuousClock.now
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await urlSession.data(for: request, delegate: RedirectRefuser.shared)
    } catch {
      throw Classifier.classify(transportError: error, taskIsCancelled: Task.isCancelled)
    }

    // 5. A result that arrives after cancellation is dropped, never applied.
    if Task.isCancelled || isInvalidated { throw .cancelled }
    guard let http = response as? HTTPURLResponse else { throw .nonPulse(.notJSON(contentType: nil)) }

    // 6. Classify the HTTP result.
    let disposition = Classifier.classify(response: http, body: data, endpoint: endpoint,
                                          sentConditional: snapshotETag != nil, now: Date())
    return (disposition, http.statusCode, started)
  }

  /// Writes the debug entry for a request that produced a value (fresh or not modified).
  private func logRequest(_ operation: ContractOperation, status: Int, notModified: Bool, since started: ContinuousClock.Instant) {
    let durationMs = (ContinuousClock.now - started).ms
    logger.debug("""
      client.request operation=\(operation.rawValue, privacy: .public) status=\(status, privacy: .public) \
      notModified=\(notModified, privacy: .public) durationMs=\(durationMs, privacy: .public)
      """)
  }

  /// Writes the single log entry for `error`.
  func log(_ error: PulseError, operation: ContractOperation) {
    let host = baseURL.host() ?? ""
    switch error {
    case .cancelled:
      // Not a failure: debug level, so cancellation storms on navigation do not flood the error log.
      logger.debug("client.cancelled op=\(operation.rawValue, privacy: .public)")
    case .decoding(let d):
      logger.error("""
        decode.failure op=\(operation.rawValue, privacy: .public) path=\(d.codingPath, privacy: .public) \
        kind=\(d.kind, privacy: .public) host=\(host, privacy: .private)
        """)
    case .server(_, _, let message, _, _), .bundle(_, let message):
      logger.error("""
        client.error op=\(operation.rawValue, privacy: .public) error=\(error.logName, privacy: .public) \
        message=\(message, privacy: .private) host=\(host, privacy: .private)
        """)
    default:
      logger.error("""
        client.error op=\(operation.rawValue, privacy: .public) error=\(error.logName, privacy: .public) \
        host=\(host, privacy: .private)
        """)
    }
  }
}

// MARK: - ViewResponse

/// A decoded current-view response plus the metadata `ConnectionStore` needs (an overview 200 without
/// an ETag is a state trigger). Returned by `PulseClient.overviewResponse()`; the plain view methods return `value` only.
public struct ViewResponse<Value: Sendable>: Sendable {
  /// Where `value` came from.
  public enum Origin: Sendable, Hashable {
    /// A 200 body decoded just now.
    case network
    /// A 304; `value` is the in-memory cached value for the ETag that was sent.
    case notModified
  }
  /// The decoded payload.
  public let value: Value
  /// The `ETag` that now identifies `value`, or `nil` when the 200 carried none (before the server's first cycle).
  public let etag: String?
  /// Network or cache.
  public let origin: Origin
  /// Creates a response. Public so `ConnectionStore` test fakes can build one.
  public init(value: Value, etag: String?, origin: Origin) {
    self.value = value
    self.etag = etag
    self.origin = origin
  }
  /// `true` for a 200 with no `ETag`: the contract's pre-first-cycle overview.
  public var lacksETag: Bool { etag == nil }
}

extension ViewResponse: Equatable where Value: Equatable {}
