import ConnectionStore
import Foundation
import NotificationsCore
import PulseTestSupport
import Testing
@testable import AppShell
@testable import Notifications

/// A scripted directory that is also the tap router's store view.
@MainActor @Observable
final class HoldTestDirectory: ServerDirectory, DeliveryStoreView {
  var isLoaded = true
  var servers: [SavedServer] = [TapFixtures.a, TapFixtures.b]
  var active: SavedServer? = TapFixtures.a
  var state: ConnectionState? = .live(lastHeard: TapFixtures.tapTime)
  @ObservationIgnored weak var tapRouter: TapRouter?
  /// Each `switchTo` with the value of `payload` when it ran.
  @ObservationIgnored private(set) var switches: [(ServerID, PayloadSheetContent?)] = []

  func switchTo(_ id: ServerID) async {
    switches.append((id, tapRouter?.payload))
    guard let server = servers.first(where: { $0.id == id }) else { return }
    active = server
    state = .unreachable
  }
}

/// Forwards to the real router and records whether each route was dispatched (not held) and the payload then.
@MainActor
final class RecordingRouter: RouteOpening {
  let router: Router
  weak var tapRouter: TapRouter?
  private(set) var opened: [(path: String, held: Bool, payload: PayloadSheetContent?)] = []

  init(_ router: Router) { self.router = router }

  func open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin) {
    let payload = tapRouter?.payload
    router.open(path: path, server: server, params: params, origin: origin)
    opened.append((path, router.pending != nil, payload))
  }

  func closeScreenPresentations() { router.closeScreenPresentations() }
}

@MainActor
@Suite("TapRouter with the real Router", .timeLimit(.minutes(1)))
struct TapRouterHoldIntegrationTests {
  static func make(ready: Bool) -> (TapRouter, Router, RecordingRouter, HoldTestDirectory) {
    let directory = HoldTestDirectory()
    let router = Router(directory: directory, routes: RouteRegistry(onProgrammerError: { _ in }), clock: TestClock(),
                        onProgrammerError: { _ in })
    if ready {
      router.noteActiveServer(directory.active?.id)
      router.setReadiness(.ready)
    }
    let recording = RecordingRouter(router)
    let tap = TapRouter(router: recording, store: directory, now: { TapFixtures.tapTime })
    recording.tapRouter = tap
    directory.tapRouter = tap
    return (tap, router, recording, directory)
  }

  @Test("Ready and no modal: the switch is dispatched before the sheet appears")
  func readySwitchesBeforeSheet() async throws {
    let (tap, router, recording, directory) = Self.make(ready: true)
    tap.handle(TapFixtures.alert(), attribution: .pushServer(TapFixtures.key(TapFixtures.bID)))
    let open = try #require(recording.opened.first)
    #expect(open.path == "home")
    #expect(!open.held)
    #expect(open.payload == nil)
    #expect(tap.payload?.serverName == "pulse-b")
    await router.settle()
    #expect(directory.switches.map(\.0) == [TapFixtures.bID])
    #expect(directory.active?.id == TapFixtures.bID)
    #expect(router.selectedSection == .overview)
  }

  @Test("Launching with a modal up: the switch is held and delivered after operatorDismissed once the hold clears")
  func launchingHoldsUntilDismissed() async throws {
    let (tap, router, recording, directory) = Self.make(ready: false)
    router.isAppModalPresented = true
    tap.handle(TapFixtures.alert(), attribution: .pushServer(TapFixtures.key(TapFixtures.bID)))
    let open = try #require(recording.opened.first)
    #expect(open.held)
    #expect(open.payload == nil)
    #expect(tap.payload != nil)

    router.noteActiveServer(directory.active?.id)
    router.setReadiness(.ready)
    await router.settle()
    #expect(directory.switches.isEmpty)  // still held by the modal

    tap.operatorDismissed()
    #expect(tap.payload == nil)
    router.isAppModalPresented = false  // what the app's modal-hold onChange does
    await router.settle()
    #expect(directory.switches.map(\.0) == [TapFixtures.bID])
    #expect(directory.switches.first?.1 == nil)
    #expect(router.pending == nil)
    #expect(directory.active?.id == TapFixtures.bID)
  }
}
