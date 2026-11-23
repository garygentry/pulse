import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

@MainActor
@Suite("Timeline toolbar")
struct TimelineToolbarTests {
  let reader = StubReader(baseURL: Fixtures.a.baseURL)
  let context = FakeStoreContext(active: Fixtures.a)
  let clock = TestClock()

  static let alertOp = "alertHistory:24h"
  static let probeOp = "estateHistory:engine.active-series:24h"
  static let checkOp = "checkHistory:ep-a:24h"

  let alertSpec = ChartSpecs.alertHistory(timeline: nil)
  let probeSpec = ChartSpec(source: .estate(query: .engineActiveSeries), offeredRanges: [], defaultRange: nil)
  let checkSpec = ChartSpec(source: .checks(endpoint: "ep-a"), offeredRanges: [], defaultRange: nil)

  private func makeSession() async throws -> MonitoringSession {
    await reader.script("overview", [.success(try TestPayloads.overview())])
    let alerts = try TestPayloads.payload(.alertHistory, as: IntervalHistoryPayload.self)
    let probe = try TestPayloads.payload(.estateHistory, as: HistoryPayload.self)
    let check = try TestPayloads.payload(.checkHistory, as: EndpointHistoryPayload.self)
    await reader.script(Self.alertOp, Array(repeating: .success(alerts), count: 4))
    await reader.script(Self.probeOp, Array(repeating: .success(probe), count: 4))
    await reader.script(Self.checkOp, Array(repeating: .success(check), count: 4))
    let reader = self.reader
    return MonitoringSession(server: Fixtures.a, context: context, readerResolver: { reader }, clock: clock,
                             wallClock: { Date(timeIntervalSince1970: 1_795_132_800) })
  }

  private func count(_ op: String) async -> Int { await reader.count(op) }

  private func counts(_ ops: String...) async -> [Int] {
    var result: [Int] = []
    for op in ops { result.append(await reader.count(op)) }
    return result
  }

  @Test("Pause stops every Timeline loader; resume restarts only the on-screen ones")
  func pauseAndResume() async throws {
    let session = try await makeSession()
    let loaders = TimelineLoaders(session: session)
    var announced: [String] = []
    let record: (AttributedString) -> Void = { announced.append(String($0.characters)) }

    let alerts = loaders.show(alertSpec)
    let probe = loaders.show(probeSpec)
    let check = loaders.show(checkSpec)
    #expect(await settle { await counts(Self.alertOp, Self.probeOp, Self.checkOp) == [1, 1, 1] })
    #expect(alerts.scope == .timeline && alerts.range == .h24)

    // The check lane scrolls away.
    loaders.hide(checkSpec)
    #expect(check.visibleCount == 0)

    TimelineActions.pause(session: session, loaders: loaders, announce: record)
    #expect(session.timelinePausedAt == Date(timeIntervalSince1970: 1_795_132_800))
    #expect([alerts, probe, check].allSatisfy { $0.visibleCount == 0 })
    #expect(loaders.appeared.isEmpty)

    // Paused: no tick and no newly shown lane issues a request.
    await clock.advance(by: .seconds(180))
    loaders.show(checkSpec)
    loaders.hide(checkSpec)
    loaders.refreshOnScreen()
    await drain()
    #expect(await count(Self.alertOp) == 1)
    #expect(await count(Self.probeOp) == 1)
    #expect(await count(Self.checkOp) == 1)

    TimelineActions.resume(session: session, loaders: loaders, announce: record)
    #expect(session.timelinePausedAt == nil)
    #expect(await settle { await counts(Self.alertOp, Self.probeOp) == [2, 2] })
    await drain()
    #expect(await count(Self.alertOp) == 2)
    #expect(await count(Self.checkOp) == 1)
    #expect(alerts.visibleCount == 1 && probe.visibleCount == 1 && check.visibleCount == 0)
    #expect(announced == ["Live updates paused", "Live updates resumed"])
  }

  @Test("Pausing twice or resuming while live changes nothing")
  func idempotentToggles() async throws {
    let session = try await makeSession()
    let loaders = TimelineLoaders(session: session)
    var announced = 0
    let record: (AttributedString) -> Void = { _ in announced += 1 }
    TimelineActions.resume(session: session, loaders: loaders, announce: record)
    #expect(announced == 0)
    TimelineActions.pause(session: session, loaders: loaders, announce: record)
    TimelineActions.pause(session: session, loaders: loaders, announce: record)
    #expect(announced == 1)
  }

  @Test("Leaving the Timeline disappears every loader")
  func leaveDisappearsAll() async throws {
    let session = try await makeSession()
    let loaders = TimelineLoaders(session: session)
    let alerts = loaders.show(alertSpec)
    let check = loaders.show(checkSpec)
    #expect(await settle { await counts(Self.alertOp, Self.checkOp) == [1, 1] })
    loaders.leave()
    #expect(alerts.visibleCount == 0 && check.visibleCount == 0)
    #expect(loaders.onScreen.isEmpty)
  }

  @Test("The range picker offers the alert history's ranges plus the current one, in contract order")
  func offeredRanges() throws {
    let timeline = try TestPayloads.timeline()
    let offered = HistoryRanges.offered(for: .alerts, timeline: timeline)
    let ranges = TimelineActions.offeredRanges(timeline: timeline, current: .h24)
    #expect(ranges == RangeID.allCases.filter { offered.contains($0) || $0 == .h24 })
    #expect(TimelineActions.offeredRanges(timeline: nil, current: .h6) == [.h6])
  }
}
