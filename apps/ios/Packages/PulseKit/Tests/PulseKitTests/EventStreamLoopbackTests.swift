import Foundation
import PulseMock
import PulseTestSupport
import Testing
@testable import PulseKit

/// A stream to a real `MockServer` over loopback, on a real URLSession, with reconnect waits on `TestClock`.
struct LoopbackStream {
  let clock: TestClock
  let stream: EventStream
  let recorder: SignalRecorder

  init(_ mock: MockServer, lastEventID: String? = nil, seed: UInt64 = 1) {
    clock = TestClock()
    let dependencies = EventStream.Dependencies(
      clock: clock, random: SeededRandomSource(seed: seed), connectTimeout: Timing.streamConnect,
      idleTimeout: Timing.streamIdle, configureSession: { _ in })
    stream = EventStream(url: mock.baseURL.appending(path: "api/events"), transport: Loopback.transport(for: mock),
                         lastEventID: lastEventID, dependencies: dependencies)
    recorder = SignalRecorder(stream)
  }

  /// Waits until the stream sleeps before a reconnect, and returns the wait it scheduled (from `clock.now`).
  func scheduledWait() async -> Duration? {
    let stream = stream, clock = clock
    guard await eventuallyAsync({ await stream.phase == .waiting && clock.sleeperCount == 1 }),
          let deadline = clock.nextDeadline else { return nil }
    return clock.now.duration(to: deadline)
  }

  /// The tick signals received so far, with their ids.
  var ticks: [(id: String?, tick: LiveTick)] {
    recorder.signals.compactMap { if case .tick(let id, let tick) = $0 { (id, tick) } else { nil } }
  }
}

/// `EventStream` against `PulseMock` over loopback: what a real socket and URLSession deliver.
@Suite("EventStream (loopback)", .tags(.loopback, .fixtures), .timeLimit(.minutes(1)))
struct EventStreamLoopbackTests {
  typealias L = Loopback

  /// The open stream's first-connect prelude: opened, retry, then the transcript's ticks and heartbeats.
  static let prelude = 6

  func waitForEventsRequests(_ mock: MockServer, _ count: Int) async -> Bool {
    await eventually { L.requests(mock, for: .events).count >= count }
  }

  @Test(".normal: opened, then the transcript's ticks and heartbeats, then live ticks")
  func normal() async throws {
    let mock = try await MockServer.start(configuration: .init(heartbeatInterval: .milliseconds(200)))
    let client = L.client(for: mock)
    let stream = client.events(lastEventID: nil)
    let recorder = SignalRecorder(stream)
    await stream.start()

    #expect(await recorder.waitForSignals(Self.prelude))
    let prelude = Array(recorder.signals.prefix(Self.prelude))
    #expect(prelude.first == .opened)
    #expect(prelude.dropFirst().first == .retry(.seconds(10)))
    let preludeTicks = prelude.compactMap { if case .tick(let id, _) = $0 { id } else { nil } }
    #expect(preludeTicks.count == 2)
    #expect(prelude.filter { $0 == .heartbeat }.count == 2)

    // Timed keep-alives arrive over the real transport.
    #expect(await eventually { recorder.signals.filter { $0 == .heartbeat }.count >= 3 })

    // A published tick reaches the open stream with its id and identities.
    let published = mock.emitTick(changing: [.overview])
    #expect(await eventually {
      recorder.signals.contains { if case .tick(let id, _) = $0 { id == published.id } else { false } }
    })
    let received = recorder.signals.compactMap { signal -> LiveTick? in
      if case .tick(let id, let tick) = signal, id == published.id { tick } else { nil }
    }
    #expect(received.first?.identity(of: .overview) == published.identities["overview"])
    #expect(recorder.closes.isEmpty)
    #expect(mock.openStreamCount == 1)

    await stream.close()
    // The recorder consumes signals on its own task, so the close can land just after close() returns.
    #expect(await recorder.waitForCloses(1))
    #expect(recorder.closes == [.cancelled])
    #expect(await eventually { mock.openStreamCount == 0 })
    await mock.stop()
  }

  @Test(".silent with production timing: an open stream that goes silent does not close within 20 s",
        .tags(.realTime))
  func silent() async throws {
    let mock = try await MockServer.start(configuration: L.quiet)
    let stream = L.client(for: mock).events(lastEventID: nil)
    let recorder = SignalRecorder(stream)
    await stream.start()
    #expect(await recorder.waitForSignals(Self.prelude))
    try await mock.apply(.silent)
    let heard = recorder.signals.count
    // The one real-time wait: the absence of a close for longer than the stale window (and shorter than the
    // 60 s idle backstop, which is what eventually ends a dead socket).
    #expect(await eventually(within: .seconds(20)) { !recorder.closes.isEmpty } == false, "\(recorder.signals)")
    #expect(recorder.signals.count == heard)
    #expect(L.requests(mock, for: .events).count == 1)
    await stream.close()
    await mock.stop()
  }

  /// URLSession surfaces a response only with its first body byte, so a stream that sends 200 headers and nothing
  /// else is never accepted: the connect bound ends it as a timeout. A real server always sends `retry:` first.
  @Test(".silent from the first connect: never opened; the connect bound ends it as a timeout")
  func silentFromConnect() async throws {
    let mock = try await MockServer.start(condition: .silent, configuration: L.quiet)
    let h = LoopbackStream(mock)
    await h.stream.start()
    #expect(await waitForEventsRequests(mock, 1))
    #expect(await eventually { mock.openStreamCount == 1 })
    #expect(await h.clock.waitForSleepers(1))
    #expect(h.recorder.signals.isEmpty)
    await h.clock.advance(by: Timing.streamConnect)
    #expect(await h.recorder.waitForCloses(1))
    #expect(h.recorder.closes == [.failed(.timeout)])
    #expect(!h.recorder.signals.contains(.opened))
    await h.stream.close()
    await mock.stop()
  }

  @Test(".displaceStream: serverClosed, then a reconnect at the floor resuming from the last tick")
  func displacement() async throws {
    let mock = try await MockServer.start(configuration: L.quiet)
    let h = LoopbackStream(mock)
    await h.stream.start()
    #expect(await h.recorder.waitForSignals(Self.prelude))
    let lastID = try #require(h.ticks.last?.id)

    try await mock.apply(.displaceStream)
    #expect(await h.recorder.waitForCloses(1))
    #expect(h.recorder.closes == [.serverClosed])
    #expect(mock.condition == .normal)

    #expect(await h.scheduledWait() == .seconds(10))
    await h.clock.advance(by: .milliseconds(9_999))
    #expect(L.requests(mock, for: .events).count == 1)
    await h.clock.advance(by: .milliseconds(1))
    #expect(await waitForEventsRequests(mock, 2))
    let resumed = L.requests(mock, for: .events)[1]
    #expect(resumed.headers["last-event-id"] == lastID)
    #expect(await eventually { h.recorder.signals.filter { $0 == .opened }.count == 2 })

    await h.stream.close()
    await mock.stop()
  }

  @Test(".nonPulse: the stream closes with nonPulse(notJSON(text/html))")
  func nonPulse() async throws {
    let mock = try await MockServer.start(condition: .nonPulse, configuration: L.quiet)
    let h = LoopbackStream(mock)
    await h.stream.start()
    #expect(await h.recorder.waitForCloses(1))
    guard case .failed(.nonPulse(.notJSON(let contentType))) = try #require(h.recorder.closes.first) else {
      Issue.record("got \(h.recorder.closes)"); return
    }
    #expect(Classifier.mediaType(of: contentType) == "text/html")
    #expect(!h.recorder.signals.contains(.opened))
    await h.stream.close()
    await mock.stop()
  }

  @Test(".unreachable: unreachable, backed-off retries on TestClock, then recovery")
  func unreachable() async throws {
    let seed: UInt64 = 7
    let mock = try await MockServer.start(configuration: L.quiet)
    try await mock.apply(.unreachable)
    let h = LoopbackStream(mock, seed: seed)
    let policy = ReconnectPolicy()
    await h.stream.start()

    #expect(await h.recorder.waitForCloses(1))
    guard case .failed(.unreachable) = try #require(h.recorder.closes.first) else {
      Issue.record("got \(h.recorder.closes)"); return
    }
    let first = try #require(await h.scheduledWait())
    #expect(first == policy.bounds(forAttempt: 0).lowerBound)
    await h.clock.advance(by: first)

    #expect(await h.recorder.waitForCloses(2))
    guard case .failed(.unreachable) = h.recorder.closes[1] else { Issue.record("got \(h.recorder.closes)"); return }
    let second = try #require(await h.scheduledWait())
    #expect(policy.bounds(forAttempt: 1).contains(second))

    try await mock.apply(.normal)
    await h.clock.advance(by: second)
    #expect(await eventually { h.recorder.signals.contains(.opened) })
    #expect(L.requests(mock, for: .events).count == 1)
    await h.stream.close()
    await mock.stop()
  }

  @Test("One stream: closing A then starting B never leaves two open", .tags(.realTime))
  func singleStream() async throws {
    let mock = try await MockServer.start(configuration: L.quiet)
    let client = L.client(for: mock)
    let a = client.events(lastEventID: nil)
    let recorderA = SignalRecorder(a)
    await a.start()
    #expect(await recorderA.waitForSignals(1))
    #expect(await eventually { mock.openStreamCount == 1 })

    await a.close()
    let b = client.events(lastEventID: nil)
    let recorderB = SignalRecorder(b)
    await b.start()

    // The enumerated real-time poll: every 50 ms for 2 s.
    var maximum = 0
    let clock = ContinuousClock()
    let end = clock.now + .seconds(2)
    while clock.now < end {
      maximum = max(maximum, mock.openStreamCount)
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(maximum <= 1)
    #expect(recorderB.signals.first == .opened)
    #expect(mock.openStreamCount == 1)
    #expect(L.requests(mock, for: .events).count == 2)
    await b.close()
    await mock.stop()
  }
}
