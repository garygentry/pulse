import Foundation
import NotificationsCore
import PulseTestSupport
import Synchronization
import Testing
@testable import Notifications

/// A local-notice router that claims any userInfo carrying `key`, and records what it was offered and routed.
final class RecordingNoticeRouter: LocalNoticeRouter {
  private let key: String
  private let state = Mutex<(offered: Int, routed: [String])>((0, []))

  init(key: String = "pulseGlance") { self.key = key }

  var offered: Int { state.withLock { $0.offered } }
  var routed: [String] { state.withLock { $0.routed } }

  func claims(_ userInfo: [AnyHashable: Any]) -> Bool {
    state.withLock { $0.offered += 1 }
    return userInfo[key] != nil
  }

  @MainActor func route(_ userInfo: [AnyHashable: Any]) {
    let value = (userInfo[key] as? String) ?? "?"
    state.withLock { $0.routed.append(value) }
  }
}

@MainActor
@Suite("LocalNoticeRoutingTests", .timeLimit(.minutes(1)))
struct LocalNoticeRoutingTests {
  /// A coordinator over the fake tap router, with a held-response buffer on a test clock.
  @MainActor
  private final class Rig {
    let coordinator: NotificationsCoordinator
    let fakeRouter: FakeRouter
    let buffer: PendingResponseBuffer
    let notices = RecordingNoticeRouter()
    let suiteName = "t.\(UUID())"
    private var sequence: UInt64 = 0

    init(pairing: PairingHarness) {
      let (tap, fake, _) = TapFixtures.make()
      fakeRouter = fake
      coordinator = CoordinatorParts.make(store: pairing.store, pairing: pairing.flow, tapRouter: tap,
                                          suiteName: suiteName)
      buffer = PendingResponseBuffer(clock: TestClock(), hold: .seconds(30))
      coordinator.adopt(buffer)
      coordinator.register(localNoticeRouter: notices)
    }

    func response(_ action: ResponseAction, userInfo: [AnyHashable: Any]?) -> CapturedResponse {
      sequence += 1
      return CapturedResponse(sequence: sequence, notification: TapFixtures.alert(), action: action,
                              userInfoJSON: userInfo.flatMap(UserInfoJSON.encode))
    }

    func remove() { UserDefaults().removePersistentDomain(forName: suiteName) }
  }

  private static let glanceInfo: [AnyHashable: Any] = ["pulseGlance": "notice-1"]
  private static let pushInfo: [AnyHashable: Any] = ["aps": ["alert": "x"]]

  @Test("A claimed .open goes to the local-notice router and never to the tap router")
  func claimedOpenGoesToRouterNeverTapRouter() async {
    let rig = Rig(pairing: await PairingHarness())
    defer { rig.remove() }
    rig.buffer.markReady()
    rig.buffer.receive(rig.response(.open, userInfo: Self.glanceInfo))
    #expect(rig.notices.routed == ["notice-1"])
    #expect(rig.fakeRouter.calls.isEmpty)
    #expect(rig.coordinator.tapRouter.payload == nil)
  }

  @Test("An unclaimed .open is routed by the tap router exactly as before")
  func unclaimedOpenUnchanged() async {
    let rig = Rig(pairing: await PairingHarness())
    defer { rig.remove() }
    rig.buffer.markReady()
    rig.buffer.receive(rig.response(.open, userInfo: Self.pushInfo))
    #expect(rig.notices.offered == 1)
    #expect(rig.notices.routed.isEmpty)
    // The same notification handled directly by a fresh tap router produces the same route.
    let (tap, expected, _) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: rig.coordinator.currentAttribution(for: TapFixtures.delivered))
    #expect(rig.fakeRouter.calls == expected.calls)
    #expect(rig.coordinator.tapRouter.payload == tap.payload)
    #expect(!rig.fakeRouter.calls.isEmpty || rig.coordinator.tapRouter.payload != nil)
  }

  @Test("A cold tap held before readiness is routed to the local-notice router at release")
  func heldColdTapRoutedAtRelease() async {
    let rig = Rig(pairing: await PairingHarness())
    defer { rig.remove() }
    rig.buffer.receive(rig.response(.open, userInfo: Self.glanceInfo))
    #expect(rig.notices.routed.isEmpty)
    #expect(rig.notices.offered == 0)
    rig.buffer.markReady()
    #expect(rig.notices.routed == ["notice-1"])
    #expect(rig.fakeRouter.calls.isEmpty)
  }

  @Test(".custom and .dismiss responses are never offered to a local-notice router")
  func customAndDismissNeverOffered() async {
    let rig = Rig(pairing: await PairingHarness())
    defer { rig.remove() }
    rig.buffer.markReady()
    rig.buffer.receive(rig.response(.custom("PULSE_ACK"), userInfo: Self.glanceInfo))
    rig.buffer.receive(rig.response(.dismiss, userInfo: Self.glanceInfo))
    #expect(rig.notices.offered == 0)
    #expect(rig.notices.routed.isEmpty)
    // The custom action falls through to the tap router (routed like .open); dismiss does nothing.
    #expect(!rig.fakeRouter.calls.isEmpty || rig.coordinator.tapRouter.payload != nil)
  }

  @Test("A response whose userInfo was not JSON is never offered")
  func nilUserInfoJSONNotOffered() async {
    let rig = Rig(pairing: await PairingHarness())
    defer { rig.remove() }
    rig.buffer.markReady()
    rig.buffer.receive(rig.response(.open, userInfo: nil))
    #expect(rig.notices.offered == 0)
    #expect(rig.notices.routed.isEmpty)
  }
}
