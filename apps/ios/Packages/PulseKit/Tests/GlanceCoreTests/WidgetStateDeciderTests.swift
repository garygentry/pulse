import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import GlanceCore

/// Mirrors, servers and snapshots for the widget-state suites.
enum WidgetStateBuilders {
  typealias B = SnapshotBuilders
  static let thirdKey = GlanceServerKey(UUID(uuidString: "00000000-0000-0000-0000-000000000003")!)
  static let staleSeconds: TimeInterval = 1800

  static func server(_ key: GlanceServerKey, outcome: String? = MirroredHandshake.OutcomeName.compatible,
                     contract: ContractVersion? = ContractVersion(major: 1, minor: 0)) -> MirroredServer {
    MirroredServer(id: key, nickname: "Server", baseURL: URL(string: "https://pulse.example.com")!,
                   handshake: outcome.map { MirroredHandshake(outcome: $0, contract: contract, capabilities: [],
                                                              at: B.t0) })
  }

  static func mirror(_ servers: [MirroredServer], active: GlanceServerKey?) -> GroupMirror {
    GroupMirror(servers: servers, activeID: active, pushServerID: nil, writeHints: [:], publishedAt: B.t0,
                debugTransport: nil)
  }

  /// The common mirror: the snapshot's server, active and compatible.
  static let oneServer = mirror([server(B.key)], active: B.key)

  /// An overview whose alert source reports `ok` with `lastSuccess`.
  static func overview(alertsOK: Bool, lastSuccess: String? = "2026-01-01T00:00:00Z") -> OverviewSnapshotV2 {
    let base = B.overview("1.0.0")
    let alerts = SourceHealthCompat(error: alertsOK ? nil : "down", lastSuccess: lastSuccess, ok: alertsOK)
    return OverviewSnapshotV2(
      alertCounts: base.alertCounts, alerts: base.alerts, appVersion: base.appVersion, coverage: base.coverage,
      engine: base.engine, estate: base.estate, generatedAt: base.generatedAt, hosts: base.hosts,
      recentChecks: base.recentChecks, signals: base.signals,
      sources: OverviewSources(alerts: alerts, checks: base.sources.checks, metrics: base.sources.metrics))
  }

  static func snap(fetched: TimeInterval?, overview: OverviewSnapshotV2?, error: GlanceFetchError? = nil,
                   server: GlanceServerKey = B.key) -> GlanceSnapshot {
    GlanceSnapshot(server: server, fetchedAt: fetched.map(B.at), lastAttemptAt: B.at(fetched ?? 0),
                   overview: overview, lastError: error, writer: .widget)
  }
}

@Suite struct WidgetStateResolveTests {
  typealias B = SnapshotBuilders
  typealias W = WidgetStateBuilders

  @Test func nilOrEmptyMirrorIsNotSetUp() {
    for selection in [WidgetServerSelection.active, .pinned(B.key)] {
      #expect(WidgetStateDecider.resolve(selection: selection, mirror: nil) == .notSetUp)
      #expect(WidgetStateDecider.resolve(selection: selection, mirror: W.mirror([], active: B.key)) == .notSetUp)
      #expect(WidgetStateDecider.resolve(selection: selection, mirror: W.mirror([], active: nil)) == .notSetUp)
    }
  }

  @Test func pinnedMissingIsServerRemovedEvenWithOtherServers() {
    let mirror = W.mirror([W.server(B.otherKey), W.server(W.thirdKey)], active: B.otherKey)
    #expect(WidgetStateDecider.resolve(selection: .pinned(B.key), mirror: mirror) == .serverRemoved(B.key))
  }

  @Test func pinnedPresent() {
    let mirror = W.mirror([W.server(B.key), W.server(B.otherKey)], active: B.key)
    #expect(WidgetStateDecider.resolve(selection: .pinned(B.key), mirror: mirror)
      == .server(W.server(B.key), pinnedNonActive: false))
    #expect(WidgetStateDecider.resolve(selection: .pinned(B.otherKey), mirror: mirror)
      == .server(W.server(B.otherKey), pinnedNonActive: true))
    let noActive = W.mirror([W.server(B.key)], active: nil)
    #expect(WidgetStateDecider.resolve(selection: .pinned(B.key), mirror: noActive)
      == .server(W.server(B.key), pinnedNonActive: true))
  }

  @Test func activeResolvesToActiveServer() {
    let mirror = W.mirror([W.server(B.key), W.server(B.otherKey)], active: B.otherKey)
    #expect(WidgetStateDecider.resolve(selection: .active, mirror: mirror)
      == .server(W.server(B.otherKey), pinnedNonActive: false))
  }

  @Test(arguments: [nil, W.thirdKey] as [GlanceServerKey?])
  func activeWithNilOrDanglingActiveIDIsFirstServer(_ activeID: GlanceServerKey?) {
    let mirror = W.mirror([W.server(B.otherKey), W.server(B.key)], active: activeID)
    #expect(WidgetStateDecider.resolve(selection: .active, mirror: mirror)
      == .server(W.server(B.otherKey), pinnedNonActive: false))
  }

  @Test func selectionCodableRoundTrips() throws {
    for selection in [WidgetServerSelection.active, .pinned(B.key)] {
      let data = try JSONEncoder().encode(selection)
      #expect(try JSONDecoder().decode(WidgetServerSelection.self, from: data) == selection)
    }
    #expect(Set([WidgetServerSelection.active, .pinned(B.key), .active]).count == 2)
  }
}

@Suite struct WidgetStateDeciderTests {
  typealias B = SnapshotBuilders
  typealias W = WidgetStateBuilders

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    var selection: WidgetServerSelection = .active
    var mirror: GroupMirror? = W.oneServer
    let snapshot: GlanceSnapshot?
    var now: TimeInterval = 60
    let expected: WidgetState
    var testDescription: String { name }
  }

  static let okOverview = W.overview(alertsOK: true)
  static let downOverview = W.overview(alertsOK: false)
  static let fresh = W.snap(fetched: 0, overview: okOverview)
  static let notCurrent = W.snap(fetched: 0, overview: downOverview)
  static let lastGood = FiringStripState.LastGood.at("2026-01-01T00:00:00Z".date!)

  /// One row per decision-table row, then precedence cases.
  static let rows: [Row] = [
    // Row 1.
    Row(name: "1: no mirror → notSetUp", mirror: nil, snapshot: fresh, expected: .notSetUp),
    Row(name: "1: empty mirror → notSetUp", mirror: W.mirror([], active: nil), snapshot: fresh, expected: .notSetUp),
    Row(name: "1: pinned missing → serverRemoved", selection: .pinned(W.thirdKey), snapshot: fresh,
        expected: .serverRemoved),
    // Rows 2–3.
    Row(name: "3: no snapshot → loading", snapshot: nil, expected: .loading),
    Row(name: "3: never fetched, no error → loading", snapshot: W.snap(fetched: nil, overview: nil),
        expected: .loading),
    Row(name: "2: snapshot for another server → loading",
        snapshot: W.snap(fetched: 0, overview: okOverview, server: B.otherKey), expected: .loading),
    // Row 4.
    Row(name: "4: incompatible fetch → incompatible",
        snapshot: W.snap(fetched: nil, overview: nil, error: .incompatible), expected: .incompatible),
    Row(name: "4: mirrored serverTooOld → incompatible",
        mirror: W.mirror([W.server(B.key, outcome: MirroredHandshake.OutcomeName.serverTooOld)], active: B.key),
        snapshot: fresh, expected: .incompatible),
    Row(name: "4: mirrored compatible outcome on a too-new major → incompatible",
        mirror: W.mirror([W.server(B.key, contract: ContractVersion(major: 2, minor: 0))], active: B.key),
        snapshot: fresh, expected: .incompatible),
    // Row 5.
    Row(name: "5: unreachable, never fetched → unreachable",
        snapshot: W.snap(fetched: nil, overview: nil, error: .unreachable),
        expected: .unreachable(last: W.snap(fetched: nil, overview: nil, error: .unreachable))),
    Row(name: "5: server error → unreachable",
        snapshot: W.snap(fetched: 0, overview: okOverview, error: .server),
        expected: .unreachable(last: W.snap(fetched: 0, overview: okOverview, error: .server))),
    // Row 6.
    Row(name: "6: alert source not ok → alertDataNotCurrent", snapshot: notCurrent,
        expected: .alertDataNotCurrent(notCurrent, lastGood: lastGood)),
    // Row 7.
    Row(name: "7: 30:00 old → stale", snapshot: fresh, now: 1800, expected: .stale(fresh)),
    // Row 8.
    Row(name: "8: fresh → current", snapshot: fresh, expected: .current(fresh)),

    // Precedence.
    Row(name: "pinned missing beats a snapshot for it", selection: .pinned(W.thirdKey),
        snapshot: W.snap(fetched: 0, overview: okOverview, server: W.thirdKey), expected: .serverRemoved),
    Row(name: "incompatible beats unreachable",
        mirror: W.mirror([W.server(B.key, outcome: MirroredHandshake.OutcomeName.clientTooOld)], active: B.key),
        snapshot: W.snap(fetched: 0, overview: okOverview, error: .timeout), expected: .incompatible),
    Row(name: "unreachable with stale values → unreachable",
        snapshot: W.snap(fetched: 0, overview: okOverview, error: .timeout), now: 7200,
        expected: .unreachable(last: W.snap(fetched: 0, overview: okOverview, error: .timeout))),
    Row(name: "not current with old values → alertDataNotCurrent", snapshot: notCurrent, now: 7200,
        expected: .alertDataNotCurrent(notCurrent, lastGood: lastGood)),
    Row(name: "non-verdict handshake outcome is not incompatible",
        mirror: W.mirror([W.server(B.key, outcome: "unreachable", contract: nil)], active: B.key),
        snapshot: fresh, expected: .current(fresh)),
    Row(name: "no handshake is not incompatible",
        mirror: W.mirror([W.server(B.key, outcome: nil)], active: B.key), snapshot: fresh, expected: .current(fresh)),
    Row(name: "nil fetchedAt with an overview → stale",
        snapshot: W.snap(fetched: nil, overview: okOverview),
        expected: .stale(W.snap(fetched: nil, overview: okOverview))),
    Row(name: "negative age → current", snapshot: W.snap(fetched: 600, overview: okOverview), now: 0,
        expected: .current(W.snap(fetched: 600, overview: okOverview))),
    Row(name: "pinned non-active server decides on its own snapshot", selection: .pinned(B.otherKey),
        mirror: W.mirror([W.server(B.key), W.server(B.otherKey)], active: B.key),
        snapshot: W.snap(fetched: 0, overview: okOverview, server: B.otherKey),
        expected: .current(W.snap(fetched: 0, overview: okOverview, server: B.otherKey))),
  ]

  @Test(arguments: rows)
  func decisionTable(_ row: Row) {
    let state = WidgetStateDecider.decide(selection: row.selection, mirror: row.mirror, snapshot: row.snapshot,
                                          now: B.at(row.now))
    #expect(state == row.expected)
  }

  @Test(arguments: [(1799, false), (1799.999, false), (1800, true), (1801, true)] as [(TimeInterval, Bool)])
  func staleBoundary(_ age: TimeInterval, _ isStale: Bool) {
    let state = WidgetStateDecider.decide(selection: .active, mirror: W.oneServer, snapshot: Self.fresh,
                                          now: B.at(age))
    #expect(state == (isStale ? .stale(Self.fresh) : .current(Self.fresh)))
  }

  @Test func staleThresholdMatchesTiming() {
    #expect(GlanceTiming.staleAfter == .seconds(W.staleSeconds))
  }

  @Test(arguments: [
    ("2026-01-01T00:00:00Z" as String?, FiringStripState.LastGood.at("2026-01-01T00:00:00Z".date!)),
    ("not a time", .unparseable),
    (nil, .never),
  ] as [(String?, FiringStripState.LastGood)])
  func alertDataNotCurrentCarriesLastGood(_ lastSuccess: String?, _ expected: FiringStripState.LastGood) {
    let snap = W.snap(fetched: 0, overview: W.overview(alertsOK: false, lastSuccess: lastSuccess))
    let state = WidgetStateDecider.decide(selection: .active, mirror: W.oneServer, snapshot: snap, now: B.at(60))
    #expect(state == .alertDataNotCurrent(snap, lastGood: expected))
  }

  @Test(arguments: [GlanceFetchError.unreachable, .timeout, .certificate, .nonPulse, .server])
  func everyNonIncompatibleErrorIsUnreachable(_ error: GlanceFetchError) {
    for overview in [nil, Self.okOverview] {
      let snap = W.snap(fetched: overview == nil ? nil : 0, overview: overview, error: error)
      let state = WidgetStateDecider.decide(selection: .active, mirror: W.oneServer, snapshot: snap, now: B.at(60))
      #expect(state == .unreachable(last: snap))
    }
  }

  @Test func loadingNeverBecomesZeroAlerts() {
    // A missing, foreign or empty snapshot must never read as a current (empty) alert list.
    let snapshots: [GlanceSnapshot?] = [
      nil,
      W.snap(fetched: nil, overview: nil),
      W.snap(fetched: 0, overview: nil),
      W.snap(fetched: 0, overview: Self.okOverview, server: B.otherKey),
    ]
    for snap in snapshots {
      for now in [-3600, 0, 60, 1800, 86_400] as [TimeInterval] {
        let state = WidgetStateDecider.decide(selection: .active, mirror: W.oneServer, snapshot: snap,
                                              now: B.at(now))
        #expect(state == .loading)
      }
    }
  }

  @Test func totalOverNilAndEmptyInputs() {
    let selections: [WidgetServerSelection] = [.active, .pinned(B.key), .pinned(B.otherKey), .pinned(W.thirdKey)]
    let mirrors: [GroupMirror?] = [
      nil,
      W.mirror([], active: nil),
      W.mirror([], active: B.key),
      W.mirror([W.server(B.key, outcome: nil)], active: nil),
      W.mirror([W.server(B.key, outcome: "", contract: nil)], active: W.thirdKey),
      W.mirror([W.server(B.otherKey), W.server(B.key, outcome: "clientTooOld")], active: B.key),
    ]
    let overviews: [OverviewSnapshotV2?] = [nil, Self.okOverview, Self.downOverview,
                                            W.overview(alertsOK: false, lastSuccess: nil)]
    let errors: [GlanceFetchError?] = [nil] + [.unreachable, .timeout, .certificate, .nonPulse, .incompatible, .server]
    let fetched: [TimeInterval?] = [nil, 0, 1800]
    let nows: [Date] = [.distantPast, B.at(-1), B.at(0), B.at(1799), B.at(1800), .distantFuture]

    var snapshots: [GlanceSnapshot?] = [nil]
    for server in [B.key, B.otherKey] {
      for overview in overviews {
        for error in errors {
          for f in fetched {
            snapshots.append(W.snap(fetched: f, overview: overview, error: error, server: server))
          }
        }
      }
    }

    var seen = 0
    for selection in selections {
      for mirror in mirrors {
        for snap in snapshots {
          for now in nows {
            let state = WidgetStateDecider.decide(selection: selection, mirror: mirror, snapshot: snap, now: now)
            // Invariant: a snapshot-carrying state only ever carries the given snapshot.
            switch state {
            case .unreachable(let last): #expect(last == snap)
            case .alertDataNotCurrent(let s, _), .stale(let s), .current(let s):
              #expect(s == snap)
              #expect(s.overview != nil)
            case .notSetUp, .serverRemoved, .loading, .incompatible: break
            }
            seen += 1
          }
        }
      }
    }
    #expect(seen == selections.count * mirrors.count * snapshots.count * nows.count)
  }
}
