import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The compact current-firing list: `snapshot.alerts` exactly as given, in server order. The all-clear reads only
/// when the alert evidence is current and the view is live; otherwise a not-current notice sits above any retained
/// rows. Each row opens alert detail.
struct FiringStripView: View {
  let snapshot: OverviewSnapshotV2
  /// Whether the connection is live, so alert evidence can count as current.
  let viewIsLive: Bool
  let clock: EstateClock

  var body: some View {
    let state = FiringStrip.decide(snapshot, viewIsLive: viewIsLive)
    VStack(alignment: .leading, spacing: 8) {
      Text(MonitoringStrings.firingAlertsHeading(state.rows.count))
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      switch state.notice {
      case .noFiringAlerts:
        Text(MonitoringStrings.noFiringAlerts)
          .accessibilityIdentifier("overview.firing.empty")
      case .notCurrent(let lastGood):
        NotCurrentNotice(detail: FiringStrip.detailText(lastGood, clock: clock))
          .accessibilityIdentifier("overview.firing.notCurrent")
      case .none:
        EmptyView()
      }
      ForEach(Array(state.rows.enumerated()), id: \.element.fingerprint) { index, alert in
        Group {
          if alert.fingerprint.isEmpty {
            FiringStripRow(alert: alert, clock: clock)
          } else {
            NavigationLink(value: MonitoringDestination.alert(fingerprint: alert.fingerprint)) {
              FiringStripRow(alert: alert, clock: clock)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(MonitoringStrings.hintOpenAlert))
          }
        }
        .accessibilityIdentifier("overview.firing.row.\(index)")
      }
      IncompleteMarker(count: state.rows.count, cap: ContractLimits.overviewAlerts,
                       identifier: "overview.firing.incomplete")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("overview.firing")
  }
}

/// "Alert state unavailable or stale" with its last-good detail. Never an all-clear.
private struct NotCurrentNotice: View {
  let detail: String

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      StatusLabel(StatusTables.availability(.known(.stale)))
      Text(MonitoringStrings.alertStateStale).fixedSize(horizontal: false, vertical: true)
      Text(verbatim: detail).font(.footnote).foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }
}

/// One strip row: severity, name, acknowledged marker, age, target, then the full summary.
struct FiringStripRow: View {
  let alert: OverviewAlertSummary
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        StatusLabel(StatusTables.alertSeverity(alert.severity.rawValue))
        Self.nameText(alert).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        if alert.acked == true {
          Label {
            Text(MonitoringStrings.acknowledged)
          } icon: {
            Image(systemName: "checkmark.circle").accessibilityHidden(true)
          }
          .font(.caption)
          .foregroundStyle(Tone.supportingText)
        }
        AgeText(startsAt: alert.startsAt).font(.subheadline).foregroundStyle(Tone.supportingText)
      }
      Self.targetText(alert).font(.subheadline).foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
      if let summary = alert.summary, !summary.isEmpty {
        Text(verbatim: summary).font(.subheadline).fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 4)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(alert, clock: clock)))
    .accessibilityValue(Text(verbatim: alert.summary ?? ""))
    .accessibilityAddTraits(alert.fingerprint.isEmpty ? [] : .isButton)
  }

  /// The alert name, or "Unnamed alert" when it is empty.
  static func nameText(_ alert: OverviewAlertSummary) -> Text {
    alert.name.isEmpty ? Text(MonitoringStrings.unnamedAlert) : Text(verbatim: alert.name)
  }

  /// The target id, or "No target".
  static func targetText(_ alert: OverviewAlertSummary) -> Text {
    alert.target.map { Text(verbatim: $0.id) } ?? Text(MonitoringStrings.noTarget)
  }

  /// "<name>, <severity>, [Acknowledged, ]started <estate time>, <target or No target>".
  static func accessibilityLabel(_ alert: OverviewAlertSummary, clock: EstateClock) -> String {
    var parts = [alert.name.isEmpty ? String(localized: MonitoringStrings.unnamedAlert) : alert.name,
                 String(localized: StatusTables.alertSeverity(alert.severity.rawValue).label)]
    if alert.acked == true { parts.append(String(localized: MonitoringStrings.acknowledged)) }
    let started = alert.startsAt.date.map(clock.format) ?? EstateClock.unparseable
    parts.append(String(localized: MonitoringStrings.ageA11y(started)))
    parts.append(alert.target?.id ?? String(localized: MonitoringStrings.noTarget))
    return parts.joined(separator: ", ")
  }
}
