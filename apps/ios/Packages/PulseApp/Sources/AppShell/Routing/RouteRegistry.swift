import OSLog
import PulseKit

/// A route handler. It validates the request's params and returns a destination, or throws.
/// It must be synchronous, side-effect free and must not trap: it may run before a server switch is confirmed, and its
/// result is discarded if the operator declines.
public typealias RouteHandler = @MainActor (RouteRequest) throws(RouteError) -> RouteDestination

/// Feature routes keyed by path. The router never changes when a feature adds a route.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class RouteRegistry {
  /// The paths the foundation registers itself: `home` → `(.overview, [])`, `settings` → `(.settings, [])`,
  /// `onboarding` → `(.settings, [])` (the router then presents the add-server flow).
  public static let builtInPaths: Set<String> = ["home", "settings", "onboarding"]

  private var handlers: [String: RouteHandler] = [:]
  private let onProgrammerError: @MainActor (String) -> Void

  /// Creates a registry with the built-in routes already registered.
  public convenience init() {
    self.init(onProgrammerError: RouteRegistry.trap)
  }

  /// Test seam: `onProgrammerError` replaces the Debug trap.
  init(onProgrammerError: @escaping @MainActor (String) -> Void) {
    self.onProgrammerError = onProgrammerError
    handlers["home"] = BuiltInRoutes.overviewRoute
    handlers["settings"] = BuiltInRoutes.settingsRoute
    handlers["onboarding"] = BuiltInRoutes.onboardingRoute
  }

  /// Registers `handler` for `path` (trimmed of slashes and lower-cased, as the route parser does).
  ///
  /// A duplicate path (including a built-in) or a path that fails the route path grammar is a programmer error: trap in
  /// Debug (`assertionFailure`), ignore and log `.fault` in Release, the first registration winning.
  public func register(path: String, handler: @escaping RouteHandler) {
    guard let normalised = RouteParser.normalisePath(path) else {
      Logger.pulse(.routing).fault("route.registry.invalid-path")
      onProgrammerError("RouteRegistry: invalid route path")
      return
    }
    guard handlers[normalised] == nil else {
      Logger.pulse(.routing).fault("route.registry.duplicate path=\(normalised, privacy: .public)")
      onProgrammerError("RouteRegistry: duplicate route path \(normalised)")
      return
    }
    handlers[normalised] = handler
  }

  /// `true` when `path` (normalised) has a handler.
  public func isRegistered(_ path: String) -> Bool {
    guard let normalised = RouteParser.normalisePath(path) else { return false }
    return handlers[normalised] != nil
  }

  /// The handler for an already-normalised path.
  func handler(for normalisedPath: String) -> RouteHandler? {
    handlers[normalisedPath]
  }

  private static func trap(_ message: String) {
    assertionFailure(message)
  }
}

/// The foundation's own routes.
///
/// Nonisolated static functions on a plain enum, not closure literals or `@MainActor` methods: Swift 6.4 miscompiles
/// a typed-throws closure literal that ignores its `RouteRequest` parameter (it releases the borrowed argument), and
/// crashes in IRGen converting a main-actor static method to `RouteHandler`.
enum BuiltInRoutes {
  static func overviewRoute(_ request: RouteRequest) throws(RouteError) -> RouteDestination {
    RouteDestination(section: .overview)
  }

  static func settingsRoute(_ request: RouteRequest) throws(RouteError) -> RouteDestination {
    RouteDestination(section: .settings)
  }

  /// Settings root. `Router` then runs `addServerPresenter` (servers exist whenever an app route is delivered).
  static func onboardingRoute(_ request: RouteRequest) throws(RouteError) -> RouteDestination {
    RouteDestination(section: .settings)
  }
}
