@testable import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

/// The reader the coordinator's resolver returns right now.
@MainActor
final class ReaderBox {
  var current: (any MonitoringReader)?
  init(_ current: (any MonitoringReader)?) { self.current = current }
}

/// A coordinator over a fake context, a swappable reader, a `TestClock`, its own inbox and suite-named defaults.
@MainActor
struct CoordinatorHarness {
  let context: FakeStoreContext
  let box: ReaderBox
  let clock = TestClock()
  let inboxClock = TestClock()
  let inbox: MonitoringRouteInbox
  let defaults = TestDefaults()
  let coordinator: MonitoringCoordinator
  nonisolated static let wallNow = Date(timeIntervalSince1970: 1_795_132_800)

  init(active: SavedServer? = Fixtures.a, reader: (any MonitoringReader)?) {
    context = FakeStoreContext(active: active)
    box = ReaderBox(reader)
    inbox = MonitoringRouteInbox(clock: inboxClock)
    let box = self.box
    coordinator = MonitoringCoordinator(context: context, readerResolver: { box.current }, clock: clock,
                                        wallClock: { CoordinatorHarness.wallNow }, inbox: inbox,
                                        preferences: ViewPreferences(defaults: defaults.defaults))
  }

  /// Removes the suite-named defaults.
  func tearDown() { defaults.defaults.removePersistentDomain(forName: defaults.suiteName) }
}

@MainActor
@Suite("MonitoringCoordinator")
struct CoordinatorTests {
  let readerA = StubReader(baseURL: Fixtures.a.baseURL)
  let readerB = StubReader(baseURL: Fixtures.b.baseURL)
  let typicalOverview: OverviewSnapshotV2
  let emptyOverview: OverviewSnapshotV2

  init() throws {
    typicalOverview = try TestPayloads.overview()
    emptyOverview = try TestPayloads.overview("empty")
  }

  @Test("A switch cancels the old session's held read, resets state and notes the new session once")
  func newSessionOnSwitch() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    await readerA.hold("overview")
    await h.coordinator.activeServerChanged()
    let old = try #require(h.coordinator.session)
    #expect(old.server == Fixtures.a)
    _ = await settle { await readerA.waitingCount("overview") == 1 }
    old.alertFilters = FacetSelection(values: [.severity: ["critical"]])
    old.estateSearch = "web"
    old.visibleSection = .alerts

    // An intent posted for B survives exactly the `noteSessionBuilt(B)` the switch makes.
    let intent = RouteIntent.alerts(tab: .catalog, filters: .none)
    h.inbox.post(intent, server: Fixtures.bID)

    await readerB.script("overview", [.success(typicalOverview)])
    h.context.active = Fixtures.b
    h.box.current = readerB
    await h.coordinator.activeServerChanged()
    let new = try #require(h.coordinator.session)
    #expect(new !== old)
    #expect(new.server == Fixtures.b)
    #expect(old.isDiscarded)
    #expect(await settle { await readerA.waitingCount("overview") == 0 })
    await drain()
    #expect(old.overview.value == nil)
    #expect(new.alertFilters == .none)
    #expect(new.estateSearch == "")
    #expect(new.visibleSection == .alerts)
    let taken = h.inbox.take(section: .alerts, server: Fixtures.bID)
    #expect(taken == intent)
    _ = await settle { new.overview.value != nil }
  }

  @Test("V-018: a link confirmed after the 10 s hold leaves the new session on its Alerts defaults")
  func slowConfirmationKeepsSessionDefaults() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    await h.coordinator.activeServerChanged()
    let old = try #require(h.coordinator.session)

    // A list link for B arrives while A is active: A's Alerts root declines it, then the switch is confirmed late.
    let intent = RouteIntent.alerts(tab: .catalog, filters: FacetSelection(values: [.severity: ["critical"]]))
    h.inbox.post(intent, server: Fixtures.bID)
    #expect(!RouteIntentReceiver.receive(section: .alerts, session: old, inbox: h.inbox) { intent, session in
      _ = RouteIntentApplication.applyAlerts(intent, to: session)
    })
    await h.inboxClock.advance(by: .seconds(12))

    await readerB.script("overview", [.success(typicalOverview)])
    h.context.active = Fixtures.b
    h.box.current = readerB
    await h.coordinator.activeServerChanged()
    let new = try #require(h.coordinator.session)
    #expect(new.server == Fixtures.b)
    let applied = RouteIntentReceiver.receive(section: .alerts, session: new, inbox: h.inbox) { intent, session in
      _ = RouteIntentApplication.applyAlerts(intent, to: session)
    }
    #expect(!applied)
    #expect(new.alertsTab == .firing)
    #expect(new.alertFilters == .none)
    _ = await settle { new.overview.value != nil }
    await drain()
  }

  @Test("Repeated calls for the same server keep one session and step the inbox once")
  func idempotent() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    await h.coordinator.activeServerChanged()
    let first = try #require(h.coordinator.session)
    // An entry for another server would be dropped by any further `noteSessionBuilt(A)`.
    let intent = RouteIntent.estate(tab: .findings)
    h.inbox.post(intent, server: Fixtures.bID)
    for _ in 0..<3 { await h.coordinator.activeServerChanged() }
    #expect(h.coordinator.session === first)
    #expect(!first.isDiscarded)
    #expect(h.inbox.pending.count == 1)
    let taken = h.inbox.take(section: .estate, server: Fixtures.bID)
    #expect(taken == intent)
    _ = await settle { first.overview.value != nil }
    await drain()
    #expect(await readerA.count("overview") == 1)
  }

  @Test("With no active server there is no session; a no-op stays a no-op")
  func noActiveServer() async {
    let h = CoordinatorHarness(active: nil, reader: readerA)
    defer { h.tearDown() }
    await h.coordinator.activeServerChanged()
    await h.coordinator.activeServerChanged()
    #expect(h.coordinator.session == nil)
    await drain()
    #expect(await readerA.calls.isEmpty)
  }

  @Test("A new session reads overview at once and nothing else")
  func overviewEager() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    await h.coordinator.activeServerChanged()
    let session = try #require(h.coordinator.session)
    #expect(await settle { session.overview.value != nil })
    await drain()
    #expect(await readerA.calls == ["overview"])
    #expect(!session.alerts.isStarted && !session.estate.isStarted && !session.timeline.isStarted)
  }

  @Test("badgeCount through the coordinator: nil before data, n when shown, nil at 0, incompatible or after a switch")
  func badgeCount() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview), .success(emptyOverview)])
    await readerA.hold("overview")
    await h.coordinator.activeServerChanged()
    let session = try #require(h.coordinator.session)
    _ = await settle { await readerA.waitingCount("overview") == 1 }
    #expect(h.coordinator.session?.badgeCount == nil)
    await readerA.release("overview")
    _ = await settle { session.overview.value != nil }

    let firing = OverviewSummary.firingCount(typicalOverview)
    #expect(firing > 0)
    let heard = CoordinatorHarness.wallNow
    for state in [ConnectionState.live(lastHeard: heard), .stale(lastHeard: heard), .unreachable] {
      h.context.state = state
      #expect(h.coordinator.session?.badgeCount == firing)
    }
    h.context.state = .incompatible(.updateApp)
    #expect(h.coordinator.session?.badgeCount == nil)
    h.context.state = .live(lastHeard: heard)

    // A value with no firing alerts: nil, never 0.
    h.context.yield(.overview)
    _ = await settle { session.overview.value == emptyOverview }
    #expect(OverviewSummary.firingCount(emptyOverview) == 0)
    #expect(h.coordinator.session?.badgeCount == nil)

    // After a switch the new session has no data yet.
    await readerB.hold("overview")
    await readerB.script("overview", [.success(typicalOverview)])
    h.context.active = Fixtures.b
    h.box.current = readerB
    #expect(session.badgeCount == nil)
    await h.coordinator.activeServerChanged()
    _ = await settle { await readerB.waitingCount("overview") == 1 }
    #expect(h.coordinator.session?.badgeCount == nil)
    #expect(session.badgeCount == nil)
    await readerB.release("overview")
    _ = await settle { h.coordinator.session?.overview.value != nil }
  }

  @Test("Background unsubscribes every view and keeps values; active refetches exactly the visible set",
        arguments: MonitoringSessionTests.visibleRows)
  func foreground(_ row: VisibleRow) async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    let alerts = try TestPayloads.alerts()
    let estate = try TestPayloads.estate()
    let timeline = try TestPayloads.timeline()
    await readerA.script("overview", Array(repeating: .success(typicalOverview), count: 3))
    await readerA.script("alerts", Array(repeating: .success(alerts), count: 3))
    await readerA.script("estate", Array(repeating: .success(estate), count: 3))
    await readerA.script("timeline", Array(repeating: .success(timeline), count: 3))

    // The first `.active` after launch changes nothing.
    h.coordinator.sceneBecameActive()
    await h.coordinator.activeServerChanged()
    let session = try #require(h.coordinator.session)
    session.alerts.ensureStarted()
    session.estate.ensureStarted()
    session.timeline.ensureStarted()
    let loaded = await settle {
      session.overview.value != nil && session.alerts.value != nil && session.estate.value != nil
        && session.timeline.value != nil
    }
    #expect(loaded)
    await drain()
    let views: [ViewKind] = [.overview, .alerts, .estate, .timeline]
    for view in views { #expect(h.context.subscriberCount(view) == 1) }
    let before = await readerA.calls

    session.visibleSection = row.section
    session.visibleDetail = row.detail
    h.coordinator.sceneEnteredBackground()
    #expect(session.isBackgrounded)
    let unsubscribed = await settle { views.allSatisfy { h.context.subscriberCount($0) == 0 } }
    #expect(unsubscribed)
    #expect(session.overview.value == typicalOverview)
    #expect(session.alerts.value == alerts)
    #expect(session.estate.value == estate)
    #expect(session.timeline.value == timeline)
    await drain()
    #expect(await readerA.calls == before)

    h.coordinator.sceneBecameActive()
    #expect(!session.isBackgrounded)
    let expected = (before + row.ops).sorted()
    _ = await settle { await readerA.calls.count == expected.count }
    await drain()
    #expect(await readerA.calls.sorted() == expected)
    for view in views { #expect(h.context.subscriberCount(view) == 1) }
  }

  @Test("A session built while backgrounded issues nothing until the scene is active")
  func backgroundedSessionWaits() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    h.coordinator.sceneEnteredBackground()
    await h.coordinator.activeServerChanged()
    let session = try #require(h.coordinator.session)
    #expect(session.isBackgrounded)
    await drain()
    #expect(await readerA.calls.isEmpty)
    session.visibleSection = .overview
    h.coordinator.sceneBecameActive()
    #expect(await settle { session.overview.value != nil })
    #expect(await readerA.calls == ["overview"])
  }

  @Test("history(_:) is cached per scope; timeline loaders follow the Timeline range; a switch clears them")
  func historyCachedPerScope() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    await h.coordinator.activeServerChanged()
    let session = try #require(h.coordinator.session)
    let spec = FakeHistoryHost.cpuSpec
    let detail = session.history(spec)
    #expect(session.history(spec) === detail)
    #expect(session.history(spec, scope: .detail) === detail)
    let timeline = session.history(spec, scope: .timeline)
    #expect(timeline !== detail)
    #expect(session.history(spec, scope: .timeline) === timeline)
    #expect(detail.range == nil)
    #expect(timeline.range == .h24)

    session.timelineRange = .h6
    #expect(timeline.range == .h6)
    #expect(detail.range == nil)
    let late = session.history(ChartSpecs.alertHistory(timeline: nil), scope: .timeline)
    #expect(late.range == .h6)

    _ = await settle { session.overview.value != nil }
    await readerB.script("overview", [.success(typicalOverview)])
    h.context.active = Fixtures.b
    h.box.current = readerB
    await h.coordinator.activeServerChanged()
    #expect(detail.isCancelled && timeline.isCancelled && late.isCancelled)
    let next = try #require(h.coordinator.session)
    #expect(next.history(spec) !== detail)
    _ = await settle { next.overview.value != nil }
  }

  @Test("Pausing the Timeline stops only timeline-scope loaders; resuming fetches once and restarts them")
  func timelinePauseStopsTimelineLoaderOnly() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    let history = try TestPayloads.payload(.targetHistory, as: HistoryPayload.self)
    let detailOp = FakeHistoryHost.cpuOp()
    let timelineOp = FakeHistoryHost.cpuOp(.h24)
    await readerA.script("overview", [.success(typicalOverview)])
    await readerA.script(detailOp, Array(repeating: .success(history), count: 4))
    await readerA.script(timelineOp, Array(repeating: .success(history), count: 4))
    await h.coordinator.activeServerChanged()
    let session = try #require(h.coordinator.session)
    _ = await settle { session.overview.value != nil }

    let detail = session.history(FakeHistoryHost.cpuSpec)
    let timeline = session.history(FakeHistoryHost.cpuSpec, scope: .timeline)
    detail.appear()
    timeline.appear()
    #expect(await settle { detail.phase == .loaded && timeline.phase == .loaded })
    #expect(await h.clock.waitForSleepers(2))
    #expect(await readerA.count(detailOp) == 1)
    #expect(await readerA.count(timelineOp) == 1)

    session.timelinePausedAt = CoordinatorHarness.wallNow
    #expect(await h.clock.waitForSleepers(1))
    await h.clock.advance(by: .seconds(60))
    #expect(await settle { await readerA.count(detailOp) == 2 })
    await drain()
    #expect(await readerA.count(timelineOp) == 1)

    session.timelinePausedAt = nil
    #expect(await settle { await readerA.count(timelineOp) == 2 })
    await drain()
    #expect(await readerA.count(detailOp) == 2)
    detail.disappear()
    timeline.disappear()
  }

  #if DEBUG
  @Test("A debug paused offset seeds every new session's Timeline as paused that far back")
  func debugTimelinePausedOffsetSeedsSession() async throws {
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    await readerB.script("overview", [.success(typicalOverview)])
    h.coordinator.debugTimelinePausedOffset = .seconds(90_000)
    await h.coordinator.activeServerChanged()
    let first = try #require(h.coordinator.session)
    #expect(first.timelinePausedAt == CoordinatorHarness.wallNow.addingTimeInterval(-90_000))
    _ = await settle { first.overview.value != nil }

    h.context.active = Fixtures.b
    h.box.current = readerB
    await h.coordinator.activeServerChanged()
    let second = try #require(h.coordinator.session)
    #expect(second.timelinePausedAt == CoordinatorHarness.wallNow.addingTimeInterval(-90_000))
    _ = await settle { second.overview.value != nil }

    // Without an offset the Timeline starts live.
    let plain = CoordinatorHarness(reader: readerA)
    defer { plain.tearDown() }
    await readerA.script("overview", [.success(typicalOverview)])
    await plain.coordinator.activeServerChanged()
    let live = try #require(plain.coordinator.session)
    #expect(live.timelinePausedAt == nil)
    _ = await settle { live.overview.value != nil }
  }
  #endif

  @Test("install registers the four sections and the five routes, and builds no session")
  func installRegistersSectionsAndRoutes() {
    let sections = SectionRegistry()
    let routes = RouteRegistry()
    let store = ConnectionStore()
    let router = Router(store: store, routes: routes)
    let coordinator = MonitoringModule.install(store: store, sections: sections, routes: routes, router: router)
    for section in [AppSection.overview, .alerts, .estate, .timeline] {
      #expect(sections.isRegistered(section))
    }
    #expect(!sections.isRegistered(.settings))
    for path in ["alert", "target", "alerts", "estate", "timeline"] {
      #expect(routes.isRegistered(path))
    }
    #expect(coordinator.session == nil)
  }

  @Test("install registers the Alerts badge: nil with no session, the Overview firing count once loaded")
  func alertsBadgeRegistered() async throws {
    // Through install: no session yet, so no badge.
    let installed = SectionRegistry()
    let store = ConnectionStore()
    let routes = RouteRegistry()
    _ = MonitoringModule.install(store: store, sections: installed, routes: routes,
                                 router: Router(store: store, routes: routes))
    #expect(installed.badge(for: .alerts) == nil)

    // The same registration over a test coordinator whose session loads the typical overview.
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }
    let sections = SectionRegistry()
    MonitoringModule.registerSections(in: sections, coordinator: h.coordinator)
    #expect(sections.badge(for: .alerts) == nil)
    await readerA.script("overview", [.success(typicalOverview)])
    await h.coordinator.activeServerChanged()
    let session = try #require(h.coordinator.session)
    _ = await settle { session.overview.value != nil }
    let firing = OverviewSummary.firingCount(typicalOverview)
    #expect(firing > 0)
    #expect(sections.badge(for: .alerts) == firing)
    #expect(sections.badge(for: .overview) == nil)
    #expect(String(describing: type(of: MonitoringModule.alertsRoot())).contains("AlertsRoot"))
  }

  @Test func estateRootRegistered() {
    let sections = SectionRegistry()
    let h = CoordinatorHarness(reader: nil)
    MonitoringModule.registerSections(in: sections, coordinator: h.coordinator)
    #expect(sections.isRegistered(.estate))
    #expect(String(describing: type(of: MonitoringModule.estateRoot())).contains("EstateRoot"))
  }

  @Test func timelineRootRegistered() {
    let sections = SectionRegistry()
    let h = CoordinatorHarness(reader: nil)
    MonitoringModule.registerSections(in: sections, coordinator: h.coordinator)
    #expect(sections.isRegistered(.timeline))
    #expect(String(describing: type(of: MonitoringModule.timelineRoot())).contains("TimelineRoot"))
  }
}
