import Foundation
import Synchronization
import Testing
import PulseTestSupport
@testable import PulseKit

/// Polls an async `condition` every 10 ms for at most `limit`. Returns whether it became true.
func eventuallyAsync(within limit: Duration = .seconds(5), _ condition: @Sendable () async -> Bool) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now + limit
  while clock.now < deadline {
    if await condition() { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return await condition()
}

/// Collects every signal a stream yields, from one consumer task.
final class SignalRecorder: Sendable {
  private struct State { var signals: [StreamSignal] = []; var finished = false }
  private let state = Mutex(State())
  private let consumer = Mutex<Task<Void, Never>?>(nil)

  init(_ stream: EventStream) {
    let task = Task { [self] in
      for await signal in stream.signals { state.withLock { $0.signals.append(signal) } }
      state.withLock { $0.finished = true }
    }
    consumer.withLock { $0 = task }
  }

  var signals: [StreamSignal] { state.withLock { $0.signals } }
  /// `signals` ended (the stream called `finish()` or the consumer was cancelled).
  var finished: Bool { state.withLock { $0.finished } }
  var closes: [StreamCloseReason] {
    signals.compactMap { if case .closed(let r) = $0 { r } else { nil } }
  }
  /// Cancels the consumer task.
  func cancelConsumer() { consumer.withLock { $0 }?.cancel() }

  /// Waits (bounded) until `count` `.closed` signals have arrived.
  func waitForCloses(_ count: Int) async -> Bool { await eventually { self.closes.count >= count } }
  /// Waits (bounded) until `count` signals have arrived.
  func waitForSignals(_ count: Int) async -> Bool { await eventually { self.signals.count >= count } }
}

/// A stub host, a `TestClock` and a stream wired to them.
struct StreamHarness {
  let host: StubURLProtocol.Host
  let clock: TestClock
  let stream: EventStream
  let recorder: SignalRecorder

  init(_ steps: [StubURLProtocol.Step], lastEventID: String? = nil, seed: UInt64 = 1,
       idleTimeout: Duration = Timing.streamIdle) {
    host = StubURLProtocol.register(steps)
    clock = TestClock()
    let dependencies = EventStream.Dependencies(
      clock: clock, random: SeededRandomSource(seed: seed), connectTimeout: Timing.streamConnect,
      idleTimeout: idleTimeout, configureSession: { StubURLProtocol.install(into: $0) })
    stream = EventStream(url: URL(string: "https://\(host.name)/api/events")!, transport: .httpsOnly,
                         lastEventID: lastEventID, dependencies: dependencies)
    recorder = SignalRecorder(stream)
  }

  /// Waits (bounded) until the host has seen `count` requests.
  func waitForRequests(_ count: Int) async -> Bool { await eventually { host.requests.count >= count } }

  /// Waits until the stream sleeps before a reconnect, and returns the wait it scheduled (from `clock.now`).
  func scheduledWait() async -> Duration? {
    let stream = stream, clock = clock
    guard await eventuallyAsync({ await stream.phase == .waiting && clock.sleeperCount == 1 }),
          let deadline = clock.nextDeadline else { return nil }
    return clock.now.duration(to: deadline)
  }

  func close() async {
    await stream.close()
    StubURLProtocol.unregister(host)
  }
}

@Suite("EventStream (stub transport)", .timeLimit(.minutes(1)))
struct EventStreamStubTests {
  static let sse = ["Content-Type": "text/event-stream; charset=utf-8"]

  static func transcript(_ name: String) throws -> Data {
    try ContractFixtures.data("fixtures/events/\(name).sse")
  }

  static let goodTick = #"{"identities":{"overview":"o1","alerts":"a1","estate":"e1","timeline":"t1"}}"#

  static func streamBody(_ text: String) -> StubURLProtocol.Step {
    .respondChunked(status: 200, headers: sse, chunks: [Data(text.utf8)], finish: true)
  }

  /// The delays a fresh default policy with `seed` returns for attempts 0..<count.
  static func mirroredDelays(seed: UInt64, count: Int) -> [Duration] {
    var policy = ReconnectPolicy()
    var random = SeededRandomSource(seed: seed)
    return (0..<count).map { _ in policy.nextDelay(using: &random) }
  }

  // MARK: Signal mapping

  @Test("stream-typical yields opened, retry, tick, heartbeat, tick, heartbeat, then serverClosed")
  func typicalOrder() async throws {
    let h = StreamHarness([.respondChunked(status: 200, headers: Self.sse,
                                           chunks: [try Self.transcript("stream-typical")])])
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    let s = h.recorder.signals
    try #require(s.count == 7)
    #expect(s[0] == .opened)
    #expect(s[1] == .retry(.seconds(10)))
    guard case .tick(let id1, let tick1) = s[2], case .tick(let id2, _) = s[4] else {
      Issue.record("expected ticks, got \(s)"); return
    }
    #expect(id1?.hasSuffix(":1") == true)
    #expect(id2?.hasSuffix(":2") == true)
    #expect(tick1.identity(of: .overview) != nil)
    #expect(s[3] == .heartbeat)
    #expect(s[5] == .heartbeat)
    #expect(s[6] == .closed(.serverClosed))
    await h.close()
  }

  @Test("stream-unknown-event yields two ticks and nothing for future-event")
  func unknownEvent() async throws {
    let h = StreamHarness([.respondChunked(status: 200, headers: Self.sse,
                                           chunks: [try Self.transcript("stream-unknown-event")])])
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    let ticks = h.recorder.signals.filter { if case .tick = $0 { true } else { false } }
    #expect(ticks.count == 2)
    #expect(h.recorder.signals.count == 6)  // opened, retry, tick, heartbeat, tick, closed
    await h.close()
  }

  @Test("Keep-alive comments count as heard-from; a bare retry does not")
  func keepAliveIsHeardFrom() async throws {
    let channel = StubChannel()
    let h = StreamHarness([.controlled(channel)])
    await h.stream.start()
    channel.sendHeaders(headers: Self.sse)
    #expect(await h.recorder.waitForSignals(1))
    channel.send("retry: 10000\n\n")
    #expect(await h.recorder.waitForSignals(2))
    channel.send(": heartbeat\n\n")
    #expect(await h.recorder.waitForSignals(3))
    channel.send(":\n: anything\n")
    #expect(await h.recorder.waitForSignals(5))
    #expect(h.recorder.signals == [.opened, .retry(.seconds(10)), .heartbeat, .heartbeat, .heartbeat])
    #expect(await h.stream.phase == .open)
    // Heartbeats split across chunks still arrive.
    channel.send(": heart")
    channel.send("beat\n")
    #expect(await h.recorder.waitForSignals(6))
    #expect(h.recorder.signals.last == .heartbeat)
    await h.close()
  }

  // MARK: Connect bound and response validation

  @Test("No response within 10 s of clock time is a timeout; at 9.9 s there is none")
  func connectTimeout() async throws {
    let h = StreamHarness([.hang])
    await h.stream.start()
    #expect(await h.waitForRequests(1))
    #expect(await h.clock.waitForSleepers(1))
    await h.clock.advance(by: .milliseconds(9_900))
    #expect(h.recorder.closes.isEmpty)
    #expect(await h.stream.phase == .connecting(attempt: 0))
    await h.clock.advance(by: .milliseconds(100))
    #expect(await h.recorder.waitForCloses(1))
    #expect(h.recorder.closes == [.failed(.timeout)])
    #expect(await eventually { h.host.stopLoadingCount >= 1 })
    await h.close()
  }

  @Test("A 200 that is not text/event-stream is notJSON; parameters and case are ignored")
  func contentTypes() async throws {
    let h = StreamHarness([.respond(status: 200, headers: ["Content-Type": "text/html"], body: Data("<html>".utf8))])
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    #expect(h.recorder.signals == [.closed(.failed(.nonPulse(.notJSON(contentType: "text/html"))))])
    await h.close()

    for type in ["text/event-stream; charset=utf-8", "Text/Event-Stream"] {
      let ok = StreamHarness([.respondChunked(status: 200, headers: ["Content-Type": type],
                                              chunks: [Data(": hi\n".utf8)])])
      await ok.stream.start()
      #expect(await ok.recorder.waitForCloses(1))
      #expect(ok.recorder.signals == [.opened, .heartbeat, .closed(.serverClosed)], "\(type)")
      await ok.close()
    }
  }

  @Test("3xx, 401, 403 and an ErrorEnvelope 500 are classified")
  func statuses() async throws {
    let envelope = try ContractFixtures.data("fixtures/errors/internal-error.json")
    let cases: [(StubURLProtocol.Step, (PulseError) -> Bool)] = [
      (.respond(status: 302, headers: ["Location": "https://elsewhere.example.com/", "Content-Type": "text/html"]),
       { $0 == .nonPulse(.redirect(status: 302)) }),
      (.respond(status: 401, headers: ["Content-Type": "text/html"]), { $0 == .nonPulse(.unauthorized(status: 401)) }),
      (.respond(status: 403, headers: ["Content-Type": "text/html"]), { $0 == .nonPulse(.unauthorized(status: 403)) }),
      (.json(500, envelope), { if case .server(status: 500, _, _, _, _) = $0 { true } else { false } }),
    ]
    for (step, matches) in cases {
      let h = StreamHarness([step])
      await h.stream.start()
      #expect(await h.recorder.waitForCloses(1))
      guard case .failed(let error)? = h.recorder.closes.first else {
        Issue.record("no failure: \(h.recorder.signals)"); await h.close(); continue
      }
      #expect(matches(error), "\(error)")
      #expect(!h.recorder.signals.contains(.opened))
      await h.close()
    }
  }

  @Test("TLS codes are certificateUntrusted; a refused connection is unreachable(.refused)")
  func transportErrors() async throws {
    let cases: [(URLError.Code, PulseError)] = [
      (.serverCertificateUntrusted, .certificateUntrusted),
      (.serverCertificateHasUnknownRoot, .certificateUntrusted),
      (.serverCertificateHasBadDate, .certificateUntrusted),
      (.secureConnectionFailed, .certificateUntrusted),
      (.cannotConnectToHost, .unreachable(.refused)),
      (.networkConnectionLost, .unreachable(.lost)),
    ]
    for (code, expected) in cases {
      let h = StreamHarness([.fail(code)])
      await h.stream.start()
      #expect(await h.recorder.waitForCloses(1))
      #expect(h.recorder.closes == [.failed(expected)], "\(code)")
      await h.close()
    }
  }

  @Test("An undecodable tick fails as decoding; the next request resumes from the last good tick")
  func undecodableTick() async throws {
    let body = "retry: 10000\n\nid: g:1\nevent: tick\ndata: \(Self.goodTick)\n\n"
      + "id: g:2\nevent: tick\ndata: {\"identities\":5}\n\n: heartbeat\n\n"
    let h = StreamHarness([.respondChunked(status: 200, headers: Self.sse, chunks: [Data(body.utf8)], finish: false),
                           .hang])
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    guard case .failed(.decoding(let diagnostics))? = h.recorder.closes.first else {
      Issue.record("expected decoding failure, got \(h.recorder.signals)"); await h.close(); return
    }
    #expect(diagnostics.operation == .events)
    // The heartbeat after the bad tick is never read: the connection is cancelled.
    #expect(h.recorder.signals.filter { $0 == .heartbeat }.isEmpty)
    #expect(await eventually { h.host.stopLoadingCount >= 1 })
    // The good tick reset the attempt, so the next wait is the floor.
    #expect(await h.scheduledWait() == .seconds(10))
    await h.clock.advance(by: .seconds(10))
    #expect(await h.waitForRequests(2))
    #expect(h.host.requests[1].header("Last-Event-ID") == "g:1")
    await h.close()
  }

  // MARK: Request shape and session

  @Test("Requests carry Accept and Cache-Control, the init Last-Event-ID, and no client announcement")
  func requestHeaders() async throws {
    for resume in ["g:7", nil] as [String?] {
      let h = StreamHarness([.hang], lastEventID: resume)
      await h.stream.start()
      #expect(await h.waitForRequests(1))
      let request = h.host.requests[0]
      #expect(request.method == "GET")
      #expect(request.header("Accept") == "text/event-stream")
      #expect(request.header("Cache-Control") == "no-cache")
      #expect(request.header("Last-Event-ID") == resume)
      #expect(request.header("X-Pulse-Client") == nil)
      #expect(request.timeoutInterval == 60)
      #expect(request.url.path() == "/api/events")
      await h.close()
    }
  }

  @Test("A resume id with non-printable bytes is not sent")
  func nonASCIIResumeID() async throws {
    let h = StreamHarness([.hang], lastEventID: "g:\u{7}1")
    await h.stream.start()
    #expect(await h.waitForRequests(1))
    #expect(h.host.requests[0].header("Last-Event-ID") == nil)
    await h.close()
  }

  @Test("The private session is ephemeral with no cache, cookies or credentials")
  func sessionConfiguration() async {
    let h = StreamHarness([])
    let c = h.stream.session.configuration
    #expect(c.timeoutIntervalForRequest == 60)
    #expect(c.urlCache == nil)
    #expect(c.httpShouldSetCookies == false)
    #expect(c.httpCookieStorage == nil)
    #expect(c.urlCredentialStorage == nil)
    #expect(c.waitsForConnectivity == false)
    #expect(c.identifier == nil)  // never a background configuration
    await h.close()
  }

  @Test("The idle backstop fails a silent open stream after about the idle timeout", .tags(.realTime))
  func idleBackstop() async throws {
    let channel = StubChannel()
    let h = StreamHarness([.controlled(channel), .hang], idleTimeout: .seconds(1))
    let started = ContinuousClock.now
    await h.stream.start()
    channel.sendHeaders(headers: Self.sse)
    #expect(await h.recorder.waitForSignals(1))
    #expect(h.recorder.signals.first == .opened)
    #expect(await h.recorder.waitForCloses(1))
    let elapsed = ContinuousClock.now - started
    #expect(h.recorder.closes == [.failed(.timeout)])
    #expect(elapsed >= .milliseconds(800) && elapsed < .seconds(5), "\(elapsed)")
    await h.close()
  }

  // MARK: Reconnect

  @Test("Reconnect after a disconnect: none before the 10 s floor, one at 10 s, with Last-Event-ID")
  func reconnectAfterDisconnect() async throws {
    let body = "retry: 10000\n\nid: g:1\nevent: tick\ndata: \(Self.goodTick)\n\n"
    let h = StreamHarness([Self.streamBody(body), .hang])
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    #expect(h.recorder.closes == [.serverClosed])
    #expect(await h.scheduledWait() == .seconds(10))
    await h.clock.advance(by: .milliseconds(9_999))
    #expect(h.host.requests.count == 1)
    #expect(await h.stream.phase == .waiting)
    await h.clock.advance(by: .milliseconds(1))
    #expect(await h.waitForRequests(2))
    #expect(h.host.requests[1].header("Last-Event-ID") == "g:1")
    #expect(await h.stream.phase == .connecting(attempt: 1))
    await h.close()
  }

  @Test("Successive failures wait within bounds(forAttempt: n); a decoded tick returns the wait to the floor")
  func backoffAndReset() async throws {
    let seed: UInt64 = 21
    let failures = 5
    let tickBody = "id: g:9\nevent: tick\ndata: \(Self.goodTick)\n\n"
    let h = StreamHarness(Array(repeating: .fail(.cannotConnectToHost), count: failures)
                          + [Self.streamBody(tickBody), .hang], seed: seed)
    let expected = Self.mirroredDelays(seed: seed, count: failures)
    let policy = ReconnectPolicy()
    await h.stream.start()
    for n in 0..<failures {
      #expect(await h.recorder.waitForCloses(n + 1))
      let wait = try #require(await h.scheduledWait())
      #expect(policy.bounds(forAttempt: n).contains(wait), "n=\(n) wait=\(wait)")
      #expect(wait == expected[n])
      await h.clock.advance(by: wait)
      #expect(await h.waitForRequests(n + 2))
    }
    // The sixth connection decodes a tick and ends cleanly: the next wait is exactly the floor again.
    #expect(await h.recorder.waitForCloses(failures + 1))
    #expect(h.recorder.closes.last == .serverClosed)
    #expect(await h.scheduledWait() == .seconds(10))
    await h.close()
  }

  @Test("Displacement waits the floor before reconnecting, and retry: 0 still waits the 1 s minimum")
  func displacementFloor() async throws {
    // A displaced stream: opened, data, then a clean end of body.
    let h = StreamHarness([Self.streamBody("retry: 10000\n\n: heartbeat\n\n"), Self.streamBody(""), .hang])
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    #expect(h.recorder.closes == [.serverClosed])
    #expect(await h.scheduledWait() == .seconds(10))
    await h.clock.advance(by: .seconds(10))
    #expect(await h.waitForRequests(2))
    await h.close()

    let zero = StreamHarness([Self.streamBody("retry: 0\n\n"), .hang])
    await zero.stream.start()
    #expect(await zero.recorder.waitForCloses(1))
    #expect(zero.recorder.signals.contains(.retry(.zero)))
    #expect(await zero.scheduledWait() == ReconnectPolicy.minimumFloor)
    #expect(zero.host.requests.count == 1)
    await zero.clock.advance(by: .seconds(1))
    #expect(await zero.waitForRequests(2))
    await zero.close()
  }

  /// A seed whose attempt-2 delay exceeds `minimum`.
  static func seed(attempt2Above minimum: Duration) -> UInt64 {
    (UInt64(1)...10_000).first { mirroredDelays(seed: $0, count: 3)[2] > minimum }!
  }

  @Test("bringReconnectForward 3 s after a long wait reconnects at the 10 s floor")
  func bringForwardToFloor() async throws {
    let seed = Self.seed(attempt2Above: .seconds(30))
    let h = StreamHarness([.fail(.cannotConnectToHost), .fail(.cannotConnectToHost), .fail(.cannotConnectToHost),
                           .hang], seed: seed)
    await h.stream.start()
    for n in 0..<2 {
      #expect(await h.recorder.waitForCloses(n + 1))
      await h.clock.advance(by: try #require(await h.scheduledWait()))
      #expect(await h.waitForRequests(n + 2))
    }
    #expect(await h.recorder.waitForCloses(3))
    let long = try #require(await h.scheduledWait())
    #expect(long > .seconds(30))
    let disconnect = h.clock.now
    await h.clock.advance(by: .seconds(3))
    await h.stream.bringReconnectForward()
    #expect(await eventually { h.clock.nextDeadline == disconnect.advanced(by: .seconds(10)) })
    await h.clock.advance(by: .milliseconds(6_999))
    #expect(h.host.requests.count == 3)
    await h.clock.advance(by: .milliseconds(1))
    #expect(await h.waitForRequests(4))
    await h.close()
  }

  @Test("bringReconnectForward 25 s after the disconnect reconnects at once")
  func bringForwardPastFloor() async throws {
    let seed = Self.seed(attempt2Above: .seconds(30))
    let h = StreamHarness([.fail(.cannotConnectToHost), .fail(.cannotConnectToHost), .fail(.cannotConnectToHost),
                           .hang], seed: seed)
    await h.stream.start()
    for n in 0..<2 {
      #expect(await h.recorder.waitForCloses(n + 1))
      await h.clock.advance(by: try #require(await h.scheduledWait()))
      #expect(await h.waitForRequests(n + 2))
    }
    #expect(await h.recorder.waitForCloses(3))
    _ = try #require(await h.scheduledWait())
    await h.clock.advance(by: .seconds(25))
    #expect(h.host.requests.count == 3)
    await h.stream.bringReconnectForward()
    #expect(await h.waitForRequests(4))
    await h.close()
  }

  @Test("bringReconnectForward while connecting or open changes nothing")
  func bringForwardIgnoredWhenNotWaiting() async throws {
    let channel = StubChannel()
    let h = StreamHarness([.controlled(channel), .hang])
    await h.stream.bringReconnectForward()  // idle
    #expect(h.host.requests.isEmpty)
    await h.stream.start()
    #expect(await h.waitForRequests(1))
    await h.stream.bringReconnectForward()  // connecting
    #expect(await h.stream.phase == .connecting(attempt: 0))
    channel.sendHeaders(headers: Self.sse)
    #expect(await h.recorder.waitForSignals(1))
    await h.stream.bringReconnectForward()  // open
    #expect(await h.stream.phase == .open)
    #expect(h.host.requests.count == 1)
    #expect(h.recorder.signals == [.opened])
    await h.close()
  }

  // MARK: Cancellation and finish

  /// Asserts the stream finished with `.closed(.cancelled)` last and makes no further request.
  func expectFinished(_ h: StreamHarness, requests: Int) async {
    #expect(await eventually { h.recorder.finished })
    #expect(h.recorder.signals.last == .closed(.cancelled))
    #expect(h.recorder.signals.filter { $0 == .closed(.cancelled) }.count == 1)
    #expect(await h.stream.phase == .finished)
    await h.clock.advance(by: .seconds(120))
    #expect(h.host.requests.count == requests)
    #expect(h.clock.sleeperCount == 0)
  }

  @Test("close() while connecting stops the request and finishes the stream")
  func closeWhileConnecting() async throws {
    let h = StreamHarness([.hang, .hang])
    await h.stream.start()
    #expect(await h.waitForRequests(1))
    await h.stream.close()
    #expect(await eventually { h.host.stopLoadingCount >= 1 })
    #expect(h.recorder.closes == [.cancelled])
    await expectFinished(h, requests: 1)
  }

  @Test("close() while open stops the request and finishes the stream")
  func closeWhileOpen() async throws {
    let channel = StubChannel()
    let h = StreamHarness([.controlled(channel), .hang])
    await h.stream.start()
    channel.sendHeaders(headers: Self.sse)
    channel.send(": heartbeat\n")
    #expect(await h.recorder.waitForSignals(2))
    await h.stream.close()
    #expect(await eventually { channel.isStopped })
    #expect(h.recorder.signals == [.opened, .heartbeat, .closed(.cancelled)])
    await expectFinished(h, requests: 1)
  }

  @Test("close() while waiting cancels the wait and nothing reconnects")
  func closeWhileWaiting() async throws {
    let h = StreamHarness([.fail(.cannotConnectToHost), .hang])
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    _ = try #require(await h.scheduledWait())
    await h.stream.close()
    #expect(await h.recorder.waitForCloses(2))
    #expect(h.recorder.closes == [.failed(.unreachable(.refused)), .cancelled])
    await expectFinished(h, requests: 1)
  }

  @Test("close() is idempotent and concurrent closes return after one shutdown")
  func closeIdempotent() async throws {
    let h = StreamHarness([.hang])
    await h.stream.start()
    #expect(await h.waitForRequests(1))
    async let a: Void = h.stream.close()
    async let b: Void = h.stream.close()
    _ = await (a, b)
    await h.stream.close()
    await h.stream.start()  // after close: nothing
    await expectFinished(h, requests: 1)
  }

  @Test("close() before start() finishes with no request; start() twice makes one request")
  func closeBeforeStartAndDoubleStart() async throws {
    let h = StreamHarness([.hang])
    await h.stream.close()
    await h.stream.start()
    await expectFinished(h, requests: 0)
    #expect(h.recorder.signals == [.closed(.cancelled)])

    let twice = StreamHarness([.hang, .hang])
    await twice.stream.start()
    await twice.stream.start()
    #expect(await twice.waitForRequests(1))
    #expect(await twice.clock.waitForSleepers(1))
    #expect(twice.host.requests.count == 1)
    await twice.close()
  }

  @Test("Cancelling the consumer's task closes the stream")
  func consumerCancellation() async throws {
    let h = StreamHarness([.hang, .hang])
    await h.stream.start()
    #expect(await h.waitForRequests(1))
    h.recorder.cancelConsumer()
    #expect(await eventually { h.host.stopLoadingCount >= 1 })
    let stream = h.stream
    #expect(await eventuallyAsync { await stream.phase == .finished })
    await h.clock.advance(by: .seconds(120))
    #expect(h.host.requests.count == 1)
    await h.close()
  }

  // MARK: Factory

  @Test("PulseClient.events hands over the events URL and transport")
  func factory() async {
    let client = PulseClient(baseURL: URL(string: "https://pulse.example.com/pulse")!)
    let stream = client.events(lastEventID: "g:3")
    #expect(stream.url.absoluteString == "https://pulse.example.com/pulse/api/events")
    #expect(stream.lastEventID == "g:3")
    #expect(await stream.phase == .idle)
    await stream.close()
    #expect(await stream.phase == .finished)
  }
}
