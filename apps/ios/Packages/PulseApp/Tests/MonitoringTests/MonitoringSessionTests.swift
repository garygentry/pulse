import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

/// One row of the visible-stores table: what is on view and which stores it needs.
struct VisibleRow: Sendable, CustomTestStringConvertible {
  let section: AppSection?
  let detail: MonitoringDestination?
  let stores: StoreSet
  /// The reads `refreshVisible()` issues, sorted.
  var ops: [String] {
    var result: [String] = []
    if stores.contains(.overview) { result.append("overview") }
    if stores.contains(.alerts) { result.append("alerts") }
    if stores.contains(.estate) { result.append("estate") }
    if stores.contains(.timeline) { result.append("timeline") }
    return result.sorted()
  }
  var testDescription: String {
    let detailName: String
    switch detail {
    case .alert?: detailName = "alert"
    case .target?: detailName = "target"
    case nil: detailName = "none"
    }
    return "\(section?.rawValue ?? "nil")/\(detailName)"
  }
}

@MainActor
@Suite("MonitoringSession")
struct MonitoringSessionTests {
  let reader = StubReader(baseURL: Fixtures.a.baseURL)
  let context = FakeStoreContext(active: Fixtures.a)
  let typicalOverview: OverviewSnapshotV2
  let emptyOverview: OverviewSnapshotV2

  init() throws {
    typicalOverview = try TestPayloads.overview()
    emptyOverview = try TestPayloads.overview("empty")
  }

  private func makeSession(backgrounded: Bool = false) -> MonitoringSession {
    let reader = self.reader
    return MonitoringSession(server: Fixtures.a, context: context, readerResolver: { reader }, clock: TestClock(),
                             wallClock: { Date(timeIntervalSince1970: 1_795_132_800) }, backgrounded: backgrounded)
  }

  @Test("init issues exactly one overview read and starts no other store")
  func overviewEagerOnly() async {
    await reader.script("overview", [.success(typicalOverview)])
    let session = makeSession()
    let applied = await settle { session.overview.value != nil }
    #expect(applied)
    await drain()
    #expect(await reader.calls == ["overview"])
    #expect(session.overview.isStarted)
    #expect(!session.alerts.isStarted)
    #expect(!session.estate.isStarted)
    #expect(!session.timeline.isStarted)
    #expect(session.alerts.phase == .idle)
  }

  @Test("Session state starts at the documented defaults")
  func defaults() async {
    await reader.script("overview", [.success(typicalOverview)])
    let session = makeSession()
    #expect(session.server == Fixtures.a)
    #expect(session.alertsTab == .firing)
    #expect(session.alertFilters == .none)
    #expect(session.estateTab == .inventory)
    #expect(session.estateSearch == "")
    #expect(session.findingsFilter == .none)
    #expect(session.timelineRange == .h24)
    #expect(session.timelinePausedAt == nil)
    #expect(session.timelineSelection == nil)
    #expect(session.visibleSection == nil)
    #expect(session.visibleDetail == nil)
    #expect(!session.isBackgrounded)
    #expect(!session.isDiscarded)
    #expect(session.screenID == "none")
    #expect(session.visibleStores == [])
    _ = await settle { session.overview.value != nil }
  }

  @Test("badgeCount: nil before data, nil at 0, n under live/stale/unreachable, nil incompatible, switch or cancel")
  func badgeCount() async {
    // Before data: the read is held.
    await reader.script("overview", [.success(typicalOverview), .success(emptyOverview), .success(typicalOverview)])
    await reader.hold("overview")
    let session = makeSession()
    _ = await settle { await reader.waitingCount("overview") == 1 }
    #expect(session.badgeCount == nil)
    await reader.release("overview")
    _ = await settle { session.overview.value != nil }

    var seen: [Int?] = []
    let firing = OverviewSummary.firingCount(typicalOverview)
    #expect(firing > 0)
    context.state = .live(lastHeard: Date(timeIntervalSince1970: 1_795_132_800))
    seen.append(session.badgeCount)
    #expect(session.badgeCount == firing)
    context.state = .stale(lastHeard: Date(timeIntervalSince1970: 1_795_132_800))
    seen.append(session.badgeCount)
    #expect(session.badgeCount == firing)
    context.state = .unreachable
    seen.append(session.badgeCount)
    #expect(session.badgeCount == firing)
    context.state = .incompatible(.updateApp)
    seen.append(session.badgeCount)
    #expect(session.badgeCount == nil)
    context.state = nil
    seen.append(session.badgeCount)
    #expect(session.badgeCount == nil)

    // Zero firing alerts: nil, never 0.
    context.state = .live(lastHeard: Date(timeIntervalSince1970: 1_795_132_800))
    await session.overview.refresh()
    #expect(session.overview.value == emptyOverview)
    seen.append(session.badgeCount)
    #expect(session.badgeCount == nil)

    await session.overview.refresh()
    #expect(session.badgeCount == firing)

    // Another server became active.
    context.active = Fixtures.b
    seen.append(session.badgeCount)
    #expect(session.badgeCount == nil)
    context.active = Fixtures.a
    #expect(session.badgeCount == firing)

    session.cancel()
    seen.append(session.badgeCount)
    #expect(session.badgeCount == nil)
    #expect(!seen.contains(0))
  }

  @Test("The estate clock is .utc without a value and follows the overview estate otherwise")
  func estateClock() async throws {
    let chicago = try TestPayloads.edited(.overview, as: OverviewSnapshotV2.self) { object in
      object["estate"] = ["name": "example-estate", "timezone": "America/Chicago", "tzFallback": false]
    }
    await reader.script("overview", [.success(chicago)])
    await reader.hold("overview")
    let session = makeSession()
    _ = await settle { await reader.waitingCount("overview") == 1 }
    #expect(session.clock == .utc)
    await reader.release("overview")
    _ = await settle { session.overview.value != nil }
    #expect(session.clock == EstateClock(timezone: "America/Chicago", fallback: false))
  }

  @Test("screenID per section and tab; a detail wins over the section")
  func screenIDs() async {
    await reader.script("overview", [.success(typicalOverview)])
    let session = makeSession()
    #expect(session.screenID == "none")
    session.visibleSection = .overview
    #expect(session.screenID == "overview")
    session.visibleSection = .alerts
    for tab in AlertsTab.allCases {
      session.alertsTab = tab
      #expect(session.screenID == "alerts.\(tab.rawValue)")
    }
    #expect(AlertsTab.allCases.map(\.rawValue) == ["firing", "catalog", "silences"])
    session.visibleSection = .estate
    for tab in EstateTab.allCases {
      session.estateTab = tab
      #expect(session.screenID == "estate.\(tab.rawValue)")
    }
    #expect(EstateTab.allCases.map(\.rawValue) == ["inventory", "coverage", "findings"])
    session.visibleSection = .timeline
    #expect(session.screenID == "timeline")
    session.visibleDetail = .alert(fingerprint: "0123456789abcdef")
    #expect(session.screenID == "alertDetail")
    session.visibleDetail = .target(TargetKey(kind: .host, id: "host:web01"))
    #expect(session.screenID == "targetDetail")
    session.visibleDetail = nil
    session.visibleSection = .settings
    #expect(session.screenID == "none")
    _ = await settle { session.overview.value != nil }
  }

  nonisolated static let visibleRows: [VisibleRow] = {
    var rows: [VisibleRow] = [
      .init(section: nil, detail: nil, stores: []),
      .init(section: .settings, detail: nil, stores: []),
      .init(section: .overview, detail: nil, stores: .overview),
      .init(section: .alerts, detail: nil, stores: .alerts),
      .init(section: .estate, detail: nil, stores: .estate),
      .init(section: .timeline, detail: nil, stores: [.overview, .timeline]),
    ]
    for section in [nil, AppSection.overview, .alerts, .estate, .timeline] as [AppSection?] {
      rows.append(.init(section: section, detail: .alert(fingerprint: "0123456789abcdef"), stores: [.alerts, .estate, .overview]))
      rows.append(.init(section: section, detail: .target(TargetKey(kind: .host, id: "host:web01")), stores: [.overview, .estate, .timeline]))
    }
    return rows
  }()

  @Test("visibleStores follows the table; a detail wins", arguments: visibleRows)
  func visibleStores(_ row: VisibleRow) async {
    await reader.script("overview", [.success(typicalOverview)])
    let session = makeSession()
    session.visibleSection = row.section
    session.visibleDetail = row.detail
    #expect(session.visibleStores == row.stores)
    _ = await settle { session.overview.value != nil }
  }

  @Test("refreshVisible reads exactly the visible stores", arguments: visibleRows)
  func refreshVisibleExactSet(_ row: VisibleRow) async throws {
    await reader.script("overview", [.success(typicalOverview), .success(typicalOverview)])
    await reader.script("alerts", [.success(try TestPayloads.alerts())])
    await reader.script("estate", [.success(try TestPayloads.estate())])
    await reader.script("timeline", [.success(try TestPayloads.timeline())])
    let session = makeSession()
    _ = await settle { session.overview.value != nil }
    await drain()
    let before = await reader.calls.count
    session.visibleSection = row.section
    session.visibleDetail = row.detail
    await session.refreshVisible()
    await drain()
    let issued = await Array(reader.calls.dropFirst(before)).sorted()
    #expect(issued == row.ops)
  }

  @Test("A session built in the background issues nothing")
  func backgroundedInitIssuesNothing() async {
    let session = makeSession(backgrounded: true)
    await drain()
    #expect(await reader.calls.isEmpty)
    #expect(session.isBackgrounded)
    #expect(session.overview.isSuspended)
    #expect(session.alerts.isSuspended)
    #expect(session.estate.isSuspended)
    #expect(session.timeline.isSuspended)
    #expect(session.overview.phase == .idle)
    #expect(context.subscriberCount(.overview) == 0)
    context.yield(.overview)
    await drain()
    #expect(await reader.calls.isEmpty)
  }

  @Test("cancel drops a late response and discards every store")
  func cancelDropsLateResponse() async {
    await reader.script("overview", [.success(typicalOverview)])
    await reader.hold("overview")
    let session = makeSession()
    let held = await settle { await reader.waitingCount("overview") == 1 }
    #expect(held)
    session.cancel()
    await reader.release("overview")
    await drain()
    #expect(session.isDiscarded)
    #expect(session.overview.value == nil)
    #expect(session.overview.phase == .loading)
    #expect(session.overview.isDiscarded)
    #expect(session.alerts.isDiscarded)
    #expect(session.estate.isDiscarded)
    #expect(session.timeline.isDiscarded)
    #expect(context.reports.isEmpty)
    #expect(context.recorded.isEmpty)
    context.yield(.overview)
    await session.refreshVisible()
    session.visibleSection = .alerts
    await session.alerts.refresh()
    await drain()
    #expect(await reader.calls == ["overview"])
  }
}
