import Foundation
import PulseTestSupport
import Testing
@testable import Notifications

@MainActor
@Suite("TokenWaiter", .timeLimit(.minutes(1)))
struct TokenWaiterTests {
  let token = Data(repeating: 0, count: 32)

  @Test("deliver resumes every waiter with the token")
  func deliverResumesAll() async {
    let clock = TestClock()
    let waiter = TokenWaiter(clock: clock)
    let tasks = (0..<3).map { _ in Task { @MainActor in await waiter.wait(.seconds(5)) } }
    #expect(await mainEventually { waiter.waiterCount == 3 })
    waiter.deliver(token)
    for task in tasks { #expect(await task.value == token) }
    #expect(waiter.waiterCount == 0)
  }

  @Test("A waiter gets nil when the limit passes")
  func timeoutReturnsNil() async {
    let clock = TestClock()
    let waiter = TokenWaiter(clock: clock)
    let task = Task { @MainActor in await waiter.wait(.seconds(5)) }
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .seconds(4))
    #expect(waiter.waiterCount == 1)
    await clock.advance(by: .seconds(1))
    #expect(await task.value == nil)
    #expect(waiter.waiterCount == 0)
  }

  @Test("A failure (deliver nil) resumes waiters with nil before the limit")
  func failureDeliverNilResumes() async {
    let clock = TestClock()
    let waiter = TokenWaiter(clock: clock)
    let task = Task { @MainActor in await waiter.wait(.seconds(5)) }
    #expect(await clock.waitForSleepers(1))
    waiter.deliver(nil)
    #expect(await task.value == nil)
    #expect(clock.now.offset == .zero)
  }

  @Test("Each waiter resumes exactly once, and a later waiter waits for the next token")
  func eachWaiterResumesOnce() async {
    let clock = TestClock()
    let waiter = TokenWaiter(clock: clock)
    let first = Task { @MainActor in await waiter.wait(.seconds(5)) }
    #expect(await clock.waitForSleepers(1))
    waiter.deliver(token)
    #expect(await first.value == token)
    // The timer was cancelled; a second delivery and the limit passing resume nothing twice.
    #expect(await mainEventually { clock.sleeperCount == 0 })
    waiter.deliver(nil)
    await clock.advance(by: .seconds(10))

    let other = Data(repeating: 1, count: 32)
    let second = Task { @MainActor in await waiter.wait(.seconds(5)) }
    #expect(await clock.waitForSleepers(1))
    waiter.deliver(other)
    #expect(await second.value == other)

    let third = Task { @MainActor in await waiter.wait(.seconds(5)) }
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .seconds(5))
    #expect(await third.value == nil)
    waiter.deliver(token)
    #expect(waiter.waiterCount == 0)
  }
}
