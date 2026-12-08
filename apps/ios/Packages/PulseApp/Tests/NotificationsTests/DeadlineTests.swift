import Foundation
import PulseTestSupport
import Synchronization
import Testing
@testable import Notifications

@Suite("Deadline", .timeLimit(.minutes(1)))
struct DeadlineTests {
  @Test("The body finishing first returns its value")
  func bodyWinsReturnsValue() async {
    let clock = TestClock()
    let value = await Deadline.run(.seconds(4), clock: clock) { 42 }
    #expect(value == 42)
  }

  @Test("The deadline winning returns nil and cancels the body")
  func deadlineWinsReturnsNilAndCancelsBody() async {
    let clock = TestClock()
    let bodyClock = TestClock()
    let cancelled = Mutex(false)
    let task = Task {
      await Deadline.run(.seconds(4), clock: clock) { () -> Int in
        do {
          try await bodyClock.sleep(for: .seconds(60))
          return 1
        } catch {
          cancelled.withLock { $0 = true }
          return 2
        }
      }
    }
    #expect(await clock.waitForSleepers(1))
    #expect(await bodyClock.waitForSleepers(1))
    await clock.advance(by: .seconds(4))
    let value = await task.value
    #expect(value == nil)
    #expect(cancelled.withLock { $0 })
  }
}
