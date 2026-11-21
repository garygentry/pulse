import Foundation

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
/// Created only by `PulseClient.events(lastEventID:)`; the init is internal.
///
/// This is the factory-facing shell: it records the URL, transport policy and resume id and owns the `signals`
/// stream, but its connection loop is not implemented yet, so `start()` makes no request.
public actor EventStream {
  /// What the stream reports, in wire order. Single consumer: iterate it from exactly one task.
  public nonisolated let signals: AsyncStream<StreamSignal>

  /// The absolute `…/api/events` URL.
  nonisolated let url: URL
  /// The creating client's transport policy.
  nonisolated let transport: TransportPolicy
  /// The `Last-Event-ID` sent on the first request, or `nil`.
  nonisolated let lastEventID: String?

  private let continuation: AsyncStream<StreamSignal>.Continuation
  private var isFinished = false

  /// Creates a stream for `url` (the absolute `…/api/events` URL). Called by `PulseClient.events(lastEventID:)`.
  init(url: URL, transport: TransportPolicy, lastEventID: String?) {
    self.url = url
    self.transport = transport
    self.lastEventID = lastEventID
    (signals, continuation) = AsyncStream.makeStream(of: StreamSignal.self, bufferingPolicy: .unbounded)
  }

  /// Starts the connection loop. Idempotent. After `close()` it does nothing.
  public func start() {}

  /// Brings a pending reconnect forward. Does nothing when the stream is not waiting to reconnect.
  public func bringReconnectForward() {}

  /// Closes the stream for good: yields `.closed(.cancelled)` and finishes `signals`. Idempotent.
  public func close() async {
    guard !isFinished else { return }
    isFinished = true
    continuation.yield(.closed(.cancelled))
    continuation.finish()
  }
}
