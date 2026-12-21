import AppShell
import ConnectionStore
import MonitoringCore
import PulseKit
import SwiftUI

/// The alert detail sections, in the order `AlertDetailScreen.sections(for:model:)` gives. Read-only unless an
/// `AlertDetailAccessoryProvider` adds controls; annotation values (including runbook URLs) are plain text.
struct AlertDetailSections: View {
  let alert: ActiveAlert
  let model: AlertDetailModel
  let sections: [AlertDetailSection]
  let session: MonitoringSession
  /// Adds controls after the acknowledgement section and under each silence row; nil renders exactly as read-only.
  var accessory: (any AlertDetailAccessoryProvider)? = nil

  var body: some View {
    ForEach(sections, id: \.self) { section in
      switch section {
      case .identity: AlertIdentitySection(alert: alert, clock: session.clock)
      case .acknowledgement:
        AlertAckSection(ack: alert.ack, clock: session.clock)
        if let accessory {
          VStack(alignment: .leading, spacing: 8) {
            accessory.accessory(for: alert, server: session.server.id)
            if let note = accessory.footnote(for: alert, server: session.server.id) {
              Text(note).font(.footnote).foregroundStyle(Tone.supportingText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("alertDetail.accessory.footnote")
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("alertDetail.accessory")
        }
      case .labels: AlertLabelsSection(alert: alert)
      case .routing:
        if let routing = model.routing { AlertRoutingSection(routing: routing, clock: session.clock) }
      case .silences:
        AlertSilencesSection(silences: model.silences, missingCount: model.missingSilenceCount, clock: session.clock,
                             alert: alert, server: session.server.id, accessory: accessory)
      case .history:
        if model.historyKey != nil {
          VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: MonitoringStrings.historyHeader)
            HistoryChart(loader: session.history(ChartSpecs.alertHistory(timeline: session.timeline.value)),
                         clock: session.clock, alertKey: model.historyKey)
          }
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("alertDetail.history")
        }
      case .related: AlertRelatedSection(alert: alert, related: model.related)
      }
    }
  }

  // MARK: Derivations

  /// The description annotation (shown first, as a paragraph), the labels and every other annotation, each in
  /// UTF-16 key order.
  static func labelRows(_ alert: ActiveAlert) -> (description: String?, labels: [AlertKeyValue],
                                                  annotations: [AlertKeyValue]) {
    let rows = AlertRows.keyValues(alert)
    return (alert.annotations["description"], rows.filter { $0.kind == .label },
            rows.filter { $0.kind == .annotation && $0.key != "description" })
  }

  /// The routing policy rows, label and value, when the taxonomy matched the severity; else `nil`.
  static func policyRows(_ intent: RoutingIntent) -> [(LocalizedStringResource, String)]? {
    guard intent.matched, let routing = intent.routing else { return nil }
    func yesNo(_ value: Bool) -> String {
      String(localized: value ? MonitoringStrings.routingYes : MonitoringStrings.routingNo)
    }
    return [
      (MonitoringStrings.routingPolicy, intent.response ?? EstateClock.unparseable),
      (MonitoringStrings.routingChannels, routing.channels),
      (MonitoringStrings.routingRepeat, routing.repeatInterval ?? EstateClock.unparseable),
      (MonitoringStrings.routingGroupWindow, routing.groupWindow ?? EstateClock.unparseable),
      (MonitoringStrings.routingQuietHours, yesNo(routing.bypassesQuietHours)),
      (MonitoringStrings.routingSendsResolved, yesNo(routing.sendsResolved)),
      (MonitoringStrings.routingWebhookMirror, intent.webhookMirror?.rawValue ?? EstateClock.unparseable),
    ]
  }
}

/// A section header the VoiceOver headings rotor stops at.
private struct SectionTitle: View {
  let text: LocalizedStringResource
  var body: some View {
    Text(text).font(.headline).accessibilityAddTraits(.isHeader)
  }
}

// MARK: Identity

private struct AlertIdentitySection: View {
  let alert: ActiveAlert
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      FiringRow.nameText(alert).font(.title3.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("alertDetail.name")
        .onAppear {
          #if DEBUG
          // Debug-only tap timing: Notifications measures from a notification tap to this name appearing.
          NotificationCenter.default.post(name: Notification.Name("pulse.debug.alertDetailShown"), object: nil)
          #endif
        }
      StatusLabel(StatusTables.alertSeverity(alert.severity))
        .accessibilityIdentifier("alertDetail.severity")
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        StatusLabel(StatusTables.alertState(state: alert.state, severity: alert.severity))
        if let word = FiringRow.stateWord(alert.state) {
          Text(word).font(.caption).foregroundStyle(Tone.supportingText)
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("alertDetail.state")
      target.accessibilityIdentifier("alertDetail.target")
      started.accessibilityIdentifier("alertDetail.started")
      Text(verbatim: AlertRows.summaryText(alert))
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityIdentifier("alertDetail.summary")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// A host or service target pushes target detail; an endpoint is plain text; none reads "No target".
  @ViewBuilder private var target: some View {
    if let ref = alert.target, let key = TargetKey(ref) {
      DestinationRow(destination: .target(key)) {
        Text(verbatim: ref.id).font(.body).fixedSize(horizontal: false, vertical: true)
      }
      // The id is a machine reference ("host:<name>"), so it is spoken as the value of a "Target" label.
      .accessibilityLabel(Text(MonitoringStrings.fieldTarget))
      .accessibilityValue(Text(verbatim: ref.id))
    } else if let ref = alert.target {
      Text(verbatim: AlertFacets.hostServiceValue(ref) ?? ref.id).fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(Text(MonitoringStrings.fieldTarget))
        .accessibilityValue(Text(verbatim: AlertFacets.hostServiceValue(ref) ?? ref.id))
    } else {
      Text(MonitoringStrings.noTarget).foregroundStyle(Tone.supportingText)
    }
  }

  @ViewBuilder private var started: some View {
    if let date = alert.startsAt.date {
      KeyValueRowView(label: Text(MonitoringStrings.alertStarted), identifier: "alertDetail.started.value") {
        AdaptiveStack(verticalAlignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: PartMarker.lastGoodText(date, clock: clock)).fixedSize(horizontal: false, vertical: true)
          AgeText(startsAt: alert.startsAt).foregroundStyle(Tone.supportingText)
        }
      }
    } else {
      Text(MonitoringStrings.startUnavailable).foregroundStyle(Tone.supportingText)
    }
  }
}

// MARK: Acknowledgement

private struct AlertAckSection: View {
  let ack: AlertAck?
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      SectionTitle(text: MonitoringStrings.ackHeader)
      if let ack {
        Text(MonitoringStrings.ackAcknowledged).font(.body.weight(.semibold))
        KeyValueRow(label: Text(MonitoringStrings.ackBy), value: ack.by, identifier: "alertDetail.ack.by")
        KeyValueRow(label: Text(MonitoringStrings.ackAt), value: time(ack.at), identifier: "alertDetail.ack.at")
        if let note = ack.note {
          KeyValueRow(label: Text(MonitoringStrings.ackNote), value: note, identifier: "alertDetail.ack.note")
        }
      } else {
        Text(MonitoringStrings.ackNotAcknowledged).foregroundStyle(Tone.supportingText)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("alertDetail.ack")
  }

  private func time(_ timestamp: WireTimestamp) -> String {
    timestamp.date.map { PartMarker.lastGoodText($0, clock: clock) } ?? EstateClock.unparseable
  }
}

// MARK: Labels and annotations

private struct AlertLabelsSection: View {
  let alert: ActiveAlert

  var body: some View {
    let rows = AlertDetailSections.labelRows(alert)
    VStack(alignment: .leading, spacing: 8) {
      SectionTitle(text: MonitoringStrings.labelsHeader)
      if let description = rows.description {
        Text(verbatim: description).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
      }
      ForEach(Array(rows.labels.enumerated()), id: \.element.id) { index, row in
        KeyValueRow(label: Text(verbatim: row.key).font(.body.monospaced()), value: row.value, monospaced: true,
                    identifier: "alertDetail.label.\(index)")
      }
      ForEach(Array(rows.annotations.enumerated()), id: \.element.id) { index, row in
        // Annotation values, runbook URLs included, are text: never opened from here.
        KeyValueRow(label: Text(MonitoringStrings.annotationKey(row.key)), value: row.value,
                    identifier: "alertDetail.annotation.\(index)")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("alertDetail.labels")
  }
}

// MARK: Routing

private struct AlertRoutingSection: View {
  let routing: RoutingExplanationResult
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SectionTitle(text: MonitoringStrings.routingHeader)
      policy
      VStack(alignment: .leading, spacing: 6) {
        Text(MonitoringStrings.routingExpected).font(.subheadline.weight(.semibold))
        if let expected = routing.expected {
          Chips(texts: expected)
          PartMarker(state: routing.expectedPart, source: MonitoringStrings.sourceEstate, clock: clock,
                     identifier: "alertDetail.routing.expectedPart")
        } else if routing.expectedPart.isCurrent {
          Text(MonitoringStrings.routingNotDeclared).foregroundStyle(Tone.supportingText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("alertDetail.routing.notDeclared")
        } else {
          // No current estate: say the estate is unavailable rather than "not declared".
          PartMarker(state: routing.expectedPart, source: MonitoringStrings.sourceEstate, clock: clock,
                     identifier: "alertDetail.routing.expectedPart")
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("alertDetail.routing.expected")
      VStack(alignment: .leading, spacing: 6) {
        Text(MonitoringStrings.routingActual).font(.subheadline.weight(.semibold))
        if routing.actual.isEmpty {
          Text(MonitoringStrings.noReceivers).foregroundStyle(Tone.supportingText)
        } else {
          Chips(texts: routing.actual)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("alertDetail.routing.actual")
      if let mismatch = routing.mismatch {
        VStack(alignment: .leading, spacing: 4) {
          StatusLabel(StatusPresentation(tone: .warn, label: MonitoringStrings.routingMismatch,
                                         symbol: "exclamationmark.triangle"))
          switch mismatch {
          case .missing(let names):
            Text(MonitoringStrings.routingMissing(names.joined(separator: ", ")))
              .fixedSize(horizontal: false, vertical: true)
          case .noReceivers:
            Text(MonitoringStrings.routingNoReceivers).fixedSize(horizontal: false, vertical: true)
          }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alertDetail.routing.mismatch")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("alertDetail.routing")
  }

  @ViewBuilder private var policy: some View {
    if let rows = AlertDetailSections.policyRows(routing.intent) {
      ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
        KeyValueRow(label: Text(row.0), value: row.1, identifier: "alertDetail.routing.policy.\(index)")
      }
    } else if routing.specialCase == .heartbeat {
      Text(MonitoringStrings.routingHeartbeat).foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
    } else {
      Text(MonitoringStrings.routingUnmatched(routing.intent.severity, routing.intent.contractVersion))
        .foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// Receiver-name chips; one per line so every name stays fully visible at every text size.
private struct Chips: View {
  let texts: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
        Text(verbatim: text)
          .font(.footnote)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .overlay(Capsule().strokeBorder(Tone.supportingText))
      }
    }
  }
}

// MARK: Silences

private struct AlertSilencesSection: View {
  let silences: [ActiveSilence]
  let missingCount: Int
  let clock: EstateClock
  let alert: ActiveAlert
  let server: ServerID
  let accessory: (any AlertDetailAccessoryProvider)?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SectionTitle(text: MonitoringStrings.silencesHeader)
      ForEach(Array(silences.enumerated()), id: \.offset) { index, silence in
        if let accessory {
          // A container, so the row's identifier does not replace the identifiers of the accessory's controls.
          VStack(alignment: .leading, spacing: 8) {
            SilenceRowView(silence: silence, clock: clock)
            accessory.silenceAccessory(for: silence, alert: alert, server: server)
          }
          .padding(8)
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.supportingText))
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("alertDetail.silence.\(index)")
        } else {
          SilenceRowView(silence: silence, clock: clock)
            .padding(8)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.supportingText))
            .accessibilityIdentifier("alertDetail.silence.\(index)")
        }
      }
      if missingCount > 0 {
        Text(MonitoringStrings.silencesMissing(missingCount)).font(.footnote).foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("alertDetail.silences.missing")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("alertDetail.silences")
  }
}

// MARK: Related

private struct AlertRelatedSection: View {
  let alert: ActiveAlert
  let related: [ActiveAlert]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      SectionTitle(text: MonitoringStrings.relatedHeader)
      if alert.target == nil {
        note(title: MonitoringStrings.noTarget, message: MonitoringStrings.relatedNoTargetMessage)
          .accessibilityIdentifier("alertDetail.related.noTarget")
      } else if related.isEmpty {
        note(title: MonitoringStrings.emptyTitle(.noRelatedAlerts),
             message: MonitoringStrings.emptyMessage(.noRelatedAlerts))
          .accessibilityIdentifier("alertDetail.related.empty")
      } else {
        ForEach(Array(related.enumerated()), id: \.element.fingerprint) { index, other in
          DestinationRow(destination: .alert(fingerprint: other.fingerprint)) {
            AdaptiveStack(verticalAlignment: .center, spacing: 8) {
              StatusLabel(StatusTables.alertSeverity(other.severity))
              FiringRow.nameText(other).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
          }
          .accessibilityIdentifier("alertDetail.related.row.\(index)")
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("alertDetail.related")
  }

  /// A compact title-and-message note.
  private func note(title: LocalizedStringResource, message: LocalizedStringResource?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.body.weight(.semibold))
      if let message {
        Text(message).font(.subheadline).foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
