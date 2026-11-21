import Foundation
import Synchronization
import Testing
@testable import ConnectionStore

/// The FIFO mutation lane: submission order, one job at a time, and jobs that outlive a cancelled caller.
@Suite struct SerialLaneTests {
  @MainActor
  @Test("100 jobs submitted in sequence from the main actor complete in submission order, one at a time")
  func submissionOrder() async {
    let lane = SerialLane()
    let order = Recorder<Int>()
    let running = Mutex<(now: Int, peak: Int)>((0, 0))
    var tasks: [Task<Int, Never>] = []
    for index in 0..<100 {
      let yields = Int.random(in: 0...16)
      tasks.append(Task { @MainActor in
        await lane.run { () async -> Int in
          running.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
          for _ in 0..<yields { await Task.yield() }
          order.append(index)
          running.withLock { $0.now -= 1 }
          return index
        }
      })
    }
    var results: [Int] = []
    for task in tasks { results.append(await task.value) }
    #expect(results == Array(0..<100))
    #expect(order.values == Array(0..<100))
    #expect(running.withLock { $0.peak } == 1)
  }

  @Test("a suspended job holds the lane until it finishes")
  func suspendedJobBlocksNext() async {
    let lane = SerialLane()
    let gate = Gate()
    let order = Recorder<String>()
    let first = Task {
      await lane.run { () async -> Void in
        order.append("first.start")
        await gate.wait()
        order.append("first.end")
      }
    }
    #expect(await settle { order.values == ["first.start"] })
    let second = Task { await lane.run { () async -> Void in order.append("second") } }
    for _ in 0..<200 { await Task.yield() }
    #expect(order.values == ["first.start"])
    gate.open()
    await first.value
    await second.value
    #expect(order.values == ["first.start", "first.end", "second"])
  }

  @Test("a cancelled caller's job still runs to completion and the caller gets the result")
  func cancelledCallerJobCompletes() async {
    let lane = SerialLane()
    let gate = Gate()
    let order = Recorder<String>()
    let sawCancellation = Mutex<Bool?>(nil)
    let caller = Task {
      await lane.run { () async -> Int in
        order.append("start")
        await gate.wait()
        sawCancellation.withLock { $0 = Task.isCancelled }
        order.append("end")
        return 7
      }
    }
    #expect(await settle { order.values == ["start"] })
    caller.cancel()
    gate.open()
    #expect(await caller.value == 7)
    #expect(order.values == ["start", "end"])
    #expect(sawCancellation.withLock { $0 } == false)
  }

  @Test("a job submitted by an already-cancelled task still runs")
  func cancelledBeforeEnqueue() async {
    let lane = SerialLane()
    let ran = Recorder<Int>()
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await lane.run { () async -> Int in ran.append(1); return 1 }
    }
    #expect(await task.value == 1)
    #expect(ran.values == [1])
  }

  @Test("a typed error from a job reaches the caller and the lane keeps running")
  func typedErrorPropagates() async {
    let lane = SerialLane()
    let id = RecordFixtures.id(1)
    await #expect(throws: StoreError.unknownServer(id)) {
      try await lane.run { () async throws(StoreError) -> Int in throw .unknownServer(id) }
    }
    #expect(await lane.run { () async -> Int in 2 } == 2)
  }
}
