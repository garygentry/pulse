import AppShell
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

@MainActor
@Suite("Alert detail screen")
struct AlertDetailScreenTests {
  /// Firing, no silences, with a history reference.
  static let hostDown = "0000000000000001"
  /// Silenced by one silence in the snapshot.
  static let silenced = "0000000000000003"
  static let absent = "0123456789abcdef"

  let reader = StubReader(baseURL: Fixtures.a.baseURL)
  let context = FakeStoreContext(active: Fixtures.a)

  /// A session whose eager overview read is answered with the typical fixture.
  private func makeSession() async throws -> MonitoringSession {
    await reader.script("overview", [.success(try TestPayloads.overview())])
    let reader = self.reader
    return MonitoringSession(server: Fixtures.a, context: context, readerResolver: { reader }, clock: TestClock(),
                             wallClock: { Date(timeIntervalSince1970: 1_795_132_800) })
  }

  static func model(_ fingerprint: String, alerts: AlertsPayload, memory: ActiveAlert? = nil) -> AlertDetailModel {
    AlertDetailModel.build(fingerprint: fingerprint, alerts: alerts, alertsPart: PartState(alerts.alertmanager),
                           estate: nil, estatePart: AlertDetailScreen.estatePart(nil), memory: memory)
  }

  /// A copy of `alert` with other annotations or history reference.
  static func edited(_ alert: ActiveAlert, annotations: [String: String]? = nil,
                     dropHistory: Bool = false) -> ActiveAlert {
    ActiveAlert(ack: alert.ack, annotations: annotations ?? alert.annotations, fingerprint: alert.fingerprint,
                group: alert.group, historyRef: dropHistory ? nil : alert.historyRef, inhibitedBy: alert.inhibitedBy,
                labels: alert.labels, name: alert.name, receivers: alert.receivers, severity: alert.severity,
                silencedBy: alert.silencedBy, startsAt: alert.startsAt, state: alert.state, target: alert.target)
  }

  static func replacing(_ payload: AlertsPayload, alerts: [ActiveAlert]) -> AlertsPayload {
    AlertsPayload(alertmanager: payload.alertmanager, alerts: alerts, generatedAt: payload.generatedAt,
                  rules: payload.rules, silences: payload.silences, vmalert: payload.vmalert)
  }

  // MARK: Presence

  @Test("an active alert shows every section in order, silences only when it names any")
  func activeSections() throws {
    let payload = try TestPayloads.alerts()
    let hostDown = Self.model(Self.hostDown, alerts: payload)
    guard case .sections(let alert, let isActive, let sections) = AlertDetailScreen.layout(hostDown) else {
      Issue.record("expected sections"); return
    }
    #expect(alert.fingerprint == Self.hostDown)
    #expect(isActive)
    #expect(sections == [.identity, .acknowledgement, .labels, .routing, .history, .related])

    let silenced = Self.model(Self.silenced, alerts: payload)
    let layout = AlertDetailScreen.layout(silenced)
    guard case .sections(_, true, let silencedSections) = layout else { Issue.record("expected active"); return }
    #expect(silencedSections == AlertDetailSection.allCases)
  }

  @Test("an alert that vanished shows last-seen sections under the banner")
  func lastSeenSections() throws {
    let payload = try TestPayloads.alerts()
    let remembered = try #require(payload.alerts.first { $0.fingerprint == Self.hostDown })
    let without = Self.replacing(payload, alerts: payload.alerts.filter { $0.fingerprint != Self.hostDown })
    let model = Self.model(Self.hostDown, alerts: without, memory: remembered)
    guard case .sections(let alert, let isActive, let sections) = AlertDetailScreen.layout(model) else {
      Issue.record("expected sections"); return
    }
    #expect(alert == remembered)
    #expect(!isActive)
    #expect(sections.contains(.history))
    #expect(AlertDetailScreen.title(model) == "HostDown")
  }

  @Test("a link with nothing known shows only the banner and the way to Firing")
  func absentLayout() throws {
    let model = Self.model(Self.absent, alerts: try TestPayloads.alerts())
    #expect(AlertDetailScreen.layout(model) == .absent)
    #expect(model.historyKey == nil)
    #expect(AlertDetailScreen.title(model) == "Alert")
  }

  @Test("an alert with no history reference has no history section")
  func noHistoryReference() throws {
    let payload = try TestPayloads.alerts()
    let alerts = payload.alerts.map { $0.fingerprint == Self.hostDown ? Self.edited($0, dropHistory: true) : $0 }
    let model = Self.model(Self.hostDown, alerts: Self.replacing(payload, alerts: alerts))
    guard case .sections(_, _, let sections) = AlertDetailScreen.layout(model) else {
      Issue.record("expected sections"); return
    }
    #expect(!sections.contains(.history))
  }

  @Test("the session model uses the session's estate and memory, with the estate unavailable before a value")
  func sessionModel() async throws {
    let session = try await makeSession()
    defer { session.cancel() }
    let payload = try TestPayloads.alerts()
    let model = AlertDetailScreen.model(fingerprint: Self.hostDown, alerts: payload, session: session)
    #expect(model.routing?.expectedPart == .unavailable(lastGoodAt: nil, message: nil))
    #expect(AlertDetailScreen.estatePart(try TestPayloads.estate()) == .current)
  }

  // MARK: Labels and annotations

  @Test("runbook_url is an ordinary annotation row; the description is the paragraph")
  func runbookIsText() throws {
    let base = try #require(try TestPayloads.alerts().alerts.first)
    let alert = Self.edited(base, annotations: ["description": "Long text", "runbook_url": "https://runbooks.example.com/x",
                                                "summary": "s"])
    let rows = AlertDetailSections.labelRows(alert)
    #expect(rows.description == "Long text")
    #expect(rows.annotations.map(\.key) == ["runbook_url", "summary"])
    #expect(rows.annotations.first?.value == "https://runbooks.example.com/x")
    #expect(rows.labels.map(\.key) == base.labels.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) })
  }

  @Test("alert detail sources open nothing and offer no write control")
  func noLinksInSources() throws {
    let files = try SourceTree.swiftFiles(under: "Packages/PulseApp/Sources/Monitoring/Alerts")
      .filter { $0.path.contains("AlertDetail") }
    #expect(files.count == 3)
    for file in files {
      for banned in ["Link(", "openURL", "swipeActions", "dismiss()"] {
        #expect(!file.text.contains(banned), "\(file.path) contains \(banned)")
      }
    }
  }

  // MARK: Routing

  @Test("policy rows for a matched severity; none for an unmatched one")
  func policyRows() {
    let critical = AlertDetailSections.policyRows(RoutingTaxonomy.intent(for: "critical"))
    #expect(critical?.count == 7)
    #expect(AlertDetailSections.policyRows(RoutingTaxonomy.intent(for: "page")) == nil)
    #expect(AlertDetailSections.policyRows(RoutingTaxonomy.intent(for: RoutingTaxonomy.heartbeatSeverity)) == nil)
  }

  // MARK: Refresh

  @Test("pull to refresh restarts history only when the detail has a lane key")
  func refreshHistoryOnlyWithKey() async throws {
    let session = try await makeSession()
    defer { session.cancel() }
    let payload = try TestPayloads.alerts()

    let absent = Self.model(Self.absent, alerts: payload)
    #expect(AlertDetailScreen.historyToRefresh(session: session, model: absent) == nil)

    let active = Self.model(Self.hostDown, alerts: payload)
    let loader = try #require(AlertDetailScreen.historyToRefresh(session: session, model: active))
    #expect(loader === session.history(ChartSpecs.alertHistory(timeline: nil)))
    #expect(loader.spec.source == .alerts)
    #expect(loader.spec.defaultRange == .h24)
  }
}
