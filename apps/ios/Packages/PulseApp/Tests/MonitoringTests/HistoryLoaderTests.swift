import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

@MainActor
@Suite("HistoryLoader")
struct HistoryLoaderTests {
  let reader = StubReader(baseURL: Fixtures.a.baseURL)
  let typical: HistoryPayload
  let empty: HistoryPayload

  init() throws {
    typical = try TestPayloads.payload(.targetHistory, as: HistoryPayload.self)
    empty = try TestPayloads.payload(.targetHistory, "empty", as: HistoryPayload.self)
  }

  private let op = FakeHistoryHost.cpuOp()

  private func count(_ op: String) async -> Int { await reader.count(op) }

  /// Appears and waits until the first read settled and the refresh timer sleeps.
  private func appeared(_ loader: HistoryLoader, _ host: FakeHistoryHost, sleepers: Int = 1) async {
    loader.appear()
    _ = await settle { loader.phase != .loading && loader.phase != .idle }
    #expect(await host.clock.waitForSleepers(sleepers))
  }

  // MARK: Refresh gating

  @Test("The 60 s tick fetches only while visible, foreground, live and (timeline) not paused")
  func refreshGating() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader(scope: .timeline)
    await reader.script(op, Array(repeating: .success(typical), count: 3))
    await appeared(loader, host)
    #expect(await count(op) == 1)

    // 59 s: nothing; 60 s: one read.
    await host.clock.advance(by: .seconds(59))
    await drain()
    #expect(await count(op) == 1)
    await host.clock.advance(by: .seconds(1))
    #expect(await settle { await count(op) == 2 })

    // Stale: the tick issues nothing.
    host.fakeContext.state = .stale(lastHeard: .init(timeIntervalSince1970: 1_795_132_800))
    await host.clock.advance(by: .seconds(60))
    await drain()
    #expect(await count(op) == 2)
    host.fakeContext.state = .live(lastHeard: .init(timeIntervalSince1970: 1_795_132_800))

    // Background: nothing.
    host.isBackgrounded = true
    await host.clock.advance(by: .seconds(60))
    await drain()
    #expect(await count(op) == 2)
    host.isBackgrounded = false

    // Timeline paused: nothing.
    host.timelinePausedAt = Date(timeIntervalSince1970: 1_795_000_000)
    await host.clock.advance(by: .seconds(60))
    await drain()
    #expect(await count(op) == 2)
    host.timelinePausedAt = nil

    // Live again, visible: one read.
    await host.clock.advance(by: .seconds(60))
    #expect(await settle { await count(op) == 3 })

    // Not visible: the timer stops.
    loader.disappear()
    await drain()
    #expect(host.clock.sleeperCount == 0)
    await host.clock.advance(by: .seconds(120))
    await drain()
    #expect(await count(op) == 3)
  }

  @Test("Pausing stops a timeline loader's timer; resuming fetches once and restarts it")
  func pauseAndResume() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader(scope: .timeline)
    await reader.script(op, Array(repeating: .success(typical), count: 3))
    await appeared(loader, host)

    host.timelinePausedAt = Date(timeIntervalSince1970: 1_795_000_000)
    loader.pauseChanged()
    await drain()
    #expect(host.clock.sleeperCount == 0)
    #expect(await count(op) == 1)

    host.timelinePausedAt = nil
    loader.pauseChanged()
    #expect(await settle { await count(op) == 2 })
    #expect(await host.clock.waitForSleepers(1))
    await host.clock.advance(by: .seconds(60))
    #expect(await settle { await count(op) == 3 })
  }

  // MARK: Cancel on disappear

  @Test("Disappearing cancels a held read: phase unchanged and no failure entry")
  func cancelOnDisappear() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, [.success(typical)])
    await reader.hold(op)
    loader.appear()
    #expect(loader.phase == .loading)
    #expect(await settle { await reader.waitingCount(op) == 1 })

    loader.disappear()
    #expect(await settle { await reader.waitingCount(op) == 0 })
    await drain()
    #expect(loader.phase == .loading)
    #expect(loader.data == nil)
    #expect(host.fakeContext.recorded.isEmpty)
    #expect(host.fakeContext.reports.isEmpty)
    #expect(host.clock.sleeperCount == 0)
  }

  // MARK: Overloaded

  @Test("Overloaded waits max(retryAfter, 1 s) and ignores retry() while waiting")
  func overloaded() async {
    // retryAfter 3 s: nothing at 2.9 s, one read at 3 s.
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, [.failure(serverError(.historyOverloaded, retryAfter: .seconds(3))), .success(typical)])
    await appeared(loader, host, sleepers: 2)
    #expect(loader.phase == .failed(.overloaded(retryAfter: .seconds(3))))
    #expect(loader.isWaitingForOverload)

    loader.retry()
    await drain()
    #expect(await count(op) == 1)

    await host.clock.advance(by: .milliseconds(2_900))
    await drain()
    #expect(await count(op) == 1)
    await host.clock.advance(by: .milliseconds(100))
    #expect(await settle { loader.phase == .loaded })
    #expect(await count(op) == 2)
    #expect(!loader.isWaitingForOverload)

    // retryAfter nil: one read at 1 s.
    let reader2 = StubReader(baseURL: Fixtures.a.baseURL)
    let host2 = FakeHistoryHost(reader: reader2)
    let loader2 = host2.makeLoader()
    await reader2.script(op, [.failure(serverError(.historyOverloaded)), .success(typical)])
    loader2.appear()
    _ = await settle { loader2.phase != .loading }
    #expect(await host2.clock.waitForSleepers(2))
    await host2.clock.advance(by: .milliseconds(999))
    await drain()
    #expect(await reader2.count(op) == 1)
    await host2.clock.advance(by: .milliseconds(1))
    #expect(await settle { loader2.phase == .loaded })
    #expect(await reader2.count(op) == 2)

    // A sub-second retryAfter still waits 1 s.
    let reader3 = StubReader(baseURL: Fixtures.a.baseURL)
    let host3 = FakeHistoryHost(reader: reader3)
    let loader3 = host3.makeLoader()
    await reader3.script(op, [.failure(serverError(.historyOverloaded, retryAfter: .milliseconds(200))),
                              .success(typical)])
    loader3.appear()
    _ = await settle { loader3.phase != .loading }
    #expect(await host3.clock.waitForSleepers(2))
    await host3.clock.advance(by: .milliseconds(500))
    await drain()
    #expect(await reader3.count(op) == 1)
    await host3.clock.advance(by: .milliseconds(500))
    #expect(await settle { await reader3.count(op) == 2 })
  }

  // MARK: Model changed

  @Test("MODEL_CHANGED refetches once silently; a repeat fails and is recorded once")
  func modelChangedOnce() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, [.failure(serverError(.modelChanged)), .success(typical)])
    loader.appear()
    #expect(await settle { loader.phase == .loaded })
    #expect(await count(op) == 2)
    #expect(host.fakeContext.recorded.isEmpty)

    let reader2 = StubReader(baseURL: Fixtures.a.baseURL)
    let host2 = FakeHistoryHost(reader: reader2)
    let loader2 = host2.makeLoader()
    await reader2.script(op, [.failure(serverError(.modelChanged)), .failure(serverError(.modelChanged)),
                              .success(typical)])
    loader2.appear()
    #expect(await settle { loader2.phase == .failed(.modelChanged) })
    await drain()
    #expect(await reader2.count(op) == 2)
    #expect(host2.fakeContext.recorded.count == 1)

    loader2.retry()
    #expect(await settle { loader2.phase == .loaded })
    #expect(await reader2.count(op) == 3)
  }

  // MARK: Range change

  @Test("A range change supersedes the request in flight; the phase is kept until the new result")
  func rangeChangeSupersedes() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, [.success(typical)])
    await appeared(loader, host)
    #expect(loader.data == .series(typical))

    // Hold the 6h read, then change to 24h while it waits.
    await reader.script(FakeHistoryHost.cpuOp(.h6), [.success(typical)])
    await reader.hold(FakeHistoryHost.cpuOp(.h6))
    loader.range = .h6
    #expect(await settle { await reader.waitingCount(FakeHistoryHost.cpuOp(.h6)) == 1 })
    #expect(loader.phase == .loaded)
    #expect(loader.data == .series(typical))

    await reader.script(FakeHistoryHost.cpuOp(.h24), [.success(empty)])
    loader.range = .h24
    #expect(await settle { loader.data == .series(empty) })
    // The superseded 6h read was cancelled; releasing it applies nothing.
    await reader.release(FakeHistoryHost.cpuOp(.h6))
    await drain()
    #expect(loader.data == .series(empty))
    #expect(loader.phase == .loaded)
    #expect(await reader.calls == [op, FakeHistoryHost.cpuOp(.h6), FakeHistoryHost.cpuOp(.h24)])

    // Setting the same range again fetches nothing.
    loader.range = .h24
    await drain()
    #expect(await reader.calls.count == 3)
    #expect(host.fakeContext.recorded.isEmpty)
  }

  @Test("Alert history reads its 24-hour default range")
  func alertHistoryDefaultRange() async {
    let host = FakeHistoryHost(reader: reader)
    let spec = ChartSpecs.alertHistory(timeline: nil)
    let loader = host.makeLoader(spec: spec)
    #expect(loader.effectiveRange == .h24)
    await reader.script("alertHistory:24h", [.failure(.timeout)])
    loader.appear()
    #expect(await settle { loader.phase == .failed(.transport) })
    #expect(await reader.calls == ["alertHistory:24h"])
  }

  // MARK: Never reports

  nonisolated static let failures: [(PulseError, HistoryFailure)] = [
    (serverError(.sourceUnavailable), .sourceUnavailable),
    (serverError(.sourceTimeout), .sourceTimeout),
    (serverError(.targetNotFound), .targetNotFound),
    (serverError(.queryNotApplicable), .notApplicable),
    (serverError(.historyLimitExceeded), .limitExceeded),
    (serverError(.rangeUnsupported), .rangeUnsupported(suggested: nil)),
    (serverError(.internalError), .generic(message: "failed")),
    (.timeout, .transport),
    (.unreachable(.offline), .transport),
    (.bundle(kind: .known(.unparseable), message: "bad"), .bundle(kind: .known(.unparseable))),
  ]

  @Test("Every failure records .history(failureKey) and never reports to the connection")
  func neverReports() async {
    for (error, expected) in Self.failures {
      let reader = StubReader(baseURL: Fixtures.a.baseURL)
      let host = FakeHistoryHost(reader: reader)
      let loader = host.makeLoader()
      await reader.script(op, [.failure(error)])
      loader.appear()
      #expect(await settle { loader.phase == .failed(expected) }, "\(error)")
      #expect(host.fakeContext.recorded.count == 1)
      let entry = host.fakeContext.recorded.first
      #expect(entry?.source == .history("host.cpu.utilization"))
      #expect(entry?.screen == "targetDetail")
      #expect(entry?.error == error)
      #expect(host.fakeContext.reports.isEmpty)
      loader.disappear()
    }

    // QUERY_NOT_FOUND omits the chart: recorded, terminal, the timer stops.
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, [.failure(serverError(.queryNotFound))])
    loader.appear()
    #expect(await settle { loader.phase == .omitted })
    await drain()
    #expect(host.clock.sleeperCount == 0)
    #expect(host.fakeContext.recorded.map(\.source) == [.history("host.cpu.utilization")])
    #expect(host.fakeContext.reports.isEmpty)
    loader.retry()
    loader.refresh()
    await host.clock.advance(by: .seconds(120))
    await drain()
    #expect(await count(op) == 1)
    #expect(loader.phase == .omitted)
  }

  // MARK: Phases

  @Test("Phases follow the transition table")
  func phases() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    #expect(loader.phase == .idle)

    // idle → loading on appear; loaded on success.
    await reader.script(op, [.success(typical)])
    await reader.hold(op)
    loader.appear()
    #expect(loader.phase == .loading)
    await reader.release(op)
    #expect(await settle { loader.phase == .loaded })

    // A fetch with data shown keeps the phase until the result.
    await reader.script(op, [.failure(serverError(.sourceTimeout))])
    await reader.hold(op)
    loader.refresh()
    #expect(await settle { await reader.waitingCount(op) == 1 })
    #expect(loader.phase == .loaded)
    await reader.release(op)
    #expect(await settle { loader.phase == .failed(.sourceTimeout) })
    #expect(loader.data == .series(typical))

    // A retryable failure retries to loaded.
    await reader.script(op, [.success(empty)])
    loader.retry()
    #expect(await settle { loader.data == .series(empty) })
    #expect(loader.phase == .loaded)

    // .cancelled and .incompatible leave the phase unchanged and record nothing.
    await reader.script(op, [.failure(.cancelled), .failure(.incompatible(.serverTooOld))])
    loader.refresh()
    await drain()
    loader.refresh()
    await drain()
    #expect(await count(op) == 5)
    #expect(loader.phase == .loaded)
    #expect(host.fakeContext.recorded.count == 1)

    // A non-retryable failure ignores retry().
    await reader.script(op, [.failure(serverError(.targetNotFound))])
    loader.refresh()
    #expect(await settle { loader.phase == .failed(.targetNotFound) })
    loader.retry()
    await drain()
    #expect(await count(op) == 6)

    // .omitted is terminal.
    await reader.script(op, [.failure(serverError(.queryNotFound))])
    loader.refresh()
    #expect(await settle { loader.phase == .omitted })
    #expect(loader.data == .series(empty))
  }

  @Test("Nothing is issued for another active server, an incompatible state or a different reader")
  func guardRefusals() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    host.fakeContext.active = Fixtures.b
    loader.appear()
    host.fakeContext.active = Fixtures.a
    host.fakeContext.state = .incompatible(.updateServer)
    loader.refresh()
    host.fakeContext.state = .live(lastHeard: .init(timeIntervalSince1970: 1_795_132_800))
    host.current = StubReader(baseURL: Fixtures.b.baseURL)
    loader.refresh()
    await drain()
    #expect(await reader.calls.isEmpty)
    #expect(loader.phase == .idle)
  }

  @Test("A response through a replaced reader is dropped")
  func readerIdentity() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, [.success(typical)])
    await reader.hold(op)
    loader.appear()
    #expect(await settle { await reader.waitingCount(op) == 1 })
    host.current = StubReader(baseURL: Fixtures.a.baseURL)
    await reader.release(op)
    await drain()
    #expect(loader.data == nil)
    #expect(loader.phase == .loading)
  }

  // MARK: Visible count

  @Test("Two appears and one disappear keep the chart fetching")
  func visibleCountBalance() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, Array(repeating: .success(typical), count: 2))
    await appeared(loader, host)
    loader.appear()
    await drain()
    #expect(loader.visibleCount == 2)
    #expect(await count(op) == 1)

    loader.disappear()
    #expect(loader.visibleCount == 1)
    #expect(host.clock.sleeperCount == 1)
    await host.clock.advance(by: .seconds(60))
    #expect(await settle { await count(op) == 2 })

    loader.disappear()
    loader.disappear()
    #expect(loader.visibleCount == 0)
    await drain()
    await host.clock.advance(by: .seconds(120))
    await drain()
    #expect(await count(op) == 2)
  }

  @Test("cancel() stops everything and nothing issues afterwards")
  func cancelDiscards() async {
    let host = FakeHistoryHost(reader: reader)
    let loader = host.makeLoader()
    await reader.script(op, [.success(typical)])
    await appeared(loader, host)
    loader.cancel()
    #expect(loader.visibleCount == 0)
    loader.appear()
    loader.refresh()
    await drain()
    #expect(host.clock.sleeperCount == 0)
    #expect(await count(op) == 1)
  }
}
