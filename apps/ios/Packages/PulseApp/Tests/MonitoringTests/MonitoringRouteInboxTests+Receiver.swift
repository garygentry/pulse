import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

/// `RouteIntentReceiver` taking from the inbox and each section's application of its intent.
extension MonitoringRouteInboxTests {
  static let aliasHost = "host:host-001.example.net"

  /// The session holds its context unowned, so the tests keep it alive here.
  static let receiverContext = FakeStoreContext(active: Fixtures.a)

  /// A session for X whose eager overview read is answered; alerts are loaded when `withAlerts`.
  func receiverSession(withAlerts: Bool) async throws -> (MonitoringSession, StubReader) {
    let reader = StubReader(baseURL: Fixtures.a.baseURL)
    let context = Self.receiverContext
    await reader.script("overview", [.success(try TestPayloads.overview())])
    let session = MonitoringSession(server: Fixtures.a, context: context, readerResolver: { reader },
                                    clock: TestClock(), wallClock: { Date(timeIntervalSince1970: 1_795_132_800) })
    if withAlerts { try await loadAlerts(session, reader) }
    return (session, reader)
  }

  func loadAlerts(_ session: MonitoringSession, _ reader: StubReader) async throws {
    await reader.script("alerts", [.success(try TestPayloads.alerts())])
    session.alerts.ensureStarted()
    let loaded = await settle { session.alerts.value != nil }
    #expect(loaded)
  }

  /// `target=<host>`, as the grammar parses it.
  static func aliasFilters() throws -> FacetSelection {
    let route = try MonitoringRouteGrammar.parse(path: "alerts", params: ["target": aliasHost]).get()
    guard case .alerts(_, let filters) = route else { throw RouteParameterError(name: "path") }
    return filters
  }

  @Test("receiver: alerts replaces the tab and the filters")
  func receiverAlertsReplaces() async throws {
    let (session, _) = try await receiverSession(withAlerts: true)
    session.alertsTab = .silences
    session.alertFilters = FacetSelection(values: [.state: ["active"], .severity: ["warning"]])
    inbox.post(Self.alertsIntent, server: Self.x)
    var pending: FacetSelection? = .none
    let applied = RouteIntentReceiver.receive(section: .alerts, session: session, inbox: inbox) { intent, session in
      pending = RouteIntentApplication.applyAlerts(intent, to: session)
    }
    #expect(applied)
    #expect(session.alertsTab == .catalog)
    #expect(session.alertFilters == FacetSelection(values: [.severity: ["critical"]]))
    #expect(pending == nil)
    #expect(inbox.pending.isEmpty)
  }

  @Test("receiver: with an alerts value the target alias resolves at once")
  func receiverAliasResolvedNow() async throws {
    let (session, _) = try await receiverSession(withAlerts: true)
    let filters = try Self.aliasFilters()
    inbox.post(.alerts(tab: .firing, filters: filters), server: Self.x)
    var pending: FacetSelection?
    RouteIntentReceiver.receive(section: .alerts, session: session, inbox: inbox) { intent, session in
      pending = RouteIntentApplication.applyAlerts(intent, to: session)
    }
    #expect(pending == nil)
    #expect(session.alertFilters.values[.hostService] == [Self.aliasHost])
  }

  @Test("receiver: the alias waits for the first alerts value")
  func receiverAliasDeferred() async throws {
    let (session, reader) = try await receiverSession(withAlerts: false)
    let filters = try Self.aliasFilters()
    inbox.post(.alerts(tab: .firing, filters: filters), server: Self.x)
    var pending: FacetSelection?
    RouteIntentReceiver.receive(section: .alerts, session: session, inbox: inbox) { intent, session in
      pending = RouteIntentApplication.applyAlerts(intent, to: session)
    }
    #expect(pending == filters)
    #expect(session.alertFilters == filters)
    #expect(session.alertFilters.values[.hostService]?.count == 2)
    try await loadAlerts(session, reader)
    let applied = try #require(pending)
    RouteIntentApplication.resolveDeferredAlias(applied, in: session)
    #expect(session.alertFilters.values[.hostService] == [Self.aliasHost])
  }

  @Test("receiver: a deferred alias is skipped when the operator changed the filters")
  func receiverAliasSkippedAfterOperatorChange() async throws {
    let (session, reader) = try await receiverSession(withAlerts: false)
    let filters = try Self.aliasFilters()
    inbox.post(.alerts(tab: .firing, filters: filters), server: Self.x)
    var pending: FacetSelection?
    RouteIntentReceiver.receive(section: .alerts, session: session, inbox: inbox) { intent, session in
      pending = RouteIntentApplication.applyAlerts(intent, to: session)
    }
    let operatorChoice = FacetSelection(values: [.severity: ["warning"]])
    session.alertFilters = operatorChoice
    try await loadAlerts(session, reader)
    let applied = try #require(pending)
    RouteIntentApplication.resolveDeferredAlias(applied, in: session)
    #expect(session.alertFilters == operatorChoice)
  }

  @Test("receiver: estate sets the tab and leaves search and the findings filter")
  func receiverEstateTabOnly() async throws {
    let (session, _) = try await receiverSession(withAlerts: false)
    session.estateSearch = "web"
    let filter = FindingsFilter(severities: [.error])
    session.findingsFilter = filter
    inbox.post(Self.estateIntent, server: Self.x)
    let applied = RouteIntentReceiver.receive(section: .estate, session: session, inbox: inbox) { intent, session in
      RouteIntentApplication.applyEstate(intent, to: session)
    }
    #expect(applied)
    #expect(session.estateTab == .findings)
    #expect(session.estateSearch == "web")
    #expect(session.findingsFilter == filter)
  }

  @Test("receiver: timeline sets the range, resumes live and sets the selection")
  func receiverTimeline() async throws {
    let (session, _) = try await receiverSession(withAlerts: false)
    session.timelinePausedAt = Date(timeIntervalSince1970: 1_795_000_000)
    inbox.post(Self.timelineIntent, server: Self.x)
    var wasPaused = false
    let applied = RouteIntentReceiver.receive(section: .timeline, session: session, inbox: inbox) { intent, session in
      wasPaused = RouteIntentApplication.applyTimeline(intent, to: session)
    }
    #expect(applied)
    #expect(wasPaused)
    #expect(session.timelineRange == .h6)
    #expect(session.timelinePausedAt == nil)
    #expect(session.timelineSelection == "host:web01")
  }

  @Test("receiver: another server's entry is not taken and stays")
  func receiverOtherServer() async throws {
    let (session, _) = try await receiverSession(withAlerts: false)
    inbox.post(Self.estateIntent, server: Self.y)
    let applied = RouteIntentReceiver.receive(section: .estate, session: session, inbox: inbox) { intent, session in
      RouteIntentApplication.applyEstate(intent, to: session)
    }
    #expect(!applied)
    #expect(session.estateTab == .inventory)
    #expect(inbox.pending[.estate]?.server == Self.y)
  }

  @Test("receiver: no session takes nothing")
  func receiverNoSession() {
    inbox.post(Self.estateIntent, server: Self.x)
    let applied = RouteIntentReceiver.receive(section: .estate, session: nil, inbox: inbox) { _, _ in }
    #expect(!applied)
    #expect(inbox.pending[.estate] != nil)
  }

  @Test("timeline selection resolves a host, a service with its parent, and drops an unknown lane")
  func selectionResolution() throws {
    let overview = try TestPayloads.overview()
    let timeline = try TestPayloads.payload(.timeline, as: TimelinePayload.self)
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    let host = try #require(tree.hosts.first { !$0.children.isEmpty })
    let service = try #require(host.children.first)
    let hostMatch = try #require(RouteIntentApplication.resolveSelection(host.target.id, in: tree))
    #expect(hostMatch.lane == host.id)
    #expect(hostMatch.parent == nil)
    let serviceMatch = try #require(RouteIntentApplication.resolveSelection(service.target.id, in: tree))
    #expect(serviceMatch.lane == service.id)
    #expect(serviceMatch.parent == host.id)
    #expect(RouteIntentApplication.resolveSelection("host:absent01", in: tree) == nil)
  }
}

@MainActor
@Suite("MonitoringJump")
struct MonitoringJumpTests {
  let reader = StubReader(baseURL: Fixtures.a.baseURL)
  /// Held here: the session keeps its context unowned.
  let context = FakeStoreContext(active: Fixtures.a)

  private func makeSession() async throws -> MonitoringSession {
    await reader.script("overview", [.success(try TestPayloads.overview())])
    let reader = self.reader
    return MonitoringSession(server: Fixtures.a, context: context,
                             readerResolver: { reader }, clock: TestClock(),
                             wallClock: { Date(timeIntervalSince1970: 1_795_132_800) })
  }

  @Test("a jump for a session that is no longer active does nothing")
  func inactiveSessionIsNoOp() async throws {
    let session = try await makeSession()
    var opened: [(String, [String: String])] = []
    MonitoringJump.open(MonitoringJump.firing(for: TargetKey(kind: .host, id: "host:web01")), session: session,
                        activeServer: Fixtures.b.id) { opened.append(($0, $1)) }
    MonitoringJump.open(.estate(tab: .coverage), session: session, activeServer: nil) { opened.append(($0, $1)) }
    #expect(opened.isEmpty)
  }

  @Test("a jump through a store with another active server leaves the router alone")
  func storeGuard() async throws {
    let session = try await makeSession()
    let store = ConnectionStore()
    let router = Router(store: store, routes: RouteRegistry())
    router.selectedSection = .timeline
    #expect(store.active?.id != session.server.id)
    MonitoringJump.open(MonitoringJump.firing(for: TargetKey(kind: .host, id: "host:web01")), session: session,
                        store: store, router: router)
    #expect(router.selectedSection == .timeline)
  }

  @Test("a jump for the active session opens the encoded Firing route")
  func activeSessionOpens() async throws {
    let session = try await makeSession()
    var opened: [(String, [String: String])] = []
    let key = TargetKey(kind: .service, id: "svc:web01/nginx")
    MonitoringJump.open(MonitoringJump.firing(for: key), session: session, activeServer: Fixtures.a.id) {
      opened.append(($0, $1))
    }
    #expect(opened.count == 1)
    #expect(opened.first?.0 == "alerts")
    #expect(opened.first?.1["tab"] == "firing")
    #expect(opened.first?.1["hs"] == key.id)
  }
}
