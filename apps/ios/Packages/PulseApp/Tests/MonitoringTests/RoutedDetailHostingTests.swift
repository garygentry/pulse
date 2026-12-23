import ConnectionStore
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import AppShell
@testable import Monitoring

/// A route can switch server and push a detail in one step, while the section root has no session yet.
/// Protects: every monitoring section resolves a pushed detail while it has no session (a missing registration shows
/// SwiftUI's blank placeholder, and can stay that way), and a detail that covers its section root gets the new
/// server's session. Not covered: the frame timing of a real switch, which needs a resuming app (LiveActivityUITests).
@MainActor
@Suite("Routed detail before the session", .serialized)
struct RoutedDetailHostingTests {
  nonisolated private static let destination = MonitoringDestination.alert(fingerprint: "0000000000000001")

  /// One registered section root on its navigation stack, with the detail already pushed. The store has one saved,
  /// unreachable server and no active one until it is started.
  @MainActor
  private final class Stack {
    let store = ConnectionStore.inMemory(servers: [(baseURL: URL(string: "https://127.0.0.1:9")!, nickname: "Home")])
    let coordinator: MonitoringCoordinator
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))

    init(_ section: AppSection) throws {
      let sections = SectionRegistry()
      let routes = RouteRegistry()
      let router = Router(store: store, routes: routes)
      coordinator = MonitoringModule.install(store: store, sections: sections, routes: routes, router: router)
      let root = try #require(sections.root(for: section))
      let path = NavigationPath([RoutedDetailHostingTests.destination])
      window.rootViewController = UIHostingController(
        rootView: NavigationStack(path: .constant(path)) { root }
          .environment(store).environment(router).environment(coordinator))
      window.isHidden = false
    }

    func close() {
      window.isHidden = true
      window.rootViewController = nil
    }

    /// The pushed screen shows the detail's loading state. SwiftUI's placeholder has no activity indicator.
    var showsLoadingDetail: Bool {
      guard let navigation = Self.navigation(in: window.rootViewController),
            navigation.viewControllers.count == 2, let top = navigation.topViewController else { return false }
      return Self.contains(UIActivityIndicatorView.self, in: top.view)
    }

    private static func navigation(in controller: UIViewController?) -> UINavigationController? {
      guard let controller else { return nil }
      if let navigation = controller as? UINavigationController { return navigation }
      return controller.children.lazy.compactMap { navigation(in: $0) }.first
    }

    private static func contains(_ type: UIView.Type, in view: UIView) -> Bool {
      view.isKind(of: type) || view.subviews.contains { contains(type, in: $0) }
    }
  }

  /// Polls until `condition` holds, for at most five seconds.
  private func eventually(_ condition: () -> Bool) async throws -> Bool {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
      if ContinuousClock.now > deadline { return false }
      try await Task.sleep(for: .milliseconds(20))
    }
    return true
  }

  @Test("every section resolves a detail while it has no session",
        arguments: AppSection.allCases.filter(\.isMonitoring))
  func resolvesWithoutASession(_ section: AppSection) async throws {
    let stack = try Stack(section)
    defer { stack.close() }
    #expect(try await eventually { stack.showsLoadingDetail }, "\(section): the pushed screen is not the detail")
    #expect(stack.coordinator.session == nil)
  }

  @Test("a detail that covers its section root gets the session of the server that becomes active")
  func coveredRootStillGetsASession() async throws {
    let stack = try Stack(.alerts)
    defer { stack.close() }
    #expect(try await eventually { stack.showsLoadingDetail })
    await stack.store.start()
    let active = try #require(stack.store.active?.id)
    #expect(try await eventually {
      stack.coordinator.session?.server.id == active && stack.coordinator.session?.visibleDetail == Self.destination
    }, "the detail stayed without a session")
  }
}
