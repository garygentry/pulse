import Foundation
import OSLog

/// What `EventStream` yields to its consumer.
public enum StreamSignal: Sendable, Equatable {
  /// A `tick` event: its SSE `id` (`<generation>:<seq>`, or `nil` if absent) and decoded data.
  case tick(id: String?, LiveTick)
  /// A `:` comment line (keep-alive). Counts as "heard from".
  case heartbeat
  /// The server sent `retry: <ms>`; the new reconnect floor.
  case retry(Duration)
  /// The connection ended. The stream reconnects itself unless `reason == .cancelled`.
  case closed(StreamCloseReason)
  /// The stream is (re)connected and response headers arrived.
  case opened
}

/// Why a stream connection ended.
public enum StreamCloseReason: Sendable, Equatable {
  /// The server closed the body (end of stream or displacement).
  case serverClosed
  /// A classified transport or HTTP failure.
  case failed(PulseError)
  /// The consumer cancelled; no reconnect follows.
  case cancelled
}

/// The live event stream for one server (`GET /api/events`).
///
/// One instance is one connection lineage. `start()` connects at once. After a disconnect it yields
/// `.closed(reason)` and reconnects itself after a `ReconnectPolicy` delay, sending `Last-Event-ID`.
/// It ends only through `close()` or when the consumer stops iterating `signals`. Either way it yields
/// `.closed(.cancelled)` and finishes `signals`.
///
/// Liveness is not this type's job: it reports ticks and keep-alives, and the consumer decides staleness. Its own
/// timeouts (a connect bound for the response, and an idle backstop for a dead socket) are backstops only.
///
/// Created only by `PulseClient.events(lastEventID:)`. The init is internal.
///
/// Concurrency: an `actor`. The byte loop and tick decoding run off the actor in a `@concurrent` function;
/// only parser outputs hop onto it. Owns a private ephemeral `URLSession`, invalidated when it finishes.
public actor EventStream {

  /// What the stream reports, in wire order. Single consumer: iterate it from exactly one task.
  /// Buffering is unbounded. Signals are few and small (a heartbeat every few seconds, a tick per publication),
  /// and none may be dropped, `.closed` in particular.
  /// Signals yielded before the consumer starts iterating are buffered, not lost.
  public nonisolated let signals: AsyncStream<StreamSignal>

  /// The absolute `…/api/events` URL.
  nonisolated let url: URL
  /// The creating client's transport policy.
  nonisolated let transport: TransportPolicy
  /// The `Last-Event-ID` sent on the first request, or `nil`.
  nonisolated let lastEventID: String?
  /// The instance's private session. Never shared with `PulseClient`.
  nonisolated let session: URLSession

  /// Bytes of a non-200 body read for classification.
  static let errorBodyLimit = 65_536

  private let continuation: AsyncStream<StreamSignal>.Continuation
  private let dependencies: Dependencies
  private let log = Logger.pulse(.stream)
  /// `false` when the transport policy refused `url`; the stream then never makes a request.
  private let admitted: Bool

  private var random: any RandomSource
  private var policy = ReconnectPolicy()
  /// `Last-Event-ID` for the next request. Advances only on a successfully decoded tick.
  private var resumeID: String?
  /// Where the connection loop is.
  private(set) var phase: Phase = .idle
  private var runTask: Task<Void, Never>?
  private var connectionTask: Task<ConnectionEnd, Never>?
  private var watchdog: Task<Void, Never>?
  /// Identifies the current attempt for watchdog callbacks.
  private var attemptToken = 0
  /// Set when the connect watchdog fired for that attempt.
  private var timedOutToken: Int?
  /// Started at the last disconnect; reconnect waits are measured from it.
  private var disconnectWatch: Stopwatch?
  /// Started when the current attempt was issued.
  private var attemptWatch: Stopwatch?
  /// Started when the current connection was accepted.
  private var openWatch: Stopwatch?
  /// The current wait, measured from the disconnect.
  private var scheduledWait: Duration = .zero
  /// The current wait's sleep, cancelled to bring it forward.
  private var sleeper: Task<Void, any Error>?

  /// Creates a stream for `url` (the absolute `…/api/events` URL). Called by `PulseClient.events(lastEventID:)`.
  /// - Parameters:
  ///   - url: `baseURL` joined with `api/events`, keeping the base's path prefix.
  ///   - transport: The client's transport policy. A URL the policy refuses is a programmer error.
  ///   - lastEventID: The `id` of the last tick the caller received, sent on the first request; `nil` sends none.
  ///   - dependencies: Clock, randomness, timeouts and a session hook. `.live` in production.
  init(url: URL, transport: TransportPolicy, lastEventID: String?, dependencies: Dependencies = .live) {
    self.url = url
    self.transport = transport
    self.lastEventID = lastEventID
    self.resumeID = lastEventID
    self.dependencies = dependencies
    self.random = dependencies.random
    (signals, continuation) = AsyncStream.makeStream(of: StreamSignal.self, bufferingPolicy: .unbounded)

    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = dependencies.idleTimeout.timeInterval
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.urlCache = nil
    configuration.waitsForConnectivity = false
    dependencies.configureSession(configuration)
    session = URLSession(configuration: configuration)  // no session delegate: system trust only

    admitted = transport.admits(url)
    if !admitted {
      assertionFailure("EventStream: transport policy refused the stream URL")
      log.fault("stream.refused url=\(url.absoluteString, privacy: .private)")
    }
  }

  /// Injection points for tests: an injected clock and random source.
  struct Dependencies: Sendable {
    /// Drives the connect watchdog and the reconnect waits. Tests pass `TestClock`.
    var clock: any Clock<Duration>
    /// Jitter source. Tests pass `SeededRandomSource`.
    var random: any RandomSource
    /// Header bound. Production: `Timing.streamConnect` (10 s).
    var connectTimeout: Duration
    /// URLSession idle timeout. Production: `Timing.streamIdle` (60 s). Real wall-clock time, not `clock`.
    var idleTimeout: Duration
    /// Applied to the ephemeral configuration before the session is built. Tests use it to install a stub
    /// `URLProtocol`. Production: no-op.
    var configureSession: @Sendable (URLSessionConfiguration) -> Void

    /// Production values: `ContinuousClock()`, `SystemRandomSource()`, `Timing.streamConnect`,
    /// `Timing.streamIdle`, no-op hook.
    static var live: Dependencies {
      Dependencies(clock: ContinuousClock(), random: SystemRandomSource(), connectTimeout: Timing.streamConnect,
                   idleTimeout: Timing.streamIdle, configureSession: { _ in })
    }
  }

  /// Where the connection loop is.
  enum Phase: Sendable, Equatable {
    /// Created, `start()` not called.
    case idle
    /// Request issued, response not yet accepted.
    case connecting(attempt: Int)
    /// 200 `text/event-stream` accepted; reading.
    case open
    /// Disconnected; sleeping before the next attempt.
    case waiting
    /// Closed; `signals` finished.
    case finished
  }

  /// How one connection attempt ended.
  enum ConnectionEnd: Sendable, Equatable {
    /// Never `.cancelled`; that is `.cancelled` below.
    case closed(StreamCloseReason)
    /// The run task was cancelled (close or consumer gone).
    case cancelled
  }

  // MARK: Public API

  /// Starts the connection loop. Idempotent: later calls do nothing.
  /// No request is made before `start()`. After `close()` it does nothing.
  public func start() {
    guard phase == .idle, runTask == nil else { return }
    guard admitted else {
      finish()
      return
    }
    continuation.onTermination = { _ in Task { await self.close() } }
    runTask = Task { await self.run() }
  }

  /// Brings a pending reconnect forward to the earliest moment the contract allows: `floor` after the
  /// disconnect, measured on the injected clock. If that moment has already passed, it reconnects now.
  /// If the stream is not waiting to reconnect (connecting, open, not started or finished), it does nothing.
  /// `ConnectionStore` calls it on a network-path change and on operator retry.
  public func bringReconnectForward() {
    guard phase == .waiting, let watch = disconnectWatch else {
      log.debug("stream.forward.ignored")
      return
    }
    let earliest = policy.floor
    guard earliest < scheduledWait else { return }
    scheduledWait = earliest
    let remaining = policy.earliestReconnect(elapsedSinceDisconnect: watch.elapsed)
    log.info("stream.forward remainingMs=\(remaining.ms, privacy: .public)")
    sleeper?.cancel()
  }

  /// Closes the stream for good: cancels the open request or the pending wait, invalidates the session,
  /// yields `.closed(.cancelled)` and finishes `signals`. Returns only after the HTTP task is cancelled,
  /// so a caller that awaits it before opening another stream never has two open.
  /// Idempotent. Concurrent callers all return after the same shutdown.
  public func close() async {
    switch phase {
    case .finished:
      await runTask?.value
    case .idle where runTask == nil:
      finish()
    default:
      runTask?.cancel()
      await runTask?.value
    }
  }

  // MARK: Reconnect loop

  private func run() async {
    var first = true
    loop: while !Task.isCancelled {
      if !first {
        var generator = OpenedRandom(base: random)
        let delay = policy.nextDelay(using: &generator)
        random = generator.base
        scheduledWait = delay
        phase = .waiting
        log.info("""
          stream.reconnect attempt=\(self.policy.attempt - 1, privacy: .public) \
          delayMs=\(delay.ms, privacy: .public) floorMs=\(self.policy.floor.ms, privacy: .public)
          """)
        guard await waitBeforeReconnect() else { break loop }
      }
      first = false
      switch await connectOnce() {
      case .cancelled:
        break loop
      case .closed(let reason):
        disconnectWatch = Stopwatch(dependencies.clock)
        logClosed(reason)
        openWatch = nil
        continuation.yield(.closed(reason))
      }
    }
    finish()
  }

  /// Sleeps until `scheduledWait` has elapsed since `disconnectWatch` started. `bringReconnectForward()` may shorten
  /// `scheduledWait` while this runs. Returns false if the run task was cancelled.
  private func waitBeforeReconnect() async -> Bool {
    guard let watch = disconnectWatch else { return true }
    while true {
      if Task.isCancelled { return false }
      let remaining = scheduledWait - watch.elapsed
      if remaining <= .zero { return true }
      let clock = dependencies.clock
      let sleep = Task { try await clock.sleep(for: remaining) }
      sleeper = sleep
      let result = await withTaskCancellationHandler { await sleep.result } onCancel: { sleep.cancel() }
      sleeper = nil
      if Task.isCancelled { return false }
      if case .success = result { return true }
      // Cancelled by bringReconnectForward(): loop and recompute from the new scheduledWait.
    }
  }

  private func finish() {
    guard phase != .finished else { return }
    phase = .finished
    watchdog?.cancel()
    sleeper?.cancel()
    connectionTask?.cancel()
    session.invalidateAndCancel()
    log.info("stream.cancelled")
    continuation.yield(.closed(.cancelled))
    continuation.finish()
  }

  // MARK: One attempt

  private func connectOnce() async -> ConnectionEnd {
    attemptToken += 1
    let token = attemptToken
    timedOutToken = nil
    phase = .connecting(attempt: policy.attempt)
    attemptWatch = Stopwatch(dependencies.clock)
    log.info("""
      stream.connect attempt=\(self.policy.attempt, privacy: .public) \
      resume=\(self.resumeID != nil, privacy: .public) url=\(self.url.absoluteString, privacy: .private)
      """)

    let request = makeRequest()
    let session = self.session
    let task = Task { await Self.runConnection(request: request, session: session, owner: self, token: token) }
    connectionTask = task
    let clock = dependencies.clock
    let timeout = dependencies.connectTimeout
    watchdog = Task { [weak self] in
      do { try await clock.sleep(for: timeout) } catch { return }
      await self?.connectDeadlinePassed(token)
    }
    let end = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    watchdog?.cancel()
    watchdog = nil
    connectionTask = nil
    return end
  }

  private func makeRequest() -> URLRequest {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: dependencies.idleTimeout.timeInterval)
    request.httpMethod = "GET"
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
    if let resumeID, resumeID.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) {
      request.setValue(resumeID, forHTTPHeaderField: "Last-Event-ID")
    }
    return request
  }

  private func connectDeadlinePassed(_ token: Int) {
    guard token == attemptToken, case .connecting = phase else { return }
    timedOutToken = token
    connectionTask?.cancel()
  }

  /// Accepts the response for attempt `token`. Returns `nil` when accepted, or how the attempt ends instead.
  private func accept(_ token: Int) -> ConnectionEnd? {
    if timedOutToken == token { return .closed(.failed(.timeout)) }
    if runTask?.isCancelled ?? true { return .cancelled }
    watchdog?.cancel()
    watchdog = nil
    phase = .open
    openWatch = Stopwatch(dependencies.clock)
    continuation.yield(.opened)
    let headersMs = attemptWatch?.elapsed.ms ?? 0
    log.info("stream.open attempt=\(self.policy.attempt, privacy: .public) headersMs=\(headersMs, privacy: .public)")
    return nil
  }

  /// Maps an error thrown by `bytes(for:)` or the byte loop for attempt `token`.
  private func endForError(_ error: any Error, token: Int, taskIsCancelled: Bool) -> ConnectionEnd {
    if timedOutToken == token { return .closed(.failed(.timeout)) }
    if runTask?.isCancelled ?? true { return .cancelled }
    let classified = Classifier.classify(transportError: error, taskIsCancelled: taskIsCancelled)
    if classified == .cancelled { return .cancelled }
    return .closed(.failed(classified))
  }

  /// A completed non-200 or non-stream response for attempt `token`; a watchdog timeout or a close wins.
  private func endForResponse(_ error: PulseError, token: Int) -> ConnectionEnd {
    if timedOutToken == token { return .closed(.failed(.timeout)) }
    if runTask?.isCancelled ?? true { return .cancelled }
    return .closed(.failed(error))
  }

  // MARK: Actor-side handlers (one call per parser output, in order)

  private func deliverHeartbeat() {
    continuation.yield(.heartbeat)
  }

  private func serverSuggested(_ delay: Duration) {
    policy.serverSuggested(delay)
    log.debug("stream.retry-floor floorMs=\(self.policy.floor.ms, privacy: .public)")
    continuation.yield(.retry(delay))
  }

  private func tickDecoded(id: String?, _ tick: LiveTick) {
    if let id { resumeID = id }
    policy.reset()
    continuation.yield(.tick(id: id, tick))
  }

  private func ignored(eventType: String) {
    log.debug("stream.ignored type=\(eventType, privacy: .private)")
  }

  /// Decode failures share the client category with request decode failures.
  private func logDecodeFailure(_ diagnostics: DecodingDiagnostics) {
    Logger.pulse(.client).error("""
      decode.failure operation=\(ContractOperation.events.rawValue, privacy: .public) \
      diagnostics=\(String(describing: diagnostics), privacy: .public)
      """)
  }

  private func logClosed(_ reason: StreamCloseReason) {
    let attempt = policy.attempt
    let openForMs = openWatch?.elapsed.ms ?? 0
    switch reason {
    case .serverClosed:
      log.info("""
        stream.closed reason=serverClosed attempt=\(attempt, privacy: .public) openForMs=\(openForMs, privacy: .public)
        """)
    case .failed(let error):
      let name = "failed." + (error.logName.split(separator: ".").first.map(String.init) ?? "unknown")
      log.error("""
        stream.closed reason=\(name, privacy: .public) attempt=\(attempt, privacy: .public) \
        openForMs=\(openForMs, privacy: .public)
        """)
    case .cancelled:
      break
    }
  }

  // MARK: Off-actor connection body

  /// One connection attempt: request, response validation, then the byte loop.
  /// Runs on the global concurrent executor; touches actor state only through `owner` calls.
  @concurrent
  private nonisolated static func runConnection(request: URLRequest, session: URLSession,
                                                owner: EventStream, token: Int) async -> ConnectionEnd {
    let bytes: URLSession.AsyncBytes
    let response: URLResponse
    do {
      (bytes, response) = try await session.bytes(for: request, delegate: RedirectRefuser.shared)
    } catch {
      return await owner.endForError(error, token: token, taskIsCancelled: Task.isCancelled)
    }
    let httpTask = bytes.task
    defer { httpTask.cancel() }  // the server sees the connection close at once

    return await withTaskCancellationHandler {
      await readResponse(bytes: bytes, response: response, owner: owner, token: token)
    } onCancel: {
      httpTask.cancel()
    }
  }

  @concurrent
  private nonisolated static func readResponse(bytes: URLSession.AsyncBytes, response: URLResponse,
                                               owner: EventStream, token: Int) async -> ConnectionEnd {
    guard let http = response as? HTTPURLResponse else {
      return await owner.endForResponse(.nonPulse(.notJSON(contentType: nil)), token: token)
    }
    let contentType = http.value(forHTTPHeaderField: "Content-Type")

    if http.statusCode != 200 {
      var body = Data()
      do {
        for try await byte in bytes {
          body.append(byte)
          if body.count >= errorBodyLimit { break }
        }
      } catch {
        return await owner.endForError(error, token: token, taskIsCancelled: Task.isCancelled)
      }
      let disposition = Classifier.classify(response: http, body: body, endpoint: .events(lastEventID: nil),
                                            sentConditional: false, now: Date())
      let error: PulseError
      switch disposition {
      case .failure(let e): error = e
      case .success, .notModified: error = .nonPulse(.notJSON(contentType: contentType))
      }
      return await owner.endForResponse(error, token: token)
    }

    guard Classifier.mediaType(of: contentType) == "text/event-stream" else {
      return await owner.endForResponse(.nonPulse(.notJSON(contentType: contentType)), token: token)
    }

    if let end = await owner.accept(token) { return end }

    var parser = SSEParser()
    let decoder = JSONDecoder()
    do {
      for try await byte in bytes {
        guard let output = parser.push(byte) else { continue }
        switch output {
        case .comment:
          await owner.deliverHeartbeat()  // any comment, not only ": heartbeat"
        case .retry(let delay):
          await owner.serverSuggested(delay)
        case .event(let event) where event.type == "tick":
          do {
            let tick = try decoder.decode(LiveTick.self, from: Data(event.data.utf8))
            await owner.tickDecoded(id: event.lastEventID, tick)
          } catch {
            let diagnostics = DecodingDiagnostics(operation: .events, error: error)
            await owner.logDecodeFailure(diagnostics)
            return .closed(.failed(.decoding(diagnostics)))
          }
        case .event(let event):
          await owner.ignored(eventType: event.type)
        }
      }
      if Task.isCancelled { return await owner.endForError(CancellationError(), token: token, taskIsCancelled: true) }
      return .closed(.serverClosed)  // clean end of body, including displacement
    } catch {
      return await owner.endForError(error, token: token, taskIsCancelled: Task.isCancelled)
    }
  }
}

/// Forwards to an existential `RandomSource`, so it can be passed where a concrete generator is required.
private struct OpenedRandom: RandomNumberGenerator {
  var base: any RandomSource
  mutating func next() -> UInt64 { base.next() }
}
