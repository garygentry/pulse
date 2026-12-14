import Foundation
import MonitoringCore
import PulseKit

/// What a widget shows. Decided by `WidgetStateDecider.decide`; rows are evaluated top-down and the first match wins.
public enum WidgetState: Sendable, Equatable {
  /// The mirror has no servers.
  case notSetUp
  /// A pinned server is not in the mirror.
  case serverRemoved
  /// Never fetched and no error yet. Never shown as zero alerts.
  case loading
  /// The last fetch was `.incompatible`, or the mirrored handshake is not compatible.
  case incompatible
  /// The last fetch failed; shows the last values and their age, if any.
  case unreachable(last: GlanceSnapshot?)
  /// Snapshot present, but the alerts source is not ok.
  case alertDataNotCurrent(GlanceSnapshot, lastGood: FiringStripState.LastGood)
  /// `now - fetchedAt ≥ GlanceTiming.staleAfter`.
  case stale(GlanceSnapshot)
  /// Everything current.
  case current(GlanceSnapshot)
}

/// Which server a widget shows.
public enum WidgetServerSelection: Hashable, Codable, Sendable {
  case active
  case pinned(GlanceServerKey)
}

/// The server a widget shows, resolved from its selection and the mirror.
public enum ServerResolution: Sendable, Equatable {
  /// The mirror is missing, unreadable, or has no servers.
  case notSetUp
  /// The pinned server is not in the mirror.
  case serverRemoved(GlanceServerKey)
  /// The server to show, and whether it is pinned and not the active server (drives the pin glyph).
  case server(MirroredServer, pinnedNonActive: Bool)
}

/// The pure widget-state decision. Stateless, total, and reads no clock.
public enum WidgetStateDecider {
  /// Resolve `selection` against `mirror`.
  ///
  /// 1. `mirror == nil` or `mirror.servers.isEmpty` → `.notSetUp`.
  /// 2. `.pinned(key)`: the server with `id == key` → `.server(s, pinnedNonActive: key != mirror.activeID)`;
  ///    absent → `.serverRemoved(key)`. Never falls back to another server.
  /// 3. `.active`: the server with `id == mirror.activeID`; if `activeID` is nil or dangling, `servers.first`.
  ///    `pinnedNonActive` is false.
  public static func resolve(selection: WidgetServerSelection, mirror: GroupMirror?) -> ServerResolution {
    guard let mirror, let first = mirror.servers.first else { return .notSetUp }
    switch selection {
    case .pinned(let key):
      guard let server = mirror.servers.first(where: { $0.id == key }) else { return .serverRemoved(key) }
      return .server(server, pinnedNonActive: key != mirror.activeID)
    case .active:
      let active = mirror.activeID.flatMap { id in mirror.servers.first { $0.id == id } }
      return .server(active ?? first, pinnedNonActive: false)
    }
  }

  /// Decide what a widget shows. Rows are evaluated top-down; the first match wins.
  /// - Parameters:
  ///   - selection: the widget's configured server.
  ///   - mirror: the decoded app-group mirror, or nil when missing or of an unknown format version.
  ///   - snapshot: the merged app and widget snapshot for the resolved server, or nil.
  ///   - now: the evaluation instant (the timeline entry date).
  public static func decide(selection: WidgetServerSelection, mirror: GroupMirror?,
                            snapshot: GlanceSnapshot?, now: Date) -> WidgetState {
    // 1. Server resolution.
    let server: MirroredServer
    switch resolve(selection: selection, mirror: mirror) {
    case .notSetUp: return .notSetUp
    case .serverRemoved: return .serverRemoved
    case .server(let resolved, _): server = resolved
    }

    // 2. A snapshot for another server is ignored.
    // 3. Nothing fetched and no error yet: loading, never zero alerts.
    guard let snap = snapshot, snap.server == server.id, snap.overview != nil || snap.lastError != nil else {
      return .loading
    }

    // 4. Incompatible, from the fetch or from the mirrored handshake.
    if snap.lastError == .incompatible { return .incompatible }
    if let verdict = server.handshake?.compatibility(client: .current), verdict != .compatible {
      return .incompatible
    }

    // 5. Any other failure, including a server error, is unreachable with the last values.
    if snap.lastError != nil { return .unreachable(last: snap) }

    // 6. Here the overview is present. Alert evidence is not current.
    guard let overview = snap.overview else { return .loading }
    if case .notCurrent(let lastGood) = FiringStrip.decide(overview, viewIsLive: true).notice {
      return .alertDataNotCurrent(snap, lastGood: lastGood)
    }

    // 7. Stale. A nil `fetchedAt` with an overview reads as stale; a negative age (the clock moved back) is current.
    let age = now.timeIntervalSince(snap.fetchedAt ?? .distantPast)
    if age >= staleAfterSeconds { return .stale(snap) }

    // 8. Current.
    return .current(snap)
  }

  private static var staleAfterSeconds: TimeInterval {
    let parts = GlanceTiming.staleAfter.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
  }
}
