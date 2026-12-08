import ConnectionStore
import Foundation
import Monitoring
import NotificationsCore
import Observation
import PulseKit
import Synchronization
import Testing
@preconcurrency import UserNotifications
@testable import Notifications

/// A settable alerts source standing in for the monitoring coordinator.
@MainActor @Observable
final class FakeAlertsSource: BadgeAlertsSource {
  var alertsServer: ServerID?
  var alertsPhase: ViewStore<AlertsPayload>.Phase?
  var alertsValue: AlertsPayload?
  var alertsRefetchOnForeground = false

  /// One step: the value first, then the phase, as the alerts store applies a response.
  func load(_ value: AlertsPayload, at receivedAt: Date) {
    alertsValue = value
    alertsPhase = .loaded(receivedAt: receivedAt)
  }
}

/// The last applied read time, in memory, with every recorded time.
@MainActor
final class FakeOrdering: BadgeOrderingStore {
  var lastAppliedBadgeReadAt: Date?
  private(set) var recorded: [Date] = []

  init(last: Date? = nil) { lastAppliedBadgeReadAt = last }

  func recordAppliedBadgeRead(at date: Date) {
    lastAppliedBadgeReadAt = date
    recorded.append(date)
  }
}

/// An observable push server.
@MainActor @Observable
final class PushServerBox {
  var id: ServerID?
  init(_ id: ServerID?) { self.id = id }
}

/// An alerts reader that records each URL and can hold its answer until released.
@MainActor
final class ScriptedReader {
  private(set) var urls: [URL] = []
  var hold = false
  var result: Result<AlertsPayload, PulseError>
  private var waiters: [CheckedContinuation<Void, Never>] = []

  init(result: Result<AlertsPayload, PulseError>) { self.result = result }

  var waiting: Int { waiters.count }

  func read(_ url: URL) async -> Result<AlertsPayload, PulseError> {
    urls.append(url)
    if hold { await withCheckedContinuation { waiters.append($0) } }
    return result
  }

  func release() {
    let pending = waiters
    waiters = []
    pending.forEach { $0.resume() }
  }
}

/// A center whose first badge write is slow, so an unchained later write would land first.
final class SlowFirstCenter: NotificationCenterClient {
  private let writes = Mutex<[Int]>([])
  var badgeValues: [Int] { writes.withLock { $0 } }

  func requestAuthorization(_ options: UNAuthorizationOptions) async throws -> Bool { true }
  func notificationSettings() async -> PermissionSnapshot { .grantedForStub }
  func setCategories(_ categories: Set<UNNotificationCategory>) {}
  func removeAllDelivered() {}
  func add(_ request: UNNotificationRequest) async throws {}

  func setBadgeCount(_ count: Int) async throws {
    let first = writes.withLock { $0.isEmpty }
    if first { try? await Task.sleep(for: .milliseconds(200)) }
    writes.withLock { $0.append(count) }
  }
}

enum BadgeFixtures {
  static let now = Date(timeIntervalSince1970: 1_000_000)

  static func availability(_ state: String) -> DataAvailability {
    DataAvailability(lastGoodAt: nil, message: nil, source: OpenEnum(rawValue: "alertmanager-alerts"),
                     state: OpenEnum(rawValue: state))
  }

  static func alert(_ fingerprint: String) -> ActiveAlert {
    ActiveAlert(ack: nil, annotations: [:], fingerprint: fingerprint, group: nil, historyRef: nil, inhibitedBy: [],
                labels: ["alertname": "ExampleHostDown"], name: "ExampleHostDown", receivers: [],
                severity: "critical", silencedBy: [], startsAt: "2026-01-01T00:00:00.000Z",
                state: OpenEnum(rawValue: "firing"), target: nil)
  }

  /// `firing` firing alerts; `state` is the alertmanager availability.
  static func payload(firing: Int, state: String = "current") -> AlertsPayload {
    AlertsPayload(alertmanager: availability(state),
                  alerts: (0..<firing).map { alert(String(format: "%016x", $0 + 1)) },
                  generatedAt: "2026-01-01T00:00:00.000Z", rules: [], silences: [],
                  vmalert: availability("current"))
  }
}

@MainActor
struct BadgeHarness {
  let source = FakeAlertsSource()
  let ordering: FakeOrdering
  let push: PushServerBox
  let reader: ScriptedReader
  let center: any NotificationCenterClient
  let store = FakeStoreView()
  let badge: BadgeController

  init(push: ServerID? = TapFixtures.aID, last: Date? = nil, readFiring: Int = 4,
       center: any NotificationCenterClient = StubNotificationCenterClient(permission: .grantedForStub)) {
    let box = PushServerBox(push)
    let reader = ScriptedReader(result: .success(BadgeFixtures.payload(firing: readFiring)))
    let ordering = FakeOrdering(last: last)
    self.push = box
    self.reader = reader
    self.ordering = ordering
    self.center = center
    badge = BadgeController(center: center, alerts: source, store: store, pushServer: { box.id },
                            ordering: ordering, readAlerts: { url in await reader.read(url) },
                            now: { BadgeFixtures.now })
  }

  var writes: [Int] { (center as? StubNotificationCenterClient)?.calls.badgeValues ?? [] }
}

@MainActor
@Suite("BadgeController", .timeLimit(.minutes(1)))
struct BadgeControllerTests {
  typealias F = BadgeFixtures

  @Test("A session load of T with 3 firing sets the badge to 3 and records T")
  func sessionLoadSetsBadge() async {
    let h = BadgeHarness()
    await h.badge.start()
    h.source.alertsServer = TapFixtures.aID
    let t = F.now.addingTimeInterval(-10)
    h.source.load(F.payload(firing: 3), at: t)
    #expect(await mainEventually { h.writes == [3] })
    await h.badge.settle()
    #expect(h.writes == [3])
    #expect(h.ordering.recorded == [t])
  }

  @Test("Re-observing the same phase writes nothing; an older phase is not applied; a newer one is")
  func samePhaseAndOlder() async {
    let h = BadgeHarness()
    h.source.alertsServer = TapFixtures.aID
    let t = F.now.addingTimeInterval(-10)
    h.source.load(F.payload(firing: 3), at: t)
    await h.badge.start()
    await h.badge.settle()
    #expect(h.writes == [3])

    h.source.alertsPhase = .loading
    await drainMainActor()
    h.source.load(F.payload(firing: 3), at: t)
    await drainMainActor()
    h.source.load(F.payload(firing: 7), at: t.addingTimeInterval(-5))
    await drainMainActor()
    await h.badge.settle()
    #expect(h.writes == [3])
    #expect(h.ordering.recorded == [t])

    h.source.load(F.payload(firing: 2), at: t.addingTimeInterval(5))
    #expect(await mainEventually { h.writes == [3, 2] })
  }

  @Test("A non-push session and a nil correction leave the badge alone")
  func nonPushAndNilCorrection() async {
    let h = BadgeHarness()
    await h.badge.start()
    h.source.alertsServer = TapFixtures.bID
    h.source.load(F.payload(firing: 3), at: F.now)
    await drainMainActor()
    await h.badge.settle()
    #expect(h.writes.isEmpty)

    h.source.alertsServer = TapFixtures.aID
    h.source.load(F.payload(firing: 3, state: "stale"), at: F.now)
    await drainMainActor()
    await h.badge.settle()
    #expect(h.writes.isEmpty)
    #expect(h.ordering.recorded.isEmpty)
  }

  @Test("Another server active: one read per activation, a new activation one more")
  func oneReadPerActivation() async {
    let h = BadgeHarness(push: TapFixtures.bID)
    h.source.alertsServer = TapFixtures.aID
    await h.badge.start()
    h.badge.sceneBecameActive()
    await h.badge.settle()
    #expect(h.reader.urls == [TapFixtures.b.baseURL])
    #expect(h.writes == [4])
    #expect(h.ordering.recorded == [F.now])

    h.badge.sceneBecameActive()
    await h.badge.settle()
    #expect(h.reader.urls == [TapFixtures.b.baseURL, TapFixtures.b.baseURL])
  }

  @Test("Push server active: refetch on foreground gives no read, otherwise one")
  func refetchOnForeground() async {
    let h = BadgeHarness()
    h.source.alertsServer = TapFixtures.aID
    h.source.alertsRefetchOnForeground = true
    await h.badge.start()
    h.badge.sceneBecameActive()
    await h.badge.settle()
    #expect(h.reader.urls.isEmpty)

    h.source.alertsRefetchOnForeground = false
    h.badge.sceneBecameActive()
    await h.badge.settle()
    #expect(h.reader.urls == [TapFixtures.a.baseURL])
    #expect(h.writes == [4])
  }

  @Test("A read is dropped after background")
  func droppedAfterBackground() async {
    let h = BadgeHarness()
    h.reader.hold = true
    await h.badge.start()
    h.badge.sceneBecameActive()
    #expect(await mainEventually { h.reader.waiting == 1 })
    h.badge.sceneEnteredBackground()
    h.reader.release()
    await drainMainActor()
    await h.badge.settle()
    #expect(h.reader.urls.count == 1)
    #expect(h.writes.isEmpty)
    #expect(h.ordering.recorded.isEmpty)
  }

  @Test("A read is dropped after the push server changes")
  func droppedAfterPushServerChange() async {
    let h = BadgeHarness()
    h.reader.hold = true
    await h.badge.start()
    h.badge.sceneBecameActive()
    #expect(await mainEventually { h.reader.waiting == 1 })
    h.push.id = TapFixtures.bID
    h.reader.release()
    await h.badge.settle()
    #expect(h.writes.isEmpty)
    #expect(h.ordering.recorded.isEmpty)
  }

  @Test("An activation before start reads once, after start")
  func preStartActivation() async {
    let h = BadgeHarness()
    h.badge.sceneBecameActive()
    await drainMainActor()
    #expect(h.reader.urls.isEmpty)
    await h.badge.start()
    await h.badge.settle()
    #expect(h.reader.urls == [TapFixtures.a.baseURL])
    await h.badge.start()
    await h.badge.settle()
    #expect(h.reader.urls.count == 1)
  }

  @Test("Push off at start sets the badge to 0")
  func pushOffAtStart() async {
    let h = BadgeHarness(push: nil)
    await h.badge.start()
    #expect(h.writes == [0])
    #expect(h.ordering.recorded == [F.now])
    h.badge.sceneBecameActive()
    await h.badge.settle()
    #expect(h.reader.urls.isEmpty)
  }

  @Test("clear() cancels the read, writes 0 and blocks an older session value")
  func clearCancelsAndBlocks() async {
    let h = BadgeHarness()
    h.reader.hold = true
    await h.badge.start()
    h.badge.sceneBecameActive()
    #expect(await mainEventually { h.reader.waiting == 1 })
    await h.badge.clear()
    #expect(h.writes == [0])
    h.reader.release()
    await drainMainActor()
    await h.badge.settle()
    #expect(h.writes == [0])

    h.source.alertsServer = TapFixtures.aID
    h.source.load(F.payload(firing: 3), at: F.now.addingTimeInterval(-1))
    await drainMainActor()
    await h.badge.settle()
    #expect(h.writes == [0])
    #expect(h.ordering.recorded == [F.now])
  }

  @Test("A stored read time more than five minutes ahead is ignored; one within it still blocks")
  func futureStoredTimeIgnored() async {
    let far = BadgeHarness(last: F.now.addingTimeInterval(BadgeController.clockSkewAllowance + 60))
    far.source.alertsServer = TapFixtures.aID
    far.source.load(F.payload(firing: 3), at: F.now.addingTimeInterval(-10))
    await far.badge.start()
    await far.badge.settle()
    #expect(far.writes == [3])

    let near = BadgeHarness(last: F.now.addingTimeInterval(60))
    near.source.alertsServer = TapFixtures.aID
    near.source.load(F.payload(firing: 3), at: F.now.addingTimeInterval(-10))
    await near.badge.start()
    await near.badge.settle()
    #expect(near.writes.isEmpty)
  }

  @Test("Badge writes land in decision order")
  func writesInOrder() async {
    let center = SlowFirstCenter()
    let h = BadgeHarness(center: center)
    h.source.alertsServer = TapFixtures.aID
    h.source.load(F.payload(firing: 5), at: F.now.addingTimeInterval(-10))
    await h.badge.start()
    await h.badge.clear()
    #expect(center.badgeValues == [5, 0])
  }
}
