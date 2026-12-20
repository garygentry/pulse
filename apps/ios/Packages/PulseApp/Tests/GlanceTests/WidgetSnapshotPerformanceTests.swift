import Foundation
import GlanceCore
import PulseKit
import Testing
@testable import GlanceWidgetsUI

/// `snapshot(selection:now:)` from a warm cache stays inside the widget snapshot budget and never waits on the network.
@Suite struct WidgetSnapshotPerformanceTests {
  typealias F = EngineFixtures

  @Test func medianWarmSnapshotIsWithinBudget() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -60, attempt: -60, writer: .app), in: dir)
    try F.write(F.snap(fetched: -30, attempt: -30, writer: .widget), in: dir)
    let fetcher = SpyFetcher(.hang)
    let engine = F.engine(files, fetcher: fetcher)
    _ = await engine.snapshot(selection: .active, now: F.now)

    let clock = ContinuousClock()
    var samples: [Duration] = []
    for _ in 0..<20 {
      let elapsed = await clock.measure { _ = await engine.snapshot(selection: .active, now: F.now) }
      samples.append(elapsed)
    }
    samples.sort()
    let median = samples[samples.count / 2]
    #expect(median <= .milliseconds(100), "median \(median)")
    #expect(fetcher.calls == 0)
  }
}
