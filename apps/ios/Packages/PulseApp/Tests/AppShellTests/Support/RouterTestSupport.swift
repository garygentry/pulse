import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
import SwiftUI
@testable import AppShell

/// A scripted `ServerDirectory`: settable servers, active, state and `isLoaded`; records `switchTo` calls.
@MainActor
final class FakeDirectory: ServerDirectory {
  var isLoaded: Bool
  var servers: [SavedServer]
  var active: SavedServer?
  var state: ConnectionState?
  /// When `false`, `switchTo` returns without changing `active` (a switch that did not take).
  var switchTakesEffect = true
  /// When `true`, `switchTo` suspends until `releaseSwitch()`.
  var holdSwitches = false
  private(set) var switchCalls: [ServerID] = []
  private var heldSwitches: [CheckedContinuation<Void, Never>] = []

  init(isLoaded: Bool = true, servers: [SavedServer] = [RouterFixtures.a, RouterFixtures.b],
       active: SavedServer? = RouterFixtures.a, state: ConnectionState? = .live(lastHeard: RouterFixtures.heard)) {
    self.isLoaded = isLoaded
    self.servers = servers
    self.active = active
    self.state = state
  }

  var pendingSwitchCount: Int { heldSwitches.count }

  func switchTo(_ id: ServerID) async {
    switchCalls.append(id)
    if holdSwitches {
      await withCheckedContinuation { heldSwitches.append($0) }
    }
    guard switchTakesEffect, let server = servers.first(where: { $0.id == id }) else { return }
    active = server
  }

  /// Resumes the oldest held `switchTo`.
  func releaseSwitch() {
    guard !heldSwitches.isEmpty else { return }
    heldSwitches.removeFirst().resume()
  }
}

// Test handlers are method references, not closure literals: Swift 6.4 miscompiles a typed-throws closure
// literal that ignores its `RouteRequest` parameter.

/// A handler that always returns the same destination.
struct FixedRoute {
  let destination: RouteDestination
  init(_ destination: RouteDestination) { self.destination = destination }
  init(_ section: AppSection) { destination = RouteDestination(section: section) }
  func handle(_ request: RouteRequest) throws(RouteError) -> RouteDestination { destination }
}

/// A handler that always throws `error`.
struct ThrowingRoute {
  let error: RouteError
  init(_ error: RouteError) { self.error = error }
  func handle(_ request: RouteRequest) throws(RouteError) -> RouteDestination { throw error }
}

/// A navigation element used by test routes.
struct AlertRoute: Hashable, Codable, Sendable {
  let alertID: String
}

enum RouterFixtures {
  static let heard = Date(timeIntervalSince1970: 1_795_132_800)
  static let aID = ServerID("11111111-2222-3333-4444-555555555555")!
  static let bID = ServerID("66666666-7777-8888-9999-AAAAAAAAAAAA")!
  static let unsavedID = ServerID("00000000-0000-0000-0000-000000000001")!
  static let a = SavedServer(id: aID, baseURL: normalised("https://pulse.example.com"), nickname: "Home lab",
                             lastHandshake: nil)
  static let b = SavedServer(id: bID, baseURL: normalised("https://pulse-b.example.com"), nickname: "Office",
                             lastHandshake: nil)

  /// Saved addresses are always normalised.
  static func normalised(_ raw: String) -> URL {
    guard case .success(let url) = AddressNormaliser.normaliseBase(raw) else { fatalError("fixture address") }
    return url
  }

  /// An `alert` route handler: needs `id`; `missing` → destinationNotFound; `throw-<case>` throws that error.
  static func alertHandler(_ request: RouteRequest) throws(RouteError) -> RouteDestination {
    guard let id = request.params["id"], !id.isEmpty else { throw .invalidParameters("id") }
    if id == "missing" { throw .destinationNotFound }
    return RouteDestination(section: .alerts, path: [AnyRouteElement(AlertRoute(alertID: id))])
  }
}

/// A router over a `FakeDirectory` and a `TestClock`, with programmer errors recorded instead of trapping.
@MainActor
final class RouterHarness {
  let directory: FakeDirectory
  let routes: RouteRegistry
  let clock = TestClock()
  let router: Router
  /// Programmer errors the router reported (instead of trapping).
  let programmerErrors = Recorder()
  /// Whether UIKit still has something presented.
  let screen = Screen()

  /// What UIKit presents: `top` is what is on top when a dialog starts to close (the dialog itself); `isPresenting`
  /// is whether anything at all is presented, which only counts when nothing was on top.
  @MainActor final class Screen {
    @MainActor final class Presented { var isPresented = true }
    var isPresenting = false
    var top: Presented?
  }

  private(set) var connectLinks: [(ConnectLink, RouteOrigin)] = []

  init(directory: FakeDirectory = FakeDirectory(), readiness: ShellReadiness? = .ready,
       connectHandler: Bool = true) {
    self.directory = directory
    let routes = RouteRegistry(onProgrammerError: { _ in })
    routes.register(path: "alert", handler: RouterFixtures.alertHandler)
    routes.register(path: "throws-not-ready", handler: ThrowingRoute(.notReady).handle)
    routes.register(path: "throws-unknown-path", handler: ThrowingRoute(.unknownPath("x")).handle)
    routes.register(path: "throws-unknown-server", handler: ThrowingRoute(.unknownServer).handle)
    routes.register(path: "throws-malformed", handler: ThrowingRoute(.malformed).handle)
    routes.register(path: "settings/detail",
                    handler: FixedRoute(RouteDestination(section: .settings, path: [AnyRouteElement("about")])).handle)
    self.routes = routes
    let recorder = programmerErrors
    let screen = screen
    router = Router(directory: directory, routes: routes, clock: clock, watchTopPresentation: {
                      let top = screen.top
                      return { top?.isPresented ?? screen.isPresenting }
                    },
                    onProgrammerError: { recorder.messages.append($0) })
    if connectHandler {
      router.connectLinkHandler = { [unowned self] link, origin in self.connectLinks.append((link, origin)) }
    }
    if let readiness {
      router.noteActiveServer(directory.active?.id)
      router.setReadiness(readiness)
    }
  }

  /// Yields until `condition` holds (bounded).
  func until(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<10_000 {
      if condition() { return true }
      await Task.yield()
    }
    return condition()
  }

  func open(_ link: String, origin: RouteOrigin = .external) async {
    router.open(URL(string: link)!, origin: origin)
    await router.settle()
  }

  /// The decoded elements of `section`'s path (all test elements are `Codable`).
  func pathCount(_ section: AppSection) -> Int { router.paths[section].count }

  func alertPath() -> [AlertRoute] {
    RouterHarness.decode(router.paths[.alerts], as: AlertRoute.self)
  }

  static func decode<T: Codable>(_ path: NavigationPath, as _: T.Type) -> [T] {
    guard let codable = path.codable,
          let data = try? JSONEncoder().encode(codable),
          let items = try? JSONDecoder().decode([String].self, from: data)
    else { return [] }
    // `NavigationPath.CodableRepresentation` encodes [type name, JSON value] pairs, last element first.
    var result: [T] = []
    var index = 0
    while index + 1 < items.count {
      if let json = items[index + 1].data(using: .utf8), let value = try? JSONDecoder().decode(T.self, from: json) {
        result.insert(value, at: 0)
      }
      index += 2
    }
    return result
  }
}

/// Collects programmer-error messages.
@MainActor
final class Recorder {
  var messages: [String] = []
}
