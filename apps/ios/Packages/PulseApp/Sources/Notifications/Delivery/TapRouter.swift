import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import Observation
import OSLog
import PulseKit

// MARK: - Seams

/// The router's `open(path:server:params:origin:)`. The `Router` conformance adds no code.
@MainActor
protocol RouteOpening: AnyObject {
  func open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin)
}

extension Router: RouteOpening {}

/// The observable `ConnectionStore` properties a tap reads.
@MainActor
protocol DeliveryStoreView: AnyObject {
  var servers: [SavedServer] { get }
  var active: SavedServer? { get }
  var state: ConnectionState? { get }
}

extension ConnectionStore: DeliveryStoreView {}

// MARK: - Live and reachable

enum Reachability {
  /// Active and `.live`.
  static func isLive(_ id: ServerID, active: ServerID?, state: ConnectionState?) -> Bool {
    guard active == id, case .live? = state else { return false }
    return true
  }

  /// For a handoff: active and `.live`, or `.stale` heard from after the tap.
  static func isReachable(_ id: ServerID, active: ServerID?, state: ConnectionState?, since tappedAt: Date) -> Bool {
    guard active == id, let state else { return false }
    switch state {
    case .live: return true
    case .stale(let lastHeard): return lastHeard > tappedAt
    case .loading, .unreachable, .certificateNotTrusted, .serverUnhealthy, .incompatible: return false
    }
  }
}

// MARK: - The plan

/// What one tap does. `route` is always issued before the sheet is presented.
struct TapPlan: Equatable {
  struct RouteCall: Equatable {
    let path: String
    /// `nil` = the active server.
    let server: ServerID?
    let params: [String: String]
  }

  enum SheetChange: Equatable {
    case dismiss
    case present(SheetSpec)
  }

  let route: RouteCall?
  let sheet: SheetChange
  /// The `action` field of the tap log line.
  let logAction: String
}

/// A sheet to present. Server names are resolved at presentation time.
struct SheetSpec: Equatable {
  let snapshot: PayloadSnapshot
  let label: PayloadOnlyLabel
  let nameServer: ServerID?
  let handoff: PayloadHandoff?
  /// The readiness hold expired: attribute when start-up finishes.
  let awaitingAttribution: Bool
}

/// Opens live alert detail once the push server is reachable. Never persisted.
struct PayloadHandoff: Equatable, Sendable {
  let server: ServerID
  /// Matched `PushLimits.fingerprintPattern`.
  let fingerprint: String
  /// The wall clock at tap. A `.stale` state counts as reachable only after this.
  let tappedAt: Date
}

/// The connection facts a plan depends on.
struct TapContext: Equatable {
  var active: ServerID?
  var state: ConnectionState?
  var saved: Set<ServerID>
}

/// Pure tap planning. Only the paths `alert`, `alerts` and `home` and the key `fp` are ever produced, and a route's
/// server is a saved id or `nil`.
enum TapPlanner {
  /// Route literals; pinned to the monitoring route grammar and the foundation's built-in paths by tests.
  static let alertPath = "alert"
  static let alertsPath = "alerts"
  static let homePath = "home"
  static let fingerprintKey = "fp"

  /// `attribution == nil` means the readiness hold expired.
  static func plan(_ n: InterpretedNotification, attribution: PushAttribution?, context c: TapContext,
                   now: Date) -> TapPlan {
    let snapshot = PayloadSnapshot(n)

    guard let attribution else {
      switch n.destination {
      case .alert, .invalidAlert:
        guard let snapshot else { return home(nil) }
        return sheet(snapshot, .serverUnreachable, name: nil, handoff: nil, awaiting: true,
                     route: nil, action: "sheetUnattributed")
      case .alerts, .home:
        return home(nil)
      }
    }

    var pushID: ServerID?
    var formerSaved: ServerID?
    switch attribution {
    case .pushServer(let key):
      let id = ServerID(raw: key.raw)
      if c.saved.contains(id) { pushID = id }
    case .formerServer(let key):
      let id = ServerID(raw: key.raw)
      if c.saved.contains(id) { formerSaved = id }
    case .pushOff:
      break
    }

    switch n.destination {
    case .alert(let fp) where isFingerprint(fp):
      guard let id = pushID else {
        guard let snapshot else { return home(nil) }
        return sheet(snapshot, .serverNoLongerConnected, name: formerSaved, handoff: nil, awaiting: false,
                     route: nil, action: "sheetNoLongerConnected")
      }
      if Reachability.isLive(id, active: c.active, state: c.state) { return alert(fp, id) }
      guard let snapshot else { return alert(fp, id) }
      let switchCall = c.active == id ? nil : TapPlan.RouteCall(path: homePath, server: id, params: [:])
      return sheet(snapshot, .serverUnreachable, name: id,
                   handoff: PayloadHandoff(server: id, fingerprint: fp, tappedAt: now), awaiting: false,
                   route: switchCall, action: switchCall == nil ? "sheet" : "switchSheet")

    case .alert, .invalidAlert:
      guard let id = pushID else {
        guard let snapshot else { return home(nil) }
        return sheet(snapshot, .serverNoLongerConnected, name: formerSaved, handoff: nil, awaiting: false,
                     route: nil, action: "sheetNoLongerConnected")
      }
      guard let snapshot, !Reachability.isLive(id, active: c.active, state: c.state) else { return home(id) }
      let switchCall = c.active == id ? nil : TapPlan.RouteCall(path: homePath, server: id, params: [:])
      return sheet(snapshot, .serverUnreachable, name: id, handoff: nil, awaiting: false,
                   route: switchCall, action: switchCall == nil ? "sheet" : "switchSheet")

    case .alerts:
      guard let id = pushID else { return home(nil) }
      return TapPlan(route: .init(path: alertsPath, server: id, params: [:]), sheet: .dismiss, logAction: "alerts")

    case .home:
      return home(pushID)
    }
  }

  /// Exactly 16 lowercase hex characters.
  static func isFingerprint(_ fp: String) -> Bool {
    (try? PushLimits.fingerprintPattern.wholeMatch(in: fp)) != nil
  }

  private static func alert(_ fp: String, _ id: ServerID) -> TapPlan {
    TapPlan(route: .init(path: alertPath, server: id, params: [fingerprintKey: fp]), sheet: .dismiss,
            logAction: "alert")
  }

  private static func home(_ id: ServerID?) -> TapPlan {
    TapPlan(route: .init(path: homePath, server: id, params: [:]), sheet: .dismiss, logAction: "home")
  }

  private static func sheet(_ s: PayloadSnapshot, _ label: PayloadOnlyLabel, name: ServerID?,
                            handoff: PayloadHandoff?, awaiting: Bool, route: TapPlan.RouteCall?,
                            action: String) -> TapPlan {
    TapPlan(route: route,
            sheet: .present(SheetSpec(snapshot: s, label: label, nameServer: name, handoff: handoff,
                                      awaitingAttribution: awaiting)),
            logAction: action)
  }
}
