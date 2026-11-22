import Foundation
import Testing
import PulseTestSupport

@MainActor
private final class WakeLog {
  var order: [Int] = []
}

@Suite(.timeLimit(.minutes(1))) struct TestClockTests {
  @Test("Time moves only when advanced")
  func advanceMovesNow() async {
    let clock = TestClock()
    #expect(clock.now == TestClock.Instant(offset: .zero))
    await clock.advance(by: .seconds(3))
    #expect(clock.now.offset == .seconds(3))
    await clock.advance(to: TestClock.Instant(offset: .seconds(1)))
    #expect(clock.now.offset == .seconds(3))
  }

  @Test("A sleeper wakes only once its deadline is reached")
  func sleeperWakesAtDeadline() async throws {
    let clock = TestClock()
    let sleeper = Task { try await clock.sleep(for: .seconds(10)) }
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .milliseconds(9_900))
    #expect(clock.sleeperCount == 1)
    await clock.advance(by: .milliseconds(100))
    try await sleeper.value
    #expect(clock.sleeperCount == 0)
  }

  @MainActor
  @Test("Sleepers wake in deadline order across one advance")
  func sleepersWakeInDeadlineOrder() async throws {
    let clock = TestClock()
    let log = WakeLog()
    var tasks: [Task<Void, any Error>] = []
    for seconds in [3, 1, 2] {
      tasks.append(Task { @MainActor in
        try await clock.sleep(for: .seconds(seconds))
        log.order.append(seconds)
      })
      #expect(await clock.waitForSleepers(tasks.count))
    }
    #expect(clock.nextDeadline == TestClock.Instant(offset: .seconds(1)))
    await clock.advance(by: .seconds(5))
    for task in tasks { try await task.value }
    #expect(log.order == [1, 2, 3])
  }

  @MainActor
  @Test("Equal deadlines wake in registration order")
  func tiesWakeInRegistrationOrder() async throws {
    let clock = TestClock()
    let log = WakeLog()
    var tasks: [Task<Void, any Error>] = []
    for n in 0..<4 {
      tasks.append(Task { @MainActor in
        try await clock.sleep(for: .seconds(1))
        log.order.append(n)
      })
      #expect(await clock.waitForSleepers(n + 1))
    }
    await clock.advance(by: .seconds(1))
    for task in tasks { try await task.value }
    #expect(log.order == [0, 1, 2, 3])
  }

  @Test("A sleep with a past deadline returns at once")
  func pastDeadlineReturnsImmediately() async throws {
    let clock = TestClock(now: .seconds(5))
    try await clock.sleep(until: TestClock.Instant(offset: .seconds(2)))
    try await clock.sleep(until: clock.now)
    #expect(clock.sleeperCount == 0)
  }

  @Test("Cancellation before sleeping throws CancellationError")
  func cancelledBeforeSleep() async {
    let clock = TestClock()
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      try await clock.sleep(for: .seconds(1))
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(clock.sleeperCount == 0)
  }

  @Test("Cancellation during a sleep throws CancellationError and removes the sleeper")
  func cancelledDuringSleep() async {
    let clock = TestClock()
    let task = Task { try await clock.sleep(for: .seconds(1)) }
    #expect(await clock.waitForSleepers(1))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(clock.sleeperCount == 0)
  }

  @Test("waitForSleepers returns false when the count is never reached")
  func waitForSleepersTimesOut() async {
    let clock = TestClock()
    #expect(await clock.waitForSleepers(1, maxYields: 50) == false)
  }

  @Test("The wall clock follows the test clock")
  func wallClockFollowsOffset() async {
    let clock = TestClock()
    let base = Date(timeIntervalSince1970: 1_000)
    let wall = clock.wallClock(base: base)
    #expect(wall() == base)
    await clock.advance(by: .milliseconds(1_500))
    #expect(wall() == base.addingTimeInterval(1.5))
  }
}
