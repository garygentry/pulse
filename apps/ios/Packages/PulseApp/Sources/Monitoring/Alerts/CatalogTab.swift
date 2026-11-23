import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// Every vmalert rule, read-only, in server order, one row per rule. Rows are not links and carry no actions.
struct CatalogTab: View {
  let session: MonitoringSession
  let payload: AlertsPayload
  let receivedAt: Date
  let clock: EstateClock

  var body: some View {
    let part = PartState(payload.vmalert)
    let rows = AlertRows.ruleRows(payload)
    List {
      Section {
        LastUpdatedText(since: receivedAt)
        PartMarker(state: part, source: MonitoringStrings.sourceVmalert, clock: clock,
                   identifier: "alerts.source.vmalert")
      }
      switch Self.contentState(payload) {
      case .empty(let reason):
        EmptyListView(kind: .empty(reason), onClearFilters: nil, identifier: "alerts.catalog.empty")
          .listRowSeparator(.hidden)
      default:
        Section {
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            RuleRowView(row: row, clock: clock)
              .accessibilityIdentifier("alerts.catalog.row.\(index)")
          }
        } footer: {
          IncompleteMarker(count: payload.rules.count, cap: ContractLimits.rules,
                           identifier: "alerts.catalog.incomplete")
        }
      }
    }
    .listStyle(.plain)
    .refreshable { await session.alerts.refresh() }
    .accessibilityIdentifier("alerts.catalog.list")
  }

  /// The catalog's content state: no filters, decided by the vmalert part.
  static func contentState(_ payload: AlertsPayload) -> ContentState {
    ContentState.decide(hasValue: true, totalCount: payload.rules.count, visibleCount: payload.rules.count,
                        activeFilterCount: 0, part: PartState(payload.vmalert), reason: .noRules)
  }
}

/// One read-only rule: name (with the deadman marker), health, the full last error when unhealthy, group, family,
/// state and last evaluation. Label/value rows stack at accessibility sizes.
struct RuleRowView: View {
  let row: RuleRow
  let clock: EstateClock

  private var rule: RuleState { row.rule }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        Text(verbatim: rule.name).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        if rule.deadman {
          Text(MonitoringStrings.catalogDeadman)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(Tone.supportingText))
        }
      }
      KeyValueRowView(label: Text(MonitoringStrings.catalogHealth), identifier: "alerts.catalog.health") {
        AdaptiveStack(verticalAlignment: .center, spacing: 6) {
          StatusLabel(Self.health(rule))
          Text(verbatim: rule.health.rawValue).font(.subheadline).foregroundStyle(Tone.supportingText)
        }
      }
      if let error = Self.lastError(row) {
        VStack(alignment: .leading, spacing: 2) {
          Text(MonitoringStrings.catalogLastError).font(.subheadline).foregroundStyle(Tone.supportingText)
          Text(verbatim: error)
            .font(.footnote.monospaced())
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
      }
      KeyValueRow(label: Text(MonitoringStrings.catalogGroup), value: rule.group, identifier: "alerts.catalog.group")
      KeyValueRow(label: Text(MonitoringStrings.catalogFamily), value: rule.family,
                  identifier: "alerts.catalog.family")
      KeyValueRow(label: Text(MonitoringStrings.catalogState), value: rule.state, identifier: "alerts.catalog.state")
      KeyValueRow(label: Text(MonitoringStrings.catalogLastEvaluation),
                  value: Self.lastEvaluationText(rule, clock: clock, now: Date.now),
                  identifier: "alerts.catalog.lastEvaluation")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 4)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(rule, clock: clock, now: Date.now)))
  }

  /// The health presentation: unhealthy reads critical, unknown health neutral.
  static func health(_ rule: RuleState) -> StatusPresentation {
    StatusTables.targetStatus(.known(StatusTables.ruleHealth(rule.health)))
  }

  /// The full last error, only for an unhealthy rule that reported one.
  static func lastError(_ row: RuleRow) -> String? {
    guard row.isUnhealthy, let error = row.rule.lastError, !error.isEmpty else { return nil }
    return error
  }

  /// "<estate time> (<age>)", or "—" when the rule was never evaluated or the time cannot be read.
  static func lastEvaluationText(_ rule: RuleState, clock: EstateClock, now: Date) -> String {
    guard let date = rule.lastEvaluationAt?.date else { return EstateClock.unparseable }
    let time = PartMarker.lastGoodText(date, clock: clock)
    return "\(time) (\(clock.relative(date, now: now)))"
  }

  /// "<name>[, deadman], <health>, group <g>, family <f>, state <s>, last evaluated <t>[, error <e>]".
  static func accessibilityLabel(_ rule: RuleState, clock: EstateClock, now: Date) -> String {
    let name = rule.deadman ? rule.name + ", " + String(localized: MonitoringStrings.catalogDeadmanA11y) : rule.name
    var text = String(localized: MonitoringStrings.catalogRuleA11y(
      name, String(localized: health(rule).label), rule.group, rule.family, rule.state,
      lastEvaluationText(rule, clock: clock, now: now)))
    if rule.health.known == .unhealthy, let error = rule.lastError, !error.isEmpty {
      text += ", " + String(localized: MonitoringStrings.catalogErrorA11y(error))
    }
    return text
  }
}
