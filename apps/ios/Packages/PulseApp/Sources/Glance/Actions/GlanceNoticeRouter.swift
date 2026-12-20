import AppShell
import ConnectionStore
import Foundation
import GlanceCore
import Notifications
import OSLog
import PulseKit

/// Opens an app route without building a URL. `Router` conforms; tests use a fake.
@MainActor
public protocol GlanceRouteOpening: AnyObject {
  /// Opens `path` for `server` (nil = the active server) with handler `params`.
  func open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin)
}

extension Router: GlanceRouteOpening {}

/// Receives the retry key of a failed action before its alert detail opens. `WriteCoordinator` conforms.
@MainActor
public protocol RetryHandoff: AnyObject {
  /// Stores `retry` for the alert, replacing any earlier one.
  func setPendingRetry(_ retry: PendingRetry, server: ServerID, fingerprint: String)
}

extension WriteCoordinator: RetryHandoff {}

/// Routes a tap on a Glance failure or timeout notice to that alert's detail, handing over the failed action's
/// retry key first so the detail offers Retry with the same key. Sends nothing.
@MainActor
public final class GlanceNoticeRouter: LocalNoticeRouter {
  /// The monitoring route path of alert detail.
  static let alertPath = "alert"
  /// The built-in home path, used when the notice cannot be routed to an alert.
  static let homePath = "home"
  /// The alert detail's fingerprint parameter.
  static let fingerprintKey = "fp"

  private let router: any GlanceRouteOpening
  private let retries: any RetryHandoff
  private let savedServers: @MainActor () -> Set<ServerID>?
  private let now: @MainActor () -> Date

  /// A router over its collaborators.
  /// - Parameters:
  ///   - savedServers: the saved server ids, or nil while the saved list has not loaded.
  ///   - now: the wall clock stamped on the handed-over retry.
  public init(router: any GlanceRouteOpening, retries: any RetryHandoff,
              savedServers: @escaping @MainActor () -> Set<ServerID>?, now: @escaping @MainActor () -> Date) {
    self.router = router
    self.retries = retries
    self.savedServers = savedServers
    self.now = now
  }

  /// True for any notice carrying the Glance key, valid or not, so an invalid one never reaches the tap router.
  public nonisolated func claims(_ userInfo: [AnyHashable: Any]) -> Bool {
    userInfo[GlanceNoticeKey.root] != nil
  }

  /// Validates the notice and opens its alert detail, or home when it cannot.
  public func route(_ userInfo: [AnyHashable: Any]) {
    let origin = RouteOrigin.inApp(operatorInitiated: true)
    guard let info = GlanceNoticeInfo(userInfo: userInfo) else {
      Self.log.notice("glance.notice.route outcome=invalid")
      router.open(path: Self.homePath, server: nil, params: [:], origin: origin)
      return
    }
    let server = ServerID(info.server)
    if let saved = savedServers(), !saved.contains(server) {
      Self.log.notice("glance.notice.route outcome=notSaved")
      router.open(path: Self.homePath, server: nil, params: [:], origin: origin)
      return
    }
    retries.setPendingRetry(PendingRetry(key: info.retryKey, action: info.action, at: now()),
                            server: server, fingerprint: info.fingerprint)
    router.open(path: Self.alertPath, server: server, params: [Self.fingerprintKey: info.fingerprint],
                origin: origin)
    Self.log.info("glance.notice.route outcome=routed action=\(info.action.rawValue, privacy: .public)")
  }

  private static let log = Logger.pulse(.glance)
}
