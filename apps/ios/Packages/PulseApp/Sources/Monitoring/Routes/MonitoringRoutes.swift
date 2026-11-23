import AppShell
import ConnectionStore
import MonitoringCore
import OSLog
import PulseKit

/// The effect a resolved route has on the inbox. Internal.
enum InboxEffect: Sendable, Equatable {
  /// List routes: record the intent for the request's server.
  case post(RouteIntent, server: ServerID)
  /// Detail routes: clear every entry, so an older list intent never applies after a detail link.
  case supersede
}

/// A handler's pure result. Internal, so tests can assert both halves.
struct RouteResolution: Sendable, Equatable {
  let destination: RouteDestination
  let effect: InboxEffect
}

extension MonitoringRouteInbox {
  /// Applies one handler effect. Internal.
  func apply(_ effect: InboxEffect) {
    switch effect {
    case .post(let intent, let server): post(intent, server: server)
    case .supersede: supersede()
    }
  }
}

/// The five Monitoring routes: `alert`, `target`, `alerts`, `estate`, `timeline`.
///
/// The registered handler is a nonisolated static func on a plain enum, passed by name. It is not a closure literal
/// and not a `@MainActor` method: Swift miscompiles a typed-throws closure literal that ignores its parameter, and
/// crashes in IRGen converting a main-actor static method to `RouteHandler`.
public enum MonitoringRoutes {
  /// Registers every Monitoring path to `routeHandler`. Called once by `MonitoringModule.install`; a duplicate
  /// registration is the registry's Debug trap.
  @MainActor
  public static func register(in registry: RouteRegistry) {
    for path in MonitoringRouteGrammar.Path.all {
      registry.register(path: path, handler: routeHandler)
    }
  }

  /// The registered `RouteHandler`. It resolves synchronously, sends the inbox effect to the shared inbox on the main
  /// actor after it returns, and returns the destination. The Router calls it on the main actor, so effect tasks are
  /// enqueued in handler order.
  nonisolated static func routeHandler(_ request: RouteRequest) throws(RouteError) -> RouteDestination {
    let resolution = try resolve(request)
    let effect = resolution.effect
    Task { @MainActor in MonitoringRouteInbox.shared.apply(effect) }
    return resolution.destination
  }

  /// Test entry point: the same resolution, with the effect applied synchronously to an explicit inbox. Never
  /// registered.
  @MainActor
  static func handle(_ request: RouteRequest, inbox: MonitoringRouteInbox) throws(RouteError) -> RouteDestination {
    let resolution = try resolve(request)
    inbox.apply(resolution.effect)
    return resolution.destination
  }

  /// Pure: parse, log a rejection, map to destination and effect. Throws only `.invalidParameters(name)`; a rejection
  /// has no inbox effect.
  nonisolated static func resolve(_ request: RouteRequest) throws(RouteError) -> RouteResolution {
    let route: MonitoringRoute
    switch MonitoringRouteGrammar.parse(path: request.path, params: request.params) {
    case .success(let parsed):
      route = parsed
    case .failure(let error):
      Logger.pulse(.monitoring).notice(
        "monitoring.route.rejected path=\(request.path, privacy: .public) param=\(error.name, privacy: .public)")
      throw .invalidParameters(error.name)
    }
    switch route {
    case .alert(let fingerprint):
      return RouteResolution(
        destination: RouteDestination(
          section: .alerts, path: [AnyRouteElement(MonitoringDestination.alert(fingerprint: fingerprint))]),
        effect: .supersede)
    case .target(let key):
      return RouteResolution(
        destination: RouteDestination(section: .estate, path: [AnyRouteElement(MonitoringDestination.target(key))]),
        effect: .supersede)
    case .alerts(let tab, let filters):
      return RouteResolution(
        destination: RouteDestination(section: .alerts),
        effect: .post(.alerts(tab: tab, filters: filters), server: request.server))
    case .estate(let tab):
      return RouteResolution(
        destination: RouteDestination(section: .estate),
        effect: .post(.estate(tab: tab), server: request.server))
    case .timeline(let range, let selected):
      return RouteResolution(
        destination: RouteDestination(section: .timeline),
        effect: .post(.timeline(range: range, selected: selected), server: request.server))
    }
  }
}
