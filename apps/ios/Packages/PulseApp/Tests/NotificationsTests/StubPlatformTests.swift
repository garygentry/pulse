import Foundation
import NotificationsCore
import Synchronization
import Testing
import UserNotifications
@testable import Notifications

@MainActor
final class RecordingSink: APNsTokenSink {
  var tokens: [Data] = []
  var failures = 0
  func didReceiveAPNsToken(_ token: Data) { tokens.append(token) }
  func didFailAPNs(_ error: any Error) { failures += 1 }
}

/// Yields until `condition` holds or the budget runs out.
@MainActor
func eventually(_ condition: () -> Bool, yields: Int = 10_000) async -> Bool {
  for _ in 0..<yields {
    if condition() { return true }
    await Task.yield()
  }
  return condition()
}

private let notDetermined = PermissionSnapshot(
  authorization: .notDetermined, lockScreen: .notSupported, notificationCenter: .notSupported,
  alertStyle: .disabled, timeSensitive: .notSupported)

@Suite("StubPlatform")
@MainActor
struct StubPlatformTests {
  @Test("The registrar delivers its token to the attached sink")
  func registrarDeliversToAttachedSink() async {
    let sink = RecordingSink()
    let registrar = StubRemoteRegistrar(token: StubPlatform.placeholderToken)
    registrar.attach(sink: sink)
    registrar.register()
    #expect(await eventually { !sink.tokens.isEmpty })
    #expect(sink.tokens == [StubPlatform.placeholderToken])
    #expect(sink.failures == 0)
  }

  @Test("A nil token calls didFailAPNs")
  func nilTokenCallsDidFailAPNs() async {
    let sink = RecordingSink()
    let registrar = StubRemoteRegistrar(token: nil)
    registrar.attach(sink: sink)
    registrar.register()
    #expect(await eventually { sink.failures == 1 })
    #expect(sink.tokens.isEmpty)
  }

  @Test("register increments the count")
  func registerCountIncrements() {
    let registrar = StubRemoteRegistrar(token: nil)
    #expect(registrar.registerCount == 0)
    registrar.register()
    registrar.register()
    #expect(registrar.registerCount == 2)
  }

  @Test("Asking from notDetermined authorizes when granting")
  func grantsWhenAskedAuthorizes() async throws {
    let center = StubNotificationCenterClient(permission: notDetermined, grantsWhenAsked: true)
    #expect(try await center.requestAuthorization([.alert, .sound, .badge]))
    #expect(await center.notificationSettings() == .grantedForStub)
    #expect(center.calls.authorizationRequests == 1)
  }

  @Test("Asking from notDetermined denies when not granting")
  func deniesWhenNotGranting() async throws {
    let center = StubNotificationCenterClient(permission: notDetermined, grantsWhenAsked: false)
    #expect(try await center.requestAuthorization([.alert]) == false)
    #expect(await center.notificationSettings().authorization == .denied)
    // A later request returns the current authorisation and does not flip it.
    #expect(try await center.requestAuthorization([.alert]) == false)
    #expect(center.calls.authorizationRequests == 2)
  }

  @Test("With forwarding, the four delivery calls reach the forwarded client")
  func forwardingForwardsFourDeliveryCalls() async throws {
    let inner = StubNotificationCenterClient(permission: .grantedForStub)
    let outer = StubNotificationCenterClient(permission: notDetermined, forwarding: inner)
    outer.setCategories([UNNotificationCategory(identifier: "C", actions: [], intentIdentifiers: [])])
    outer.removeAllDelivered()
    try await outer.setBadgeCount(3)
    try await outer.add(UNNotificationRequest(identifier: "r1", content: UNMutableNotificationContent(), trigger: nil))
    #expect(inner.calls.categoryIDs == [["C"]])
    #expect(inner.calls.removeAllDelivered == 1)
    #expect(inner.calls.badgeCounts == [3])
    #expect(inner.calls.addedIdentifiers == ["r1"])
    #expect(outer.calls == StubNotificationCenterClient.Calls())
    // Permission stays the outer stub's.
    #expect(await outer.notificationSettings() == notDetermined)
  }

  @Test("Without forwarding, the delivery calls are recorded")
  func recordsWithoutForwarding() async throws {
    let center = StubNotificationCenterClient(permission: .grantedForStub)
    center.setCategories([UNNotificationCategory(identifier: "A", actions: [], intentIdentifiers: []),
                          UNNotificationCategory(identifier: "B", actions: [], intentIdentifiers: [])])
    center.removeAllDelivered()
    try await center.setBadgeCount(0)
    try await center.setBadgeCount(2)
    try await center.add(UNNotificationRequest(identifier: "x", content: UNMutableNotificationContent(), trigger: nil))
    #expect(center.calls.categoryIDs == [["A", "B"]])
    #expect(center.calls.removeAllDelivered == 1)
    #expect(center.calls.badgeCounts == [0, 2])
    #expect(center.calls.addedIdentifiers == ["x"])
  }

  @Test("The scheduler records submits and cancels, and can fail")
  func schedulerRecordsSubmitsAndCancels() throws {
    let scheduler = StubBackgroundScheduler()
    let date = Date(timeIntervalSince1970: 1_000)
    try scheduler.submit(earliest: date)
    scheduler.cancel()
    #expect(scheduler.submits == [date])
    #expect(scheduler.cancels == 1)
    let failing = StubBackgroundScheduler(failSubmit: true)
    #expect(throws: StubBackgroundScheduler.SubmitFailed.self) { try failing.submit(earliest: date) }
    #expect(failing.submits.isEmpty)
  }

  @Test("expire fires the stored handler; completions are recorded")
  func taskExpireFiresHandler() {
    let task = StubBackgroundTask()
    let fired = FiredFlag()
    task.expire()  // no handler yet: no-op
    task.setExpirationHandler { fired.set() }
    task.expire()
    task.setTaskCompleted(success: false)
    #expect(fired.value)
    #expect(task.completions == [false])
  }
}

final class FiredFlag: Sendable {
  private let state = Mutex(false)
  func set() { state.withLock { $0 = true } }
  var value: Bool { state.withLock { $0 } }
}
