import Foundation
import GlanceCore
import PulseKit
import Testing
@testable import GlanceWidgetsUI

@Suite struct WidgetFetchGateTests {
  typealias F = EngineFixtures

  @Test func tenConcurrentTimelinesFetchOnce() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let fetcher = SpyFetcher(.delayed(.milliseconds(300), .success(F.overview("2.0.0"))))
    let gate = WidgetFetchGate()
    let states = await withTaskGroup(of: WidgetState?.self) { group in
      for index in 0..<10 {
        let engine = F.engine(files, fetcher: fetcher, gate: gate,
                              kind: GlanceWidgetKind.allCases[index % GlanceWidgetKind.allCases.count])
        group.addTask { await engine.timeline(selection: .active, now: F.now).entries.first?.state }
      }
      var collected: [WidgetState?] = []
      for await state in group { collected.append(state) }
      return collected
    }
    #expect(fetcher.calls == 1)
    #expect(states.count == 10)
    for state in states {
      guard case .current(let shown) = state else {
        Issue.record("expected current, got \(String(describing: state))")
        continue
      }
      #expect(shown.overview?.appVersion == "2.0.0")
    }
  }

  @Test func cancelledLeaderGivesFollowersNil() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -600, attempt: -600, version: "cached", writer: .app), in: dir)
    let fetcher = SpyFetcher(.hang)
    let gate = WidgetFetchGate()
    let engine = F.engine(files, fetcher: fetcher, gate: gate)

    let leader = Task { await engine.timeline(selection: .active, now: F.now).entries.first?.state }
    try await Self.until { fetcher.calls == 1 }
    let followers = (0..<3).map { _ in
      Task { await engine.timeline(selection: .active, now: F.now).entries.first?.state }
    }
    try await Self.until { await gate.waitingCount(for: F.key) == 3 }

    leader.cancel()
    _ = await leader.value
    for follower in followers {
      guard case .current(let shown) = await follower.value else {
        Issue.record("follower should use the cache as read")
        continue
      }
      #expect(shown.overview?.appVersion == "cached")
    }
    #expect(fetcher.calls == 1)
    #expect(files.readSnapshots(for: F.key).widget == nil)
    #expect(await gate.waitingCount(for: F.key) == 0)
    // The gate is free again: the next call leads.
    #expect(await gate.begin(F.key, now: F.now).isLeader)
  }

  @Test func followerReceivesTheLeadersResult() async {
    let gate = WidgetFetchGate()
    #expect(await gate.begin(F.key, now: F.now).isLeader)
    let follower = Task { await gate.begin(F.key, now: F.now) }
    while await gate.waitingCount(for: F.key) == 0 { await Task.yield() }
    let result = F.snap(fetched: 0, attempt: 0, writer: .widget)
    await gate.end(F.key, result: result)
    guard case .follower(let published) = await follower.value else {
      Issue.record("expected follower")
      return
    }
    #expect(published == result)
    #expect(await gate.begin(F.other, now: F.now).isLeader)
  }

  static func until(_ condition: @Sendable () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await condition()) {
      guard ContinuousClock.now < deadline else { throw CancellationError() }
      try await Task.sleep(for: .milliseconds(5))
    }
  }
}

extension WidgetFetchGate.Role {
  var isLeader: Bool {
    if case .leader = self { true } else { false }
  }
}
