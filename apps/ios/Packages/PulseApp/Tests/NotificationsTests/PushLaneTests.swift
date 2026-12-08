import Foundation
import PulseTestSupport
import Testing
@testable import Notifications

/// Records what lane jobs observed, on the main actor.
@MainActor
final class LaneLog {
  var items: [String] = []
}

/// Yields on the main actor until `condition` holds or the budget runs out.
@MainActor
func mainEventually(_ condition: () -> Bool, yields: Int = 10_000) async -> Bool {
  for _ in 0..<yields {
    if condition() { return true }
    await Task.yield()
  }
  return condition()
}

@MainActor
@Suite("PushLane", .timeLimit(.minutes(1)))
struct PushLaneTests {
  @Test("Jobs enqueued in sequence run in that order, one at a time")
  func runsFIFOForSequentialEnqueues() async {
    let lane = PushLane()
    let log = LaneLog()
    for n in 1...5 {
      lane.enqueue {
        log.items.append("start \(n)")
        for _ in 0..<10 { await Task.yield() }
        log.items.append("end \(n)")
      }
    }
    await lane.drain()
    #expect(log.items == (1...5).flatMap { ["start \($0)", "end \($0)"] })
  }

  @Test("run returns the job's value")
  func runReturnsValue() async {
    let lane = PushLane()
    let value = await lane.run { () -> Int in
      await Task.yield()
      return 42
    }
    #expect(value == 42)
  }

  @Test("drain returns only after every earlier job has finished")
  func drainWaitsForEarlierJobs() async {
    let lane = PushLane()
    let clock = TestClock()
    let log = LaneLog()
    lane.enqueue {
      try? await clock.sleep(for: .seconds(1))
      log.items.append("job")
    }
    let drained = Task { @MainActor in
      await lane.drain()
      log.items.append("drained")
    }
    #expect(await clock.waitForSleepers(1))
    for _ in 0..<100 { await Task.yield() }
    #expect(log.items.isEmpty)
    await clock.advance(by: .seconds(1))
    await drained.value
    #expect(log.items == ["job", "drained"])
  }

  @Test("cancelCurrent cancels the running job and not the queued ones")
  func cancelCurrentCancelsRunningJobOnly() async {
    let lane = PushLane()
    let clock = TestClock()
    let log = LaneLog()
    lane.enqueue {
      do {
        try await clock.sleep(for: .seconds(60))
        log.items.append("first finished")
      } catch {
        log.items.append("first cancelled")
      }
    }
    lane.enqueue { log.items.append(Task.isCancelled ? "second cancelled" : "second ran") }
    #expect(await clock.waitForSleepers(1))
    #expect(lane.current != nil)
    lane.cancelCurrent()
    await lane.drain()
    #expect(log.items == ["first cancelled", "second ran"])
  }

  @Test("A started job runs to the end even when the caller is cancelled")
  func jobCompletesWhenCallerCancelled() async {
    let lane = PushLane()
    let clock = TestClock()
    let log = LaneLog()
    let caller = Task { @MainActor in
      await lane.run { () -> String in
        do {
          try await clock.sleep(for: .seconds(1))
          log.items.append("completed")
          return "done"
        } catch {
          log.items.append("cancelled")
          return "cancelled"
        }
      }
    }
    #expect(await clock.waitForSleepers(1))
    caller.cancel()
    for _ in 0..<100 { await Task.yield() }
    #expect(clock.sleeperCount == 1)
    await clock.advance(by: .seconds(1))
    #expect(await caller.value == "done")
    #expect(log.items == ["completed"])
  }

  @Test("depth counts queued and running jobs")
  func depthCountsQueuedAndRunning() async {
    let lane = PushLane()
    let clock = TestClock()
    #expect(lane.depth == 0)
    for _ in 0..<3 { lane.enqueue { try? await clock.sleep(for: .seconds(1)) } }
    #expect(lane.depth == 3)
    #expect(await clock.waitForSleepers(1))
    #expect(lane.depth == 3)
    await clock.advance(by: .seconds(1))
    #expect(await mainEventually { lane.depth == 2 })
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .seconds(1))
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .seconds(1))
    #expect(await mainEventually { lane.depth == 0 && lane.current == nil })
  }
}
