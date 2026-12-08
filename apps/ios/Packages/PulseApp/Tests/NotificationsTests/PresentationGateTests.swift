import ConnectionStore
import Foundation
import NotificationsCore
import Testing
@testable import Notifications

@MainActor
@Suite("TapRouter presentation gate", .timeLimit(.minutes(1)))
struct PresentationGateTests {
  static let pushOff = PushAttribution.pushOff

  @Test("Content is deferred while the gate is closed, and the latest is presented when it opens")
  func deferredLatestWins() async throws {
    let (tap, _, _) = TapFixtures.make()
    let gate = FakeGate()
    tap.setPresentationGate { gate.open }
    tap.handle(TapFixtures.alert(title: "First"), attribution: Self.pushOff)
    tap.handle(TapFixtures.alert(title: "Second"), attribution: Self.pushOff)
    await drainMainActor()
    #expect(tap.payload == nil)
    gate.open = true
    #expect(await mainEventually { tap.payload != nil })
    #expect(tap.payload?.snapshot.title == "Second")
  }

  @Test("A route planned while content is deferred drops the deferred content; routes are never gated")
  func routeDropsDeferred() async {
    let (tap, router, _) = TapFixtures.make()
    let gate = FakeGate()
    tap.setPresentationGate { gate.open }
    tap.handle(TapFixtures.alert(), attribution: Self.pushOff)
    tap.handle(TapFixtures.note(.home, kind: .test), attribution: Self.pushOff)
    #expect(router.calls.map(\.path) == ["home"])
    gate.open = true
    await drainMainActor()
    #expect(tap.payload == nil)
  }

  @Test("An open gate presents at once")
  func openGatePresents() {
    let (tap, _, _) = TapFixtures.make()
    let gate = FakeGate()
    gate.open = true
    tap.setPresentationGate { gate.open }
    tap.handle(TapFixtures.alert(), attribution: Self.pushOff)
    #expect(tap.payload != nil)
  }
}
