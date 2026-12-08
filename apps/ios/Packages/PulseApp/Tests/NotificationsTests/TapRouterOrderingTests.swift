import ConnectionStore
import Foundation
import NotificationsCore
import Testing
@testable import Notifications

@MainActor
@Suite("TapRouter ordering", .timeLimit(.minutes(1)))
struct TapRouterOrderingTests {
  @Test("Row 2: the switch is raised while payload is nil, and the sheet is set afterwards")
  func switchBeforeSheet() throws {
    let (tap, router, _) = TapFixtures.make(store: FakeStoreView(active: TapFixtures.b, state: .live(lastHeard: TapFixtures.tapTime)))
    tap.handle(TapFixtures.alert(), attribution: .pushServer(TapFixtures.key(TapFixtures.aID)))
    #expect(router.calls.count == 1)
    let call = try #require(router.calls.first)
    #expect(call.path == "home")
    #expect(call.server == TapFixtures.aID)
    #expect(call.params.isEmpty)
    #expect(call.origin == TapFixtures.origin)
    #expect(call.payloadAtCall == nil)
    let payload = try #require(tap.payload)
    #expect(payload.label == .serverUnreachable)
    #expect(payload.serverName == "pulse-a")
    #expect(payload.handoffServerName == "pulse-a")
  }

  @Test("A route planned while a sheet is open is raised after the sheet is cleared")
  func routeClearsSheetFirst() throws {
    let (tap, router, _) = TapFixtures.make()
    tap.handle(TapFixtures.alert(), attribution: .pushServer(TapFixtures.key(TapFixtures.aID)))
    #expect(tap.payload != nil)
    #expect(router.calls.isEmpty)
    tap.handle(TapFixtures.note(.alerts, kind: .summary), attribution: .pushServer(TapFixtures.key(TapFixtures.aID)))
    let call = try #require(router.calls.last)
    #expect(call.path == "alerts")
    #expect(call.server == TapFixtures.aID)
    #expect(call.payloadAtCall == nil)
    #expect(tap.payload == nil)
  }

  @Test("Log names never carry the id")
  func logNames() {
    #expect(TapRouter.logName(.pushServer(TapFixtures.key(TapFixtures.aID))) == "pushServer")
    #expect(TapRouter.logName(.formerServer(TapFixtures.key(TapFixtures.aID))) == "formerServer")
    #expect(TapRouter.logName(.pushOff) == "pushOff")
    #expect(TapRouter.logName(nil) == "unattributed")
  }
}
