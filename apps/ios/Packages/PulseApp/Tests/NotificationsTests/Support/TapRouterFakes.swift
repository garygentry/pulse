import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import Observation
import PulseKit
@testable import Notifications

/// Records each `open` call together with the value of `TapRouter.payload` at that moment.
@MainActor
final class FakeRouter: RouteOpening {
  struct Call: Equatable {
    let path: String
    let server: ServerID?
    let params: [String: String]
    let origin: RouteOrigin
    let payloadAtCall: PayloadSheetContent?
  }

  weak var tapRouter: TapRouter?
  private(set) var calls: [Call] = []

  func open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin) {
    calls.append(Call(path: path, server: server, params: params, origin: origin, payloadAtCall: tapRouter?.payload))
  }

  func closeScreenPresentations() {}
}

/// A settable, observable store view.
@MainActor @Observable
final class FakeStoreView: DeliveryStoreView {
  var servers: [SavedServer]
  var active: SavedServer?
  var state: ConnectionState?

  init(servers: [SavedServer] = [TapFixtures.a, TapFixtures.b], active: SavedServer? = TapFixtures.a,
       state: ConnectionState? = .unreachable) {
    self.servers = servers
    self.active = active
    self.state = state
  }
}

/// An observable presentation gate.
@MainActor @Observable
final class FakeGate {
  var open = false
}

enum TapFixtures {
  static let aID = ServerID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
  static let bID = ServerID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
  static let a = SavedServer(id: aID, baseURL: URL(string: "https://pulse-a.example.com")!, nickname: "pulse-a",
                             lastHandshake: nil)
  static let b = SavedServer(id: bID, baseURL: URL(string: "https://pulse-b.example.com")!, nickname: "pulse-b",
                             lastHandshake: nil)
  static let fp = "0000000000000001"
  static let fp2 = "0000000000000002"
  static let delivered = Date(timeIntervalSince1970: 1_000)
  static let tapTime = Date(timeIntervalSince1970: 2_000)
  static let origin = RouteOrigin.inApp(operatorInitiated: true)

  static func key(_ id: ServerID) -> PushServerKey { PushServerKey(raw: id.raw) }

  static func alert(_ fp: String = fp, title: String = "ExampleHostDown") -> InterpretedNotification {
    note(.alert(fingerprint: fp), title: title)
  }

  static func note(_ destination: TapDestination, kind: InterpretedKind = .alert,
                   title: String? = "ExampleHostDown") -> InterpretedNotification {
    InterpretedNotification(kind: kind, title: title, body: title == nil ? nil : "body",
                            severity: kind == .alert ? .critical : nil, status: kind == .alert ? .firing : nil,
                            destination: destination, badge: nil, deliveredAt: delivered, collapseId: nil,
                            formatVersion: 1, fallbacks: [])
  }

  /// A router over a fake store and a recording fake router, with a fixed wall clock.
  @MainActor
  static func make(store: FakeStoreView = FakeStoreView()) -> (TapRouter, FakeRouter, FakeStoreView) {
    let fake = FakeRouter()
    let tap = TapRouter(router: fake, store: store, now: { TapFixtures.tapTime })
    fake.tapRouter = tap
    return (tap, fake, store)
  }
}

/// Lets pending main-actor tasks (observation callbacks) run.
@MainActor
func drainMainActor(_ yields: Int = 50) async {
  for _ in 0..<yields { await Task.yield() }
}
