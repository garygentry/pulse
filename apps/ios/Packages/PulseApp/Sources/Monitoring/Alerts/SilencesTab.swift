import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// Every Alertmanager silence, read-only, in server order. Rows are not links and carry no actions.
struct SilencesTab: View {
  let session: MonitoringSession
  let payload: AlertsPayload
  let receivedAt: Date
  let clock: EstateClock

  var body: some View {
    List {
      Section {
        LastUpdatedText(since: receivedAt)
        PartMarker(state: PartState(payload.alertmanager), source: MonitoringStrings.sourceAlertmanager, clock: clock,
                   identifier: "alerts.source.alertmanager")
      }
      switch Self.contentState(payload) {
      case .empty(let reason):
        EmptyListView(kind: .empty(reason), onClearFilters: nil, identifier: "alerts.silences.empty")
          .listRowSeparator(.hidden)
      default:
        Section {
          ForEach(Array(payload.silences.enumerated()), id: \.element.id) { index, silence in
            SilenceRowView(silence: silence, clock: clock)
              .accessibilityIdentifier("alerts.silences.row.\(index)")
          }
        } footer: {
          IncompleteMarker(count: payload.silences.count, cap: ContractLimits.silences,
                           identifier: "alerts.silences.incomplete")
        }
      }
    }
    .listStyle(.plain)
    .refreshable { await session.alerts.refresh() }
    .accessibilityIdentifier("alerts.silences.list")
  }

  /// The silences content state: no filters, decided by the Alertmanager part.
  static func contentState(_ payload: AlertsPayload) -> ContentState {
    ContentState.decide(hasValue: true, totalCount: payload.silences.count, visibleCount: payload.silences.count,
                        activeFilterCount: 0, part: PartState(payload.alertmanager), reason: .noSilences)
  }
}

/// One read-only silence: state, matcher chips, creator, comment and its time window in the estate zone.
struct SilenceRowView: View {
  let silence: ActiveSilence
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      StatusLabel(Self.state(silence))
      Text(MonitoringStrings.silenceMatchers).font(.subheadline).foregroundStyle(Tone.supportingText)
      FlowChips(texts: Self.matchers(silence))
      KeyValueRow(label: Text(MonitoringStrings.silenceCreatedBy), value: silence.createdBy,
                  identifier: "alerts.silences.createdBy")
      KeyValueRow(label: Text(MonitoringStrings.silenceComment), value: Self.comment(silence),
                  identifier: "alerts.silences.comment")
      KeyValueRow(label: Text(MonitoringStrings.silenceStarts), value: Self.time(silence.startsAt, clock: clock),
                  identifier: "alerts.silences.starts")
      KeyValueRow(label: Text(MonitoringStrings.silenceEnds), value: Self.time(silence.endsAt, clock: clock),
                  identifier: "alerts.silences.ends")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 4)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(silence, clock: clock)))
  }

  /// The state presentation; an unknown state presents as expired (the contract fallback).
  static func state(_ silence: ActiveSilence) -> StatusPresentation { StatusTables.silence(silence.state) }

  /// Matcher expressions in matcher order, such as `alertname="HostDown"`.
  static func matchers(_ silence: ActiveSilence) -> [String] {
    silence.matchers.map(SilenceResolution.matcherExpression)
  }

  /// The comment, or "—" when it is empty.
  static func comment(_ silence: ActiveSilence) -> String {
    silence.comment.isEmpty ? EstateClock.unparseable : silence.comment
  }

  /// An instant in the estate zone (with the fallback marker), or "—" when unparseable.
  static func time(_ timestamp: WireTimestamp, clock: EstateClock) -> String {
    guard let date = timestamp.date else { return EstateClock.unparseable }
    return PartMarker.lastGoodText(date, clock: clock)
  }

  /// "Silence, <state>, matchers <…>, by <creator>, <comment>, from <start> until <end>".
  static func accessibilityLabel(_ silence: ActiveSilence, clock: EstateClock) -> String {
    String(localized: MonitoringStrings.silenceA11y(
      String(localized: state(silence).label), matchers(silence).joined(separator: ", "), silence.createdBy,
      comment(silence), time(silence.startsAt, clock: clock), time(silence.endsAt, clock: clock)))
  }
}

/// Monospaced matcher chips that wrap onto further lines.
private struct FlowChips: View {
  let texts: [String]

  var body: some View {
    // A vertical list keeps every chip fully visible at every text size without a custom layout.
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
        Text(verbatim: text)
          .font(.footnote.monospaced())
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Tone.supportingText))
      }
    }
  }
}
