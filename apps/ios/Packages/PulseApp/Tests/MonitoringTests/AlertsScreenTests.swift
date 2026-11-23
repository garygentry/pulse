import AppShell
import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

@MainActor
@Suite("Alerts screen")
struct AlertsScreenTests {
  // MARK: Helpers

  static func availability(_ state: AvailabilityState, source: SourceID) -> DataAvailability {
    DataAvailability(lastGoodAt: WireTimestamp("2026-01-01T00:00:00.000Z"), message: nil,
                     source: .known(source), state: .known(state))
  }

  static func payload(_ base: AlertsPayload, alertmanager: AvailabilityState, vmalert: AvailabilityState,
                      alerts: [ActiveAlert]? = nil) -> AlertsPayload {
    AlertsPayload(alertmanager: availability(alertmanager, source: .alertmanagerAlerts), alerts: alerts ?? base.alerts,
                  generatedAt: base.generatedAt, rules: base.rules, silences: base.silences,
                  vmalert: availability(vmalert, source: .alertmanagerAlerts))
  }

  // MARK: firingDecisionPart

  @Test("the decision part is Alertmanager when it is not current, else vmalert")
  func firingDecisionPart() throws {
    let typical = try TestPayloads.alerts()
    let bothCurrent = Self.payload(typical, alertmanager: .current, vmalert: .current)
    #expect(FiringTab.firingDecisionPart(bothCurrent).isCurrent)

    let vmalertStale = Self.payload(typical, alertmanager: .current, vmalert: .stale)
    let part1 = FiringTab.firingDecisionPart(vmalertStale)
    #expect(part1 == PartState(vmalertStale.vmalert))
    #expect(!part1.isCurrent)

    let alertmanagerDown = Self.payload(typical, alertmanager: .unavailable, vmalert: .current)
    #expect(FiringTab.firingDecisionPart(alertmanagerDown) == PartState(alertmanagerDown.alertmanager))

    let both = Self.payload(typical, alertmanager: .notConfigured, vmalert: .stale)
    #expect(FiringTab.firingDecisionPart(both) == PartState(both.alertmanager))
  }

  @Test("an empty list with a non-current deciding part is never an all-clear")
  func emptyNotCurrentIsNotEmptyState() throws {
    let typical = try TestPayloads.alerts()
    let payload = Self.payload(typical, alertmanager: .stale, vmalert: .current, alerts: [])
    let state = ContentState.decide(hasValue: true, totalCount: 0, visibleCount: 0, activeFilterCount: 0,
                                    part: FiringTab.firingDecisionPart(payload), reason: .noFiringAlerts)
    #expect(state == .content)
    let current = Self.payload(typical, alertmanager: .current, vmalert: .current, alerts: [])
    let empty = ContentState.decide(hasValue: true, totalCount: 0, visibleCount: 0, activeFilterCount: 0,
                                    part: FiringTab.firingDecisionPart(current), reason: .noFiringAlerts)
    #expect(empty == .empty(.noFiringAlerts))
  }

  // MARK: FacetSheet.options

  @Test("options list payload values first-seen, then a selected value absent from the payload")
  func optionsKeepSelectedAbsentValue() throws {
    let typical = try TestPayloads.alerts()
    let seen = AlertFacets.values(typical)[.severity] ?? []
    #expect(!seen.isEmpty)
    let options = FacetSheet.options(.severity, payload: typical, selected: ["gone", seen[0]])
    #expect(options == seen + ["gone"])
    let groups = FacetSheet.options(.group, payload: typical, selected: [])
    #expect(groups == AlertFacets.values(typical)[.group])
  }

  @Test("an unknown raw severity is listed under its raw value")
  func optionsListUnknownRawSeverity() throws {
    let payload = try TestPayloads.edited(.alerts, as: AlertsPayload.self) { object in
      var alerts = try #require(object["alerts"] as? [[String: Any]])
      alerts[0]["severity"] = "page"
      object["alerts"] = alerts
    }
    let options = FacetSheet.options(.severity, payload: payload, selected: [])
    #expect(options.contains("page"))
    #expect(options.first == "page")
    #expect(FacetSheet.label(.severity, "page") == "page")
    let row = try #require(payload.alerts.first)
    let severityLabel = String(localized: StatusTables.alertSeverity(row.severity).label)
    #expect(severityLabel == String(localized: StatusTables.alertSeverity("bogus").label))
  }

  @Test("before the first value only the selected values are listed")
  func optionsWithoutPayload() {
    let options = FacetSheet.options(.hostService, payload: nil, selected: ["b", "a"])
    #expect(options == ["a", "b"])
    #expect(FacetSheet.options(.state, payload: nil, selected: []).isEmpty)
  }

  @Test("the ack facet reads Acked and Not acked; other values are verbatim")
  func labels() {
    #expect(FacetSheet.label(.ack, AlertFacets.acked) == "Acked")
    #expect(FacetSheet.label(.ack, AlertFacets.unacked) == "Not acked")
    #expect(FacetSheet.label(.group, "pulse-hosts") == "pulse-hosts")
    #expect(FacetSheet.label(.hostService, "endpoint:x") == "endpoint:x")
  }

  // MARK: Memo

  @Test("the visible-rows memo is reused until the receive time or the selection changes")
  func firingKeyMemoReuse() throws {
    let typical = try TestPayloads.alerts()
    let memo = DerivationMemo<FiringKey, [ActiveAlert]>()
    var computed = 0
    func visible(_ at: Date, _ selection: FacetSelection) -> [ActiveAlert] {
      memo.value(for: FiringKey(at, selection)) {
        computed += 1
        return FiringList.visibleRows(typical, selection: selection)
      }
    }
    let t0 = Date(timeIntervalSince1970: 1_767_225_600)
    let all = visible(t0, .none)
    _ = visible(t0, .none)
    #expect(computed == 1)
    #expect(all.map(\.fingerprint) == typical.alerts.map(\.fingerprint))
    let critical = FacetSelection(values: [.severity: ["critical"]])
    let filtered = visible(t0, critical)
    #expect(computed == 2)
    #expect(filtered.allSatisfy { $0.severity == "critical" } && !filtered.isEmpty)
    _ = visible(t0, critical)
    #expect(computed == 2)
    _ = visible(t0.addingTimeInterval(1), critical)
    #expect(computed == 3)
  }

  // MARK: Rows and announcer

  @Test("the row target uses the web form and falls back to No target")
  func rowText() throws {
    let typical = try TestPayloads.alerts()
    let untargeted = try #require(typical.alerts.first { $0.target == nil })
    let label = FiringRow.accessibilityLabel(untargeted, now: Date(timeIntervalSince1970: 1_767_225_600))
    #expect(label.contains("No target"))
    let silenced = try #require(typical.alerts.first { $0.state.known == .silenced })
    #expect(FiringRow.stateWord(silenced.state).map { String(localized: $0) } == "Silenced")
    let inhibited = try #require(typical.alerts.first { $0.state.known == .inhibited })
    #expect(FiringRow.stateWord(inhibited.state).map { String(localized: $0) } == "Inhibited")
    #expect(FiringRow.stateWord(.known(.firing)) == nil)
  }

  @Test("the announcer observes firing-state rows and their worst severity")
  func observation() throws {
    let typical = try TestPayloads.alerts()
    let observation = AlertsScreen.observation(typical)
    #expect(observation.firingCount == 2)
    #expect(observation.worst == .severity(.critical))
    let empty = try TestPayloads.alerts("empty")
    #expect(AlertsScreen.observation(empty) == .init(firingCount: 0, worst: .severity(nil)))
  }

  @Test("the filter button and summary carry the active count")
  func filterCopy() {
    #expect(String(localized: MonitoringStrings.filtersButton(0)) == "Filters")
    #expect(String(localized: MonitoringStrings.filtersButton(3)) == "Filters (3)")
    #expect(String(localized: MonitoringStrings.activeFilterCount(3)) == "3 active")
    #expect(ActiveFiltersRow.summary(shown: 4, total: 12, count: 3) == "Showing 4 of 12 firing alerts · 3 active")
  }
}
