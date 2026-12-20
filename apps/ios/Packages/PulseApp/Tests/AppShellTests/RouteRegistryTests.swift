import ConnectionStore
import Foundation
import Testing
@testable import AppShell

@MainActor
@Suite("Route registry")
struct RouteRegistryTests {
  static let server = ServerID("11111111-2222-3333-4444-555555555555")!

  func request(_ path: String, _ params: [String: String] = [:]) -> RouteRequest {
    RouteRequest(path: path, server: Self.server, params: params, origin: .external)
  }

  @Test func builtInsRegisteredByInit() throws {
    let registry = RouteRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    #expect(RouteRegistry.builtInPaths == ["home", "settings", "onboarding"])
    #expect(registry.isRegistered("home"))
    #expect(registry.isRegistered("settings"))
    #expect(registry.isRegistered("onboarding"))
    let home = try #require(registry.handler(for: "home"))
    let settings = try #require(registry.handler(for: "settings"))
    let onboarding = try #require(registry.handler(for: "onboarding"))
    #expect(try home(request("home")) == RouteDestination(section: .overview))
    #expect(try settings(request("settings")) == RouteDestination(section: .settings))
    #expect(try onboarding(request("onboarding")) == RouteDestination(section: .settings))
  }

  @Test func duplicateIsAProgrammerErrorAndFirstWins() throws {
    var errors: [String] = []
    let registry = RouteRegistry(onProgrammerError: { errors.append($0) })
    registry.register(path: "alert", handler: FixedRoute(.alerts).handle)
    registry.register(path: "/ALERT/", handler: FixedRoute(.estate).handle)
    #expect(errors.count == 1)
    let handler = try #require(registry.handler(for: "alert"))
    #expect(try handler(request("alert")).section == .alerts)
  }

  @Test func builtInCannotBeReplaced() throws {
    var errors: [String] = []
    let registry = RouteRegistry(onProgrammerError: { errors.append($0) })
    registry.register(path: "home", handler: FixedRoute(.timeline).handle)
    #expect(errors.count == 1)
    let home = try #require(registry.handler(for: "home"))
    #expect(try home(request("home")).section == .overview)
  }

  @Test(arguments: ["", "/", "a b", "Ünïcode", "a..b", "a/b/c/d/e", "9lives"])
  func invalidPathIsRefused(_ path: String) {
    var errors: [String] = []
    let registry = RouteRegistry(onProgrammerError: { errors.append($0) })
    registry.register(path: path, handler: FixedRoute(.alerts).handle)
    #expect(errors.count == 1)
    #expect(!registry.isRegistered(path))
  }

  @Test func pathsAreNormalised() {
    let registry = RouteRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    registry.register(path: "/Estate/Host/", handler: FixedRoute(.estate).handle)
    #expect(registry.isRegistered("estate/host"))
    #expect(registry.isRegistered("ESTATE/HOST/"))
    #expect(registry.handler(for: "estate/host") != nil)
    #expect(!registry.isRegistered("estate"))
  }

  @Test func handlerErrorsAreTyped() throws {
    let registry = RouteRegistry(onProgrammerError: { _ in })
    registry.register(path: "alert", handler: RouterFixtures.alertHandler)
    let handler = try #require(registry.handler(for: "alert"))
    #expect(throws: RouteError.invalidParameters("id")) { try handler(request("alert")) }
    #expect(throws: RouteError.destinationNotFound) { try handler(request("alert", ["id": "missing"])) }
  }
}
