import Foundation
import PulseKit
import Testing
@testable import Notifications

@MainActor
@Suite("BackgroundRefresh", .timeLimit(.minutes(1)))
struct BackgroundRefreshTests {
  nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
  nonisolated static let day: TimeInterval = 24 * 60 * 60

  func refresh(_ scheduler: StubBackgroundScheduler) -> BackgroundRefresh {
    BackgroundRefresh(scheduler: scheduler, wallClock: { Self.now })
  }

  @Test("No pairing cancels the pending request")
  func nilCancels() {
    let scheduler = StubBackgroundScheduler()
    refresh(scheduler).submitNext(lastRefreshAt: nil)
    #expect(scheduler.cancels == 1)
    #expect(scheduler.submits.isEmpty)
  }

  @Test("The earliest begin date is the last refresh plus 24 h")
  func earliestIsLastRefreshPlus24h() {
    let scheduler = StubBackgroundScheduler()
    let last = Self.now.addingTimeInterval(-3600)
    refresh(scheduler).submitNext(lastRefreshAt: last)
    #expect(scheduler.submits == [last.addingTimeInterval(Self.day)])
    #expect(Timing.pushBackgroundRefresh.pushSeconds == Self.day)
  }

  @Test("The earliest begin date is never before now")
  func earliestFlooredAtNow() {
    let scheduler = StubBackgroundScheduler()
    refresh(scheduler).submitNext(lastRefreshAt: Self.now.addingTimeInterval(-2 * Self.day))
    #expect(scheduler.submits == [Self.now])
  }

  @Test("A failed submit is only logged")
  func submitFailureOnlyLogs() async throws {
    let start = Date()
    let scheduler = StubBackgroundScheduler(failSubmit: true)
    refresh(scheduler).submitNext(lastRefreshAt: Self.now)
    #expect(scheduler.submits.isEmpty)
    #expect(scheduler.cancels == 0)
    #expect(try await PushLogReader.contains("push.bg.submit outcome=failed", since: start))
  }

  @Test("A background run completes its task at most once")
  func backgroundRunCompletesOnce() {
    let task = StubBackgroundTask()
    let run = BackgroundRun(task)
    run.complete(success: true)
    run.complete(success: false)
    #expect(task.completions == [true])
  }
}
