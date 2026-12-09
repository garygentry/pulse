import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

@Suite("BackgroundRun", .timeLimit(.minutes(1)))
@MainActor
struct BackgroundRunTests {
  /// A harness seeded with a confirmed pairing (unless `paired` is false); not started — the run starts it.
  private func harness(paired: Bool = true, scenarios: [MockOperation: String] = [:]) async throws
    -> CoordinatorHarness {
    let h = try await CoordinatorHarness.start(scenarios: scenarios, registrar: SilentRegistrar()) { base in
      if paired { try seedRecord(base) }
    }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    return h
  }

  private func scheduler(_ h: CoordinatorHarness) -> StubBackgroundScheduler {
    h.platform.scheduler as! StubBackgroundScheduler
  }

  @Test("A successful run refreshes once and completes the task once, successfully")
  func completesOnceOnSuccess() async throws {
    let h = try await harness()
    defer { Task { await h.stop() } }
    let task = StubBackgroundTask()
    await h.coordinator.handleBackgroundRefresh(task)
    #expect(task.completions == [true])
    #expect(h.requests(.deviceRegister).count == 1)
    task.expire()
    await drainMainActor()
    #expect(task.completions == [true])
  }

  @Test("With no pairing the run is skipped and completes once")
  func completesOnceOnSkip() async throws {
    let h = try await harness(paired: false)
    defer { Task { await h.stop() } }
    let task = StubBackgroundTask()
    await h.coordinator.handleBackgroundRefresh(task)
    #expect(task.completions == [true])
    #expect(h.requests(.deviceRegister).isEmpty)
    #expect(scheduler(h).cancels >= 1)
    #expect(h.coordinator.defaults.lastBackgroundRunAt == nil)
  }

  @Test("Expiry cancels the running PUT and completes the task once, unsuccessfully")
  func completesOnceOnExpiry() async throws {
    let h = try await harness(scenarios: [.deviceRegister: "timeout"])
    defer { Task { await h.stop() } }
    let task = StubBackgroundTask()
    let run = Task { @MainActor in await h.coordinator.handleBackgroundRefresh(task) }
    #expect(await mainWithin { h.controller.coalescer.inFlight })
    task.expire()
    await run.value
    #expect(task.completions == [false])
    #expect(h.coordinator.defaults.lastBackgroundRunAt == PushMockHarness.now)
    #expect(h.coordinator.pairingRecord?.lastRefreshAt == PairingFixtures.registeredAt)
  }

  @Test("A run records lastBackgroundRunAt")
  func setsLastBackgroundRunAt() async throws {
    let h = try await harness()
    defer { Task { await h.stop() } }
    #expect(h.coordinator.defaults.lastBackgroundRunAt == nil)
    await h.coordinator.handleBackgroundRefresh(StubBackgroundTask())
    #expect(h.coordinator.defaults.lastBackgroundRunAt == PushMockHarness.now)
  }

  @Test("A run resubmits for 24 h after the last refresh")
  func resubmitsAtLastRefreshPlus24h() async throws {
    let h = try await harness()
    defer { Task { await h.stop() } }
    await h.coordinator.handleBackgroundRefresh(StubBackgroundTask())
    let last = try #require(h.coordinator.pairingRecord?.lastRefreshAt)
    #expect(last == PushMockHarness.now)
    #expect(scheduler(h).submits.last == last.addingTimeInterval(Timing.pushBackgroundRefresh.pushSeconds))
  }
}
