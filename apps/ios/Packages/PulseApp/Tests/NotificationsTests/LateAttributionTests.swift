import ConnectionStore
import Foundation
import NotificationsCore
import Testing
@testable import Notifications

@MainActor
@Suite("TapRouter late attribution", .timeLimit(.minutes(1)))
struct LateAttributionTests {
  @Test(".pushServer(B) with A active names the sheet, raises home on B and arms the handoff")
  func pushServerOnB() async throws {
    let (tap, router, store) = TapFixtures.make(store: FakeStoreView(active: TapFixtures.a,
                                                                     state: .live(lastHeard: TapFixtures.tapTime)))
    tap.handle(TapFixtures.alert(), attribution: nil)
    let before = try #require(tap.payload)
    #expect(before.label == .serverUnreachable)
    #expect(before.serverName == nil)
    #expect(router.calls.isEmpty)

    var asked: [Date] = []
    tap.attributeLate { date in
      asked.append(date)
      return .pushServer(TapFixtures.key(TapFixtures.bID))
    }
    #expect(asked == [TapFixtures.delivered])
    #expect(router.calls.count == 1)
    #expect(router.calls.first?.path == "home")
    #expect(router.calls.first?.server == TapFixtures.bID)
    #expect(router.calls.first?.origin == TapFixtures.origin)
    let after = try #require(tap.payload)
    #expect(after.label == .serverUnreachable)
    #expect(after.serverName == "pulse-b")
    #expect(after.handoffServerName == "pulse-b")

    // The handoff is armed: B becoming active and live opens its alert detail.
    store.active = TapFixtures.b
    store.state = .live(lastHeard: TapFixtures.tapTime.addingTimeInterval(1))
    #expect(await mainEventually { router.calls.count == 2 })
    #expect(router.calls.last?.path == "alert")
    #expect(router.calls.last?.server == TapFixtures.bID)
    #expect(router.calls.last?.params == ["fp": TapFixtures.fp])
    #expect(tap.payload == nil)
  }

  @Test(".pushOff changes nothing and never relabels")
  func pushOffChangesNothing() async {
    let (tap, router, store) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: nil)
    let before = tap.payload
    tap.attributeLate { _ in .pushOff }
    #expect(tap.payload == before)
    #expect(tap.payload?.label == .serverUnreachable)
    #expect(router.calls.isEmpty)
    store.state = .live(lastHeard: TapFixtures.tapTime)
    await drainMainActor()
    #expect(router.calls.isEmpty)
  }

  @Test("Late attribution runs at most once and only for an awaiting sheet")
  func onlyWhileAwaiting() {
    let (tap, router, _) = TapFixtures.make()
    var count = 0
    tap.attributeLate { _ in count += 1; return .pushOff }
    #expect(count == 0)
    tap.handle(TapFixtures.alert(), attribution: .pushServer(TapFixtures.key(TapFixtures.aID)))
    tap.attributeLate { _ in count += 1; return .pushOff }
    #expect(count == 0)
    tap.handle(TapFixtures.alert(), attribution: nil)
    tap.attributeLate { _ in count += 1; return .formerServer(TapFixtures.key(TapFixtures.aID)) }
    tap.attributeLate { _ in count += 1; return .pushOff }
    #expect(count == 1)
    #expect(tap.payload?.label == .serverUnreachable)
    #expect(router.calls.isEmpty)
  }
}
