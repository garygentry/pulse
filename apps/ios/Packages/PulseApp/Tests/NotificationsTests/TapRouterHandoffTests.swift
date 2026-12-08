import ConnectionStore
import Foundation
import NotificationsCore
import Testing
@testable import Notifications

@MainActor
@Suite("TapRouter handoff", .timeLimit(.minutes(1)))
struct TapRouterHandoffTests {
  static let pushA = PushAttribution.pushServer(TapFixtures.key(TapFixtures.aID))

  @Test("Unreachable then live gives exactly one alert call with fp, and the sheet goes")
  func unreachableToLive() async throws {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    #expect(tap.payload != nil)
    #expect(router.calls.isEmpty)
    store.state = .live(lastHeard: TapFixtures.tapTime)
    #expect(await mainEventually { !router.calls.isEmpty })
    await drainMainActor()
    store.state = .live(lastHeard: TapFixtures.tapTime.addingTimeInterval(5))
    await drainMainActor()
    #expect(router.calls.count == 1)
    let call = try #require(router.calls.first)
    #expect(call.path == "alert")
    #expect(call.server == TapFixtures.aID)
    #expect(call.params == ["fp": TapFixtures.fp])
    #expect(call.origin == TapFixtures.origin)
    #expect(call.payloadAtCall == nil)
    #expect(tap.payload == nil)
  }

  @Test("A stale state heard before the tap does not hand off; one heard after it does")
  func staleBeforeAndAfter() async {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    store.state = .stale(lastHeard: TapFixtures.tapTime.addingTimeInterval(-10))
    await drainMainActor()
    #expect(router.calls.isEmpty)
    #expect(tap.payload != nil)
    store.state = .stale(lastHeard: TapFixtures.tapTime.addingTimeInterval(10))
    #expect(await mainEventually { router.calls.count == 1 })
    #expect(router.calls.first?.path == "alert")
    #expect(tap.payload == nil)
  }

  @Test("An operator dismissal cancels the handoff and raises no route")
  func operatorDismissalRaisesNothing() async {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    tap.operatorDismissed()
    #expect(tap.payload == nil)
    tap.operatorDismissed()  // idempotent
    store.state = .live(lastHeard: TapFixtures.tapTime)
    await drainMainActor()
    #expect(router.calls.isEmpty)
    #expect(tap.payload == nil)
  }

  @Test("A removed server relabels the sheet and clears handoffServerName")
  func removedServerRelabels() async throws {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    #expect(tap.payload?.handoffServerName == "pulse-a")
    store.servers = [TapFixtures.b]
    #expect(await mainEventually { tap.payload?.label == .serverNoLongerConnected })
    let payload = try #require(tap.payload)
    #expect(payload.handoffServerName == nil)
    #expect(payload.serverName == "pulse-a")
    store.servers = [TapFixtures.a, TapFixtures.b]
    store.state = .live(lastHeard: TapFixtures.tapTime)
    await drainMainActor()
    #expect(router.calls.isEmpty)
    #expect(tap.payload?.label == .serverNoLongerConnected)
  }

  @Test("pushEnded relabels the sheet and drops the handoff")
  func pushEndedRelabels() async throws {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    tap.pushEnded()
    let payload = try #require(tap.payload)
    #expect(payload.label == .serverNoLongerConnected)
    #expect(payload.handoffServerName == nil)
    store.state = .live(lastHeard: TapFixtures.tapTime)
    await drainMainActor()
    #expect(router.calls.isEmpty)
  }

  @Test("A replacing tap cancels the first handoff")
  func replacingTapCancelsHandoff() async throws {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    tap.handle(TapFixtures.alert(TapFixtures.fp2, title: "Second"), attribution: .pushOff)
    let payload = try #require(tap.payload)
    #expect(payload.snapshot.title == "Second")
    #expect(payload.label == .serverNoLongerConnected)
    #expect(payload.handoffServerName == nil)
    store.state = .live(lastHeard: TapFixtures.tapTime)
    await drainMainActor()
    #expect(router.calls.isEmpty)
    #expect(tap.payload?.snapshot.title == "Second")
  }

  @Test("A replacing tap with its own handoff hands off only the second fingerprint")
  func replacingTapHandsOffSecond() async {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    tap.handle(TapFixtures.alert(TapFixtures.fp2), attribution: Self.pushA)
    store.state = .live(lastHeard: TapFixtures.tapTime)
    #expect(await mainEventually { !router.calls.isEmpty })
    await drainMainActor()
    #expect(router.calls.map(\.params) == [["fp": TapFixtures.fp2]])
  }
}
