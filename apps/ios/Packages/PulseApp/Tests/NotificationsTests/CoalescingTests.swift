import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

/// At most one PUT in flight, plus at most one follow-up carrying the latest values.
@MainActor
@Suite("Refresh coalescing", .timeLimit(.minutes(1)))
struct CoalescingTests {
  /// Waits until a PUT is executing. While `inFlight` is observed true on the main actor, the request has been built
  /// and its completion has not run yet, so whatever the test does next happens during the flight.
  func waitForFlight(_ h: PushMockHarness) async -> Bool {
    await mainEventually { h.controller.coalescer.inFlight }
  }

  @Test("A token change during an in-flight PUT produces exactly one follow-up with the latest token")
  func coalescing() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    h.controller.requestRefresh(.activation, origin: .activation)
    #expect(await waitForFlight(h))
    h.controller.simulateTokenCallback(StubPlatform.placeholderToken + Data([0x01]))
    h.controller.simulateTokenCallback(StubPlatform.placeholderToken + Data([0x02]))
    #expect(h.controller.coalescer.followUpReason == .tokenChanged)
    await h.controller.lane.drain()
    await h.controller.lane.drain()
    let puts = h.requests(.deviceRegister)
    #expect(puts.count == 2)
    #expect(try h.storedRecord()?.confirmedApnsTokenHex?.hasSuffix("02") == true)
    let body = try #require(puts.last?.redactedBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect((json["apnsToken"] as? String)?.hasSuffix("000002") == true)
    await h.stop()
  }

  @Test("Two preference changes during a flight give one follow-up with the latest values")
  func preferencesDuringFlightGiveOneFollowUp() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    h.controller.requestRefresh(.activation, origin: .activation)
    #expect(await waitForFlight(h))
    let first = NotificationPreferences(critical: true, warning: false, info: true)
    let latest = NotificationPreferences(critical: true, warning: false, info: false)
    h.controller.perform(.setPreferences(first))
    h.controller.perform(.setPreferences(latest))
    #expect(h.controller.coalescer.followUpReason == .preferencesChanged)
    await h.controller.lane.drain()
    await h.controller.lane.drain()
    #expect(h.requests(.deviceRegister).count == 2)
    #expect(try h.storedRecord()?.confirmedPreferences == latest)
    #expect(h.controller.coalescer.isBusy == false)
    await h.stop()
  }

  @Test("A tokenChanged refresh is a no-op when the token is already confirmed and nothing is pending")
  func tokenChangedNoOpWhenConfirmed() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    h.controller.requestRefresh(.tokenChanged, origin: .demand)
    await h.controller.lane.drain()
    h.controller.perform(.tokenChanged(StubPlatform.placeholderToken))
    await h.controller.lane.drain()
    #expect(h.requests(.deviceRegister).isEmpty)
    #expect(h.controller.coalescer.isBusy == false)
    #expect(h.controller.machine.phase == .registered)
    await h.stop()
  }
}
