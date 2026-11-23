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

  // MARK: Catalog

  static func rule(_ name: String, group: String = "g", health: OpenEnum<RuleHealth> = .known(.healthy),
                   lastError: String? = nil, lastEvaluationAt: WireTimestamp? = nil,
                   deadman: Bool = false) -> RuleState {
    RuleState(deadman: deadman, family: "f", group: group, health: health, lastError: lastError,
              lastEvaluationAt: lastEvaluationAt, name: name, state: "inactive")
  }

  static func with(_ base: AlertsPayload, rules: [RuleState]? = nil, silences: [ActiveSilence]? = nil) -> AlertsPayload {
    AlertsPayload(alertmanager: base.alertmanager, alerts: base.alerts, generatedAt: base.generatedAt,
                  rules: rules ?? base.rules, silences: silences ?? base.silences, vmalert: base.vmalert)
  }

  @Test("catalog rows are identified by AlertRows.ruleRows ids, unique for a duplicate group and name")
  func catalogRowIDs() throws {
    let typical = try TestPayloads.alerts()
    let ids = AlertRows.ruleRows(typical).map(\.id)
    #expect(ids.count == typical.rules.count)
    #expect(Set(ids).count == ids.count)
    let duplicated = Self.with(typical, rules: [Self.rule("A"), Self.rule("A"), Self.rule("B")])
    #expect(AlertRows.ruleRows(duplicated).map(\.id) == ["g|A|0", "g|A|1", "g|B|0"])
  }

  @Test("unhealthy health presents critical, unknown neutral; the last error shows only when unhealthy")
  func catalogHealth() throws {
    let unhealthy = Self.rule("A", health: .known(.unhealthy), lastError: "boom")
    #expect(RuleRowView.health(unhealthy) == StatusTables.targetStatus(.known(.critical)))
    #expect(RuleRowView.health(Self.rule("B", health: .unknown("future"))) == StatusTables.targetStatus(.known(.unknown)))
    #expect(RuleRowView.health(Self.rule("C")) == StatusTables.targetStatus(.known(.ok)))
    #expect(RuleRowView.lastError(RuleRow(rule: unhealthy, ordinal: 0)) == "boom")
    let healthyWithError = Self.rule("D", lastError: "old")
    #expect(RuleRowView.lastError(RuleRow(rule: healthyWithError, ordinal: 0)) == nil)
  }

  @Test("last evaluation is the estate time with its age, or a dash when absent")
  func catalogLastEvaluation() {
    let now = Date(timeIntervalSince1970: 1_767_225_660)
    let never = Self.rule("A")
    #expect(RuleRowView.lastEvaluationText(never, clock: .utc, now: now) == "—")
    let evaluated = Self.rule("A", lastEvaluationAt: WireTimestamp("2026-01-01T00:00:00.000Z"))
    let text = RuleRowView.lastEvaluationText(evaluated, clock: EstateClock(timezone: "UTC", fallback: false), now: now)
    #expect(text.hasPrefix("2026-01-01 00:00:00 UTC"))
    #expect(text.hasSuffix("(1m ago)"))
    let label = RuleRowView.accessibilityLabel(Self.rule("Heartbeat", health: .known(.unhealthy), lastError: "e",
                                                         deadman: true), clock: .utc, now: now)
    #expect(label.hasPrefix("Heartbeat, deadman, Critical, group g, family f, state inactive"))
    #expect(label.hasSuffix(", error e"))
  }

  @Test("an empty catalog or silence list with a current source is the empty state")
  func catalogAndSilencesEmpty() throws {
    let empty = try TestPayloads.alerts("empty")
    let current = Self.payload(empty, alertmanager: .current, vmalert: .current, alerts: [])
    let bare = Self.with(current, rules: [], silences: [])
    #expect(CatalogTab.contentState(bare) == .empty(.noRules))
    #expect(SilencesTab.contentState(bare) == .empty(.noSilences))
    #expect(String(localized: MonitoringStrings.emptyTitle(.noSilences)) == "No active silences")
    #expect(String(localized: try #require(MonitoringStrings.emptyMessage(.noSilences)))
              == "No silences are currently active.")
    let typical = try TestPayloads.alerts()
    #expect(CatalogTab.contentState(typical) == .content)
  }

  // MARK: Silences

  static func silence(state: OpenEnum<SilenceState>, comment: String = "") -> ActiveSilence {
    ActiveSilence(comment: comment, createdBy: "ops", endsAt: WireTimestamp("2026-01-01T02:00:00.000Z"), id: "s1",
                  matchers: [SilenceMatcher(isEqual: true, isRegex: false, name: "alertname", value: "HostDown"),
                             SilenceMatcher(isEqual: true, isRegex: true, name: "instance", value: "web.*")],
                  startsAt: WireTimestamp("2026-01-01T00:00:00.000Z"), state: state)
  }

  @Test("an unknown silence state presents as expired through StatusTables")
  func silenceState() {
    #expect(SilenceRowView.state(Self.silence(state: .unknown("future"))) == StatusTables.silence(.known(.expired)))
    #expect(SilenceRowView.state(Self.silence(state: .known(.active))) == StatusTables.silence(.known(.active)))
  }

  @Test("silence rows show matcher expressions, a dash for an empty comment and estate times")
  func silenceText() {
    let s = Self.silence(state: .known(.active))
    #expect(SilenceRowView.matchers(s) == ["alertname=\"HostDown\"", "instance=~\"web.*\""])
    #expect(SilenceRowView.comment(s) == "—")
    #expect(SilenceRowView.comment(Self.silence(state: .known(.active), comment: "maint")) == "maint")
    let clock = EstateClock(timezone: "UTC", fallback: false)
    #expect(SilenceRowView.time(s.startsAt, clock: clock) == "2026-01-01 00:00:00 UTC")
    let label = SilenceRowView.accessibilityLabel(s, clock: clock)
    #expect(label.hasPrefix("Silence, Active, matchers alertname=\"HostDown\", instance=~\"web.*\", by ops, —, from"))
  }
}
